import 'dart:math' as math;
import 'dart:typed_data';

import 'binary_document.dart';
import 'encoding.dart';

enum SearchMode {
  hex('Hex'),
  text('Text');

  const SearchMode(this.label);
  final String label;
}

/// Parsed search pattern supporting exact bytes, wildcards (`null`), and
/// optional ASCII case-insensitive matching.
class SearchQuery {
  const SearchQuery({
    required this.pattern,
    this.caseInsensitive = false,
  });

  /// Each entry is 0..255, or `null` for a wildcard (`??`).
  final List<int?> pattern;
  final bool caseInsensitive;

  int get length => pattern.length;
  bool get isEmpty => pattern.isEmpty;

  /// Parses a hex pattern such as `4D 5A ?? 00` or `4d5a??00`.
  factory SearchQuery.parseHex(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) {
      return const SearchQuery(pattern: []);
    }

    // Check if space/comma separated tokens or continuous hex string.
    final hasSeparators = RegExp(r'[\s,;]+').hasMatch(trimmed);
    final result = <int?>[];

    if (hasSeparators) {
      final tokens = trimmed.split(RegExp(r'[\s,;]+')).where((t) => t.isNotEmpty);
      for (final rawToken in tokens) {
        var token = rawToken;
        if (token.startsWith('0x') || token.startsWith('0X')) {
          token = token.substring(2);
        }
        if (token == '?' || token == '??' || token == '*') {
          result.add(null);
          continue;
        }
        if (token.length == 2) {
          final parsed = int.tryParse(token, radix: 16);
          if (parsed == null) {
            throw FormatException('無効な16進数バイトです: "$rawToken"');
          }
          result.add(parsed);
        } else if (token.length > 2 && token.length.isEven) {
          _parseContinuousHex(token, result);
        } else {
          throw FormatException('2桁の16進数または ?? で指定してください: "$rawToken"');
        }
      }
    } else {
      var clean = trimmed;
      if (clean.startsWith('0x') || clean.startsWith('0X')) {
        clean = clean.substring(2);
      }
      if (clean.length.isOdd) {
        throw const FormatException('16進数は偶数桁（2桁1バイト）で入力してください');
      }
      _parseContinuousHex(clean, result);
    }

    return SearchQuery(pattern: result);
  }

  static void _parseContinuousHex(String hex, List<int?> out) {
    for (int i = 0; i < hex.length; i += 2) {
      final pair = hex.substring(i, i + 2);
      if (pair == '??' || pair == '**') {
        out.add(null);
      } else {
        final parsed = int.tryParse(pair, radix: 16);
        if (parsed == null) {
          throw FormatException('無効な16進数です: "$pair"');
        }
        out.add(parsed);
      }
    }
  }

  /// Parses replacement hex bytes (wildcards are not allowed in replacement).
  static Uint8List parseHexBytes(String input) {
    final query = SearchQuery.parseHex(input);
    final bytes = Uint8List(query.pattern.length);
    for (int i = 0; i < query.pattern.length; i++) {
      final b = query.pattern[i];
      if (b == null) {
        throw const FormatException('置換データにワイルドカード(??)は使用できません');
      }
      bytes[i] = b;
    }
    return bytes;
  }

  factory SearchQuery.fromText(
    String text,
    TextEncoding encoding, {
    bool caseInsensitive = false,
  }) {
    if (text.isEmpty) {
      return const SearchQuery(pattern: []);
    }
    final encoded = BinaryTextCodec.encode(text, encoding);
    return SearchQuery(
      pattern: encoded.map<int?>((b) => b).toList(growable: false),
      caseInsensitive: caseInsensitive,
    );
  }
}

class BinarySearchEngine {
  static const int _chunkSize = 262144; // 256 KB

  static bool _byteMatches(int actual, int? expected, bool caseInsensitive) {
    if (expected == null) return true;
    if (actual == expected) return true;
    if (caseInsensitive) {
      final aLower = (actual >= 0x41 && actual <= 0x5A) ? actual + 32 : actual;
      final eLower = (expected >= 0x41 && expected <= 0x5A) ? expected + 32 : expected;
      return aLower == eLower;
    }
    return false;
  }

  static bool _matchesAt(Uint8List buffer, int index, SearchQuery query) {
    final pat = query.pattern;
    final ci = query.caseInsensitive;
    for (int j = 0; j < pat.length; j++) {
      if (!_byteMatches(buffer[index + j], pat[j], ci)) {
        return false;
      }
    }
    return true;
  }

  /// Finds the next occurrence of [query] at or after [startOffset].
  static int? findNext(
    BinaryDocument doc,
    SearchQuery query,
    int startOffset, {
    bool wrap = true,
  }) {
    if (query.isEmpty || doc.length < query.length) return null;
    final clampedStart = startOffset.clamp(0, doc.length);

    final forward = _scanForward(doc, query, clampedStart, doc.length);
    if (forward != null) return forward;

    if (wrap && clampedStart > 0) {
      final wrapLimit = math.min(doc.length, clampedStart + query.length - 1);
      return _scanForward(doc, query, 0, wrapLimit);
    }
    return null;
  }

  static int? _scanForward(BinaryDocument doc, SearchQuery query, int start, int end) {
    final patLen = query.length;
    if (end - start < patLen) return null;

    int pos = start;
    while (pos <= end - patLen) {
      final toRead = math.min(_chunkSize + patLen - 1, end - pos);
      final chunk = doc.readBytes(pos, toRead);
      if (chunk.length < patLen) break;

      final limit = chunk.length - patLen;
      for (int i = 0; i <= limit; i++) {
        if (_matchesAt(chunk, i, query)) {
          return pos + i;
        }
      }
      pos += limit + 1;
    }
    return null;
  }

  /// Finds the previous occurrence of [query] strictly before [beforeOffset]
  /// (or at/before [beforeOffset] if inclusive is desired — pass `cursor - 1`).
  static int? findPrevious(
    BinaryDocument doc,
    SearchQuery query,
    int startOffset, {
    bool wrap = true,
  }) {
    if (query.isEmpty || doc.length < query.length) return null;
    final maxStart = doc.length - query.length;
    final clampedStart = startOffset.clamp(-1, maxStart);

    if (clampedStart >= 0) {
      final backward = _scanBackward(doc, query, 0, clampedStart);
      if (backward != null) return backward;
    }

    if (wrap && clampedStart < maxStart) {
      return _scanBackward(doc, query, math.max(0, clampedStart + 1), maxStart);
    }
    return null;
  }

  static int? _scanBackward(BinaryDocument doc, SearchQuery query, int minStart, int maxStart) {
    final patLen = query.length;
    if (maxStart < minStart) return null;

    int windowEnd = maxStart;
    while (windowEnd >= minStart) {
      final windowStart = math.max(minStart, windowEnd - _chunkSize + 1);
      final readLen = (windowEnd - windowStart) + patLen;
      final chunk = doc.readBytes(windowStart, readLen);
      if (chunk.length < patLen) break;

      final lastIdx = math.min(windowEnd - windowStart, chunk.length - patLen);
      for (int i = lastIdx; i >= 0; i--) {
        if (_matchesAt(chunk, i, query)) {
          return windowStart + i;
        }
      }
      windowEnd = windowStart - 1;
    }
    return null;
  }

  /// Finds all non-overlapping occurrences of [query] up to [maxResults].
  static List<int> findAll(
    BinaryDocument doc,
    SearchQuery query, {
    int maxResults = 5000,
  }) {
    if (query.isEmpty || doc.length < query.length) return const [];
    final results = <int>[];
    final patLen = query.length;
    int pos = 0;

    while (pos <= doc.length - patLen && results.length < maxResults) {
      final toRead = math.min(_chunkSize + patLen - 1, doc.length - pos);
      final chunk = doc.readBytes(pos, toRead);
      if (chunk.length < patLen) break;

      final limit = chunk.length - patLen;
      int i = 0;
      while (i <= limit && results.length < maxResults) {
        if (_matchesAt(chunk, i, query)) {
          results.add(pos + i);
          i += patLen; // Non-overlapping matches for clean highlight & Replace All
        } else {
          i++;
        }
      }
      pos += math.max(i, limit + 1);
    }

    return results;
  }

  /// Replaces all non-overlapping matches of [query] with [replacement] in one undoable step.
  static int replaceAll(
    BinaryDocument doc,
    SearchQuery query,
    Uint8List replacement, {
    int? cursorOffset,
  }) {
    final matches = findAll(doc, query, maxResults: 100000);
    if (matches.isEmpty) return 0;

    final edits = matches
        .map((offset) => (
              offset: offset,
              deleteLength: query.length,
              replacement: replacement,
            ))
        .toList(growable: false);

    doc.replaceMultiple(edits, cursorOffset: cursorOffset);
    return matches.length;
  }
}
