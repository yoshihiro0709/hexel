import 'dart:convert';
import 'dart:typed_data';

import 'package:charset/charset.dart';

/// Supported character encodings for text pane display and text search/replace.
enum TextEncoding {
  ascii('ASCII'),
  utf8('UTF-8'),
  shiftJis('Shift-JIS');

  const TextEncoding(this.label);
  final String label;
}

/// Decoded character span mapping a rendered glyph back to its byte range in a row.
class DecodedSpan {
  const DecodedSpan({
    required this.byteStart,
    required this.byteLength,
    required this.text,
    required this.isPrintable,
  });

  final int byteStart;
  final int byteLength;
  final String text;
  final bool isPrintable;
}

class BinaryTextCodec {
  /// Encodes a Dart string into bytes using the given [encoding].
  static Uint8List encode(String text, TextEncoding encoding) {
    switch (encoding) {
      case TextEncoding.ascii:
        final bytes = Uint8List(text.length);
        for (int i = 0; i < text.length; i++) {
          final code = text.codeUnitAt(i);
          bytes[i] = code <= 0xFF ? code : 0x3F; // '?'
        }
        return bytes;
      case TextEncoding.utf8:
        return Uint8List.fromList(utf8.encode(text));
      case TextEncoding.shiftJis:
        return Uint8List.fromList(shiftJis.encode(text));
    }
  }

  /// Decodes a row of bytes into visual spans aligned to byte offsets.
  static List<DecodedSpan> decodeRow(Uint8List bytes, TextEncoding encoding) {
    switch (encoding) {
      case TextEncoding.ascii:
        return _decodeAscii(bytes);
      case TextEncoding.utf8:
        return _decodeUtf8(bytes);
      case TextEncoding.shiftJis:
        return _decodeShiftJis(bytes);
    }
  }

  static List<DecodedSpan> _decodeAscii(Uint8List bytes) {
    final result = <DecodedSpan>[];
    for (int i = 0; i < bytes.length; i++) {
      final b = bytes[i];
      if (b >= 0x20 && b <= 0x7E) {
        result.add(DecodedSpan(
          byteStart: i,
          byteLength: 1,
          text: String.fromCharCode(b),
          isPrintable: true,
        ));
      } else {
        result.add(DecodedSpan(
          byteStart: i,
          byteLength: 1,
          text: '.',
          isPrintable: false,
        ));
      }
    }
    return result;
  }

  static List<DecodedSpan> _decodeUtf8(Uint8List bytes) {
    final result = <DecodedSpan>[];
    int i = 0;
    while (i < bytes.length) {
      final b = bytes[i];
      if (b < 0x80) {
        final printable = b >= 0x20 && b <= 0x7E;
        result.add(DecodedSpan(
          byteStart: i,
          byteLength: 1,
          text: printable ? String.fromCharCode(b) : '.',
          isPrintable: printable,
        ));
        i++;
        continue;
      }

      int seqLen = 0;
      if ((b & 0xE0) == 0xC0) {
        seqLen = 2;
      } else if ((b & 0xF0) == 0xE0) {
        seqLen = 3;
      } else if ((b & 0xF8) == 0xF0) {
        seqLen = 4;
      }

      if (seqLen > 0 && i + seqLen <= bytes.length) {
        bool validCont = true;
        for (int k = 1; k < seqLen; k++) {
          if ((bytes[i + k] & 0xC0) != 0x80) {
            validCont = false;
            break;
          }
        }
        if (validCont) {
          try {
            final decoded = utf8.decode(bytes.sublist(i, i + seqLen));
            if (decoded.isNotEmpty && !_isControlChar(decoded.runes.first)) {
              result.add(DecodedSpan(
                byteStart: i,
                byteLength: seqLen,
                text: decoded,
                isPrintable: true,
              ));
              i += seqLen;
              continue;
            }
          } catch (_) {
            // Fall through to single non-printable byte.
          }
        }
      }

      result.add(DecodedSpan(
        byteStart: i,
        byteLength: 1,
        text: '.',
        isPrintable: false,
      ));
      i++;
    }
    return result;
  }

  static List<DecodedSpan> _decodeShiftJis(Uint8List bytes) {
    final result = <DecodedSpan>[];
    int i = 0;
    while (i < bytes.length) {
      final b = bytes[i];
      // ASCII printable
      if (b >= 0x20 && b <= 0x7E) {
        result.add(DecodedSpan(
          byteStart: i,
          byteLength: 1,
          text: String.fromCharCode(b),
          isPrintable: true,
        ));
        i++;
        continue;
      }
      // Half-width Katakana (0xA1..0xDF)
      if (b >= 0xA1 && b <= 0xDF) {
        try {
          final decoded = shiftJis.decode([b]);
          result.add(DecodedSpan(
            byteStart: i,
            byteLength: 1,
            text: decoded,
            isPrintable: true,
          ));
          i++;
          continue;
        } catch (_) {}
      }
      // Double-byte Shift-JIS lead byte
      final isLead = (b >= 0x81 && b <= 0x9F) || (b >= 0xE0 && b <= 0xFC);
      if (isLead && i + 1 < bytes.length) {
        final b2 = bytes[i + 1];
        final isTrail = (b2 >= 0x40 && b2 <= 0x7E) || (b2 >= 0x80 && b2 <= 0xFC);
        if (isTrail) {
          try {
            final decoded = shiftJis.decode([b, b2]);
            if (decoded.isNotEmpty && decoded != '\uFFFD') {
              result.add(DecodedSpan(
                byteStart: i,
                byteLength: 2,
                text: decoded,
                isPrintable: true,
              ));
              i += 2;
              continue;
            }
          } catch (_) {}
        }
      }

      result.add(DecodedSpan(
        byteStart: i,
        byteLength: 1,
        text: '.',
        isPrintable: false,
      ));
      i++;
    }
    return result;
  }

  static bool _isControlChar(int rune) {
    return rune < 0x20 || (rune >= 0x7F && rune <= 0x9F);
  }
}
