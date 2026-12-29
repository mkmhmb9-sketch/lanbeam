"""Unit tests for ShareStore file management, text snippets, and SSE pub/sub."""

from __future__ import annotations

import hashlib
import tempfile
import unittest
from pathlib import Path

from lanbeam.store import ShareStore


class StoreTests(unittest.TestCase):
    def test_upload_list_delete_and_checksum(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            store = ShareStore(Path(tmp))
            sub = store.subscribe("Test Client")

            payload = b"Hello LanBeam!" * 100
            rec = store.save_uploaded_bytes(payload, "hello.txt", sender="iPhone (192.168.1.5)")
            self.assertEqual(rec.name, "hello.txt")
            self.assertEqual(rec.size, len(payload))
            self.assertEqual(rec.sha256, hashlib.sha256(payload).hexdigest())
            self.assertEqual(rec.category, "text")

            files = store.list_files()
            self.assertEqual(len(files), 1)
            self.assertEqual(files[0]["id"], rec.id)

            # Drain events: peers_updated then file_added
            ev1 = sub.events.get(timeout=1)
            ev2 = sub.events.get(timeout=1)
            self.assertIn("file_added", {ev1["event"], ev2["event"]})

            self.assertTrue(store.delete_file(rec.id))
            self.assertEqual(store.list_files(), [])
            self.assertFalse(rec.path.exists())
            store.unsubscribe(sub.client_id)

    def test_max_file_size_enforced(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            store = ShareStore(Path(tmp), max_file_size=10)
            with self.assertRaises(ValueError):
                store.save_uploaded_bytes(b"0123456789ABCDEF", "too_big.bin", sender="Client")
            self.assertEqual(store.list_files(), [])

    def test_external_path_not_deleted_from_disk(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            storage = tmp_path / "storage"
            ext_file = tmp_path / "keep_me.txt"
            ext_file.write_text("important", encoding="utf-8")

            store = ShareStore(storage)
            added = store.register_external_path(ext_file)
            self.assertEqual(len(added), 1)
            self.assertFalse(added[0].managed)

            # Removing from share list must NOT delete the user's original external file
            self.assertTrue(store.delete_file(added[0].id))
            self.assertTrue(ext_file.exists())

    def test_text_snippets(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            store = ShareStore(Path(tmp))
            snippet = store.add_text("https://example.com", sender="Android")
            self.assertEqual(len(store.list_texts()), 1)
            self.assertEqual(store.list_texts()[0]["content"], "https://example.com")
            self.assertTrue(store.delete_text(snippet.id))
            self.assertEqual(store.list_texts(), [])
            with self.assertRaises(ValueError):
                store.add_text("   ", sender="Android")


if __name__ == "__main__":
    unittest.main()
