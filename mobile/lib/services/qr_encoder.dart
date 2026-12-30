import 'dart:convert';
import 'dart:typed_data';

/// Pure-Dart ISO/IEC 18004 QR Code generator (ECC-M, Versions 1..10, zero deps).
/// Produces bit-for-bit identical matrices to LanBeam Desktop's Python encoder.
class QrMatrix {
  const QrMatrix({
    required this.version,
    required this.mask,
    required this.size,
    required this.modules,
  });

  final int version;
  final int mask;
  final int size;
  final List<List<int>> modules;
}

class QrEncoder {
  QrEncoder._();

  // (totalCodewords, ecPerBlock, g1Blocks, g1DataCw, g2Blocks, g2DataCw)
  static const Map<int, List<int>> _versionSpecM = {
    1: [26, 10, 1, 16, 0, 0],
    2: [44, 16, 1, 28, 0, 0],
    3: [70, 26, 1, 44, 0, 0],
    4: [100, 18, 2, 32, 0, 0],
    5: [134, 24, 2, 43, 0, 0],
    6: [172, 16, 4, 27, 0, 0],
    7: [196, 18, 4, 31, 0, 0],
    8: [242, 22, 2, 38, 2, 39],
    9: [292, 22, 3, 36, 2, 37],
    10: [346, 26, 4, 43, 1, 44],
  };

  static const Map<int, List<int>> _alignmentCenters = {
    1: [],
    2: [6, 18],
    3: [6, 22],
    4: [6, 26],
    5: [6, 30],
    6: [6, 34],
    7: [6, 22, 38],
    8: [6, 24, 42],
    9: [6, 26, 46],
    10: [6, 28, 50],
  };

  static final List<int> _gfExp = _buildGfExp();
  static final List<int> _gfLog = _buildGfLog();

  static List<int> _buildGfExp() {
    final exp = List<int>.filled(512, 0);
    int v = 1;
    for (int i = 0; i < 255; i++) {
      exp[i] = v;
      v <<= 1;
      if ((v & 0x100) != 0) v ^= 0x11D;
    }
    for (int i = 255; i < 512; i++) {
      exp[i] = exp[i - 255];
    }
    return exp;
  }

  static List<int> _buildGfLog() {
    final log = List<int>.filled(256, 0);
    int v = 1;
    for (int i = 0; i < 255; i++) {
      log[v] = i;
      v <<= 1;
      if ((v & 0x100) != 0) v ^= 0x11D;
    }
    return log;
  }

  static int _gfMul(int a, int b) {
    if (a == 0 || b == 0) return 0;
    return _gfExp[_gfLog[a] + _gfLog[b]];
  }

  static List<int> _rsGeneratorPoly(int degree) {
    List<int> poly = [1];
    for (int i = 0; i < degree; i++) {
      final factor = [1, _gfExp[i]];
      final nextPoly = List<int>.filled(poly.length + 1, 0);
      for (int p = 0; p < poly.length; p++) {
        for (int f = 0; f < factor.length; f++) {
          nextPoly[p + f] ^= _gfMul(poly[p], factor[f]);
        }
      }
      poly = nextPoly;
    }
    return poly;
  }

  static List<int> _rsRemainder(List<int> data, int ecCount) {
    final gen = _rsGeneratorPoly(ecCount);
    final reg = List<int>.filled(ecCount, 0);
    for (final byte in data) {
      final factor = byte ^ reg[0];
      for (int i = 0; i < ecCount - 1; i++) {
        reg[i] = reg[i + 1];
      }
      reg[ecCount - 1] = 0;
      if (factor != 0) {
        for (int idx = 0; idx < ecCount; idx++) {
          reg[idx] ^= _gfMul(gen[idx + 1], factor);
        }
      }
    }
    return reg;
  }

  static int _formatBitsLevelM(int mask) {
    final data = (0 << 3) | (mask & 7);
    int rem = data << 10;
    for (int bit = 14; bit >= 10; bit--) {
      if ((rem & (1 << bit)) != 0) {
        rem ^= 0x537 << (bit - 10);
      }
    }
    return ((data << 10) | rem) ^ 0x5412;
  }

  static int _versionBits(int version) {
    int rem = version << 12;
    for (int bit = 17; bit >= 12; bit--) {
      if ((rem & (1 << bit)) != 0) {
        rem ^= 0x1F25 << (bit - 12);
      }
    }
    return (version << 12) | rem;
  }

  static int _selectVersion(int byteLen) {
    for (int version = 1; version <= 10; version++) {
      final spec = _versionSpecM[version]!;
      final totalDataCw = spec[2] * spec[3] + spec[4] * spec[5];
      final countBits = version <= 9 ? 8 : 16;
      final requiredBits = 4 + countBits + byteLen * 8;
      if (requiredBits <= totalDataCw * 8) {
        return version;
      }
    }
    throw ArgumentError('Payload too large for QR Versions 1-10 ECC-M ($byteLen bytes)');
  }

  static List<int> _encodeDataCodewords(Uint8List payload, int version) {
    final spec = _versionSpecM[version]!;
    final totalDataCw = spec[2] * spec[3] + spec[4] * spec[5];
    final capacityBits = totalDataCw * 8;
    final countBits = version <= 9 ? 8 : 16;

    final bits = <int>[];
    void appendBits(int value, int width) {
      for (int shift = width - 1; shift >= 0; shift--) {
        bits.add((value >> shift) & 1);
      }
    }

    appendBits(0x4, 4); // Byte mode
    appendBits(payload.length, countBits);
    for (final b in payload) {
      appendBits(b, 8);
    }

    final terminator = (capacityBits - bits.length).clamp(0, 4);
    appendBits(0, terminator);

    while (bits.length % 8 != 0) {
      bits.add(0);
    }

    final codewords = <int>[];
    for (int i = 0; i < bits.length; i += 8) {
      int cw = 0;
      for (int j = 0; j < 8; j++) {
        cw |= bits[i + j] << (7 - j);
      }
      codewords.add(cw);
    }

    const padBytes = [0xEC, 0x11];
    int padIdx = 0;
    while (codewords.length < totalDataCw) {
      codewords.add(padBytes[padIdx % 2]);
      padIdx++;
    }
    return codewords;
  }

  static List<int> _interleaveBlocks(List<int> dataCw, int version) {
    final spec = _versionSpecM[version]!;
    final ecPerBlock = spec[1];
    final g1b = spec[2], g1d = spec[3], g2b = spec[4], g2d = spec[5];

    final dataBlocks = <List<int>>[];
    final ecBlocks = <List<int>>[];
    int offset = 0;

    for (int i = 0; i < g1b; i++) {
      final block = dataCw.sublist(offset, offset + g1d);
      offset += g1d;
      dataBlocks.add(block);
      ecBlocks.add(_rsRemainder(block, ecPerBlock));
    }
    for (int i = 0; i < g2b; i++) {
      final block = dataCw.sublist(offset, offset + g2d);
      offset += g2d;
      dataBlocks.add(block);
      ecBlocks.add(_rsRemainder(block, ecPerBlock));
    }

    final interleaved = <int>[];
    int maxLen = 0;
    for (final b in dataBlocks) {
      if (b.length > maxLen) maxLen = b.length;
    }
    for (int idx = 0; idx < maxLen; idx++) {
      for (final block in dataBlocks) {
        if (idx < block.length) interleaved.add(block[idx]);
      }
    }
    for (int idx = 0; idx < ecPerBlock; idx++) {
      for (final ec in ecBlocks) {
        interleaved.add(ec[idx]);
      }
    }
    return interleaved;
  }

  static bool _maskCondition(int mask, int r, int c) {
    switch (mask) {
      case 0:
        return (r + c) % 2 == 0;
      case 1:
        return r % 2 == 0;
      case 2:
        return c % 3 == 0;
      case 3:
        return (r + c) % 3 == 0;
      case 4:
        return ((r ~/ 2) + (c ~/ 3)) % 2 == 0;
      case 5:
        return ((r * c) % 2) + ((r * c) % 3) == 0;
      case 6:
        return (((r * c) % 2) + ((r * c) % 3)) % 2 == 0;
      default:
        return (((r + c) % 2) + ((r * c) % 3)) % 2 == 0;
    }
  }

  static int _computePenalty(List<List<int>> grid) {
    final size = grid.length;
    int penalty = 0;

    for (int r = 0; r < size; r++) {
      int runColor = grid[r][0];
      int runLen = 1;
      for (int c = 1; c < size; c++) {
        if (grid[r][c] == runColor) {
          runLen++;
        } else {
          if (runLen >= 5) penalty += 3 + (runLen - 5);
          runColor = grid[r][c];
          runLen = 1;
        }
      }
      if (runLen >= 5) penalty += 3 + (runLen - 5);
    }

    for (int c = 0; c < size; c++) {
      int runColor = grid[0][c];
      int runLen = 1;
      for (int r = 1; r < size; r++) {
        if (grid[r][c] == runColor) {
          runLen++;
        } else {
          if (runLen >= 5) penalty += 3 + (runLen - 5);
          runColor = grid[r][c];
          runLen = 1;
        }
      }
      if (runLen >= 5) penalty += 3 + (runLen - 5);
    }

    for (int r = 0; r < size - 1; r++) {
      for (int c = 0; c < size - 1; c++) {
        final v = grid[r][c];
        if (v == grid[r][c + 1] && v == grid[r + 1][c] && v == grid[r + 1][c + 1]) {
          penalty += 3;
        }
      }
    }

    const p1 = [1, 0, 1, 1, 1, 0, 1, 0, 0, 0, 0];
    const p2 = [0, 0, 0, 0, 1, 0, 1, 1, 1, 0, 1];
    bool matchRow(int r, int c, List<int> pat) {
      for (int k = 0; k < 11; k++) {
        if (grid[r][c + k] != pat[k]) return false;
      }
      return true;
    }

    bool matchCol(int r, int c, List<int> pat) {
      for (int k = 0; k < 11; k++) {
        if (grid[r + k][c] != pat[k]) return false;
      }
      return true;
    }

    for (int r = 0; r < size; r++) {
      for (int c = 0; c <= size - 11; c++) {
        if (matchRow(r, c, p1) || matchRow(r, c, p2)) penalty += 40;
      }
    }
    for (int c = 0; c < size; c++) {
      for (int r = 0; r <= size - 11; r++) {
        if (matchCol(r, c, p1) || matchCol(r, c, p2)) penalty += 40;
      }
    }

    int dark = 0;
    for (final row in grid) {
      for (final v in row) {
        dark += v;
      }
    }
    final total = size * size;
    final ratioDiff = ((dark * 100 ~/ total) - 50).abs();
    penalty += (ratioDiff ~/ 5) * 10;
    return penalty;
  }

  static (List<List<int>>, List<List<bool>>) _placeFunctionPatterns(int version) {
    final size = 17 + 4 * version;
    final grid = List.generate(size, (_) => List<int>.filled(size, 0));
    final isFunc = List.generate(size, (_) => List<bool>.filled(size, false));

    void setFunc(int r, int c, int val) {
      if (r >= 0 && r < size && c >= 0 && c < size) {
        grid[r][c] = val;
        isFunc[r][c] = true;
      }
    }

    for (final origin in [(0, 0), (0, size - 7), (size - 7, 0)]) {
      final (or, oc) = origin;
      for (int dr = -1; dr <= 7; dr++) {
        for (int dc = -1; dc <= 7; dc++) {
          final r = or + dr;
          final c = oc + dc;
          if (r < 0 || r >= size || c < 0 || c >= size) continue;
          if (dr == -1 || dr == 7 || dc == -1 || dc == 7) {
            setFunc(r, c, 0);
          } else if (dr == 0 ||
              dr == 6 ||
              dc == 0 ||
              dc == 6 ||
              (dr >= 2 && dr <= 4 && dc >= 2 && dc <= 4)) {
            setFunc(r, c, 1);
          } else {
            setFunc(r, c, 0);
          }
        }
      }
    }

    for (int i = 8; i < size - 8; i++) {
      final bit = i % 2 == 0 ? 1 : 0;
      setFunc(6, i, bit);
      setFunc(i, 6, bit);
    }

    final centers = _alignmentCenters[version]!;
    for (final cr in centers) {
      for (final cc in centers) {
        final overlapsFinder = (cr < 9 && cc < 9) ||
            (cr < 9 && cc >= size - 8) ||
            (cr >= size - 8 && cc < 9);
        if (overlapsFinder) continue;
        for (int dr = -2; dr <= 2; dr++) {
          for (int dc = -2; dc <= 2; dc++) {
            final dist = dr.abs() > dc.abs() ? dr.abs() : dc.abs();
            setFunc(cr + dr, cc + dc, dist != 1 ? 1 : 0);
          }
        }
      }
    }

    for (int i = 0; i < 9; i++) {
      if (i != 6) {
        setFunc(8, i, 0);
        setFunc(i, 8, 0);
      }
    }
    for (int i = size - 8; i < size; i++) {
      setFunc(8, i, 0);
    }
    for (int i = size - 7; i < size; i++) {
      setFunc(i, 8, 0);
    }
    setFunc(size - 8, 8, 1);

    if (version >= 7) {
      final vbits = _versionBits(version);
      for (int i = 0; i < 18; i++) {
        final bit = (vbits >> i) & 1;
        final a = size - 11 + (i % 3);
        final b = i ~/ 3;
        setFunc(b, a, bit);
        setFunc(a, b, bit);
      }
    }

    return (grid, isFunc);
  }

  static void _writeFormatBits(List<List<int>> grid, int mask) {
    final size = grid.length;
    final bits = _formatBitsLevelM(mask);

    const tlCoords = [
      (8, 0), (8, 1), (8, 2), (8, 3), (8, 4), (8, 5), (8, 7), (8, 8),
      (7, 8), (5, 8), (4, 8), (3, 8), (2, 8), (1, 8), (0, 8),
    ];
    for (int idx = 0; idx < tlCoords.length; idx++) {
      final (r, c) = tlCoords[idx];
      grid[r][c] = (bits >> (14 - idx)) & 1;
    }

    for (int idx = 0; idx < 7; idx++) {
      grid[size - 1 - idx][8] = (bits >> (14 - idx)) & 1;
    }
    for (int idx = 0; idx < 8; idx++) {
      grid[8][size - 8 + idx] = (bits >> (7 - idx)) & 1;
    }
  }

  static void _placeCodewords(
    List<List<int>> grid,
    List<List<bool>> isFunc,
    List<int> codewords,
  ) {
    final size = grid.length;
    final bitStream = <int>[];
    for (final cw in codewords) {
      for (int shift = 7; shift >= 0; shift--) {
        bitStream.add((cw >> shift) & 1);
      }
    }
    int bitIdx = 0;
    int col = size - 1;
    bool goingUp = true;

    while (col > 0) {
      if (col == 6) col--;
      for (int step = 0; step < size; step++) {
        final row = goingUp ? (size - 1 - step) : step;
        for (final dc in [0, -1]) {
          final c = col + dc;
          if (!isFunc[row][c]) {
            grid[row][c] = bitIdx < bitStream.length ? bitStream[bitIdx] : 0;
            bitIdx++;
          }
        }
      }
      col -= 2;
      goingUp = !goingUp;
    }
  }

  static QrMatrix encode(String text) {
    final payload = Uint8List.fromList(utf8.encode(text));
    final version = _selectVersion(payload.length);
    final dataCw = _encodeDataCodewords(payload, version);
    final finalCw = _interleaveBlocks(dataCw, version);

    final (baseGrid, isFunc) = _placeFunctionPatterns(version);
    _placeCodewords(baseGrid, isFunc, finalCw);

    final size = baseGrid.length;
    int bestMask = 0;
    int bestPenalty = 1 << 30;
    List<List<int>> bestGrid = baseGrid;

    for (int mask = 0; mask < 8; mask++) {
      final candidate = List.generate(size, (r) => List<int>.from(baseGrid[r]));
      for (int r = 0; r < size; r++) {
        for (int c = 0; c < size; c++) {
          if (!isFunc[r][c] && _maskCondition(mask, r, c)) {
            candidate[r][c] ^= 1;
          }
        }
      }
      _writeFormatBits(candidate, mask);
      final penalty = _computePenalty(candidate);
      if (penalty < bestPenalty) {
        bestPenalty = penalty;
        bestMask = mask;
        bestGrid = candidate;
      }
    }

    return QrMatrix(
      version: version,
      mask: bestMask,
      size: size,
      modules: bestGrid,
    );
  }
}
