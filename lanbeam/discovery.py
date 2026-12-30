"""Zero-dependency UDP broadcast responder for instant (<50ms) LAN discovery on any port."""

from __future__ import annotations

import json
import socket
import threading
from typing import Callable

DISCOVERY_UDP_PORT = 45876
DISCOVERY_MAGIC = b"LANBEAM_DISCOVER"


class UdpDiscoveryResponder:
    """Listens on UDP 45876 and replies with live server metadata to discovery probes."""

    def __init__(
        self,
        payload_provider: Callable[[], dict[str, object]],
        udp_port: int = DISCOVERY_UDP_PORT,
    ) -> None:
        self._payload_provider = payload_provider
        self.udp_port = udp_port
        self._stop_event = threading.Event()
        self._sock: socket.socket | None = None
        self._thread: threading.Thread | None = None

    def start(self) -> bool:
        if self._thread is not None and self._thread.is_alive():
            return True
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        try:
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            if hasattr(socket, "SO_REUSEPORT"):
                try:
                    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEPORT, 1)
                except OSError:
                    pass
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
            sock.bind(("", self.udp_port))
            sock.settimeout(0.5)
        except OSError:
            sock.close()
            return False

        self._sock = sock
        self._stop_event.clear()
        self._thread = threading.Thread(
            target=self._serve_loop,
            daemon=True,
            name="lanbeam-udp-discovery",
        )
        self._thread.start()
        return True

    def _serve_loop(self) -> None:
        assert self._sock is not None
        while not self._stop_event.is_set():
            try:
                data, addr = self._sock.recvfrom(512)
            except socket.timeout:
                continue
            except OSError:
                break
            if data.strip().startswith(DISCOVERY_MAGIC):
                try:
                    reply = json.dumps(self._payload_provider(), ensure_ascii=False).encode("utf-8")
                    self._sock.sendto(reply, addr)
                except OSError:
                    continue

    def stop(self) -> None:
        self._stop_event.set()
        if self._sock is not None:
            try:
                self._sock.close()
            except OSError:
                pass
            self._sock = None
        if self._thread is not None and self._thread.is_alive():
            self._thread.join(timeout=1.5)
        self._thread = None
