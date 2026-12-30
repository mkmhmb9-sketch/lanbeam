"""Unit tests for the headless DesktopController, live settings updates, and UDP discovery."""

from __future__ import annotations

import json
import socket
import tempfile
import unittest
from pathlib import Path

from lanbeam.discovery import DISCOVERY_MAGIC, UdpDiscoveryResponder
from lanbeam.gui import DesktopController
from lanbeam.store import ShareStore


class DesktopControllerTests(unittest.TestCase):
    def test_start_live_update_preserves_files_and_texts(self) -> None:
        events: list[str] = []
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            storage = base / "recv"
            storage2 = base / "recv2"
            sample = base / "hello.txt"
            sample.write_text("desktop app test", encoding="utf-8")

            ctrl = DesktopController(
                storage_dir=storage,
                port=0,
                on_event=lambda ev, _data: events.append(ev),
            )
            self.assertFalse(ctrl.is_running)

            server = ctrl.start(pin="1357", read_only=False)
            self.assertTrue(ctrl.is_running)
            self.assertTrue(server.auth.enabled)
            self.assertEqual(server.auth.pin, "1357")

            count = ctrl.share_paths([sample])
            self.assertEqual(count, 1)
            self.assertIn("file_added", events)

            ctrl.send_text("Xin chào từ Desktop App")
            self.assertIn("text_added", events)

            # Live settings update (new PIN, read_only, new download dir) MUST preserve external file & texts!
            ctrl.update_settings(
                storage_dir=storage2,
                pin="8888",
                update_pin=True,
                read_only=True,
                auto_clipboard=False,
            )
            assert ctrl.server is not None and ctrl.store is not None
            self.assertEqual(ctrl.server.auth.pin, "8888")
            self.assertTrue(ctrl.server.config.read_only)
            self.assertEqual(len(ctrl.store.list_files()), 1)
            self.assertEqual(len(ctrl.store.list_texts()), 1)

            # Verify text persistence across restarts
            ctrl.stop()
            reloaded = ShareStore(storage2)
            self.assertEqual(len(reloaded.list_texts()), 1)
            self.assertEqual(reloaded.list_texts()[0]["content"], "Xin chào từ Desktop App")
            self.assertEqual(reloaded.clear_texts(), 1)
            self.assertEqual(ShareStore(storage2).list_texts(), [])

    def test_udp_discovery_responder(self) -> None:
        # Pick a free ephemeral UDP port for isolated testing
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as probe_sock:
            probe_sock.bind(("127.0.0.1", 0))
            free_port = probe_sock.getsockname()[1]

        responder = UdpDiscoveryResponder(
            payload_provider=lambda: {
                "ok": True,
                "app": "LanBeam",
                "host_name": "DemoPC",
                "port": 9123,
                "pin_required": True,
            },
            udp_port=free_port,
        )
        self.assertTrue(responder.start())
        try:
            with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as client:
                client.settimeout(2.0)
                client.sendto(DISCOVERY_MAGIC, ("127.0.0.1", free_port))
                data, _ = client.recvfrom(1024)
                payload = json.loads(data.decode("utf-8"))
                self.assertEqual(payload["app"], "LanBeam")
                self.assertEqual(payload["host_name"], "DemoPC")
                self.assertEqual(payload["port"], 9123)
                self.assertTrue(payload["pin_required"])
        finally:
            responder.stop()


if __name__ == "__main__":
    unittest.main()
