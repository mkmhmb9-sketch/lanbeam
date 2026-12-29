"""Security helpers: filename sanitization, safe path resolution, and PIN auth."""

from __future__ import annotations

import hashlib
import hmac
import os
import re
import secrets
import time
from pathlib import Path

_CONTROL_CHARS_RE = re.compile(r"[\x00-\x1f\x7f]")
_WINDOWS_RESERVED_NAMES = frozenset(
    {
        "CON",
        "PRN",
        "AUX",
        "NUL",
        *(f"COM{i}" for i in range(1, 10)),
        *(f"LPT{i}" for i in range(1, 10)),
    }
)
_UNSAFE_CHARS_RE = re.compile(r'[<>:"/\\|?*]')
_MAX_FILENAME_LEN = 200


def sanitize_filename(raw_name: str, fallback: str = "file") -> str:
    """Return a safe, single-component filename usable across Windows/macOS/Linux."""
    if not raw_name:
        return fallback

    # Strip any directory components regardless of slash direction.
    name = raw_name.replace("\\", "/").split("/")[-1]
    name = _CONTROL_CHARS_RE.sub("", name).strip()
    name = _UNSAFE_CHARS_RE.sub("_", name)

    # Avoid hidden/traversal dot-only names.
    name = name.lstrip(".").strip(" .")
    if not name or name in {".", ".."}:
        return fallback

    stem, dot, ext = name.rpartition(".")
    if not dot:
        stem, ext = name, ""

    if stem.upper() in _WINDOWS_RESERVED_NAMES:
        stem = f"_{stem}"

    if len(stem) + (len(ext) + 1 if ext else 0) > _MAX_FILENAME_LEN:
        allowed_stem = max(1, _MAX_FILENAME_LEN - (len(ext) + 1 if ext else 0))
        stem = stem[:allowed_stem].rstrip(" .") or fallback

    result = f"{stem}.{ext}" if ext else stem
    return result or fallback


def resolve_safe_path(base_dir: Path, filename: str) -> Path:
    """Resolve `filename` inside `base_dir`, preventing directory traversal."""
    base = base_dir.resolve()
    candidate = (base / filename).resolve()
    try:
        candidate.relative_to(base)
    except ValueError as exc:
        raise ValueError(f"Path traversal detected for {filename!r}") from exc
    if candidate == base:
        raise ValueError("Resolved path must refer to a file inside base_dir")
    return candidate


def unique_path(base_dir: Path, desired_name: str) -> Path:
    """Return a non-colliding safe path inside `base_dir`."""
    safe_name = sanitize_filename(desired_name)
    candidate = resolve_safe_path(base_dir, safe_name)
    if not candidate.exists():
        return candidate

    stem = candidate.stem
    suffix = candidate.suffix
    counter = 1
    while True:
        numbered = f"{stem} ({counter}){suffix}"
        candidate = resolve_safe_path(base_dir, numbered)
        if not candidate.exists():
            return candidate
        counter += 1


def generate_pin(length: int = 4) -> str:
    """Generate a cryptographically secure numeric PIN."""
    digits = max(4, min(8, length))
    return "".join(str(secrets.randbelow(10)) for _ in range(digits))


class PinAuthManager:
    """Stateless HMAC-signed session tokens for optional PIN protection."""

    COOKIE_NAME = "lanbeam_session"

    def __init__(self, pin: str | None = None, ttl_seconds: int = 12 * 3600) -> None:
        self.pin = pin.strip() if pin else None
        self.ttl_seconds = ttl_seconds
        self._secret = secrets.token_bytes(32)

    @property
    def enabled(self) -> bool:
        return bool(self.pin)

    def verify_pin(self, candidate: str | None) -> bool:
        if not self.enabled:
            return True
        if not candidate or self.pin is None:
            return False
        return hmac.compare_digest(candidate.strip(), self.pin)

    def issue_token(self) -> str:
        """Issue an HMAC-signed token valid for `ttl_seconds`."""
        exp = int(time.time()) + self.ttl_seconds
        nonce = secrets.token_hex(12)
        payload = f"{exp}.{nonce}"
        sig = self._sign(payload)
        return f"{payload}.{sig}"

    def verify_token(self, token: str | None) -> bool:
        if not self.enabled:
            return True
        if not token:
            return False
        parts = token.split(".")
        if len(parts) != 3:
            return False
        exp_str, nonce, sig = parts
        try:
            exp = int(exp_str)
        except ValueError:
            return False
        if exp < int(time.time()):
            return False
        expected = self._sign(f"{exp_str}.{nonce}")
        return hmac.compare_digest(sig, expected)

    def _sign(self, payload: str) -> str:
        return hmac.new(
            self._secret, payload.encode("utf-8"), hashlib.sha256
        ).hexdigest()


def parse_cookies(cookie_header: str | None) -> dict[str, str]:
    """Parse an HTTP Cookie header into a key-value dict."""
    cookies: dict[str, str] = {}
    if not cookie_header:
        return cookies
    for pair in cookie_header.split(";"):
        if "=" in pair:
            k, v = pair.split("=", 1)
            cookies[k.strip()] = v.strip()
    return cookies


def detect_device_label(user_agent: str | None, client_ip: str) -> str:
    """Derive a concise, friendly device label from User-Agent + IP."""
    ua = (user_agent or "").lower()
    if "iphone" in ua:
        device = "iPhone"
    elif "ipad" in ua:
        device = "iPad"
    elif "android" in ua:
        device = "Android"
    elif "macintosh" in ua or "mac os x" in ua:
        device = "Mac"
    elif "windows" in ua:
        device = "Windows PC"
    elif "linux" in ua:
        device = "Linux PC"
    elif "curl" in ua:
        device = "CLI (curl)"
    else:
        device = "Device"
    return f"{device} ({client_ip})"


def is_local_ip(ip: str) -> bool:
    return ip in {"127.0.0.1", "::1", "localhost"} or ip.startswith("127.")


def format_bytes(num_bytes: int) -> str:
    """Format byte size into a human-readable string."""
    size = float(max(0, num_bytes))
    for unit in ("B", "KB", "MB", "GB", "TB"):
        if size < 1024.0 or unit == "TB":
            if unit == "B":
                return f"{int(size)} B"
            return f"{size:.1f} {unit}"
        size /= 1024.0
    return f"{size:.1f} TB"


def secure_delete_temp(path: Path) -> None:
    """Best-effort removal of temporary files."""
    try:
        if path.exists():
            os.remove(path)
    except OSError:
        pass
