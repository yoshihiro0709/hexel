import 'dart:typed_data';

import 'binary_document.dart';

enum InspectorEndian {
  little('Little'),
  big('Big');

  const InspectorEndian(this.label);
  final String label;

  Endian get dartEndian => this == InspectorEndian.little ? Endian.little : Endian.big;
}

enum InspectorBitWidth {
  bits8(8, 1, '8 bit'),
  bits16(16, 2, '16 bit'),
  bits24(24, 3, '24 bit'),
  bits32(32, 4, '32 bit'),
  bits64(64, 8, '64 bit');

  const InspectorBitWidth(this.bits, this.byteLength, this.label);
  final int bits;
  final int byteLength;
  final String label;

  bool get supportsFloat => this == bits32 || this == bits64;
}

enum InspectorValueType {
  signed('符号あり'),
  unsigned('符号なし'),
  float('浮動小数');

  const InspectorValueType(this.label);
  final String label;
}

class InspectorConfig {
  const InspectorConfig({
    required this.endian,
    required this.bitWidth,
    required this.valueType,
    int? effectiveBits,
    this.rightShift = 0,
    // ignore: prefer_initializing_formals
  }) : _effectiveBits = effectiveBits;

  final InspectorEndian endian;
  final InspectorBitWidth bitWidth;
  final InspectorValueType valueType;
  final int? _effectiveBits;

  /// Number of valid bits to extract and sign-extend (1..bitWidth.bits).
  /// Useful for 12-bit/14-bit sensors inside a 16-bit container, etc.
  int get effectiveBits => _effectiveBits ?? bitWidth.bits;

  /// Number of bits to shift right before masking (0..7).
  /// Useful for left-justified sensor outputs (e.g. STM 14-bit IMU -> >> 2).
  final int rightShift;

  InspectorConfig copyWith({
    InspectorEndian? endian,
    InspectorBitWidth? bitWidth,
    InspectorValueType? valueType,
    int? effectiveBits,
    int? rightShift,
  }) {
    final nextWidth = bitWidth ?? this.bitWidth;
    var nextType = valueType ?? this.valueType;
    if (nextType == InspectorValueType.float && !nextWidth.supportsFloat) {
      nextType = InspectorValueType.signed;
    }

    // When container width changes and effectiveBits wasn't explicitly passed,
    // reset effectiveBits to match the new container width.
    int nextEffective;
    if (effectiveBits != null) {
      nextEffective = effectiveBits.clamp(1, nextWidth.bits);
    } else if (bitWidth != null && bitWidth != this.bitWidth) {
      nextEffective = nextWidth.bits;
    } else {
      nextEffective = this.effectiveBits.clamp(1, nextWidth.bits);
    }

    final maxShift = (nextWidth.bits - nextEffective).clamp(0, 7);
    final nextShift = (rightShift ?? this.rightShift).clamp(0, 7);
    // Keep user's shift within valid container bits if container shrank
    final clampedShift = nextShift > nextWidth.bits - 1 ? maxShift : nextShift;

    return InspectorConfig(
      endian: endian ?? this.endian,
      bitWidth: nextWidth,
      valueType: nextType,
      effectiveBits: nextEffective,
      rightShift: clampedShift,
    );
  }
}

class InspectorDecodeResult {
  const InspectorDecodeResult({
    required this.formattedValue,
    required this.rawValue,
    required this.hexBytes,
    required this.insufficientBytes,
  });

  final String formattedValue;
  final String rawValue;
  final String hexBytes;
  final bool insufficientBytes;
}

class ValueInspectorEngine {
  static InspectorDecodeResult decode(
    BinaryDocument doc,
    int offset,
    InspectorConfig config,
  ) {
    final need = config.bitWidth.byteLength;
    if (offset < 0 || offset + need > doc.length) {
      final avail = offset >= 0 && offset < doc.length ? doc.readBytes(offset, need) : Uint8List(0);
      return InspectorDecodeResult(
        formattedValue: '(データ不足: 残り ${avail.length} / $need B)',
        rawValue: '',
        hexBytes: _formatHex(avail),
        insufficientBytes: true,
      );
    }

    final bytes = doc.readBytes(offset, need);
    final hexStr = _formatHex(bytes);

    if (config.valueType == InspectorValueType.float) {
      final bd = ByteData.sublistView(bytes);
      final e = config.endian.dartEndian;
      final double val = config.bitWidth == InspectorBitWidth.bits32
          ? bd.getFloat32(0, e)
          : bd.getFloat64(0, e);
      final raw = val.isNaN || val.isInfinite
          ? val.toString()
          : val.toStringAsPrecision(config.bitWidth == InspectorBitWidth.bits32 ? 7 : 15);
      return InspectorDecodeResult(
        formattedValue: raw,
        rawValue: raw,
        hexBytes: hexStr,
        insufficientBytes: false,
      );
    }

    // Assemble unsigned container integer using BigInt (supports 8/16/24/32/64 bit cleanly)
    BigInt rawInt = BigInt.zero;
    if (config.endian == InspectorEndian.little) {
      for (int i = need - 1; i >= 0; i--) {
        rawInt = (rawInt << 8) | BigInt.from(bytes[i]);
      }
    } else {
      for (int i = 0; i < need; i++) {
        rawInt = (rawInt << 8) | BigInt.from(bytes[i]);
      }
    }

    // Apply right shift and mask to effectiveBits
    final shifted = config.rightShift > 0 ? (rawInt >> config.rightShift) : rawInt;
    final effBits = config.effectiveBits.clamp(1, config.bitWidth.bits);
    final mask = (BigInt.one << effBits) - BigInt.one;
    final masked = shifted & mask;

    BigInt finalVal = masked;
    if (config.valueType == InspectorValueType.signed) {
      final signBit = BigInt.one << (effBits - 1);
      if ((masked & signBit) != BigInt.zero) {
        finalVal = masked - (BigInt.one << effBits);
      }
    }

    final raw = finalVal.toString();
    return InspectorDecodeResult(
      formattedValue: _withCommas(raw),
      rawValue: raw,
      hexBytes: hexStr,
      insufficientBytes: false,
    );
  }

  static String _formatHex(Uint8List bytes) {
    return bytes.map((b) => b.toRadixString(16).toUpperCase().padLeft(2, '0')).join(' ');
  }

  static String _withCommas(String numStr) {
    final negative = numStr.startsWith('-');
    final digits = negative ? numStr.substring(1) : numStr;
    final buf = StringBuffer();
    for (int i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) {
        buf.write(',');
      }
      buf.write(digits[i]);
    }
    return negative ? '-$buf' : buf.toString();
  }
}
