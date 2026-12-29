import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// Paged random-access file reader with a bounded LRU cache so multi-GB files
/// open instantaneously with minimal memory footprint.
class PagedFileSource {
  PagedFileSource._(this.path, this._raf, this.length);

  final String path;
  RandomAccessFile? _raf;
  final int length;
  final int pageSize = 65536;
  final int maxCachedPages = 64;

  final LinkedHashMap<int, Uint8List> _cache = LinkedHashMap<int, Uint8List>();

  static Future<PagedFileSource> open(String path) async {
    final file = File(path);
    final raf = await file.open(mode: FileMode.read);
    final length = await raf.length();
    return PagedFileSource._(path, raf, length);
  }

  /// Reads [count] bytes starting at [offset] synchronously using the page cache.
  Uint8List readSync(int offset, int count) {
    if (count <= 0 || offset >= length) return Uint8List(0);
    final clampedCount = math.min(count, length - offset);
    final out = Uint8List(clampedCount);
    int written = 0;
    int pos = offset;

    while (written < clampedCount) {
      final pageIndex = pos ~/ pageSize;
      final pageOffset = pos % pageSize;
      final page = _getPageSync(pageIndex);
      final available = page.length - pageOffset;
      if (available <= 0) break;
      final toCopy = math.min(available, clampedCount - written);
      out.setRange(written, written + toCopy, page, pageOffset);
      written += toCopy;
      pos += toCopy;
    }

    return written == clampedCount ? out : out.sublist(0, written);
  }

  Uint8List _getPageSync(int pageIndex) {
    final cached = _cache.remove(pageIndex);
    if (cached != null) {
      _cache[pageIndex] = cached;
      return cached;
    }

    final raf = _raf;
    if (raf == null) {
      throw StateError('PagedFileSource is closed: $path');
    }

    final byteOffset = pageIndex * pageSize;
    final toRead = math.min(pageSize, length - byteOffset);
    raf.setPositionSync(byteOffset);
    final data = raf.readSync(toRead);

    _cache[pageIndex] = data;
    while (_cache.length > maxCachedPages) {
      _cache.remove(_cache.keys.first);
    }
    return data;
  }

  Future<void> close() async {
    _cache.clear();
    await _raf?.close();
    _raf = null;
  }
}

enum _PieceSource { original, addBuffer }

class _Piece {
  const _Piece({
    required this.source,
    required this.start,
    required this.length,
  });

  final _PieceSource source;
  final int start;
  final int length;

  bool get isModified => source == _PieceSource.addBuffer;
}

class _HistoryEntry {
  const _HistoryEntry({
    required this.pieces,
    required this.length,
    required this.cursorOffset,
  });

  final List<_Piece> pieces;
  final int length;
  final int cursorOffset;
}

/// Result of reading a slice from [BinaryDocument], including per-byte
/// modification flags for Stirling-style highlighting.
class BinarySlice {
  const BinarySlice({
    required this.bytes,
    required this.modifiedFlags,
  });

  final Uint8List bytes;
  final List<bool> modifiedFlags;
}

/// Piece-table based binary document supporting instant opening of huge files,
/// O(pieces) overwrite/insert/delete, modified-byte tracking, and full Undo/Redo.
class BinaryDocument {
  BinaryDocument._(
    this._filePath,
    this._name,
    this._fileSource,
    this._memoryOriginal,
  ) {
    final initialLen = _fileSource?.length ?? _memoryOriginal?.length ?? 0;
    _length = initialLen;
    if (initialLen > 0) {
      _pieces = [
        _Piece(source: _PieceSource.original, start: 0, length: initialLen),
      ];
    } else {
      _pieces = [];
    }
  }

  String? _filePath;
  String _name;
  PagedFileSource? _fileSource;
  Uint8List? _memoryOriginal;

  final BytesBuilder _addBuffer = BytesBuilder(copy: false);
  Uint8List _addBufferCache = Uint8List(0);
  int _addBufferSyncedLen = 0;

  late List<_Piece> _pieces;
  int _length = 0;

  final List<_HistoryEntry> _undoStack = [];
  final List<_HistoryEntry> _redoStack = [];
  int _savedRevision = 0;
  int _currentRevision = 0;
  int _version = 0;

  String? get filePath => _filePath;
  String get name => _name;
  int get length => _length;
  bool get isDirty => _currentRevision != _savedRevision;
  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;
  int get version => _version;

  static Future<BinaryDocument> openFile(String path) async {
    final source = await PagedFileSource.open(path);
    final name = path.split(RegExp(r'[/\\]')).last;
    return BinaryDocument._(path, name, source, null);
  }

  static BinaryDocument fromBytes(Uint8List bytes, {String name = 'Untitled.bin'}) {
    return BinaryDocument._(null, name, null, Uint8List.fromList(bytes));
  }

  static BinaryDocument empty({String name = 'Untitled.bin'}) {
    return BinaryDocument._(null, name, null, Uint8List(0));
  }

  Uint8List _getAddBufferView() {
    if (_addBufferSyncedLen != _addBuffer.length) {
      _addBufferCache = _addBuffer.toBytes();
      _addBufferSyncedLen = _addBufferCache.length;
    }
    return _addBufferCache;
  }

  int _appendToAddBuffer(Uint8List data) {
    final start = _addBuffer.length;
    _addBuffer.add(data);
    return start;
  }

  /// Reads up to [count] bytes starting at [offset].
  Uint8List readBytes(int offset, int count) {
    if (count <= 0 || offset < 0 || offset >= _length) return Uint8List(0);
    final clamped = math.min(count, _length - offset);
    final out = Uint8List(clamped);
    int written = 0;
    int docPos = 0;
    final addView = _getAddBufferView();

    for (final piece in _pieces) {
      final pieceEnd = docPos + piece.length;
      if (pieceEnd <= offset) {
        docPos = pieceEnd;
        continue;
      }
      if (docPos >= offset + clamped) break;

      final localStart = math.max(0, offset - docPos);
      final localEnd = math.min(piece.length, offset + clamped - docPos);
      final take = localEnd - localStart;

      if (piece.source == _PieceSource.addBuffer) {
        out.setRange(written, written + take, addView, piece.start + localStart);
      } else {
        final chunk = _readOriginal(piece.start + localStart, take);
        out.setRange(written, written + take, chunk);
      }

      written += take;
      docPos = pieceEnd;
    }

    return written == clamped ? out : out.sublist(0, written);
  }

  /// Reads bytes and per-byte modified flags for rendering.
  BinarySlice readSlice(int offset, int count) {
    if (count <= 0 || offset < 0 || offset >= _length) {
      return BinarySlice(bytes: Uint8List(0), modifiedFlags: const []);
    }
    final clamped = math.min(count, _length - offset);
    final out = Uint8List(clamped);
    final flags = List<bool>.filled(clamped, false);
    int written = 0;
    int docPos = 0;
    final addView = _getAddBufferView();

    for (final piece in _pieces) {
      final pieceEnd = docPos + piece.length;
      if (pieceEnd <= offset) {
        docPos = pieceEnd;
        continue;
      }
      if (docPos >= offset + clamped) break;

      final localStart = math.max(0, offset - docPos);
      final localEnd = math.min(piece.length, offset + clamped - docPos);
      final take = localEnd - localStart;

      if (piece.source == _PieceSource.addBuffer) {
        out.setRange(written, written + take, addView, piece.start + localStart);
        flags.fillRange(written, written + take, true);
      } else {
        final chunk = _readOriginal(piece.start + localStart, take);
        out.setRange(written, written + take, chunk);
      }

      written += take;
      docPos = pieceEnd;
    }

    return BinarySlice(bytes: out, modifiedFlags: flags);
  }

  int? byteAt(int offset) {
    if (offset < 0 || offset >= _length) return null;
    final b = readBytes(offset, 1);
    return b.isEmpty ? null : b[0];
  }

  Uint8List _readOriginal(int start, int length) {
    final fs = _fileSource;
    if (fs != null) {
      return fs.readSync(start, length);
    }
    final mem = _memoryOriginal;
    if (mem != null) {
      return Uint8List.sublistView(mem, start, start + length);
    }
    return Uint8List(0);
  }

  void _pushUndo(int cursorOffset) {
    _undoStack.add(_HistoryEntry(
      pieces: List<_Piece>.of(_pieces),
      length: _length,
      cursorOffset: cursorOffset,
    ));
    if (_undoStack.length > 500) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
    _currentRevision++;
    _version++;
  }

  /// Overwrites bytes starting at [offset]. Extends the document if [offset + data.length > length].
  void overwriteBytes(int offset, Uint8List data, {int? cursorOffset}) {
    if (data.isEmpty) return;
    if (offset < 0 || offset > _length) {
      throw RangeError.range(offset, 0, _length, 'offset');
    }
    _pushUndo(cursorOffset ?? offset);
    final deleteLen = math.min(data.length, _length - offset);
    _replaceRangeInternal(offset, deleteLen, data);
  }

  /// Overwrites a single byte at [offset] (appends if offset == length).
  void overwriteByte(int offset, int value, {int? cursorOffset}) {
    overwriteBytes(offset, Uint8List.fromList([value & 0xFF]), cursorOffset: cursorOffset);
  }

  /// Inserts [data] at [offset].
  void insertBytes(int offset, Uint8List data, {int? cursorOffset}) {
    if (data.isEmpty) return;
    if (offset < 0 || offset > _length) {
      throw RangeError.range(offset, 0, _length, 'offset');
    }
    _pushUndo(cursorOffset ?? offset);
    _replaceRangeInternal(offset, 0, data);
  }

  /// Deletes [count] bytes starting at [offset].
  void deleteBytes(int offset, int count, {int? cursorOffset}) {
    if (count <= 0 || offset < 0 || offset >= _length) return;
    final clamped = math.min(count, _length - offset);
    _pushUndo(cursorOffset ?? offset);
    _replaceRangeInternal(offset, clamped, Uint8List(0));
  }

  /// Replaces [deleteLength] bytes at [offset] with [replacement] in a single undoable step.
  void replaceRange(int offset, int deleteLength, Uint8List replacement, {int? cursorOffset}) {
    if (offset < 0 || offset > _length) {
      throw RangeError.range(offset, 0, _length, 'offset');
    }
    final clampedDelete = math.min(deleteLength, _length - offset);
    if (clampedDelete == 0 && replacement.isEmpty) return;
    _pushUndo(cursorOffset ?? offset);
    _replaceRangeInternal(offset, clampedDelete, replacement);
  }

  /// Applies multiple non-overlapping replacements sorted in ascending order of offset
  /// as a single undoable transaction (used by Replace All).
  void replaceMultiple(List<({int offset, int deleteLength, Uint8List replacement})> edits, {int? cursorOffset}) {
    if (edits.isEmpty) return;
    _pushUndo(cursorOffset ?? edits.first.offset);
    // Apply from back to front so earlier offsets remain valid.
    for (int i = edits.length - 1; i >= 0; i--) {
      final e = edits[i];
      _replaceRangeInternal(e.offset, e.deleteLength, e.replacement);
    }
  }

  void _replaceRangeInternal(int offset, int deleteLength, Uint8List insertData) {
    final newPieces = <_Piece>[];
    final deleteEnd = offset + deleteLength;
    int docPos = 0;
    bool inserted = false;

    void emitInsert() {
      if (!inserted && insertData.isNotEmpty) {
        final addStart = _appendToAddBuffer(insertData);
        newPieces.add(_Piece(
          source: _PieceSource.addBuffer,
          start: addStart,
          length: insertData.length,
        ));
      }
      inserted = true;
    }

    for (final piece in _pieces) {
      final pieceEnd = docPos + piece.length;

      if (pieceEnd <= offset) {
        newPieces.add(piece);
      } else if (docPos >= deleteEnd) {
        emitInsert();
        newPieces.add(piece);
      } else {
        // Piece overlaps [offset, deleteEnd)
        if (docPos < offset) {
          final leftLen = offset - docPos;
          newPieces.add(_Piece(
            source: piece.source,
            start: piece.start,
            length: leftLen,
          ));
        }
        emitInsert();
        if (pieceEnd > deleteEnd) {
          final cutRight = deleteEnd - docPos;
          newPieces.add(_Piece(
            source: piece.source,
            start: piece.start + cutRight,
            length: piece.length - cutRight,
          ));
        }
      }
      docPos = pieceEnd;
    }

    emitInsert();
    _pieces = _coalescePieces(newPieces);
    _length = _length - deleteLength + insertData.length;
  }

  List<_Piece> _coalescePieces(List<_Piece> pieces) {
    if (pieces.length <= 1) return pieces;
    final result = <_Piece>[pieces.first];
    for (int i = 1; i < pieces.length; i++) {
      final prev = result.last;
      final curr = pieces[i];
      if (prev.source == curr.source && prev.start + prev.length == curr.start) {
        result[result.length - 1] = _Piece(
          source: prev.source,
          start: prev.start,
          length: prev.length + curr.length,
        );
      } else {
        result.add(curr);
      }
    }
    return result;
  }

  /// Undoes the last edit and returns the cursor offset to restore, or null if nothing to undo.
  int? undo(int currentCursorOffset) {
    if (_undoStack.isEmpty) return null;
    _redoStack.add(_HistoryEntry(
      pieces: List<_Piece>.of(_pieces),
      length: _length,
      cursorOffset: currentCursorOffset,
    ));
    final prev = _undoStack.removeLast();
    _pieces = prev.pieces;
    _length = prev.length;
    _currentRevision--;
    _version++;
    return prev.cursorOffset;
  }

  /// Redoes the last undone edit and returns the cursor offset to restore, or null if nothing to redo.
  int? redo(int currentCursorOffset) {
    if (_redoStack.isEmpty) return null;
    _undoStack.add(_HistoryEntry(
      pieces: List<_Piece>.of(_pieces),
      length: _length,
      cursorOffset: currentCursorOffset,
    ));
    final next = _redoStack.removeLast();
    _pieces = next.pieces;
    _length = next.length;
    _currentRevision++;
    _version++;
    return next.cursorOffset;
  }

  /// Saves the document to [targetPath] (or its existing [filePath]) safely via a temp file,
  /// streaming in chunks so huge files never blow up memory.
  Future<void> save({String? targetPath}) async {
    final destPath = targetPath ?? _filePath;
    if (destPath == null) {
      throw StateError('No target path specified for save');
    }

    final tmpPath = '$destPath.hexel.tmp';
    final tmpFile = File(tmpPath);
    final sink = tmpFile.openWrite();
    try {
      const chunkSize = 262144; // 256 KB
      int offset = 0;
      while (offset < _length) {
        final chunk = readBytes(offset, chunkSize);
        if (chunk.isEmpty) break;
        sink.add(chunk);
        offset += chunk.length;
      }
      await sink.flush();
      await sink.close();
    } catch (e) {
      await sink.close();
      if (await tmpFile.exists()) {
        await tmpFile.delete();
      }
      rethrow;
    }

    // Close existing file handle before replacing (critical on Windows!).
    await _fileSource?.close();
    _fileSource = null;

    final destFile = File(destPath);
    if (await destFile.exists()) {
      await destFile.delete();
    }
    await tmpFile.rename(destPath);

    _filePath = destPath;
    _name = destPath.split(RegExp(r'[/\\]')).last;
    _memoryOriginal = null;
    _fileSource = await PagedFileSource.open(destPath);

    // Reset piece table to clean original file state.
    _addBuffer.clear();
    _addBufferCache = Uint8List(0);
    _addBufferSyncedLen = 0;
    _pieces = _length > 0
        ? [_Piece(source: _PieceSource.original, start: 0, length: _length)]
        : [];
    _undoStack.clear();
    _redoStack.clear();
    _savedRevision = _currentRevision;
    _version++;
  }

  Future<void> dispose() async {
    await _fileSource?.close();
    _fileSource = null;
  }
}
