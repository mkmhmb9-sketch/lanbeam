"""Command-line interface for LanBeam."""

from __future__ import annotations

import argparse
import os
import signal
import sys
import threading
import webbrowser
from pathlib import Path
from typing import Sequence

from . import __app_name__, __version__
from .network import find_available_port, get_host_display_name
from .qrcode_gen import generate_qr
from .security import generate_pin
from .server import LanBeamServer, ServerConfig
from .store import ShareStore


def _default_storage_dir() -> Path:
    downloads = Path.home() / "Downloads"
    if downloads.is_dir():
        return downloads / "LanBeam"
    return Path.cwd() / "lanbeam-shared"


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="lanbeam",
        description=(
            "LanBeam — Offline cross-platform LAN AirDrop over Wi-Fi. "
            "Share files and text between computers & phones using a QR code."
        ),
    )
    parser.add_argument(
        "paths",
        nargs="*",
        help="Optional files or folders to share immediately (served in place without copying).",
    )
    parser.add_argument(
        "-p",
        "--port",
        type=int,
        default=8765,
        help="Preferred TCP port (default: 8765; auto-picks a free port if busy).",
    )
    parser.add_argument(
        "--host",
        default="0.0.0.0",
        help="Interface bind address (default: 0.0.0.0 for LAN access).",
    )
    parser.add_argument(
        "-d",
        "--dir",
        type=Path,
        default=None,
        help="Directory to store uploaded files (default: ~/Downloads/LanBeam or ./lanbeam-shared).",
    )
    parser.add_argument(
        "--pin",
        nargs="?",
        const="auto",
        default=None,
        help="Protect access with a PIN. Use `--pin` alone for a random 4-digit PIN, or `--pin 2580`.",
    )
    parser.add_argument(
        "--qr-no-pin",
        action="store_true",
        help="Do not embed the PIN inside the QR URL (require manual PIN entry).",
    )
    parser.add_argument(
        "--read-only",
        action="store_true",
        help="Share-only mode: peers can view & download files, but cannot upload or delete.",
    )
    parser.add_argument(
        "--clipboard",
        action="store_true",
        help="Automatically copy incoming text snippets to the host computer clipboard.",
    )
    parser.add_argument(
        "--max-size",
        type=float,
        default=None,
        metavar="MB",
        help="Optional maximum upload file size in megabytes.",
    )
    parser.add_argument(
        "--name",
        default=None,
        help="Custom display name for this computer.",
    )
    parser.add_argument(
        "--open",
        dest="open_browser",
        action="store_true",
        help="Open LanBeam in your default web browser on startup.",
    )
    parser.add_argument(
        "--no-qr",
        action="store_true",
        help="Do not print the terminal QR code on startup.",
    )
    parser.add_argument(
        "--https",
        action="store_true",
        help="Enable HTTPS/TLS encryption (auto-generates a temporary self-signed cert via openssl if --cert/--key omitted).",
    )
    parser.add_argument(
        "--cert",
        type=Path,
        default=None,
        help="Path to PEM TLS certificate file (requires --key).",
    )
    parser.add_argument(
        "--key",
        type=Path,
        default=None,
        help="Path to PEM TLS private key file (requires --cert).",
    )
    parser.add_argument(
        "-V",
        "--version",
        action="version",
        version=f"{__app_name__} {__version__}",
    )
    return parser


def _generate_temp_self_signed_cert(temp_dir: Path) -> tuple[Path, Path]:
    """Generate a temporary self-signed TLS cert/key pair using system openssl."""
    import shutil
    import subprocess

    if not shutil.which("openssl"):
        raise RuntimeError("--https requires `openssl` on PATH (or pass --cert and --key explicitly).")
    cert_path = temp_dir / "lanbeam-cert.pem"
    key_path = temp_dir / "lanbeam-key.pem"
    proc = subprocess.run(
        [
            "openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes",
            "-keyout", str(key_path),
            "-out", str(cert_path),
            "-days", "7",
            "-subj", "/CN=LanBeam Local",
        ],
        capture_output=True,
        text=True,
        timeout=15,
        check=False,
    )
    if proc.returncode != 0 or not cert_path.is_file() or not key_path.is_file():
        raise RuntimeError(f"Failed to generate self-signed TLS certificate: {proc.stderr.strip()}")
    return cert_path, key_path


def _enable_windows_ansi() -> None:
    if os.name == "nt":
        os.system("")


def _print_banner(server: LanBeamServer, show_qr: bool) -> None:
    _enable_windows_ansi()
    primary_url = server.build_share_url(include_pin=False)
    qr_url = server.build_share_url(include_pin=True)

    print()
    print(f"  {__app_name__} v{__version__} — Offline LAN AirDrop")
    print("  " + "─" * 44)
    print(f"  Device   : {server.host_name}")
    print(f"  URL      : {primary_url}")
    if len(server.addresses) > 1:
        extras = ", ".join(f"{server.scheme}://{a.ip}:{server.config.port} ({a.interface})" for a in server.addresses[1:])
        print(f"  Other IP : {extras}")
    print(f"  Save dir : {server.store.storage_dir}")
    if server.use_tls:
        print("  TLS      : Enabled (HTTPS encrypted transport)")
    if server.auth.enabled and server.auth.pin:
        mode = "embedded in QR" if server.config.embed_pin_in_qr else "manual entry required"
        print(f"  PIN      : {server.auth.pin} ({mode})")
    if server.config.read_only:
        print("  Mode     : Read-only (download & preview only)")
    if server.config.auto_clipboard:
        print("  Clipboard: Auto-copy incoming text to host clipboard")

    shared_count = len(server.store.list_files())
    if shared_count:
        print(f"  Ready    : {shared_count} file(s) ready to download")

    if show_qr:
        print()
        print("  Scan with your phone camera (same Wi-Fi):")
        qr = generate_qr(qr_url)
        for line in qr.to_terminal(border=2).splitlines():
            print(f"  {line}")

    print()
    print("  Press Ctrl+C to stop.")
    print()


def main(argv: Sequence[str] | None = None) -> int:
    import tempfile

    parser = build_parser()
    args = parser.parse_args(argv)

    pin: str | None = None
    if args.pin is not None:
        pin = generate_pin(4) if args.pin == "auto" else args.pin.strip()

    storage_dir = (args.dir or _default_storage_dir()).expanduser().resolve()
    max_file_size = int(args.max_size * 1024 * 1024) if args.max_size is not None else None
    port = find_available_port(preferred_port=args.port, host=args.host)

    ssl_cert: Path | None = args.cert.expanduser().resolve() if args.cert else None
    ssl_key: Path | None = args.key.expanduser().resolve() if args.key else None
    temp_tls_dir: tempfile.TemporaryDirectory[str] | None = None

    if bool(ssl_cert) != bool(ssl_key):
        print("Error: --cert and --key must be provided together.", file=sys.stderr)
        return 2
    if args.https and not ssl_cert:
        temp_tls_dir = tempfile.TemporaryDirectory(prefix="lanbeam-tls-")
        try:
            ssl_cert, ssl_key = _generate_temp_self_signed_cert(Path(temp_tls_dir.name))
        except RuntimeError as exc:
            temp_tls_dir.cleanup()
            print(f"Error: {exc}", file=sys.stderr)
            return 2

    store = ShareStore(storage_dir=storage_dir, max_file_size=max_file_size)
    for raw_path in args.paths:
        target = Path(raw_path)
        try:
            store.register_external_path(target, sender=args.name or get_host_display_name())
        except FileNotFoundError as exc:
            if temp_tls_dir is not None:
                temp_tls_dir.cleanup()
            print(f"Error: {exc}", file=sys.stderr)
            return 2

    config = ServerConfig(
        host=args.host,
        port=port,
        storage_dir=storage_dir,
        pin=pin,
        embed_pin_in_qr=not args.qr_no_pin,
        read_only=args.read_only,
        auto_clipboard=args.clipboard,
        max_file_size=max_file_size,
        host_name=args.name,
        ssl_cert=ssl_cert,
        ssl_key=ssl_key,
    )
    server = LanBeamServer(config=config, store=store)

    _print_banner(server, show_qr=not args.no_qr)

    if args.open_browser:
        local_url = f"{server.scheme}://127.0.0.1:{server.config.port}"
        if pin:
            local_url += f"/?pin={pin}"
        threading.Timer(0.4, lambda: webbrowser.open(local_url)).start()

    stop_once = threading.Event()

    def _request_shutdown(*_args: object) -> None:
        if not stop_once.is_set():
            stop_once.set()
            print("\n  Shutting down LanBeam...")
            threading.Thread(target=server.shutdown, daemon=True).start()

    signal.signal(signal.SIGINT, _request_shutdown)
    if hasattr(signal, "SIGTERM"):
        signal.signal(signal.SIGTERM, _request_shutdown)

    try:
        server.serve_forever(poll_interval=0.4)
    finally:
        server.server_close()
        if temp_tls_dir is not None:
            temp_tls_dir.cleanup()

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
