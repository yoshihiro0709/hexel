import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/binary_document.dart';
import '../core/encoding.dart';

enum EditorPane { hex, text }

/// State controller for a single binary document tab/editor view.
class HexEditorController extends ChangeNotifier {
  HexEditorController(this.document);

  final BinaryDocument document;

  int _cursorOffset = 0;
  int? _selectionAnchor;
  bool _lowNibble = false;
  EditorPane _activePane = EditorPane.hex;
  bool _insertMode = false;

  // Active search highlights
  List<int> _searchMatches = const [];
  int _searchPatternLength = 0;
  int _activeMatchIndex = -1;

  int get cursorOffset => _cursorOffset;
  int? get selectionAnchor => _selectionAnchor;
  bool get lowNibble => _lowNibble;
  EditorPane get activePane => _activePane;
  bool get insertMode => _insertMode;

  List<int> get searchMatches => _searchMatches;
  int get searchPatternLength => _searchPatternLength;
  int get activeMatchIndex => _activeMatchIndex;

  bool get hasSelection =>
      _selectionAnchor != null && _selectionAnchor != _cursorOffset && document.length > 0;

  /// Inclusive start of selection.
  int get selectionStart {
    if (_selectionAnchor == null) return _cursorOffset;
    return math.min(_selectionAnchor!, _cursorOffset);
  }

  /// Inclusive end of selection.
  int get selectionEnd {
    if (_selectionAnchor == null) return _cursorOffset;
    return math.max(_selectionAnchor!, _cursorOffset);
  }

  int get selectionLength {
    if (document.length == 0) return 0;
    if (_selectionAnchor == null) return 0;
    final start = selectionStart.clamp(0, document.length - 1);
    final end = selectionEnd.clamp(0, document.length - 1);
    return (end - start) + 1;
  }

  void setActivePane(EditorPane pane) {
    if (_activePane == pane) return;
    _activePane = pane;
    _lowNibble = false;
    notifyListeners();
  }

  void togglePane() {
    setActivePane(_activePane == EditorPane.hex ? EditorPane.text : EditorPane.hex);
  }

  void toggleInsertMode() {
    _insertMode = !_insertMode;
    _lowNibble = false;
    notifyListeners();
  }

  void setCursor(int offset, {bool extendSelection = false, EditorPane? pane}) {
    final clamped = document.length == 0 ? 0 : offset.clamp(0, document.length);

    if (pane != null) {
      _activePane = pane;
    }

    if (extendSelection) {
      _selectionAnchor ??= _cursorOffset;
    } else {
      _selectionAnchor = null;
    }

    _cursorOffset = clamped;
    _lowNibble = false;
    notifyListeners();
  }

  void selectRange(int start, int length) {
    if (document.length == 0 || length <= 0) {
      setCursor(start);
      return;
    }
    final clampedStart = start.clamp(0, document.length - 1);
    final clampedEnd = (clampedStart + length - 1).clamp(0, document.length - 1);
    _selectionAnchor = clampedStart;
    _cursorOffset = clampedEnd;
    _lowNibble = false;
    notifyListeners();
  }

  void clearSelection() {
    if (_selectionAnchor != null) {
      _selectionAnchor = null;
      notifyListeners();
    }
  }

  /// Handles typing a single hex digit (0..15) in the hex pane.
  void inputHexNibble(int nibble) {
    final val = nibble & 0x0F;

    if (hasSelection) {
      final start = selectionStart;
      final len = selectionLength;
      if (_insertMode) {
        document.replaceRange(start, len, Uint8List.fromList([val << 4]), cursorOffset: start);
        _cursorOffset = start;
        _lowNibble = true;
        _selectionAnchor = null;
        _invalidateSearchMatches();
        notifyListeners();
        return;
      } else {
        _cursorOffset = start;
        _selectionAnchor = null;
      }
    }

    if (_insertMode && !_lowNibble) {
      document.insertBytes(_cursorOffset, Uint8List.fromList([val << 4]),
          cursorOffset: _cursorOffset);
      _lowNibble = true;
    } else if (!_lowNibble) {
      final existing = document.byteAt(_cursorOffset) ?? 0;
      final updated = (val << 4) | (existing & 0x0F);
      document.overwriteByte(_cursorOffset, updated, cursorOffset: _cursorOffset);
      _lowNibble = true;
    } else {
      final existing = document.byteAt(_cursorOffset) ?? 0;
      final updated = (existing & 0xF0) | val;
      document.overwriteByte(_cursorOffset, updated, cursorOffset: _cursorOffset);
      _lowNibble = false;
      _cursorOffset = math.min(_cursorOffset + 1, document.length);
    }

    _invalidateSearchMatches();
    notifyListeners();
  }

  /// Handles typing a character in the text pane.
  void inputTextChar(String char, TextEncoding encoding) {
    if (char.isEmpty) return;
    final bytes = BinaryTextCodec.encode(char, encoding);
    if (bytes.isEmpty) return;

    if (hasSelection) {
      final start = selectionStart;
      final len = selectionLength;
      document.replaceRange(start, len, bytes, cursorOffset: start);
      _cursorOffset = math.min(start + bytes.length, document.length);
      _selectionAnchor = null;
    } else if (_insertMode) {
      document.insertBytes(_cursorOffset, bytes, cursorOffset: _cursorOffset);
      _cursorOffset = math.min(_cursorOffset + bytes.length, document.length);
    } else {
      document.overwriteBytes(_cursorOffset, bytes, cursorOffset: _cursorOffset);
      _cursorOffset = math.min(_cursorOffset + bytes.length, document.length);
    }
    _lowNibble = false;
    _invalidateSearchMatches();
    notifyListeners();
  }

  /// Deletes selected bytes or the byte at/before the cursor.
  void delete({required bool backspace}) {
    if (document.length == 0) return;

    if (hasSelection) {
      final start = selectionStart;
      final len = selectionLength;
      document.deleteBytes(start, len, cursorOffset: start);
      _selectionAnchor = null;
      _cursorOffset = document.length == 0 ? 0 : start.clamp(0, document.length - 1);
      _lowNibble = false;
      _invalidateSearchMatches();
      notifyListeners();
      return;
    }

    if (_insertMode) {
      if (backspace) {
        if (_cursorOffset > 0) {
          document.deleteBytes(_cursorOffset - 1, 1, cursorOffset: _cursorOffset);
          _cursorOffset--;
        }
      } else {
        if (_cursorOffset < document.length) {
          document.deleteBytes(_cursorOffset, 1, cursorOffset: _cursorOffset);
          _cursorOffset = document.length == 0 ? 0 : _cursorOffset.clamp(0, document.length);
        }
      }
    } else {
      // Overwrite mode: Backspace moves back and zeroes; Delete zeroes current byte (Stirling-like safe behavior).
      if (backspace) {
        if (_lowNibble) {
          _lowNibble = false;
        } else if (_cursorOffset > 0) {
          _cursorOffset--;
          document.overwriteByte(_cursorOffset, 0x00, cursorOffset: _cursorOffset);
        }
      } else if (_cursorOffset < document.length) {
        document.overwriteByte(_cursorOffset, 0x00, cursorOffset: _cursorOffset);
      }
    }

    _invalidateSearchMatches();
    notifyListeners();
  }

  /// Pastes bytes at cursor (replacing selection if any).
  void pasteBytes(Uint8List bytes) {
    if (bytes.isEmpty) return;
    if (hasSelection) {
      final start = selectionStart;
      final len = selectionLength;
      document.replaceRange(start, len, bytes, cursorOffset: start);
      _cursorOffset = math.min(start + bytes.length, document.length);
      _selectionAnchor = null;
    } else if (_insertMode) {
      document.insertBytes(_cursorOffset, bytes, cursorOffset: _cursorOffset);
      _cursorOffset = math.min(_cursorOffset + bytes.length, document.length);
    } else {
      document.overwriteBytes(_cursorOffset, bytes, cursorOffset: _cursorOffset);
      _cursorOffset = math.min(_cursorOffset + bytes.length, document.length);
    }
    _lowNibble = false;
    _invalidateSearchMatches();
    notifyListeners();
  }

  /// Returns selected bytes (or single byte at cursor) formatted as spaced hex string.
  String copyHexString() {
    if (document.length == 0) return '';
    final start = hasSelection ? selectionStart : _cursorOffset;
    final len = hasSelection ? selectionLength : 1;
    final bytes = document.readBytes(start, len);
    return bytes.map((b) => b.toRadixString(16).toUpperCase().padLeft(2, '0')).join(' ');
  }

  void undo() {
    final restored = document.undo(_cursorOffset);
    if (restored != null) {
      _cursorOffset = document.length == 0 ? 0 : restored.clamp(0, document.length);
      _selectionAnchor = null;
      _lowNibble = false;
      _invalidateSearchMatches();
      notifyListeners();
    }
  }

  void redo() {
    final restored = document.redo(_cursorOffset);
    if (restored != null) {
      _cursorOffset = document.length == 0 ? 0 : restored.clamp(0, document.length);
      _selectionAnchor = null;
      _lowNibble = false;
      _invalidateSearchMatches();
      notifyListeners();
    }
  }

  void setSearchResults(List<int> matches, int patternLength, int activeIndex) {
    _searchMatches = matches;
    _searchPatternLength = patternLength;
    _activeMatchIndex = activeIndex;
    notifyListeners();
  }

  void clearSearchResults() {
    if (_searchMatches.isEmpty && _searchPatternLength == 0) return;
    _searchMatches = const [];
    _searchPatternLength = 0;
    _activeMatchIndex = -1;
    notifyListeners();
  }

  void _invalidateSearchMatches() {
    if (_searchMatches.isNotEmpty) {
      _searchMatches = const [];
      _searchPatternLength = 0;
      _activeMatchIndex = -1;
    }
  }

  /// Notify listeners after external mutations (e.g. save, replaceAll).
  void notifyExternalChange() {
    if (document.length == 0) {
      _cursorOffset = 0;
      _selectionAnchor = null;
    } else {
      _cursorOffset = _cursorOffset.clamp(0, document.length - 1);
      if (_selectionAnchor != null) {
        _selectionAnchor = _selectionAnchor!.clamp(0, document.length - 1);
      }
    }
    notifyListeners();
  }
}
