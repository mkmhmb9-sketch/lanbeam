"""Pure-Python ISO/IEC 18004 QR Code generator (zero external dependencies).

Supports Byte mode, Error Correction Level M, Versions 1..10 (up to 213 UTF-8 bytes),
optimal mask selection (ISO penalty rules 1-4), SVG rendering, and crisp Unicode
half-block terminal rendering.
"""

from __future__ import annotations

from dataclasses import dataclass
from functools import lru_cache

# (total_codewords, ec_per_block, g1_blocks, g1_data_cw, g2_blocks, g2_data_cw)
# Error Correction Level M, Versions 1..10 (ISO/IEC 18004 Table 9)
_VERSION_SPEC_M: dict[int, tuple[int, int, int, int, int, int]] = {
    1: (26, 10, 1, 16, 0, 0),
    2: (44, 16, 1, 28, 0, 0),
    3: (70, 26, 1, 44, 0, 0),
    4: (100, 18, 2, 32, 0, 0),
    5: (134, 24, 2, 43, 0, 0),
    6: (172, 16, 4, 27, 0, 0),
    7: (196, 18, 4, 31, 0, 0),
    8: (242, 22, 2, 38, 2, 39),
    9: (292, 22, 3, 36, 2, 37),
    10: (346, 26, 4, 43, 1, 44),
}

_ALIGNMENT_CENTERS: dict[int, tuple[int, ...]] = {
    1: (),
    2: (6, 18),
    3: (6, 22),
    4: (6, 26),
    5: (6, 30),
    6: (6, 34),
    7: (6, 22, 38),
    8: (6, 24, 42),
    9: (6, 26, 46),
    10: (6, 28, 50),
}

# GF(256) lookup tables with primitive polynomial x^8 + x^4 + x^3 + x^2 + 1 (0x11d)
_GF_EXP = [0] * 512
_GF_LOG = [0] * 256
_val = 1
for _i in range(255):
    _GF_EXP[_i] = _val
    _GF_LOG[_val] = _i
    _val <<= 1
    if _val & 0x100:
        _val ^= 0x11D
for _i in range(255, 512):
    _GF_EXP[_i] = _GF_EXP[_i - 255]


def _gf_mul(a: int, b: int) -> int:
    if a == 0 or b == 0:
        return 0
    return _GF_EXP[_GF_LOG[a] + _GF_LOG[b]]


def _rs_generator_poly(degree: int) -> list[int]:
    poly = [1]
    for i in range(degree):
        factor = [1, _GF_EXP[i]]
        next_poly = [0] * (len(poly) + 1)
        for p_idx, p_coef in enumerate(poly):
            for f_idx, f_coef in enumerate(factor):
                next_poly[p_idx + f_idx] ^= _gf_mul(p_coef, f_coef)
        poly = next_poly
    return poly


def _rs_remainder(data: list[int], ec_count: int) -> list[int]:
    gen = _rs_generator_poly(ec_count)
    reg = [0] * ec_count
    for byte in data:
        factor = byte ^ reg[0]
        reg = reg[1:] + [0]
        if factor:
            for idx in range(ec_count):
                reg[idx] ^= _gf_mul(gen[idx + 1], factor)
    return reg


def _format_bits_level_m(mask: int) -> int:
    """Compute 15-bit format info for ECC level M (00) + 3-bit mask ID."""
    data = (0b00 << 3) | (mask & 0b111)
    rem = data << 10
    for bit in range(14, 9, -1):
        if rem & (1 << bit):
            rem ^= 0x537 << (bit - 10)
    return ((data << 10) | rem) ^ 0x5412


def _version_bits(version: int) -> int:
    """Compute 18-bit BCH(18,6) version info for versions >= 7."""
    rem = version << 12
    for bit in range(17, 11, -1):
        if rem & (1 << bit):
            rem ^= 0x1F25 << (bit - 12)
    return (version << 12) | rem


def _select_version(byte_len: int) -> int:
    for version in range(1, 11):
        _, _, g1_b, g1_d, g2_b, g2_d = _VERSION_SPEC_M[version]
        total_data_cw = g1_b * g1_d + g2_b * g2_d
        count_bits = 8 if version <= 9 else 16
        # 4-bit mode indicator + count_bits + data bits
        required_bits = 4 + count_bits + byte_len * 8
        if required_bits <= total_data_cw * 8:
            return version
    raise ValueError(f"Payload too large for QR Versions 1-10 ECC-M ({byte_len} bytes)")


def _encode_data_codewords(payload: bytes, version: int) -> list[int]:
    _, _, g1_b, g1_d, g2_b, g2_d = _VERSION_SPEC_M[version]
    total_data_cw = g1_b * g1_d + g2_b * g2_d
    capacity_bits = total_data_cw * 8
    count_bits = 8 if version <= 9 else 16

    bits: list[int] = []

    def append_bits(value: int, width: int) -> None:
        for shift in range(width - 1, -1, -1):
            bits.append((value >> shift) & 1)

    # Byte mode indicator: 0100
    append_bits(0b0100, 4)
    append_bits(len(payload), count_bits)
    for b in payload:
        append_bits(b, 8)

    # Terminator (up to 4 zero bits)
    terminator = min(4, capacity_bits - len(bits))
    append_bits(0, terminator)

    # Byte alignment padding
    while len(bits) % 8 != 0:
        bits.append(0)

    codewords = [
        sum(bits[i + j] << (7 - j) for j in range(8))
        for i in range(0, len(bits), 8)
    ]

    pad_bytes = (0xEC, 0x11)
    pad_idx = 0
    while len(codewords) < total_data_cw:
        codewords.append(pad_bytes[pad_idx % 2])
        pad_idx += 1

    return codewords


def _interleave_blocks(data_cw: list[int], version: int) -> list[int]:
    _, ec_per_block, g1_b, g1_d, g2_b, g2_d = _VERSION_SPEC_M[version]
    data_blocks: list[list[int]] = []
    ec_blocks: list[list[int]] = []

    offset = 0
    for _ in range(g1_b):
        block = data_cw[offset : offset + g1_d]
        offset += g1_d
        data_blocks.append(block)
        ec_blocks.append(_rs_remainder(block, ec_per_block))
    for _ in range(g2_b):
        block = data_cw[offset : offset + g2_d]
        offset += g2_d
        data_blocks.append(block)
        ec_blocks.append(_rs_remainder(block, ec_per_block))

    interleaved: list[int] = []
    max_data_len = max(len(b) for b in data_blocks)
    for idx in range(max_data_len):
        for block in data_blocks:
            if idx < len(block):
                interleaved.append(block[idx])
    for idx in range(ec_per_block):
        for ec in ec_blocks:
            interleaved.append(ec[idx])
    return interleaved


def _mask_condition(mask: int, r: int, c: int) -> bool:
    if mask == 0:
        return (r + c) % 2 == 0
    if mask == 1:
        return r % 2 == 0
    if mask == 2:
        return c % 3 == 0
    if mask == 3:
        return (r + c) % 3 == 0
    if mask == 4:
        return ((r // 2) + (c // 3)) % 2 == 0
    if mask == 5:
        return ((r * c) % 2) + ((r * c) % 3) == 0
    if mask == 6:
        return (((r * c) % 2) + ((r * c) % 3)) % 2 == 0
    return (((r + c) % 2) + ((r * c) % 3)) % 2 == 0


def _compute_penalty(grid: list[list[int]]) -> int:
    size = len(grid)
    penalty = 0

    # Rule 1: runs of 5+ same-colored modules in rows and columns
    for r in range(size):
        run_color = grid[r][0]
        run_len = 1
        for c in range(1, size):
            if grid[r][c] == run_color:
                run_len += 1
            else:
                if run_len >= 5:
                    penalty += 3 + (run_len - 5)
                run_color = grid[r][c]
                run_len = 1
        if run_len >= 5:
            penalty += 3 + (run_len - 5)

    for c in range(size):
        run_color = grid[0][c]
        run_len = 1
        for r in range(1, size):
            if grid[r][c] == run_color:
                run_len += 1
            else:
                if run_len >= 5:
                    penalty += 3 + (run_len - 5)
                run_color = grid[r][c]
                run_len = 1
        if run_len >= 5:
            penalty += 3 + (run_len - 5)

    # Rule 2: 2x2 blocks of identical modules
    for r in range(size - 1):
        for c in range(size - 1):
            v = grid[r][c]
            if v == grid[r][c + 1] == grid[r + 1][c] == grid[r + 1][c + 1]:
                penalty += 3

    # Rule 3: finder-like 1:1:3:1:1 patterns with 4-module light quiet zone
    p1 = [1, 0, 1, 1, 1, 0, 1, 0, 0, 0, 0]
    p2 = [0, 0, 0, 0, 1, 0, 1, 1, 1, 0, 1]
    for r in range(size):
        row = grid[r]
        for c in range(size - 10):
            seg = row[c : c + 11]
            if seg == p1 or seg == p2:
                penalty += 40
    for c in range(size):
        for r in range(size - 10):
            seg = [grid[r + k][c] for k in range(11)]
            if seg == p1 or seg == p2:
                penalty += 40

    # Rule 4: balance of dark modules vs 50%
    dark = sum(sum(row) for row in grid)
    total = size * size
    ratio_diff = abs((dark * 100 // total) - 50)
    penalty += (ratio_diff // 5) * 10

    return penalty


@dataclass(frozen=True)
class QRCode:
    version: int
    mask: int
    matrix: tuple[tuple[int, ...], ...]

    @property
    def size(self) -> int:
        return len(self.matrix)

    def to_svg(
        self,
        border: int = 4,
        module_px: int = 8,
        dark_color: str = "#111214",
        light_color: str = "#FFFFFF",
    ) -> str:
        """Render the QR code as a crisp, scalable standalone SVG string."""
        total_modules = self.size + border * 2
        dim = total_modules * module_px
        paths: list[str] = []
        for r, row in enumerate(self.matrix):
            for c, val in enumerate(row):
                if val:
                    x = (c + border) * module_px
                    y = (r + border) * module_px
                    paths.append(f"M{x},{y}h{module_px}v{module_px}h-{module_px}z")
        d_attr = "".join(paths)
        return (
            f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {dim} {dim}" '
            f'width="{dim}" height="{dim}" shape-rendering="crispEdges" role="img" aria-label="QR Code">'
            f'<rect width="100%" height="100%" fill="{light_color}"/>'
            f'<path d="{d_attr}" fill="{dark_color}"/>'
            f"</svg>"
        )

    def to_terminal(self, border: int = 2, invert: bool = False) -> str:
        """Render a compact, high-contrast QR code using Unicode half-blocks."""
        padded_size = self.size + border * 2
        grid: list[list[int]] = []
        for r in range(padded_size):
            row: list[int] = []
            for c in range(padded_size):
                mr = r - border
                mc = c - border
                if 0 <= mr < self.size and 0 <= mc < self.size:
                    val = self.matrix[mr][mc]
                else:
                    val = 0
                row.append(1 - val if invert else val)
            grid.append(row)

        # In dark terminals, light modules (0) should appear bright (white blocks)
        # and dark modules (1) appear dark (terminal background).
        # Using ANSI black-on-white guarantees reliable phone scanning on ANY terminal theme!
        lines: list[str] = []
        reset = "\033[0m"
        style = "\033[30;47m"  # Black foreground on bright white background
        for r in range(0, padded_size, 2):
            top = grid[r]
            bottom = grid[r + 1] if r + 1 < padded_size else [0] * padded_size
            chars: list[str] = []
            for t, b in zip(top, bottom):
                if t and b:
                    chars.append("█")
                elif t and not b:
                    chars.append("▀")
                elif not t and b:
                    chars.append("▄")
                else:
                    chars.append(" ")
            lines.append(f"{style}{''.join(chars)}{reset}")
        return "\n".join(lines)


def _place_function_patterns(version: int) -> tuple[list[list[int]], list[list[bool]]]:
    size = 17 + 4 * version
    grid = [[0] * size for _ in range(size)]
    is_func = [[False] * size for _ in range(size)]

    def set_func(r: int, c: int, val: int) -> None:
        if 0 <= r < size and 0 <= c < size:
            grid[r][c] = val
            is_func[r][c] = True

    # Finder patterns + 1-module white separator
    for origin_r, origin_c in ((0, 0), (0, size - 7), (size - 7, 0)):
        for dr in range(-1, 8):
            for dc in range(-1, 8):
                r, c = origin_r + dr, origin_c + dc
                if not (0 <= r < size and 0 <= c < size):
                    continue
                if dr in (-1, 7) or dc in (-1, 7):
                    set_func(r, c, 0)
                elif dr in (0, 6) or dc in (0, 6) or (2 <= dr <= 4 and 2 <= dc <= 4):
                    set_func(r, c, 1)
                else:
                    set_func(r, c, 0)

    # Timing patterns (row 6 and col 6)
    for i in range(8, size - 8):
        bit = 1 if i % 2 == 0 else 0
        set_func(6, i, bit)
        set_func(i, 6, bit)

    # Alignment patterns (skip only those overlapping the three finder patterns)
    centers = _ALIGNMENT_CENTERS[version]
    for cr in centers:
        for cc in centers:
            overlaps_finder = (
                (cr < 9 and cc < 9)
                or (cr < 9 and cc >= size - 8)
                or (cr >= size - 8 and cc < 9)
            )
            if overlaps_finder:
                continue
            for dr in range(-2, 3):
                for dc in range(-2, 3):
                    val = 1 if max(abs(dr), abs(dc)) != 1 else 0
                    set_func(cr + dr, cc + dc, val)

    # Reserve format info regions + mandatory dark module
    for i in range(9):
        if i != 6:
            set_func(8, i, 0)
            set_func(i, 8, 0)
    for i in range(size - 8, size):
        set_func(8, i, 0)
    for i in range(size - 7, size):
        set_func(i, 8, 0)
    set_func(size - 8, 8, 1)

    # Version information blocks for V7+
    if version >= 7:
        vbits = _version_bits(version)
        for i in range(18):
            bit = (vbits >> i) & 1
            a = size - 11 + (i % 3)
            b = i // 3
            set_func(b, a, bit)
            set_func(a, b, bit)

    return grid, is_func


def _write_format_bits(grid: list[list[int]], mask: int) -> None:
    size = len(grid)
    bits = _format_bits_level_m(mask)

    # Top-left copy (MSB bit 14 at (8,0) -> LSB bit 0 at (0,8))
    tl_coords = [
        (8, 0), (8, 1), (8, 2), (8, 3), (8, 4), (8, 5), (8, 7), (8, 8),
        (7, 8), (5, 8), (4, 8), (3, 8), (2, 8), (1, 8), (0, 8),
    ]
    for idx, (r, c) in enumerate(tl_coords):
        grid[r][c] = (bits >> (14 - idx)) & 1

    # Bottom-left & top-right split copy
    for idx in range(7):
        grid[size - 1 - idx][8] = (bits >> (14 - idx)) & 1
    for idx in range(8):
        grid[8][size - 8 + idx] = (bits >> (7 - idx)) & 1


def _place_codewords(
    grid: list[list[int]],
    is_func: list[list[bool]],
    codewords: list[int],
) -> None:
    size = len(grid)
    bit_stream = [(cw >> shift) & 1 for cw in codewords for shift in range(7, -1, -1)]
    bit_idx = 0
    total_bits = len(bit_stream)

    col = size - 1
    going_up = True
    while col > 0:
        if col == 6:
            col -= 1
        row_range = range(size - 1, -1, -1) if going_up else range(size)
        for row in row_range:
            for dc in (0, -1):
                c = col + dc
                if not is_func[row][c]:
                    grid[row][c] = bit_stream[bit_idx] if bit_idx < total_bits else 0
                    bit_idx += 1
        col -= 2
        going_up = not going_up


@lru_cache(maxsize=64)
def generate_qr(text: str) -> QRCode:
    """Generate a scannable ISO/IEC 18004 QR Code (ECC-M) for UTF-8 `text`."""
    payload = text.encode("utf-8")
    version = _select_version(len(payload))
    data_cw = _encode_data_codewords(payload, version)
    final_cw = _interleave_blocks(data_cw, version)

    base_grid, is_func = _place_function_patterns(version)
    _place_codewords(base_grid, is_func, final_cw)

    size = len(base_grid)
    best_mask = 0
    best_penalty = 10**9
    best_grid: list[list[int]] = base_grid

    for mask in range(8):
        candidate = [row[:] for row in base_grid]
        for r in range(size):
            for c in range(size):
                if not is_func[r][c] and _mask_condition(mask, r, c):
                    candidate[r][c] ^= 1
        _write_format_bits(candidate, mask)
        penalty = _compute_penalty(candidate)
        if penalty < best_penalty:
            best_penalty = penalty
            best_mask = mask
            best_grid = candidate

    matrix = tuple(tuple(row) for row in best_grid)
    return QRCode(version=version, mask=best_mask, matrix=matrix)
