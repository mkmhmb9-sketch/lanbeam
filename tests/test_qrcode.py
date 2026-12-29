"""Unit tests for the pure-Python ISO/IEC 18004 QR Code generator."""

from __future__ import annotations

import unittest

from lanbeam.qrcode_gen import (
    _format_bits_level_m,
    _rs_remainder,
    _version_bits,
    generate_qr,
)


class QRCodeTests(unittest.TestCase):
    def test_known_format_info_vectors_level_m(self) -> None:
        # ISO/IEC 18004 Annex C Table C.1 for Error Correction Level M (00)
        expected = {
            0: 0b101010000010010,
            1: 0b101000100100101,
            2: 0b101111001111100,
            3: 0b101101101001011,
            4: 0b100010111111001,
            5: 0b100000011001110,
            6: 0b100111110010111,
            7: 0b100101010100000,
        }
        for mask, bits in expected.items():
            self.assertEqual(_format_bits_level_m(mask), bits, f"Mismatch for mask {mask}")

    def test_known_version_info_vectors(self) -> None:
        # ISO/IEC 18004 Annex D Table D.1
        self.assertEqual(_version_bits(7), 0x07C94)
        self.assertEqual(_version_bits(8), 0x085BC)
        self.assertEqual(_version_bits(9), 0x09A99)
        self.assertEqual(_version_bits(10), 0x0A4D3)

    def test_reed_solomon_known_vector_v1_m(self) -> None:
        # Standard QR Version 1-M test vector ("HELLO WORLD" in byte mode, 16 data cw, 10 EC cw)
        data = [0x40, 0xB4, 0x84, 0x54, 0xC4, 0xC4, 0xF2, 0x05, 0x74, 0xF5, 0x24, 0xC4, 0x40, 0xEC, 0x11, 0xEC]
        ec = _rs_remainder(data, 10)
        self.assertEqual(len(ec), 10)
        # Verify polynomial evaluation at alpha^0 .. alpha^9 is 0 in GF(256)
        from lanbeam.qrcode_gen import _GF_EXP, _gf_mul

        full = data + ec
        for root_idx in range(10):
            alpha = _GF_EXP[root_idx]
            acc = 0
            for coef in full:
                acc = _gf_mul(acc, alpha) ^ coef
            self.assertEqual(acc, 0, f"RS syndrome non-zero at alpha^{root_idx}")

    def test_qr_matrix_structure_and_finders(self) -> None:
        url = "http://192.168.1.42:8765/?pin=4829"
        qr = generate_qr(url)
        self.assertGreaterEqual(qr.version, 2)
        self.assertEqual(qr.size, 17 + 4 * qr.version)

        # Verify all three 7x7 finder patterns
        for orow, ocol in ((0, 0), (0, qr.size - 7), (qr.size - 7, 0)):
            for dr in range(7):
                for dc in range(7):
                    expected = 1 if (dr in (0, 6) or dc in (0, 6) or (2 <= dr <= 4 and 2 <= dc <= 4)) else 0
                    self.assertEqual(qr.matrix[orow + dr][ocol + dc], expected)

        # Mandatory dark module at (size - 8, 8)
        self.assertEqual(qr.matrix[qr.size - 8][8], 1)

        # Timing patterns on row 6 and col 6
        for i in range(8, qr.size - 8):
            self.assertEqual(qr.matrix[6][i], 1 if i % 2 == 0 else 0)
            self.assertEqual(qr.matrix[i][6], 1 if i % 2 == 0 else 0)

    def test_qr_svg_and_terminal_render(self) -> None:
        qr = generate_qr("http://10.0.0.5:8765")
        svg = qr.to_svg()
        self.assertTrue(svg.startswith("<svg "))
        self.assertTrue(svg.endswith("</svg>"))
        self.assertIn("<path d=", svg)

        term = qr.to_terminal()
        lines = term.splitlines()
        self.assertGreater(len(lines), 10)
        self.assertTrue(all("\033[30;47m" in line for line in lines))

    def test_qr_version_7_plus_payload(self) -> None:
        long_url = "http://192.168.100.200:8765/?pin=9999&note=" + ("a" * 90)
        qr = generate_qr(long_url)
        self.assertGreaterEqual(qr.version, 7)
        self.assertEqual(qr.size, 17 + 4 * qr.version)
        # Alignment patterns on row 6 / col 6 (overlapping timing) must still be drawn
        mid = (qr.size - 13) // 2 + 6
        for cr, cc in ((6, mid), (mid, 6), (mid, mid)):
            for dr in range(-2, 3):
                for dc in range(-2, 3):
                    expected = 1 if max(abs(dr), abs(dc)) != 1 else 0
                    self.assertEqual(qr.matrix[cr + dr][cc + dc], expected)

    def test_qr_payload_too_large_raises(self) -> None:
        with self.assertRaises(ValueError):
            generate_qr("x" * 300)


if __name__ == "__main__":
    unittest.main()
