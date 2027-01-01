"""Thread-safe shared file & text snippet store with live SSE pub/sub."""

from __future__ import annotations

import hashlib
import json
import mimetypes
import os
import queue
import shutil
import threading
import time
import uuid
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, BinaryIO

from .security import resolve_safe_path, sanitize_filename, secure_delete_temp, unique_path

CHUNK_SIZE = 1024 * 1024
ASYNC_HASH_THRESHOLD = 4 * 1024 * 1024
MAX_TEXT_SNIPPETS = 200
MAX_TEXT_LENGTH = 50_000


def _guess_category(mime_type: str, filename: str) -> str:
    ext = Path(filename).suffix.lower()
    if mime_type.startswith("image/"):
        return "image"
    if mime_type.startswith("video/"):
        return "video"
    if mime_type.startswith("audio/"):
        return "audio"
    if mime_type == "application/pdf" or ext == ".pdf":
        return "pdf"
    if ext in {".zip", ".tar", ".gz", ".tgz", ".7z", ".rar", ".bz2", ".xz"}:
        return "archive"
    if (
        mime_type.startswith("text/")
        or mime_type in {"application/json", "application/xml", "application/javascript"}
        or ext in {".md", ".py", ".js", ".ts", ".tsx", ".jsx", ".json", ".yaml", ".yml", ".toml", ".sh", ".css", ".html", ".sql", ".csv", ".log", ".txt", ".go", ".rs", ".java", ".c", ".cpp", ".h"}
    ):
        return "text"
    return "file"


def _is_previewable(category: str, size: int) -> bool:
    if category in {"image", "audio", "video", "pdf"}:
        return True
    if category == "text" and size <= 512 * 1024:
        return True
    return False


@dataclass
class SharedFile:
    id: str
    name: str
    path: Path
    size: int
    mime_type: str
    category: str
    sha256: str
    sender: str
    created_at: float
    managed: bool = True  # True if saved inside storage_dir (deletable from disk)

    def to_dict(self) -> dict[str, Any]:
        return {
            "id": self.id,
            "name": self.name,
            "size": self.size,
            "mime_type": self.mime_type,
            "category": self.category,
            "previewable": _is_previewable(self.category, self.size),
            "sha256": self.sha256,
            "sha256_short": self.sha256[:12] if self.sha256 else "",
            "sender": self.sender,
            "created_at": self.created_at,
            "managed": self.managed,
        }


@dataclass
class TextSnippet:
    id: str
    content: str
    sender: str
    created_at: float

    def to_dict(self) -> dict[str, Any]:
        return {
            "id": self.id,
            "content": self.content,
            "sender": self.sender,
            "created_at": self.created_at,
        }


@dataclass
class EventSubscriber:
    client_id: str
    device_label: str
    events: queue.Queue[dict[str, Any]] = field(default_factory=lambda: queue.Queue(maxsize=128))


class ShareStore:
    """Manages shared files, live text snippets, and connected SSE clients."""

    def __init__(self, storage_dir: Path, max_file_size: int | None = None) -> None:
        self.storage_dir = storage_dir.resolve()
        self.storage_dir.mkdir(parents=True, exist_ok=True)
        self.max_file_size = max_file_size
        self._lock = threading.RLock()
        self._files: dict[str, SharedFile] = {}
        self._texts: list[TextSnippet] = []
        self._subscribers: dict[str, EventSubscriber] = {}
        self._listeners: list[Any] = []
        self._hash_pool = ThreadPoolExecutor(max_workers=2, thread_name_prefix="lanbeam-hash")
        self._load_existing_directory(cleanup_all_temps=True)

    def _cleanup_orphaned_temps(self, max_age_seconds: float | None = None) -> None:
        """Remove leftover .lanbeam_tmp_* upload temp files from interrupted transfers."""
        now = time.time()
        try:
            entries = list(self.storage_dir.iterdir())
        except OSError:
            return
        for entry in entries:
            if not entry.name.startswith(".lanbeam_tmp_"):
                continue
            try:
                if not entry.is_file():
                    continue
                if max_age_seconds is None or (now - entry.stat().st_mtime) >= max_age_seconds:
                    secure_delete_temp(entry)
            except OSError:
                continue

    def _compute_sha256(self, path: Path) -> str:
        digest = hashlib.sha256()
        buf = bytearray(CHUNK_SIZE)
        mv = memoryview(buf)
        with path.open("rb") as fh:
            while True:
                n = fh.readinto(buf)
                if not n:
                    break
                digest.update(mv[:n])
        return digest.hexdigest()

    def _schedule_background_hash(self, record: SharedFile) -> None:
        def _worker() -> None:
            try:
                digest = self._compute_sha256(record.path)
            except OSError:
                return
            with self._lock:
                current = self._files.get(record.id)
                if current is None:
                    return
                current.sha256 = digest
                snapshot = current.to_dict()
            self.broadcast("file_updated", snapshot)

        try:
            self._hash_pool.submit(_worker)
        except RuntimeError:
            pass

    def _make_record(self, path: Path, sender: str, managed: bool, sha256: str | None = None) -> SharedFile:
        stat = path.stat()
        mime_type, _ = mimetypes.guess_type(path.name)
        mime_type = mime_type or "application/octet-stream"
        category = _guess_category(mime_type, path.name)
        defer_hash = sha256 is None and stat.st_size > ASYNC_HASH_THRESHOLD
        computed_hash = "" if defer_hash else (sha256 if sha256 is not None else self._compute_sha256(path))
        record = SharedFile(
            id=uuid.uuid4().hex[:12],
            name=path.name,
            path=path,
            size=stat.st_size,
            mime_type=mime_type,
            category=category,
            sha256=computed_hash,
            sender=sender,
            created_at=stat.st_mtime,
            managed=managed,
        )
        if defer_hash:
            self._schedule_background_hash(record)
        return record

    def _texts_file_path(self) -> Path:
        return self.storage_dir / ".lanbeam_texts.json"

    def _load_persisted_texts(self) -> None:
        path = self._texts_file_path()
        if not path.is_file():
            return
        try:
            raw = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            return
        if not isinstance(raw, list):
            return
        loaded: list[TextSnippet] = []
        for entry in raw[:MAX_TEXT_SNIPPETS]:
            if isinstance(entry, dict) and entry.get("content"):
                loaded.append(
                    TextSnippet(
                        id=str(entry.get("id") or uuid.uuid4().hex[:12]),
                        content=str(entry["content"]),
                        sender=str(entry.get("sender") or "Host PC"),
                        created_at=float(entry.get("created_at") or time.time()),
                    )
                )
        self._texts = loaded

    def _save_persisted_texts(self) -> None:
        path = self._texts_file_path()
        tmp = self.storage_dir / f".lanbeam_texts_{uuid.uuid4().hex}.tmp"
        try:
            payload = json.dumps([t.to_dict() for t in self._texts], ensure_ascii=False, indent=2)
            tmp.write_text(payload, encoding="utf-8")
            os.replace(str(tmp), str(path))
        except OSError:
            secure_delete_temp(tmp)

    def set_storage_dir(self, new_dir: Path) -> None:
        """Switch download folder while keeping external shared files and text history intact."""
        resolved = new_dir.expanduser().resolve()
        resolved.mkdir(parents=True, exist_ok=True)
        with self._lock:
            self.storage_dir = resolved
            # Keep external (unmanaged) files; re-index managed files from new_dir
            self._files = {fid: rec for fid, rec in self._files.items() if not rec.managed}
            self._load_existing_directory(cleanup_all_temps=False)
            self._save_persisted_texts()
        self.broadcast("files_reloaded", {"dir": str(resolved)})

    def _load_existing_directory(self, *, cleanup_all_temps: bool = False) -> None:
        """Index pre-existing regular files in storage_dir safely (ignoring broken symlinks)."""
        self._cleanup_orphaned_temps(max_age_seconds=None if cleanup_all_temps else 1800.0)
        sortable: list[tuple[float, Path]] = []
        try:
            entries = list(self.storage_dir.iterdir())
        except OSError:
            entries = []
        for entry in entries:
            if entry.name.startswith(".lanbeam_"):
                continue
            try:
                if not entry.is_file():
                    continue
                mtime = entry.stat().st_mtime
                sortable.append((mtime, entry))
            except OSError:
                continue
        sortable.sort(key=lambda item: item[0], reverse=True)

        with self._lock:
            for _, entry in sortable:
                try:
                    record = self._make_record(entry, sender="Host PC", managed=True)
                    self._files[record.id] = record
                except OSError:
                    continue
            if not self._texts:
                self._load_persisted_texts()

    def register_external_path(self, source_path: Path, sender: str = "Host PC") -> list[SharedFile]:
        """Expose an existing file or all top-level/nested files from a directory without copying."""
        resolved = source_path.expanduser().resolve()
        if not resolved.exists():
            raise FileNotFoundError(f"Shared path not found: {source_path}")

        added: list[SharedFile] = []
        if resolved.is_file():
            candidates = [resolved]
        else:
            candidates = []
            for p in sorted(resolved.rglob("*")):
                try:
                    if p.is_file():
                        candidates.append(p)
                except OSError:
                    continue
        with self._lock:
            existing_paths = {f.path for f in self._files.values()}
            for file_path in candidates:
                if file_path in existing_paths:
                    continue
                try:
                    record = self._make_record(file_path, sender=sender, managed=False)
                except OSError:
                    continue
                record.created_at = time.time()
                self._files[record.id] = record
                existing_paths.add(file_path)
                added.append(record)
        for record in added:
            self.broadcast("file_added", record.to_dict())
        return added

    def save_uploaded_stream(
        self,
        stream: BinaryIO,
        raw_filename: str,
        content_length: int | None,
        sender: str,
    ) -> SharedFile:
        """Stream an uploaded file directly to disk while computing SHA-256."""
        safe_name = sanitize_filename(raw_filename)
        if self.max_file_size is not None and content_length is not None and content_length > self.max_file_size:
            raise ValueError(f"File exceeds maximum allowed size ({self.max_file_size} bytes)")

        tmp_path = self.storage_dir / f".lanbeam_tmp_{uuid.uuid4().hex}"
        digest = hashlib.sha256()
        total_written = 0
        readinto = getattr(stream, "readinto", None)

        try:
            with tmp_path.open("wb", buffering=CHUNK_SIZE) as out:
                remaining = content_length
                if callable(readinto):
                    buf = bytearray(CHUNK_SIZE)
                    mv = memoryview(buf)
                    while True:
                        to_read = CHUNK_SIZE if remaining is None else min(CHUNK_SIZE, remaining)
                        if to_read <= 0:
                            break
                        n = readinto(mv[:to_read])
                        if not n:
                            break
                        total_written += n
                        if self.max_file_size is not None and total_written > self.max_file_size:
                            raise ValueError(f"File exceeds maximum allowed size ({self.max_file_size} bytes)")
                        slice_view = mv[:n]
                        out.write(slice_view)
                        digest.update(slice_view)
                        if remaining is not None:
                            remaining -= n
                else:
                    while True:
                        to_read = CHUNK_SIZE if remaining is None else min(CHUNK_SIZE, remaining)
                        if to_read <= 0:
                            break
                        chunk = stream.read(to_read)
                        if not chunk:
                            break
                        total_written += len(chunk)
                        if self.max_file_size is not None and total_written > self.max_file_size:
                            raise ValueError(f"File exceeds maximum allowed size ({self.max_file_size} bytes)")
                        out.write(chunk)
                        digest.update(chunk)
                        if remaining is not None:
                            remaining -= len(chunk)

            if content_length is not None and total_written < content_length:
                raise IOError("Upload interrupted before completing all bytes")

            with self._lock:
                dest_path = unique_path(self.storage_dir, safe_name)
                try:
                    os.replace(str(tmp_path), str(dest_path))
                except OSError:
                    shutil.move(str(tmp_path), str(dest_path))
                record = self._make_record(
                    dest_path,
                    sender=sender,
                    managed=True,
                    sha256=digest.hexdigest(),
                )
                record.created_at = time.time()
                self._files[record.id] = record
        except Exception:
            secure_delete_temp(tmp_path)
            raise

        self.broadcast("file_added", record.to_dict())
        return record

    def save_uploaded_bytes(self, data: bytes, raw_filename: str, sender: str) -> SharedFile:
        """Convenience wrapper for saving an in-memory uploaded payload."""
        import io

        return self.save_uploaded_stream(io.BytesIO(data), raw_filename, len(data), sender)

    def list_files(self) -> list[dict[str, Any]]:
        with self._lock:
            stale_ids = [fid for fid, rec in self._files.items() if not rec.path.exists()]
            for fid in stale_ids:
                del self._files[fid]
            ordered = sorted(self._files.values(), key=lambda f: f.created_at, reverse=True)
            return [f.to_dict() for f in ordered]

    def get_file(self, file_id: str) -> SharedFile | None:
        with self._lock:
            rec = self._files.get(file_id)
            if rec and not rec.path.exists():
                del self._files[file_id]
                return None
            return rec

    def delete_file(self, file_id: str) -> bool:
        with self._lock:
            rec = self._files.pop(file_id, None)
            if rec is None:
                return False
            if rec.managed:
                try:
                    safe = resolve_safe_path(self.storage_dir, rec.path.name)
                    if safe.exists():
                        safe.unlink()
                except (OSError, ValueError):
                    pass
        self.broadcast("file_deleted", {"id": file_id})
        return True

    def add_text(self, content: str, sender: str) -> TextSnippet:
        cleaned = content.strip()
        if not cleaned:
            raise ValueError("Text content cannot be empty")
        if len(cleaned) > MAX_TEXT_LENGTH:
            raise ValueError(f"Text exceeds maximum length ({MAX_TEXT_LENGTH} characters)")

        snippet = TextSnippet(
            id=uuid.uuid4().hex[:12],
            content=cleaned,
            sender=sender,
            created_at=time.time(),
        )
        with self._lock:
            self._texts.insert(0, snippet)
            if len(self._texts) > MAX_TEXT_SNIPPETS:
                del self._texts[MAX_TEXT_SNIPPETS:]
            self._save_persisted_texts()
        self.broadcast("text_added", snippet.to_dict())
        return snippet

    def list_texts(self) -> list[dict[str, Any]]:
        with self._lock:
            return [t.to_dict() for t in self._texts]

    def delete_text(self, text_id: str) -> bool:
        with self._lock:
            before = len(self._texts)
            self._texts = [t for t in self._texts if t.id != text_id]
            removed = len(self._texts) < before
            if removed:
                self._save_persisted_texts()
        if removed:
            self.broadcast("text_deleted", {"id": text_id})
        return removed

    def clear_texts(self) -> int:
        with self._lock:
            count = len(self._texts)
            self._texts.clear()
            self._save_persisted_texts()
        if count:
            self.broadcast("texts_cleared", {"count": count})
        return count

    def subscribe(self, device_label: str) -> EventSubscriber:
        sub = EventSubscriber(client_id=uuid.uuid4().hex[:10], device_label=device_label)
        with self._lock:
            self._subscribers[sub.client_id] = sub
            peer_count = len(self._subscribers)
        self.broadcast("peers_updated", {"count": peer_count})
        return sub

    def unsubscribe(self, client_id: str) -> None:
        with self._lock:
            self._subscribers.pop(client_id, None)
            peer_count = len(self._subscribers)
        self.broadcast("peers_updated", {"count": peer_count})

    def disconnect_all_subscribers(self) -> None:
        """Force-close all active SSE streams (e.g. when the session PIN changes)."""
        sentinel = {"event": "__disconnect__", "data": {}}
        with self._lock:
            subscribers = list(self._subscribers.values())
        for sub in subscribers:
            try:
                sub.events.put_nowait(sentinel)
            except queue.Full:
                try:
                    sub.events.get_nowait()
                    sub.events.put_nowait(sentinel)
                except queue.Empty:
                    pass

    def connected_peers_count(self) -> int:
        with self._lock:
            return len(self._subscribers)

    def add_listener(self, callback: Any) -> None:
        with self._lock:
            if callback not in self._listeners:
                self._listeners.append(callback)

    def remove_listener(self, callback: Any) -> None:
        with self._lock:
            if callback in self._listeners:
                self._listeners.remove(callback)

    def broadcast(self, event_type: str, data: dict[str, Any]) -> None:
        payload = {"event": event_type, "data": data}
        with self._lock:
            subscribers = list(self._subscribers.values())
            listeners = list(self._listeners)
        for sub in subscribers:
            try:
                sub.events.put_nowait(payload)
            except queue.Full:
                try:
                    sub.events.get_nowait()
                    sub.events.put_nowait(payload)
                except queue.Empty:
                    pass
        for cb in listeners:
            try:
                cb(event_type, data)
            except Exception:
                pass

    def stats(self) -> dict[str, Any]:
        with self._lock:
            files = [f for f in self._files.values() if f.path.exists()]
            return {
                "file_count": len(files),
                "total_bytes": sum(f.size for f in files),
                "text_count": len(self._texts),
                "connected_peers": len(self._subscribers),
            }

    def close(self) -> None:
        self._hash_pool.shutdown(wait=False)
