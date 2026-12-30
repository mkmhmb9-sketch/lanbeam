"""Unit tests for filename sanitization, path safety, and PIN authentication."""

from __future__ import annotations

import tempfile
import unittest
from pathlib import Path

from lanbeam.security import (
    PinAuthManager,
    detect_device_label,
    format_bytes,
    generate_pin,
    resolve_safe_path,
    sanitize_filename,
    unique_path,
)


class SecurityTests(unittest.TestCase):
    def test_sanitize_filename_strips_traversal_and_unsafe_chars(self) -> None:
        self.assertEqual(sanitize_filename("../../etc/passwd"), "passwd")
        self.assertEqual(sanitize_filename(r"C:\Windows\System32\cmd.exe"), "cmd.exe")
        self.assertEqual(sanitize_filename('bad:name*"<>|.txt'), "bad_name_____.txt")
        self.assertEqual(sanitize_filename("..."), "file")
        self.assertEqual(sanitize_filename(""), "file")
        self.assertEqual(sanitize_filename("CON.txt"), "_CON.txt")
        self.assertEqual(sanitize_filename("Báo cáo tiếng Việt.pdf"), "Báo cáo tiếng Việt.pdf")

    def test_resolve_safe_path_blocks_escape(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            safe = resolve_safe_path(base, "notes.txt")
            self.assertEqual(safe.parent, base.resolve())
            with self.assertRaises(ValueError):
                resolve_safe_path(base, "../escape.txt")

    def test_unique_path_handles_collisions(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            p1 = unique_path(base, "photo.jpg")
            p1.write_bytes(b"1")
            p2 = unique_path(base, "photo.jpg")
            p2.write_bytes(b"2")
            p3 = unique_path(base, "photo.jpg")
            self.assertEqual(p1.name, "photo.jpg")
            self.assertEqual(p2.name, "photo (1).jpg")
            self.assertEqual(p3.name, "photo (2).jpg")

    def test_pin_auth_manager(self) -> None:
        mgr = PinAuthManager(pin="2580", ttl_seconds=60)
        self.assertTrue(mgr.enabled)
        self.assertTrue(mgr.verify_pin("2580"))
        self.assertFalse(mgr.verify_pin("0000"))

        token = mgr.issue_token()
        self.assertTrue(mgr.verify_token(token))
        self.assertFalse(mgr.verify_token(token + "tamper"))
        self.assertFalse(mgr.verify_token("invalid"))

        expired = PinAuthManager(pin="2580", ttl_seconds=-10)
        self.assertFalse(expired.verify_token(expired.issue_token()))

    def test_generate_pin_and_helpers(self) -> None:
        pin = generate_pin(6)
        self.assertEqual(len(pin), 6)
        self.assertTrue(pin.isdigit())
        self.assertIn("iPhone", detect_device_label("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0)", "192.168.1.9"))
        self.assertEqual(format_bytes(1536), "1.5 KB")

    def test_windows_ipconfig_parser_and_priority(self) -> None:
        from lanbeam.network import _interface_priority, parse_windows_ipconfig

        sample = """
Windows IP Configuration

Ethernet adapter vEthernet (WSL (Hyper-V firewall)):
   IPv4 Address. . . . . . . . . . . : 172.24.16.1
   Subnet Mask . . . . . . . . . . . : 255.255.240.0

Ethernet adapter VMware Network Adapter VMnet8:
   IPv4 Address. . . . . . . . . . . : 192.168.152.1

Wireless LAN adapter Wi-Fi:
   IPv4 Address. . . . . . . . . . . : 192.168.1.45
   Subnet Mask . . . . . . . . . . . : 255.255.255.0
   Default Gateway . . . . . . . . . : 192.168.1.1
"""
        parsed = parse_windows_ipconfig(sample)
        self.assertEqual(len(parsed), 3)
        ordered = sorted(parsed, key=lambda item: _interface_priority(item[0], item[1], "172.24.16.1"))
        # Real Wi-Fi adapter must rank ahead of WSL and VMware virtual adapters!
        self.assertEqual(ordered[0], ("Wi-Fi", "192.168.1.45"))


if __name__ == "__main__":
    unittest.main()
