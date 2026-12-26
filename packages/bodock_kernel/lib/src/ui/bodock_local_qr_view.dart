import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

/// Pure-Dart ISO/IEC 18004 QR Code Byte-mode encoder supporting Versions 1–10
/// at Error Correction Level L (up to 271 UTF-8 bytes) with zero external
/// dependencies.
class BodockQrMatrix {
  const BodockQrMatrix({
    required this.version,
    required this.size,
    required this.modules,
  });

  final int version;
  final int size;
  final List<List<bool>> modules;

  /// Encodes [data] as UTF-8 bytes into an ISO/IEC 18004 QR matrix (V1..V10,
  /// ECC Level L) using optimal mask selection.
  factory BodockQrMatrix.encode(String data) {
    final bytes = utf8.encode(data);
    return BodockQrMatrix.encodeBytes(Uint8List.fromList(bytes));
  }

  /// Encodes raw [bytes] into an ISO/IEC 18004 QR matrix (V1..V10, ECC Level L).
  factory BodockQrMatrix.encodeBytes(Uint8List bytes) {
    final spec = _selectVersionSpec(bytes.length);
    final dataCodewords = _encodeDataCodewords(bytes, spec);
    final interleaved = _interleaveAndAddEcc(dataCodewords, spec);

    final size = 17 + 4 * spec.version;
    final baseModules = List<List<bool>>.generate(
      size,
      (_) => List<bool>.filled(size, false),
    );
    final isFunction = List<List<bool>>.generate(
      size,
      (_) => List<bool>.filled(size, false),
    );

    _drawFunctionPatterns(baseModules, isFunction, spec);
    _drawCodewords(baseModules, isFunction, interleaved, size);

    // Evaluate all 8 mask patterns and choose the lowest penalty score.
    var bestMask = 0;
    var bestPenalty = 1 << 30;
    List<List<bool>>? bestMatrix;

    for (var mask = 0; mask < 8; mask++) {
      final candidate = List<List<bool>>.generate(
        size,
        (r) => List<bool>.from(baseModules[r]),
      );
      _applyMask(candidate, isFunction, mask, size);
      _drawFormatBits(candidate, mask, size);
      if (spec.version >= 7) {
        _drawVersionBits(candidate, spec.version, size);
      }

      final penalty = _computePenalty(candidate, size);
      if (penalty < bestPenalty) {
        bestPenalty = penalty;
        bestMask = mask;
        bestMatrix = candidate;
      }
    }

    assert(bestMask >= 0 && bestMatrix != null);
    return BodockQrMatrix(
      version: spec.version,
      size: size,
      modules: bestMatrix!,
    );
  }

  static _QrVersionSpec _selectVersionSpec(int byteLength) {
    for (final spec in _versionSpecsL) {
      if (byteLength <= spec.maxByteCapacity) {
        return spec;
      }
    }
    throw ArgumentError.value(
      byteLength,
      'bytes.length',
      'Payload exceeds Version 10-L maximum capacity of 271 UTF-8 bytes.',
    );
  }

  static Uint8List _encodeDataCodewords(Uint8List bytes, _QrVersionSpec spec) {
    final bits = _BitBuffer();
    // Byte mode indicator: 0100.
    bits.append(0x4, 4);
    // Character count indicator: 8 bits for V1..V9, 16 bits for V10.
    final countBits = spec.version <= 9 ? 8 : 16;
    bits.append(bytes.length, countBits);

    for (final b in bytes) {
      bits.append(b, 8);
    }

    final totalDataBits = spec.totalDataCodewords * 8;
    // Terminator: up to 4 zero bits.
    final terminatorLen = (totalDataBits - bits.length).clamp(0, 4);
    bits.append(0, terminatorLen);

    // Pad to byte boundary.
    final rem = bits.length % 8;
    if (rem != 0) {
      bits.append(0, 8 - rem);
    }

    // Pad alternating 0xEC, 0x11 codewords until capacity is filled.
    var padByte = 0xEC;
    while (bits.length < totalDataBits) {
      bits.append(padByte, 8);
      padByte = padByte == 0xEC ? 0x11 : 0xEC;
    }

    return bits.toBytes();
  }

  static Uint8List _interleaveAndAddEcc(
    Uint8List dataCodewords,
    _QrVersionSpec spec,
  ) {
    final dataBlocks = <Uint8List>[];
    final ecBlocks = <Uint8List>[];
    final generator = _Gf256.generatorPoly(spec.ecCodewordsPerBlock);

    var offset = 0;
    for (var i = 0; i < spec.group1Blocks; i++) {
      final block = dataCodewords.sublist(offset, offset + spec.group1DataLen);
      offset += spec.group1DataLen;
      dataBlocks.add(block);
      ecBlocks.add(_Gf256.computeRemainder(block, generator));
    }
    for (var i = 0; i < spec.group2Blocks; i++) {
      final block = dataCodewords.sublist(offset, offset + spec.group2DataLen);
      offset += spec.group2DataLen;
      dataBlocks.add(block);
      ecBlocks.add(_Gf256.computeRemainder(block, generator));
    }

    final maxDataLen =
        spec.group2Blocks > 0 ? spec.group2DataLen : spec.group1DataLen;
    final totalBlocks = spec.group1Blocks + spec.group2Blocks;
    final totalBytes =
        spec.totalDataCodewords + totalBlocks * spec.ecCodewordsPerBlock;
    final out = Uint8List(totalBytes);

    var outIdx = 0;
    for (var col = 0; col < maxDataLen; col++) {
      for (final block in dataBlocks) {
        if (col < block.length) {
          out[outIdx++] = block[col];
        }
      }
    }
    for (var col = 0; col < spec.ecCodewordsPerBlock; col++) {
      for (final ec in ecBlocks) {
        out[outIdx++] = ec[col];
      }
    }

    return out;
  }

  static void _drawFunctionPatterns(
    List<List<bool>> modules,
    List<List<bool>> isFunction,
    _QrVersionSpec spec,
  ) {
    final size = 17 + 4 * spec.version;

    // Timing patterns (row 6 and column 6).
    for (var i = 0; i < size; i++) {
      _setFunctionModule(modules, isFunction, 6, i, i.isEven);
      _setFunctionModule(modules, isFunction, i, 6, i.isEven);
    }

    // 3 Finder patterns + 1-module white separators.
    _drawFinderPattern(modules, isFunction, 3, 3, size);
    _drawFinderPattern(modules, isFunction, 3, size - 4, size);
    _drawFinderPattern(modules, isFunction, size - 4, 3, size);

    // Alignment patterns (Versions 2..10).
    final centers = spec.alignmentCenters;
    final numCenters = centers.length;
    for (var i = 0; i < numCenters; i++) {
      for (var j = 0; j < numCenters; j++) {
        final isTopLeft = i == 0 && j == 0;
        final isTopRight = i == 0 && j == numCenters - 1;
        final isBottomLeft = i == numCenters - 1 && j == 0;
        if (isTopLeft || isTopRight || isBottomLeft) continue;
        _drawAlignmentPattern(modules, isFunction, centers[i], centers[j]);
      }
    }

    // Reserve format information areas (actual bits drawn after masking).
    for (var i = 0; i <= 8; i++) {
      if (i != 6) {
        _setFunctionModule(modules, isFunction, 8, i, false);
        _setFunctionModule(modules, isFunction, i, 8, false);
      }
    }
    for (var i = size - 8; i < size; i++) {
      _setFunctionModule(modules, isFunction, 8, i, false);
      _setFunctionModule(modules, isFunction, i, 8, false);
    }

    // Always-dark module at (4*V + 9, 8) == (size - 8, 8).
    _setFunctionModule(modules, isFunction, size - 8, 8, true);

    // Reserve version information areas for Versions 7..10.
    if (spec.version >= 7) {
      for (var a = 0; a < 6; a++) {
        for (var b = 0; b < 3; b++) {
          _setFunctionModule(modules, isFunction, size - 11 + b, a, false);
          _setFunctionModule(modules, isFunction, a, size - 11 + b, false);
        }
      }
    }
  }

  static void _drawFinderPattern(
    List<List<bool>> modules,
    List<List<bool>> isFunction,
    int centerRow,
    int centerCol,
    int size,
  ) {
    for (var dy = -4; dy <= 4; dy++) {
      for (var dx = -4; dx <= 4; dx++) {
        final r = centerRow + dy;
        final c = centerCol + dx;
        if (r < 0 || r >= size || c < 0 || c >= size) continue;
        final dist = dy.abs() > dx.abs() ? dy.abs() : dx.abs();
        final isDark = dist != 2 && dist != 4;
        _setFunctionModule(modules, isFunction, r, c, isDark);
      }
    }
  }

  static void _drawAlignmentPattern(
    List<List<bool>> modules,
    List<List<bool>> isFunction,
    int centerRow,
    int centerCol,
  ) {
    for (var dy = -2; dy <= 2; dy++) {
      for (var dx = -2; dx <= 2; dx++) {
        final dist = dy.abs() > dx.abs() ? dy.abs() : dx.abs();
        final isDark = dist != 1;
        _setFunctionModule(
          modules,
          isFunction,
          centerRow + dy,
          centerCol + dx,
          isDark,
        );
      }
    }
  }

  static void _setFunctionModule(
    List<List<bool>> modules,
    List<List<bool>> isFunction,
    int row,
    int col,
    bool isDark,
  ) {
    modules[row][col] = isDark;
    isFunction[row][col] = true;
  }

  static void _drawCodewords(
    List<List<bool>> modules,
    List<List<bool>> isFunction,
    Uint8List codewords,
    int size,
  ) {
    var bitIndex = 0;
    final totalBits = codewords.length * 8;
    var upward = true;

    for (var right = size - 1; right >= 1; right -= 2) {
      if (right == 6) right = 5; // Skip vertical timing column.
      for (var vert = 0; vert < size; vert++) {
        final row = upward ? (size - 1 - vert) : vert;
        for (var j = 0; j < 2; j++) {
          final col = right - j;
          if (isFunction[row][col]) continue;
          var dark = false;
          if (bitIndex < totalBits) {
            dark = ((codewords[bitIndex >> 3] >> (7 - (bitIndex & 7))) & 1) == 1;
            bitIndex++;
          }
          modules[row][col] = dark;
        }
      }
      upward = !upward;
    }
  }

  static void _applyMask(
    List<List<bool>> modules,
    List<List<bool>> isFunction,
    int mask,
    int size,
  ) {
    for (var r = 0; r < size; r++) {
      for (var c = 0; c < size; c++) {
        if (isFunction[r][c]) continue;
        final invert = switch (mask) {
          0 => (r + c) % 2 == 0,
          1 => r % 2 == 0,
          2 => c % 3 == 0,
          3 => (r + c) % 3 == 0,
          4 => ((r ~/ 2) + (c ~/ 3)) % 2 == 0,
          5 => ((r * c) % 2) + ((r * c) % 3) == 0,
          6 => (((r * c) % 2) + ((r * c) % 3)) % 2 == 0,
          7 => (((r + c) % 2) + ((r * c) % 3)) % 2 == 0,
          _ => false,
        };
        if (invert) {
          modules[r][c] = !modules[r][c];
        }
      }
    }
  }

  static void _drawFormatBits(List<List<bool>> modules, int mask, int size) {
    // ECC Level L format indicator is 01 (binary) -> 1.
    final data = (1 << 3) | (mask & 0x7);
    var rem = data;
    for (var i = 0; i < 10; i++) {
      rem = (rem << 1) ^ ((rem >> 9) * 0x537);
    }
    final bits = ((data << 10) | rem) ^ 0x5412;

    // Copy 1: around top-left finder.
    for (var i = 0; i <= 5; i++) {
      modules[8][i] = ((bits >> (14 - i)) & 1) == 1;
    }
    modules[8][7] = ((bits >> 8) & 1) == 1;
    modules[8][8] = ((bits >> 7) & 1) == 1;
    modules[7][8] = ((bits >> 6) & 1) == 1;
    for (var i = 9; i < 15; i++) {
      modules[14 - i][8] = ((bits >> (14 - i)) & 1) == 1;
    }

    // Copy 2: bottom-left and top-right finders.
    for (var i = 0; i < 7; i++) {
      modules[size - 1 - i][8] = ((bits >> (14 - i)) & 1) == 1;
    }
    for (var i = 7; i < 15; i++) {
      modules[8][size - 15 + i] = ((bits >> (14 - i)) & 1) == 1;
    }

    // Always-dark module.
    modules[size - 8][8] = true;
  }

  static void _drawVersionBits(
    List<List<bool>> modules,
    int version,
    int size,
  ) {
    var rem = version;
    for (var i = 0; i < 12; i++) {
      rem = (rem << 1) ^ ((rem >> 11) * 0x1F25);
    }
    final bits = (version << 12) | rem;

    for (var i = 0; i < 18; i++) {
      final bit = ((bits >> i) & 1) == 1;
      final a = i ~/ 3;
      final b = i % 3;
      modules[size - 11 + b][a] = bit;
      modules[a][size - 11 + b] = bit;
    }
  }

  /// ISO/IEC 18004 mask penalty evaluation (Rules N1..N4).
  static int _computePenalty(List<List<bool>> modules, int size) {
    if (size <= 0 ||
        modules.length < size ||
        modules.any((row) => row.length < size)) {
      return 0;
    }
    var penalty = 0;

    // Rule N1 & N3: horizontal scans.
    for (var r = 0; r < size; r++) {
      var runColor = modules[r][0];
      var runLen = 1;
      for (var c = 1; c < size; c++) {
        if (modules[r][c] == runColor) {
          runLen++;
          if (runLen == 5) {
            penalty += 3;
          } else if (runLen > 5) {
            penalty += 1;
          }
        } else {
          runColor = modules[r][c];
          runLen = 1;
        }
      }
      penalty += _finderPatternPenalty(modules[r], size);
    }

    // Rule N1 & N3: vertical scans.
    final colBuf = List<bool>.filled(size, false);
    for (var c = 0; c < size; c++) {
      var runColor = modules[0][c];
      colBuf[0] = runColor;
      var runLen = 1;
      for (var r = 1; r < size; r++) {
        final v = modules[r][c];
        colBuf[r] = v;
        if (v == runColor) {
          runLen++;
          if (runLen == 5) {
            penalty += 3;
          } else if (runLen > 5) {
            penalty += 1;
          }
        } else {
          runColor = v;
          runLen = 1;
        }
      }
      penalty += _finderPatternPenalty(colBuf, size);
    }

    // Rule N2: 2x2 blocks of same color (+3 each).
    for (var r = 0; r < size - 1; r++) {
      for (var c = 0; c < size - 1; c++) {
        final v = modules[r][c];
        if (v == modules[r][c + 1] &&
            v == modules[r + 1][c] &&
            v == modules[r + 1][c + 1]) {
          penalty += 3;
        }
      }
    }

    // Rule N4: balance of dark vs light modules.
    var darkCount = 0;
    for (var r = 0; r < size; r++) {
      for (var c = 0; c < size; c++) {
        if (modules[r][c]) darkCount++;
      }
    }
    final total = size * size;
    final k = ((darkCount * 20 - total * 10).abs() + total - 1) ~/ total - 1;
    if (k > 0) {
      penalty += k * 10;
    }

    return penalty;
  }

  static int _finderPatternPenalty(List<bool> line, int size) {
    var score = 0;
    for (var i = 0; i <= size - 11; i++) {
      // 10111010000
      final forward = line[i] &&
          !line[i + 1] &&
          line[i + 2] &&
          line[i + 3] &&
          line[i + 4] &&
          !line[i + 5] &&
          line[i + 6] &&
          !line[i + 7] &&
          !line[i + 8] &&
          !line[i + 9] &&
          !line[i + 10];
      // 00001011101
      final reverse = !line[i] &&
          !line[i + 1] &&
          !line[i + 2] &&
          !line[i + 3] &&
          line[i + 4] &&
          !line[i + 5] &&
          line[i + 6] &&
          line[i + 7] &&
          line[i + 8] &&
          !line[i + 9] &&
          line[i + 10];
      if (forward || reverse) {
        score += 40;
      }
    }
    return score;
  }
}

class _QrVersionSpec {
  const _QrVersionSpec({
    required this.version,
    required this.maxByteCapacity,
    required this.totalDataCodewords,
    required this.ecCodewordsPerBlock,
    required this.group1Blocks,
    required this.group1DataLen,
    required this.group2Blocks,
    required this.group2DataLen,
    required this.alignmentCenters,
  });

  final int version;
  final int maxByteCapacity;
  final int totalDataCodewords;
  final int ecCodewordsPerBlock;
  final int group1Blocks;
  final int group1DataLen;
  final int group2Blocks;
  final int group2DataLen;
  final List<int> alignmentCenters;
}

/// ISO/IEC 18004 Table 9 parameters for Versions 1–10, Error Correction Level L.
const List<_QrVersionSpec> _versionSpecsL = <_QrVersionSpec>[
  _QrVersionSpec(
    version: 1,
    maxByteCapacity: 17,
    totalDataCodewords: 19,
    ecCodewordsPerBlock: 7,
    group1Blocks: 1,
    group1DataLen: 19,
    group2Blocks: 0,
    group2DataLen: 0,
    alignmentCenters: <int>[],
  ),
  _QrVersionSpec(
    version: 2,
    maxByteCapacity: 32,
    totalDataCodewords: 34,
    ecCodewordsPerBlock: 10,
    group1Blocks: 1,
    group1DataLen: 34,
    group2Blocks: 0,
    group2DataLen: 0,
    alignmentCenters: <int>[6, 18],
  ),
  _QrVersionSpec(
    version: 3,
    maxByteCapacity: 53,
    totalDataCodewords: 55,
    ecCodewordsPerBlock: 15,
    group1Blocks: 1,
    group1DataLen: 55,
    group2Blocks: 0,
    group2DataLen: 0,
    alignmentCenters: <int>[6, 22],
  ),
  _QrVersionSpec(
    version: 4,
    maxByteCapacity: 78,
    totalDataCodewords: 80,
    ecCodewordsPerBlock: 20,
    group1Blocks: 1,
    group1DataLen: 80,
    group2Blocks: 0,
    group2DataLen: 0,
    alignmentCenters: <int>[6, 26],
  ),
  _QrVersionSpec(
    version: 5,
    maxByteCapacity: 106,
    totalDataCodewords: 108,
    ecCodewordsPerBlock: 26,
    group1Blocks: 1,
    group1DataLen: 108,
    group2Blocks: 0,
    group2DataLen: 0,
    alignmentCenters: <int>[6, 30],
  ),
  _QrVersionSpec(
    version: 6,
    maxByteCapacity: 134,
    totalDataCodewords: 136,
    ecCodewordsPerBlock: 18,
    group1Blocks: 2,
    group1DataLen: 68,
    group2Blocks: 0,
    group2DataLen: 0,
    alignmentCenters: <int>[6, 34],
  ),
  _QrVersionSpec(
    version: 7,
    maxByteCapacity: 154,
    totalDataCodewords: 156,
    ecCodewordsPerBlock: 20,
    group1Blocks: 2,
    group1DataLen: 78,
    group2Blocks: 0,
    group2DataLen: 0,
    alignmentCenters: <int>[6, 22, 38],
  ),
  _QrVersionSpec(
    version: 8,
    maxByteCapacity: 192,
    totalDataCodewords: 194,
    ecCodewordsPerBlock: 24,
    group1Blocks: 2,
    group1DataLen: 97,
    group2Blocks: 0,
    group2DataLen: 0,
    alignmentCenters: <int>[6, 24, 42],
  ),
  _QrVersionSpec(
    version: 9,
    maxByteCapacity: 230,
    totalDataCodewords: 232,
    ecCodewordsPerBlock: 30,
    group1Blocks: 2,
    group1DataLen: 116,
    group2Blocks: 0,
    group2DataLen: 0,
    alignmentCenters: <int>[6, 26, 46],
  ),
  _QrVersionSpec(
    version: 10,
    maxByteCapacity: 271,
    totalDataCodewords: 274,
    ecCodewordsPerBlock: 18,
    group1Blocks: 2,
    group1DataLen: 68,
    group2Blocks: 2,
    group2DataLen: 69,
    alignmentCenters: <int>[6, 28, 50],
  ),
];

class _BitBuffer {
  final List<int> _bytes = <int>[];
  int _bitLength = 0;

  int get length => _bitLength;

  void append(int value, int bitCount) {
    for (var i = bitCount - 1; i >= 0; i--) {
      final bit = (value >> i) & 1;
      if (_bitLength % 8 == 0) {
        _bytes.add(0);
      }
      if (bit == 1) {
        _bytes[_bitLength >> 3] |= 1 << (7 - (_bitLength & 7));
      }
      _bitLength++;
    }
  }

  Uint8List toBytes() => Uint8List.fromList(_bytes);
}

/// GF(256) arithmetic with primitive polynomial 0x11D (x^8 + x^4 + x^3 + x^2 + 1).
class _Gf256 {
  const _Gf256._();

  static int multiply(int x, int y) {
    var z = 0;
    for (var i = 7; i >= 0; i--) {
      z = (z << 1) ^ ((z >> 7) * 0x11D);
      z ^= ((y >> i) & 1) * x;
    }
    return z;
  }

  /// Computes Reed-Solomon generator polynomial of [degree] (omitting leading 1).
  static Uint8List generatorPoly(int degree) {
    final result = Uint8List(degree);
    result[degree - 1] = 1;
    var root = 1;
    for (var i = 0; i < degree; i++) {
      for (var j = 0; j < degree; j++) {
        result[j] = multiply(result[j], root);
        if (j + 1 < degree) {
          result[j] ^= result[j + 1];
        }
      }
      root = multiply(root, 0x02);
    }
    return result;
  }

  /// Computes Reed-Solomon error correction remainder for [data] using [divisor].
  static Uint8List computeRemainder(Uint8List data, Uint8List divisor) {
    final degree = divisor.length;
    final result = Uint8List(degree);
    for (final b in data) {
      final factor = b ^ result[0];
      for (var i = 0; i < degree - 1; i++) {
        result[i] = result[i + 1];
      }
      result[degree - 1] = 0;
      for (var i = 0; i < degree; i++) {
        result[i] ^= multiply(divisor[i], factor);
      }
    }
    return result;
  }
}

/// 100% local, zero-dependency QR Code widget powered by [BodockQrMatrix] and
/// Flutter [CustomPainter].
class BodockLocalQrView extends StatelessWidget {
  const BodockLocalQrView({
    super.key,
    required this.data,
    this.size = 180,
    this.foregroundColor = const Color(0xFF000000),
    this.backgroundColor = const Color(0xFFFFFFFF),
    this.padding = 10,
  });

  final String data;
  final double size;
  final Color foregroundColor;
  final Color backgroundColor;
  final double padding;

  @override
  Widget build(BuildContext context) {
    final BodockQrMatrix matrix;
    try {
      matrix = BodockQrMatrix.encode(data);
    } on ArgumentError catch (err) {
      debugPrint('[BodockLocalQrView] encode failed: $err');
      return SizedBox(
        width: size,
        height: size,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: backgroundColor,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: foregroundColor.withValues(alpha: 0.25)),
          ),
          child: Center(
            child: Text(
              'QR 용량 초과',
              textAlign: TextAlign.center,
              style: TextStyle(color: foregroundColor, fontSize: 12),
            ),
          ),
        ),
      );
    }
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        size: Size.square(size),
        painter: _BodockQrPainter(
          matrix: matrix,
          foregroundColor: foregroundColor,
          backgroundColor: backgroundColor,
          padding: padding,
        ),
      ),
    );
  }
}

class _BodockQrPainter extends CustomPainter {
  const _BodockQrPainter({
    required this.matrix,
    required this.foregroundColor,
    required this.backgroundColor,
    required this.padding,
  });

  final BodockQrMatrix matrix;
  final Color foregroundColor;
  final Color backgroundColor;
  final double padding;

  @override
  void paint(Canvas canvas, Size size) {
    final bgPaint = Paint()
      ..color = backgroundColor
      ..style = PaintingStyle.fill;
    canvas.drawRect(Offset.zero & size, bgPaint);

    final drawableWidth = size.width - padding * 2;
    final drawableHeight = size.height - padding * 2;
    final drawableSide =
        drawableWidth < drawableHeight ? drawableWidth : drawableHeight;
    if (drawableSide <= 0 || matrix.size <= 0 || matrix.modules.isEmpty) return;

    final moduleSize = drawableSide / matrix.size;
    final offsetX = (size.width - drawableSide) / 2;
    final offsetY = (size.height - drawableSide) / 2;

    final fgPaint = Paint()
      ..color = foregroundColor
      ..style = PaintingStyle.fill
      ..isAntiAlias = false;

    for (var row = 0; row < matrix.size && row < matrix.modules.length; row++) {
      final rowModules = matrix.modules[row];
      final top = offsetY + row * moduleSize;
      for (var col = 0; col < matrix.size && col < rowModules.length; col++) {
        if (!rowModules[col]) continue;
        final left = offsetX + col * moduleSize;
        canvas.drawRect(
          Rect.fromLTWH(left, top, moduleSize + 0.05, moduleSize + 0.05),
          fgPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _BodockQrPainter oldDelegate) {
    return oldDelegate.matrix.version != matrix.version ||
        oldDelegate.matrix.size != matrix.size ||
        oldDelegate.foregroundColor != foregroundColor ||
        oldDelegate.backgroundColor != backgroundColor ||
        oldDelegate.padding != padding ||
        oldDelegate.matrix.modules != matrix.modules;
  }
}
