"""Unit tests for the headless DesktopController backing LanBeam Desktop GUI."""

from __future__ import annotations

import tempfile
import unittest
from pathlib import Path

from lanbeam.gui import DesktopController


class DesktopControllerTests(unittest.TestCase):
    def test_start_share_text_and_stop(self) -> None:
        events: list[str] = []
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            storage = base / "recv"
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
            self.assertIsNotNone(ctrl.store)
            assert ctrl.store is not None
            self.assertEqual(len(ctrl.store.list_files()), 1)
            self.assertEqual(len(ctrl.store.list_texts()), 1)

            ctrl.stop()
            self.assertFalse(ctrl.is_running)


if __name__ == "__main__":
    unittest.main()
