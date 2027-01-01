"""Multi-threaded HTTP server with streaming uploads, Range downloads, ZIP export, and SSE."""

from __future__ import annotations

import gzip
import hashlib
import json
import mimetypes
import queue
import re
import socket
import ssl
import sys
import threading
import urllib.parse
import zipfile
from dataclasses import dataclass
from email.parser import BytesParser
from email.policy import default as email_default_policy
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any, BinaryIO

from . import __app_name__, __version__
from .clipboard import copy_to_system_clipboard
from .discovery import UdpDiscoveryResponder
from .network import NetworkAddress, get_host_display_name, list_lan_addresses
from .qrcode_gen import generate_qr
from .security import (
    PinAuthManager,
    detect_device_label,
    is_local_ip,
    parse_cookies,
    sanitize_filename,
)
from .store import CHUNK_SIZE, ShareStore


def _resolve_static_dir() -> Path:
    meipass = getattr(sys, "_MEIPASS", None)
    if meipass:
        candidate = Path(meipass) / "lanbeam" / "static"
        if candidate.is_dir():
            return candidate
    return Path(__file__).parent / "static"


STATIC_DIR = _resolve_static_dir()
_RANGE_RE = re.compile(r"^bytes=(\d*)-(\d*)$")
_FILE_SERVE_RE = re.compile(r"/api/files/([a-zA-Z0-9_-]+)/(download|preview)")
_FILE_DELETE_RE = re.compile(r"/api/files/([a-zA-Z0-9_-]+)")
_TEXT_DELETE_RE = re.compile(r"/api/texts/([a-zA-Z0-9_-]+)")
_STATIC_CACHE_LOCK = threading.Lock()
_STATIC_CACHE: dict[Path, tuple[int, int, bytes, bytes | None, str]] = {}
_PRECOMPRESSED_EXTS = frozenset(
    {
        ".mp4", ".mkv", ".mov", ".avi", ".webm", ".m4v", ".3gp",
        ".jpg", ".jpeg", ".png", ".webp", ".heic", ".heif", ".gif", ".avif",
        ".mp3", ".aac", ".m4a", ".flac", ".ogg", ".opus",
        ".zip", ".7z", ".rar", ".gz", ".bz2", ".xz", ".zst", ".tgz",
        ".pdf", ".apk", ".ipa", ".dmg", ".docx", ".xlsx", ".pptx",
    }
)
_TEXT_PLAIN_PREVIEW_MIMES = frozenset(
    {
        "text/html",
        "application/xhtml+xml",
        "text/xml",
        "application/xml",
        "application/javascript",
        "text/javascript",
    }
)
_TEXT_PLAIN_PREVIEW_EXTS = frozenset({".html", ".htm", ".xhtml", ".xml", ".js", ".mjs", ".cjs"})


class _ChunkedStreamWriter:
    """Non-seekable writable adapter streaming ZipFile output as HTTP/1.1 chunked encoding."""

    def __init__(self, wfile: BinaryIO, buffer_size: int = 64 * 1024) -> None:
        self._wfile = wfile
        self._buffer_size = buffer_size
        self._buf = bytearray()
        self._total = 0

    def writable(self) -> bool:
        return True

    def seekable(self) -> bool:
        return False

    def tell(self) -> int:
        return self._total

    def write(self, data: bytes | bytearray | memoryview) -> int:
        view = bytes(data)
        if not view:
            return 0
        self._buf.extend(view)
        self._total += len(view)
        if len(self._buf) >= self._buffer_size:
            self.flush()
        return len(view)

    def flush(self) -> None:
        if self._buf:
            chunk = bytes(self._buf)
            self._buf.clear()
            self._wfile.write(f"{len(chunk):x}\r\n".encode("ascii"))
            self._wfile.write(chunk)
            self._wfile.write(b"\r\n")
            self._wfile.flush()

    def finish(self) -> None:
        self.flush()
        self._wfile.write(b"0\r\n\r\n")
        self._wfile.flush()


@dataclass
class ServerConfig:
    host: str
    port: int
    storage_dir: Path
    pin: str | None = None
    embed_pin_in_qr: bool = True
    read_only: bool = False
    auto_clipboard: bool = False
    max_file_size: int | None = None
    host_name: str | None = None
    enable_discovery: bool = True
    ssl_cert: Path | None = None
    ssl_key: Path | None = None


class LanBeamServer(ThreadingHTTPServer):
    allow_reuse_address = True
    daemon_threads = True

    def __init__(self, config: ServerConfig, store: ShareStore) -> None:
        self.config = config
        self.store = store
        self.auth = PinAuthManager(pin=config.pin)
        self.host_name = config.host_name or get_host_display_name()
        self.addresses: list[NetworkAddress] = list_lan_addresses()
        self.shutdown_event = threading.Event()
        self.use_tls = bool(config.ssl_cert and config.ssl_key)
        super().__init__((config.host, config.port), LanBeamRequestHandler)
        if self.use_tls:
            ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            ctx.minimum_version = ssl.TLSVersion.TLSv1_2
            ctx.load_cert_chain(certfile=str(config.ssl_cert), keyfile=str(config.ssl_key))
            self.socket = ctx.wrap_socket(self.socket, server_side=True)
        # Update actual bound port in case port=0 was passed (e.g. in tests)
        self.config.port = int(self.server_address[1])
        self._discovery: UdpDiscoveryResponder | None = None
        if config.enable_discovery and config.host in {"0.0.0.0", ""}:
            self._discovery = UdpDiscoveryResponder(self.discovery_payload)
            self._discovery.start()

    @property
    def scheme(self) -> str:
        return "https" if self.use_tls else "http"

    def refresh_addresses(self) -> list[NetworkAddress]:
        """Re-scan active LAN interfaces (e.g. after switching Wi-Fi or hotspot)."""
        self.addresses = list_lan_addresses()
        return self.addresses

    def discovery_payload(self) -> dict[str, object]:
        return {
            "ok": True,
            "app": __app_name__,
            "version": __version__,
            "host_name": self.host_name,
            "port": self.config.port,
            "scheme": self.scheme,
            "pin_required": self.auth.enabled,
        }

    def update_settings(
        self,
        *,
        pin: str | None = None,
        update_pin: bool = False,
        read_only: bool | None = None,
        auto_clipboard: bool | None = None,
    ) -> None:
        """Apply PIN, read-only, or clipboard settings live without losing session state."""
        pin_changed = False
        read_only_changed = False
        if update_pin:
            clean_pin = pin.strip() if pin else None
            if clean_pin != self.auth.pin:
                self.config.pin = clean_pin
                self.auth = PinAuthManager(pin=clean_pin)
                pin_changed = True
                # Kick any previously authenticated SSE streams so they re-authenticate
                self.store.disconnect_all_subscribers()
        if read_only is not None and read_only != self.config.read_only:
            self.config.read_only = read_only
            read_only_changed = True
        if auto_clipboard is not None:
            self.config.auto_clipboard = auto_clipboard

        if read_only_changed and not pin_changed:
            self.store.broadcast(
                "settings_updated",
                {
                    "read_only": self.config.read_only,
                    "pin_required": self.auth.enabled,
                },
            )

    def build_share_url(self, ip: str | None = None, include_pin: bool = False) -> str:
        chosen_ip = ip or (self.addresses[0].ip if self.addresses else "127.0.0.1")
        url = f"{self.scheme}://{chosen_ip}:{self.config.port}"
        if include_pin and self.auth.enabled and self.config.embed_pin_in_qr and self.auth.pin:
            url += f"/?pin={urllib.parse.quote(self.auth.pin)}"
        return url

    def shutdown(self) -> None:
        self.shutdown_event.set()
        if self._discovery is not None:
            self._discovery.stop()
        super().shutdown()
        self.store.close()


def _parse_multipart_upload(content_type: str, body: bytes) -> list[tuple[str, bytes]]:
    """Parse standard multipart/form-data payloads using stdlib email.parser."""
    header = f"Content-Type: {content_type}\r\nMIME-Version: 1.0\r\n\r\n".encode("utf-8")
    msg = BytesParser(policy=email_default_policy).parsebytes(header + body)
    if not msg.is_multipart():
        return []
    files: list[tuple[str, bytes]] = []
    for part in msg.iter_parts():
        filename = part.get_filename()
        if filename:
            payload = part.get_payload(decode=True) or b""
            files.append((filename, payload))
    return files


class LanBeamRequestHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    timeout = 60
    rbufsize = 256 * 1024
    disable_nagle_algorithm = True
    server: LanBeamServer  # type: ignore[assignment]

    def setup(self) -> None:
        super().setup()
        try:
            self.connection.setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 1024 * 1024)
            self.connection.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 1024 * 1024)
        except OSError:
            pass

    def log_message(self, format: str, *args: Any) -> None:
        # Suppress noisy per-request stderr logs by default; CLI logs key transfer events.
        return

    # --- Helpers -------------------------------------------------------------

    @property
    def _client_ip(self) -> str:
        return str(self.client_address[0])

    @property
    def _device_label(self) -> str:
        return detect_device_label(self.headers.get("User-Agent"), self._client_ip)

    def _is_authenticated(self) -> bool:
        if not self.server.auth.enabled:
            return True
        cookies = parse_cookies(self.headers.get("Cookie"))
        token = cookies.get(PinAuthManager.COOKIE_NAME)
        if self.server.auth.verify_token(token):
            return True
        # Also allow X-LanBeam-Pin header for CLI/mobile automation (rate-limited)
        header_pin = self.headers.get("X-LanBeam-Pin")
        if header_pin is not None:
            if self.server.auth.lockout_remaining(self._client_ip) > 0:
                return False
            if self.server.auth.verify_pin(header_pin):
                self.server.auth.clear_failures(self._client_ip)
                return True
            self.server.auth.record_failure(self._client_ip)
        return False

    def _require_auth(self) -> bool:
        if self._is_authenticated():
            return True
        retry_after = self.server.auth.lockout_remaining(self._client_ip)
        if retry_after > 0:
            self._send_json(
                {"error": f"Too many PIN attempts. Try again in {retry_after}s.", "code": "RATE_LIMITED"},
                status=HTTPStatus.TOO_MANY_REQUESTS,
                extra_headers={"Retry-After": str(retry_after)},
            )
            return False
        self._send_json(
            {"error": "PIN authentication required", "code": "AUTH_REQUIRED"},
            status=HTTPStatus.UNAUTHORIZED,
        )
        return False

    def _require_writable(self) -> bool:
        if not self.server.config.read_only:
            return True
        self._send_json(
            {"error": "Server is running in read-only mode", "code": "READ_ONLY"},
            status=HTTPStatus.FORBIDDEN,
        )
        return False

    def _send_json(
        self,
        payload: dict[str, Any],
        status: HTTPStatus = HTTPStatus.OK,
        extra_headers: dict[str, str] | None = None,
    ) -> None:
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        if extra_headers:
            for k, v in extra_headers.items():
                self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def _send_bytes(
        self,
        body: bytes,
        content_type: str,
        status: HTTPStatus = HTTPStatus.OK,
        cache_control: str = "no-cache",
        extra_headers: dict[str, str] | None = None,
    ) -> None:
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", cache_control)
        if extra_headers:
            for k, v in extra_headers.items():
                self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def _read_json_body(self, max_bytes: int = 256 * 1024) -> dict[str, Any]:
        raw_len = self.headers.get("Content-Length")
        if not raw_len:
            return {}
        try:
            length = int(raw_len)
        except ValueError as exc:
            raise ValueError("Invalid Content-Length") from exc
        if length < 0 or length > max_bytes:
            raise ValueError("Request body too large")
        raw = self.rfile.read(length)
        if not raw:
            return {}
        parsed = json.loads(raw.decode("utf-8"))
        if not isinstance(parsed, dict):
            raise ValueError("JSON body must be an object")
        return parsed

    # --- Routing -------------------------------------------------------------

    def do_GET(self) -> None:
        parsed = urllib.parse.urlsplit(self.path)
        path = parsed.path
        query = urllib.parse.parse_qs(parsed.query)

        if path == "/":
            self._handle_index(query)
            return
        if path.startswith("/static/"):
            self._handle_static(path[len("/static/") :])
            return
        if path == "/api/ping":
            self._send_json(
                {
                    "ok": True,
                    "app": __app_name__,
                    "version": __version__,
                    "host_name": self.server.host_name,
                    "port": self.server.config.port,
                    "pin_required": self.server.auth.enabled,
                }
            )
            return
        if path == "/api/info":
            self._handle_info()
            return
        if path == "/api/qr.svg":
            self._handle_qr_svg(query)
            return
        if path == "/api/files":
            if self._require_auth():
                self._send_json({"files": self.server.store.list_files()})
            return
        if path == "/api/texts":
            if self._require_auth():
                self._send_json({"texts": self.server.store.list_texts()})
            return
        if path == "/api/download-all.zip":
            if self._require_auth():
                self._handle_download_all_zip()
            return
        if path == "/api/events":
            if self._require_auth():
                self._handle_sse()
            return

        # /api/files/<id>/download or /api/files/<id>/preview
        file_match = _FILE_SERVE_RE.fullmatch(path)
        if file_match:
            if self._require_auth():
                file_id, mode = file_match.group(1), file_match.group(2)
                self._handle_file_serve(file_id, inline=(mode == "preview"))
            return

        self._send_json({"error": "Not found"}, status=HTTPStatus.NOT_FOUND)

    def do_POST(self) -> None:
        parsed = urllib.parse.urlsplit(self.path)
        path = parsed.path

        if path == "/api/auth":
            self._handle_auth()
            return
        if path == "/api/logout":
            self._send_json(
                {"ok": True},
                extra_headers={
                    "Set-Cookie": f"{PinAuthManager.COOKIE_NAME}=; Path=/; HttpOnly; SameSite=Lax; Max-Age=0"
                },
            )
            return
        if path == "/api/upload":
            if self._require_auth() and self._require_writable():
                self._handle_upload()
            return
        if path == "/api/texts":
            if self._require_auth() and self._require_writable():
                self._handle_add_text()
            return

        self._send_json({"error": "Not found"}, status=HTTPStatus.NOT_FOUND)

    def do_DELETE(self) -> None:
        parsed = urllib.parse.urlsplit(self.path)
        path = parsed.path

        file_match = _FILE_DELETE_RE.fullmatch(path)
        if file_match:
            if self._require_auth() and self._require_writable():
                deleted = self.server.store.delete_file(file_match.group(1))
                if not deleted:
                    self._send_json({"error": "File not found"}, status=HTTPStatus.NOT_FOUND)
                else:
                    self._send_json({"ok": True})
            return

        if path == "/api/texts":
            if self._require_auth() and self._require_writable():
                cleared = self.server.store.clear_texts()
                self._send_json({"ok": True, "cleared": cleared})
            return

        text_match = _TEXT_DELETE_RE.fullmatch(path)
        if text_match:
            if self._require_auth() and self._require_writable():
                deleted = self.server.store.delete_text(text_match.group(1))
                if not deleted:
                    self._send_json({"error": "Text snippet not found"}, status=HTTPStatus.NOT_FOUND)
                else:
                    self._send_json({"ok": True})
            return

        self._send_json({"error": "Not found"}, status=HTTPStatus.NOT_FOUND)

    # --- Handlers ------------------------------------------------------------

    def _cookie_header_value(self, token: str) -> str:
        flags = "Path=/; HttpOnly; SameSite=Lax"
        if self.server.use_tls:
            flags += "; Secure"
        return f"{PinAuthManager.COOKIE_NAME}={token}; {flags}; Max-Age={self.server.auth.ttl_seconds}"

    def _send_cached_file(self, file_path: Path, content_type: str, cache_control: str = "no-cache") -> None:
        stat = file_path.stat()
        mtime_ns, size = stat.st_mtime_ns, stat.st_size
        compressible = content_type.startswith("text/") or any(
            tok in content_type for tok in ("javascript", "json", "svg+xml", "manifest")
        )
        with _STATIC_CACHE_LOCK:
            cached = _STATIC_CACHE.get(file_path)
            if cached is not None and cached[0] == mtime_ns and cached[1] == size:
                _, _, raw_bytes, gz_bytes, etag = cached
            else:
                raw_bytes = file_path.read_bytes()
                etag = f'"{hashlib.sha256(raw_bytes).hexdigest()[:16]}"'
                gz_bytes = gzip.compress(raw_bytes, compresslevel=5) if (compressible and len(raw_bytes) >= 512) else None
                _STATIC_CACHE[file_path] = (mtime_ns, size, raw_bytes, gz_bytes, etag)

        if self.headers.get("If-None-Match") == etag:
            self.send_response(HTTPStatus.NOT_MODIFIED)
            self.send_header("ETag", etag)
            self.send_header("Cache-Control", cache_control)
            self.end_headers()
            return

        accept_enc = self.headers.get("Accept-Encoding", "")
        headers: dict[str, str] = {
            "ETag": etag,
            "Vary": "Accept-Encoding",
            "Referrer-Policy": "no-referrer",
        }
        if gz_bytes is not None and "gzip" in accept_enc:
            body = gz_bytes
            headers["Content-Encoding"] = "gzip"
        else:
            body = raw_bytes
        self._send_bytes(body, content_type, cache_control=cache_control, extra_headers=headers)

    def _handle_index(self, query: dict[str, list[str]]) -> None:
        # Support seamless QR one-tap login via /?pin=XXXX -> Set-Cookie + 302 redirect to /
        # Rate-limited identically to POST /api/auth to prevent PIN brute-forcing.
        pin_vals = query.get("pin")
        if pin_vals and self.server.auth.enabled:
            retry_after = self.server.auth.lockout_remaining(self._client_ip)
            if retry_after > 0:
                self._send_json(
                    {"error": f"Too many wrong PIN attempts. Wait {retry_after}s.", "code": "RATE_LIMITED"},
                    status=HTTPStatus.TOO_MANY_REQUESTS,
                    extra_headers={"Retry-After": str(retry_after)},
                )
                return
            if self.server.auth.verify_pin(pin_vals[0]):
                self.server.auth.clear_failures(self._client_ip)
                token = self.server.auth.issue_token()
                self.send_response(HTTPStatus.FOUND)
                self.send_header("Location", "/")
                self.send_header("Set-Cookie", self._cookie_header_value(token))
                self.send_header("Referrer-Policy", "no-referrer")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            locked = self.server.auth.record_failure(self._client_ip)
            if locked > 0:
                self._send_json(
                    {"error": f"Too many wrong PIN attempts. Wait {locked}s.", "code": "RATE_LIMITED"},
                    status=HTTPStatus.TOO_MANY_REQUESTS,
                    extra_headers={"Retry-After": str(locked)},
                )
                return

        index_path = STATIC_DIR / "index.html"
        self._send_cached_file(index_path, "text/html; charset=utf-8", cache_control="no-cache")

    def _handle_static(self, rel_name: str) -> None:
        if "/" in rel_name or "\\" in rel_name or rel_name.startswith("."):
            self._send_json({"error": "Forbidden"}, status=HTTPStatus.FORBIDDEN)
            return
        file_path = (STATIC_DIR / rel_name).resolve()
        try:
            file_path.relative_to(STATIC_DIR.resolve())
        except ValueError:
            self._send_json({"error": "Forbidden"}, status=HTTPStatus.FORBIDDEN)
            return
        if not file_path.is_file():
            self._send_json({"error": "Not found"}, status=HTTPStatus.NOT_FOUND)
            return
        mime, _ = mimetypes.guess_type(file_path.name)
        if file_path.suffix == ".webmanifest":
            mime = "application/manifest+json"
        content_type = mime or "application/octet-stream"
        if content_type.startswith("text/") or content_type.endswith(("javascript", "json", "svg+xml")):
            content_type += "; charset=utf-8"
        self._send_cached_file(file_path, content_type, cache_control="public, max-age=300")

    def _handle_info(self) -> None:
        authed = self._is_authenticated()
        primary_ip = self.server.addresses[0].ip if self.server.addresses else "127.0.0.1"
        payload: dict[str, Any] = {
            "app": __app_name__,
            "version": __version__,
            "host_name": self.server.host_name,
            "scheme": self.server.scheme,
            "port": self.server.config.port,
            "primary_ip": primary_ip,
            "primary_url": self.server.build_share_url(primary_ip, include_pin=False),
            "addresses": [addr.to_dict() for addr in self.server.addresses],
            "pin_required": self.server.auth.enabled,
            "authenticated": authed,
            "read_only": self.server.config.read_only,
            "max_file_size": self.server.config.max_file_size,
            "client_device": self._device_label,
        }
        if authed:
            payload["stats"] = self.server.store.stats()
            if self.server.auth.enabled and is_local_ip(self._client_ip):
                payload["pin_preview"] = self.server.auth.pin
        self._send_json(payload)

    def _handle_auth(self) -> None:
        retry_after = self.server.auth.lockout_remaining(self._client_ip)
        if retry_after > 0:
            self._send_json(
                {"error": f"Too many wrong PIN attempts. Wait {retry_after}s.", "code": "RATE_LIMITED"},
                status=HTTPStatus.TOO_MANY_REQUESTS,
                extra_headers={"Retry-After": str(retry_after)},
            )
            return

        try:
            body = self._read_json_body(max_bytes=4096)
        except (ValueError, json.JSONDecodeError) as exc:
            self._send_json({"error": str(exc)}, status=HTTPStatus.BAD_REQUEST)
            return

        candidate = str(body.get("pin", ""))
        if not self.server.auth.verify_pin(candidate):
            locked = self.server.auth.record_failure(self._client_ip)
            if locked > 0:
                self._send_json(
                    {"error": f"Too many wrong PIN attempts. Wait {locked}s.", "code": "RATE_LIMITED"},
                    status=HTTPStatus.TOO_MANY_REQUESTS,
                    extra_headers={"Retry-After": str(locked)},
                )
            else:
                self._send_json(
                    {"error": "Incorrect PIN", "code": "INVALID_PIN"},
                    status=HTTPStatus.UNAUTHORIZED,
                )
            return

        self.server.auth.clear_failures(self._client_ip)
        token = self.server.auth.issue_token()
        self._send_json(
            {"ok": True},
            extra_headers={"Set-Cookie": self._cookie_header_value(token)},
        )

    def _handle_qr_svg(self, query: dict[str, list[str]]) -> None:
        # Allow local host browser or already-authenticated peers to render QR codes.
        if self.server.auth.enabled and not (self._is_authenticated() or is_local_ip(self._client_ip)):
            self._send_json({"error": "PIN authentication required"}, status=HTTPStatus.UNAUTHORIZED)
            return

        valid_ips = {a.ip for a in self.server.addresses}
        requested_ip = query.get("ip", [None])[0]
        chosen_ip = requested_ip if requested_ip in valid_ips else None
        share_url = self.server.build_share_url(chosen_ip, include_pin=True)
        try:
            svg = generate_qr(share_url).to_svg(border=3, module_px=8)
        except ValueError:
            svg = generate_qr(self.server.build_share_url(chosen_ip, include_pin=False)).to_svg(border=3, module_px=8)
        self._send_bytes(svg.encode("utf-8"), "image/svg+xml; charset=utf-8", cache_control="no-store")

    def _handle_upload(self) -> None:
        content_type = self.headers.get("Content-Type", "")
        raw_len_hdr = self.headers.get("Content-Length")
        if raw_len_hdr is None:
            self._send_json({"error": "Content-Length header is required"}, status=HTTPStatus.LENGTH_REQUIRED)
            return
        try:
            content_length = int(raw_len_hdr)
        except ValueError:
            self._send_json({"error": "Invalid Content-Length"}, status=HTTPStatus.BAD_REQUEST)
            return

        if content_length < 0:
            self._send_json({"error": "Invalid Content-Length"}, status=HTTPStatus.BAD_REQUEST)
            return

        try:
            if content_type.lower().startswith("multipart/form-data"):
                max_multipart = self.server.config.max_file_size or (256 * 1024 * 1024)
                if content_length > max_multipart:
                    raise ValueError("Multipart upload exceeds size limit; use raw streaming upload")
                body = self.rfile.read(content_length)
                parts = _parse_multipart_upload(content_type, body)
                if not parts:
                    self._send_json({"error": "No file part found in multipart upload"}, status=HTTPStatus.BAD_REQUEST)
                    return
                saved = [
                    self.server.store.save_uploaded_bytes(data, fname, sender=self._device_label).to_dict()
                    for fname, data in parts
                ]
                self._send_json({"files": saved, "file": saved[0]}, status=HTTPStatus.CREATED)
                return

            # Preferred path: direct raw streaming upload (handles multi-GB files with constant RAM)
            encoded_name = self.headers.get("X-Filename") or ""
            raw_filename = urllib.parse.unquote(encoded_name) if encoded_name else "upload.bin"
            record = self.server.store.save_uploaded_stream(
                self.rfile,
                raw_filename=raw_filename,
                content_length=content_length,
                sender=self._device_label,
            )
            self._send_json({"file": record.to_dict()}, status=HTTPStatus.CREATED)
        except ValueError as exc:
            self._send_json({"error": str(exc)}, status=HTTPStatus.REQUEST_ENTITY_TOO_LARGE)
        except IOError as exc:
            self._send_json({"error": str(exc)}, status=HTTPStatus.BAD_REQUEST)

    def _handle_file_serve(self, file_id: str, inline: bool) -> None:
        record = self.server.store.get_file(file_id)
        if record is None or not record.path.is_file():
            self._send_json({"error": "File not found"}, status=HTTPStatus.NOT_FOUND)
            return

        file_stat = record.path.stat()
        file_size = file_stat.st_size
        start = 0
        end = file_size - 1
        status = HTTPStatus.OK

        range_header = self.headers.get("Range")
        preview_etag: str | None = None
        if inline and not range_header:
            preview_etag = f'"{record.id}-{file_size}-{file_stat.st_mtime_ns}"'
            if self.headers.get("If-None-Match") == preview_etag:
                self.send_response(HTTPStatus.NOT_MODIFIED)
                self.send_header("ETag", preview_etag)
                self.send_header("Cache-Control", "private, max-age=3600")
                self.end_headers()
                return

        if range_header and file_size > 0:
            match = _RANGE_RE.match(range_header.strip())
            if not match:
                self.send_response(HTTPStatus.REQUESTED_RANGE_NOT_SATISFIABLE)
                self.send_header("Content-Range", f"bytes */{file_size}")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            start_s, end_s = match.group(1), match.group(2)
            if start_s == "" and end_s == "":
                self.send_response(HTTPStatus.REQUESTED_RANGE_NOT_SATISFIABLE)
                self.send_header("Content-Range", f"bytes */{file_size}")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            if start_s == "":
                suffix_len = int(end_s)
                start = max(0, file_size - suffix_len)
                end = file_size - 1
            else:
                start = int(start_s)
                end = int(end_s) if end_s else file_size - 1
            if start >= file_size or end < start:
                self.send_response(HTTPStatus.REQUESTED_RANGE_NOT_SATISFIABLE)
                self.send_header("Content-Range", f"bytes */{file_size}")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            end = min(end, file_size - 1)
            status = HTTPStatus.PARTIAL_CONTENT

        content_len = 0 if file_size == 0 else (end - start + 1)
        disposition_type = "inline" if inline else "attachment"
        safe_ascii = sanitize_filename(record.name).encode("ascii", "replace").decode("ascii").replace('"', "_")
        utf8_name = urllib.parse.quote(record.name)

        serve_mime = record.mime_type
        csp_header: str | None = None
        if inline:
            ext = record.path.suffix.lower()
            if record.mime_type in _TEXT_PLAIN_PREVIEW_MIMES or ext in _TEXT_PLAIN_PREVIEW_EXTS:
                # Neutralize active HTML/JS/XML uploads against same-origin XSS
                serve_mime = "text/plain; charset=utf-8"
                csp_header = "sandbox"
            elif record.mime_type == "image/svg+xml" or ext in {".svg", ".svgz"}:
                # Sandbox inline SVGs so embedded <script>/onload handlers can never execute
                csp_header = "sandbox; default-src 'none'; style-src 'unsafe-inline'"
            elif record.mime_type != "application/pdf":
                csp_header = "default-src 'none'; media-src 'self'; img-src 'self'; style-src 'unsafe-inline'"

        self.send_response(status)
        self.send_header("Content-Type", serve_mime)
        self.send_header("Content-Length", str(content_len))
        self.send_header("Accept-Ranges", "bytes")
        self.send_header(
            "Content-Disposition",
            f'{disposition_type}; filename="{safe_ascii}"; filename*=UTF-8\'\'{utf8_name}',
        )
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")
        if preview_etag is not None:
            self.send_header("ETag", preview_etag)
            self.send_header("Cache-Control", "private, max-age=3600")
        if csp_header:
            self.send_header("Content-Security-Policy", csp_header)
        if status == HTTPStatus.PARTIAL_CONTENT:
            self.send_header("Content-Range", f"bytes {start}-{end}/{file_size}")
        self.end_headers()

        if content_len == 0:
            return

        try:
            buf_size = min(CHUNK_SIZE, content_len)
            buf = bytearray(buf_size)
            mv = memoryview(buf)
            with record.path.open("rb", buffering=0) as fh:
                if start > 0:
                    fh.seek(start)
                remaining = content_len
                while remaining > 0:
                    to_read = buf_size if remaining >= buf_size else remaining
                    n = fh.readinto(mv[:to_read])
                    if not n:
                        break
                    self.wfile.write(mv[:n])
                    remaining -= n
        except (BrokenPipeError, ConnectionResetError, socket.timeout, OSError):
            return

    def _handle_download_all_zip(self) -> None:
        files = [self.server.store.get_file(item["id"]) for item in self.server.store.list_files()]
        valid_files = [f for f in files if f is not None and f.path.is_file()]
        if not valid_files:
            self._send_json({"error": "No files available to download"}, status=HTTPStatus.NOT_FOUND)
            return

        # Stream ZIP directly over HTTP/1.1 chunked encoding (zero temp disk usage, constant RAM)
        self.send_response(HTTPStatus.OK)
        self.send_header("Content-Type", "application/zip")
        self.send_header("Transfer-Encoding", "chunked")
        self.send_header("Content-Disposition", 'attachment; filename="lanbeam-files.zip"')
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")
        self.end_headers()

        chunked = _ChunkedStreamWriter(self.wfile)
        used_names: set[str] = set()
        try:
            with zipfile.ZipFile(chunked, mode="w", compression=zipfile.ZIP_DEFLATED) as zf:  # type: ignore[arg-type]
                for rec in valid_files:
                    if not rec.path.is_file():
                        continue
                    arcname = rec.name
                    if arcname in used_names:
                        stem, dot, ext = arcname.rpartition(".")
                        idx = 1
                        while True:
                            candidate = f"{stem} ({idx}).{ext}" if dot else f"{arcname} ({idx})"
                            if candidate not in used_names:
                                arcname = candidate
                                break
                            idx += 1
                    used_names.add(arcname)
                    compress_type = (
                        zipfile.ZIP_STORED
                        if rec.path.suffix.lower() in _PRECOMPRESSED_EXTS
                        else zipfile.ZIP_DEFLATED
                    )
                    try:
                        zf.write(rec.path, arcname=arcname, compress_type=compress_type)
                    except OSError:
                        # Skip file if it disappeared or became unreadable mid-archive
                        continue
            chunked.finish()
        except (BrokenPipeError, ConnectionResetError, socket.timeout, OSError):
            self.close_connection = True
            return

    def _handle_add_text(self) -> None:
        try:
            body = self._read_json_body(max_bytes=128 * 1024)
            content = str(body.get("content", ""))
            snippet = self.server.store.add_text(content, sender=self._device_label)
        except (ValueError, json.JSONDecodeError) as exc:
            self._send_json({"error": str(exc)}, status=HTTPStatus.BAD_REQUEST)
            return

        copied = False
        if self.server.config.auto_clipboard:
            copied = copy_to_system_clipboard(snippet.content)

        self._send_json(
            {"text": snippet.to_dict(), "copied_to_host": copied},
            status=HTTPStatus.CREATED,
        )

    def _handle_sse(self) -> None:
        subscriber = self.server.store.subscribe(self._device_label)
        try:
            self.connection.settimeout(30.0)
        except OSError:
            pass
        self.send_response(HTTPStatus.OK)
        self.send_header("Content-Type", "text/event-stream; charset=utf-8")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Connection", "keep-alive")
        self.send_header("X-Accel-Buffering", "no")
        self.end_headers()

        def write_sse(event: str, data: dict[str, Any]) -> None:
            msg = f"event: {event}\ndata: {json.dumps(data, ensure_ascii=False)}\n\n"
            self.wfile.write(msg.encode("utf-8"))
            self.wfile.flush()

        try:
            write_sse(
                "connected",
                {
                    "client_id": subscriber.client_id,
                    "peers": self.server.store.connected_peers_count(),
                },
            )
            while not self.server.shutdown_event.is_set():
                try:
                    item = subscriber.events.get(timeout=5.0)
                    if item.get("event") == "__disconnect__":
                        write_sse("auth_changed", {"reason": "pin_updated"})
                        break
                    write_sse(item["event"], item["data"])
                except queue.Empty:
                    self.wfile.write(b": keepalive\n\n")
                    self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError, socket.timeout, OSError):
            pass
        finally:
            self.server.store.unsubscribe(subscriber.client_id)
