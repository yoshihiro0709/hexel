import 'dart:math' as math;

import 'binary_document.dart';

enum DiffKind {
  modified,
  onlyInLeft,
  onlyInRight,
}

class DiffRegion {
  const DiffRegion({
    required this.start,
    required this.length,
    required this.kind,
  });

  final int start;
  final int length;
  final DiffKind kind;

  int get end => start + length;
}

class DiffResult {
  const DiffResult({
    required this.regions,
    required this.diffByteCount,
    required this.leftLength,
    required this.rightLength,
    this.truncated = false,
  });

  final List<DiffRegion> regions;
  final int diffByteCount;
  final int leftLength;
  final int rightLength;
  final bool truncated;

  int get maxLength => math.max(leftLength, rightLength);
  bool get isIdentical => regions.isEmpty;

  /// Returns the [DiffKind] at [offset] in O(log N), or null if bytes match.
  DiffKind? kindAt(int offset) {
    int lo = 0;
    int hi = regions.length - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final r = regions[mid];
      if (offset < r.start) {
        hi = mid - 1;
      } else if (offset >= r.end) {
        lo = mid + 1;
      } else {
        return r.kind;
      }
    }
    return null;
  }

  /// Returns the start offset of the next diff region strictly after [currentOffset].
  int? nextDiffOffset(int currentOffset, {bool wrap = true}) {
    if (regions.isEmpty) return null;
    for (final r in regions) {
      if (r.start > currentOffset) return r.start;
    }
    return wrap ? regions.first.start : null;
  }

  /// Returns the start offset of the previous diff region strictly before [currentOffset].
  int? prevDiffOffset(int currentOffset, {bool wrap = true}) {
    if (regions.isEmpty) return null;
    for (int i = regions.length - 1; i >= 0; i--) {
      if (regions[i].start < currentOffset) return regions[i].start;
    }
    return wrap ? regions.last.start : null;
  }
}

class BinaryDiffEngine {
  static const int _chunkSize = 262144; // 256 KB
  static const int defaultMaxRegions = 100;

  /// Compares [left] and [right] byte-by-byte in chunks and coalesces
  /// contiguous differences into [DiffRegion]s, stopping early once
  /// [maxRegions] regions have been found.
  static DiffResult compare(
    BinaryDocument left,
    BinaryDocument right, {
    int maxRegions = defaultMaxRegions,
  }) {
    final leftLen = left.length;
    final rightLen = right.length;
    final minLen = math.min(leftLen, rightLen);
    final regions = <DiffRegion>[];
    int diffBytes = 0;
    bool truncated = false;

    int? activeStart;
    int pos = 0;

    while (pos < minLen && !truncated) {
      final toRead = math.min(_chunkSize, minLen - pos);
      final a = left.readBytes(pos, toRead);
      final b = right.readBytes(pos, toRead);
      final count = math.min(a.length, b.length);

      for (int i = 0; i < count; i++) {
        if (a[i] != b[i]) {
          if (activeStart == null && regions.length >= maxRegions) {
            truncated = true;
            break;
          }
          diffBytes++;
          activeStart ??= pos + i;
        } else if (activeStart != null) {
          regions.add(DiffRegion(
            start: activeStart,
            length: (pos + i) - activeStart,
            kind: DiffKind.modified,
          ));
          activeStart = null;
        }
      }
      pos += count;
    }

    if (!truncated && activeStart != null) {
      regions.add(DiffRegion(
        start: activeStart,
        length: minLen - activeStart,
        kind: DiffKind.modified,
      ));
    }

    if (!truncated && leftLen != rightLen) {
      if (regions.length >= maxRegions) {
        truncated = true;
      } else if (leftLen > rightLen) {
        final extra = leftLen - rightLen;
        diffBytes += extra;
        regions.add(DiffRegion(
          start: rightLen,
          length: extra,
          kind: DiffKind.onlyInLeft,
        ));
      } else {
        final extra = rightLen - leftLen;
        diffBytes += extra;
        regions.add(DiffRegion(
          start: leftLen,
          length: extra,
          kind: DiffKind.onlyInRight,
        ));
      }
    }

    return DiffResult(
      regions: regions,
      diffByteCount: diffBytes,
      leftLength: leftLen,
      rightLength: rightLen,
      truncated: truncated,
    );
  }
}
