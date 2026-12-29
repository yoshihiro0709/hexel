import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/diff_engine.dart';
import '../core/encoding.dart';
import '../core/search_engine.dart';
import '../core/value_inspector.dart';
import '../theme/hexel_theme.dart';
import 'hex_editor_controller.dart';

enum AddressBase {
  hex('HEX'),
  dec('DEC');

  const AddressBase(this.label);
  final String label;
}

/// High-performance virtualized Hex + Text editor view rendered via [CustomPainter].
class HexEditorView extends StatefulWidget {
  const HexEditorView({
    super.key,
    required this.controller,
    required this.encoding,
    this.bytesPerRow = 16,
    this.addressBase = AddressBase.hex,
    this.scrollController,
    this.horizontalScrollController,
    this.lockHorizontalTrackpadScroll = false,
    this.diffResult,
    this.isLeftDiffPane = true,
    this.readOnly = false,
    this.onOpenFind,
    this.onOpenReplace,
    this.onOpenGoto,
    this.onSave,
    this.onDocumentEdited,
    this.onToggleAddressBase,
    this.onInspectValue,
  });

  final HexEditorController controller;
  final TextEncoding encoding;
  final int bytesPerRow;
  final AddressBase addressBase;
  final ScrollController? scrollController;
  final ScrollController? horizontalScrollController;
  final bool lockHorizontalTrackpadScroll;
  final DiffResult? diffResult;
  final bool isLeftDiffPane;
  final bool readOnly;
  final VoidCallback? onOpenFind;
  final VoidCallback? onOpenReplace;
  final VoidCallback? onOpenGoto;
  final VoidCallback? onSave;
  final VoidCallback? onDocumentEdited;
  final VoidCallback? onToggleAddressBase;
  final ValueChanged<InspectorConfig>? onInspectValue;

  @override
  State<HexEditorView> createState() => HexEditorViewState();
}

class HexEditorViewState extends State<HexEditorView> with TextInputClient {
  late ScrollController _scrollController;
  late ScrollController _hScrollController;
  bool _ownsScrollController = false;
  bool _ownsHScrollController = false;
  final FocusNode _focusNode = FocusNode(debugLabel: 'HexEditorView');
  final GlobalKey _paintAreaKey = GlobalKey();
  final MenuController _contextMenuController = MenuController();

  TextInputConnection? _textInputConnection;
  TextEditingValue _currentEditingValue = TextEditingValue.empty;
  String _imeComposingText = '';

  static const double _rowHeight = 23.0;
  static const double _headerHeight = 28.0;
  static const double _fontSize = 13.5;

  double _charWidth = 8.2;
  int _lastCursorForScroll = -1;
  bool _isDragging = false;
  EditorPane _dragPane = EditorPane.hex;

  @override
  void initState() {
    super.initState();
    if (widget.scrollController != null) {
      _scrollController = widget.scrollController!;
    } else {
      _scrollController = ScrollController();
      _ownsScrollController = true;
    }
    if (widget.horizontalScrollController != null) {
      _hScrollController = widget.horizontalScrollController!;
    } else {
      _hScrollController = ScrollController();
      _ownsHScrollController = true;
    }
    widget.controller.addListener(_onControllerChanged);
    _focusNode.addListener(_syncTextInputConnection);
    _measureCharWidth();
  }

  @override
  void didUpdateWidget(covariant HexEditorView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _lastCursorForScroll = -1;
    }
    if (oldWidget.scrollController != widget.scrollController) {
      if (_ownsScrollController) {
        _scrollController.dispose();
      }
      if (widget.scrollController != null) {
        _scrollController = widget.scrollController!;
        _ownsScrollController = false;
      } else {
        _scrollController = ScrollController();
        _ownsScrollController = true;
      }
    }
    if (oldWidget.horizontalScrollController != widget.horizontalScrollController) {
      if (_ownsHScrollController) {
        _hScrollController.dispose();
      }
      if (widget.horizontalScrollController != null) {
        _hScrollController = widget.horizontalScrollController!;
        _ownsHScrollController = false;
      } else {
        _hScrollController = ScrollController();
        _ownsHScrollController = true;
      }
    }
  }

  @override
  void dispose() {
    _closeTextInputConnection();
    _focusNode.removeListener(_syncTextInputConnection);
    widget.controller.removeListener(_onControllerChanged);
    if (_ownsScrollController) {
      _scrollController.dispose();
    }
    if (_ownsHScrollController) {
      _hScrollController.dispose();
    }
    _focusNode.dispose();
    super.dispose();
  }

  void _syncTextInputConnection() {
    final shouldAttach = _focusNode.hasFocus &&
        !widget.readOnly &&
        widget.controller.activePane == EditorPane.text;

    if (shouldAttach) {
      if (_textInputConnection == null || !_textInputConnection!.attached) {
        _currentEditingValue = TextEditingValue.empty;
        _imeComposingText = '';
        _textInputConnection = TextInput.attach(
          this,
          const TextInputConfiguration(
            inputType: TextInputType.text,
            inputAction: TextInputAction.newline,
            autocorrect: false,
            enableSuggestions: true,
          ),
        );
        _textInputConnection!.setEditingState(_currentEditingValue);
        _textInputConnection!.show();
      }
      _updateImeCaretRect();
    } else {
      _closeTextInputConnection();
    }
  }

  void _closeTextInputConnection() {
    if (_textInputConnection != null) {
      if (_textInputConnection!.attached) {
        _textInputConnection!.close();
      }
      _textInputConnection = null;
    }
    if (_imeComposingText.isNotEmpty) {
      _imeComposingText = '';
      _currentEditingValue = TextEditingValue.empty;
      if (mounted) setState(() {});
    }
  }

  void _updateImeCaretRect() {
    final conn = _textInputConnection;
    if (conn == null || !conn.attached) return;
    final box = _paintAreaKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;

    final m = _computeMetrics();
    final scrollY = _scrollController.hasClients ? _scrollController.offset : 0.0;
    final scrollX = _hScrollController.hasClients ? _hScrollController.offset : 0.0;
    final row = widget.controller.cursorOffset ~/ widget.bytesPerRow;
    final col = widget.controller.cursorOffset % widget.bytesPerRow;
    final x = m.asciiByteX(col) - scrollX;
    final y = _headerHeight + row * _rowHeight - scrollY;

    conn.setEditableSizeAndTransform(box.size, box.getTransformTo(null));
    conn.setCaretRect(Rect.fromLTWH(x, y, m.charWidth, _rowHeight));
  }

  // --- TextInputClient implementation for native IME (Japanese/CJK) in Text pane ---

  @override
  TextEditingValue? get currentTextEditingValue => _currentEditingValue;

  @override
  AutofillScope? get currentAutofillScope => null;

  @override
  void updateEditingValue(TextEditingValue value) {
    _currentEditingValue = value;
    final isComposing = value.composing.isValid && !value.composing.isCollapsed;
    if (isComposing) {
      setState(() {
        _imeComposingText = value.text;
      });
      _updateImeCaretRect();
      return;
    }

    if (value.text.isNotEmpty) {
      final committed = value.text;
      _imeComposingText = '';
      _currentEditingValue = TextEditingValue.empty;
      _textInputConnection?.setEditingState(TextEditingValue.empty);

      widget.controller.inputTextChar(committed, widget.encoding);
      widget.onDocumentEdited?.call();
      _updateImeCaretRect();
      setState(() {});
    } else if (_imeComposingText.isNotEmpty) {
      setState(() {
        _imeComposingText = '';
      });
    }
  }

  @override
  void performAction(TextInputAction action) {
    // No-op: Enter confirms IME composition via updateEditingValue.
  }

  @override
  void updateFloatingCursor(RawFloatingCursorPoint point) {}

  @override
  void showAutocorrectionPromptRect(int start, int end) {}

  @override
  void connectionClosed() {
    _textInputConnection = null;
    if (_imeComposingText.isNotEmpty && mounted) {
      setState(() => _imeComposingText = '');
    }
  }

  @override
  void performPrivateCommand(String action, Map<String, dynamic> data) {}

  @override
  void insertContent(KeyboardInsertedContent content) {}

  @override
  void showToolbar() {}

  @override
  void didChangeInputControl(TextInputControl? oldControl, TextInputControl? newControl) {}

  @override
  void performSelector(String selectorName) {}

  @override
  void insertTextPlaceholder(Size size) {}

  @override
  void removeTextPlaceholder() {}

  void _measureCharWidth() {
    final painter = TextPainter(
      text: TextSpan(
        text: '0',
        style: TextStyle(
          fontFamily: HexelTheme.monoFontFamily,
          fontFamilyFallback: HexelTheme.monoFontFallback,
          fontSize: _fontSize,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    _charWidth = painter.width;
  }

  void _onControllerChanged() {
    if (!mounted) return;
    if (widget.controller.cursorOffset != _lastCursorForScroll) {
      _lastCursorForScroll = widget.controller.cursorOffset;
      _ensureCursorVisible();
    }
    _syncTextInputConnection();
    setState(() {});
  }

  int get _displayLength {
    final docLen = widget.controller.document.length;
    if (widget.diffResult != null) {
      return math.max(docLen, widget.diffResult!.maxLength);
    }
    return docLen;
  }

  int get _totalRows {
    final len = _displayLength;
    if (len == 0) return 1;
    return (len + widget.bytesPerRow - 1) ~/ widget.bytesPerRow + 1;
  }

  double get _totalContentHeight => _totalRows * _rowHeight;

  int get _addressDigits {
    final len = _displayLength;
    if (widget.addressBase == AddressBase.dec) {
      return math.max(8, len.toString().length);
    }
    if (len > 0xFFFFFFFF) return 12;
    return 8;
  }

  _HexLayoutMetrics _computeMetrics() {
    final padX = 12.0;
    final addrWidth = _addressDigits * _charWidth + 16.0;
    final hexStartX = padX + addrWidth + 12.0;
    final byteCellWidth = _charWidth * 3.0; // "XX "
    final groupGap = _charWidth * 1.1; // extra gap every 8 bytes
    final numGroups = (widget.bytesPerRow - 1) ~/ 8;
    final hexWidth = widget.bytesPerRow * byteCellWidth + numGroups * groupGap;
    final asciiStartX = hexStartX + hexWidth + 18.0;
    final asciiWidth = widget.bytesPerRow * _charWidth + 16.0;
    final totalWidth = asciiStartX + asciiWidth + 16.0;

    return _HexLayoutMetrics(
      padX: padX,
      addrWidth: addrWidth,
      hexStartX: hexStartX,
      byteCellWidth: byteCellWidth,
      groupGap: groupGap,
      asciiStartX: asciiStartX,
      charWidth: _charWidth,
      rowHeight: _rowHeight,
      bytesPerRow: widget.bytesPerRow,
      addressDigits: _addressDigits,
      totalWidth: totalWidth,
    );
  }

  void scrollToOffset(int offset) {
    if (!_scrollController.hasClients) return;
    final row = offset ~/ widget.bytesPerRow;
    final targetY = (row * _rowHeight) - (_scrollController.position.viewportDimension * 0.35);
    final clamped = targetY.clamp(0.0, _scrollController.position.maxScrollExtent);
    _scrollController.jumpTo(clamped);
  }

  void _ensureCursorVisible() {
    if (!_scrollController.hasClients) return;
    final row = widget.controller.cursorOffset ~/ widget.bytesPerRow;
    final rowTop = row * _rowHeight;
    final rowBottom = rowTop + _rowHeight;
    final current = _scrollController.offset;
    final viewport = _scrollController.position.viewportDimension;

    if (rowTop < current) {
      _scrollController.jumpTo(rowTop.clamp(0.0, _scrollController.position.maxScrollExtent));
    } else if (rowBottom > current + viewport) {
      _scrollController
          .jumpTo((rowBottom - viewport).clamp(0.0, _scrollController.position.maxScrollExtent));
    }
  }

  void requestFocus() {
    _focusNode.requestFocus();
  }

  ({int offset, EditorPane pane})? _hitTest(Offset localPos, _HexLayoutMetrics m) {
    if (localPos.dy < _headerHeight) return null;
    final scrollY = _scrollController.hasClients ? _scrollController.offset : 0.0;
    final scrollX = _hScrollController.hasClients ? _hScrollController.offset : 0.0;
    final contentX = localPos.dx + scrollX;
    final row = ((localPos.dy - _headerHeight + scrollY) / _rowHeight).floor();
    if (row < 0) return null;

    int col = 0;
    EditorPane pane = EditorPane.hex;

    if (contentX >= m.asciiStartX - 6) {
      pane = EditorPane.text;
      col = ((contentX - m.asciiStartX) / m.charWidth).floor();
    } else {
      pane = EditorPane.hex;
      double relX = contentX - m.hexStartX;
      if (relX < 0) {
        col = 0;
      } else {
        // Account for 8-byte group gaps
        int bestCol = 0;
        double bestDist = double.infinity;
        for (int c = 0; c < widget.bytesPerRow; c++) {
          final cx = m.hexByteX(c) + m.charWidth;
          final dist = (contentX - cx).abs();
          if (dist < bestDist) {
            bestDist = dist;
            bestCol = c;
          }
        }
        col = bestCol;
      }
    }

    col = col.clamp(0, widget.bytesPerRow - 1);
    final rawOffset = row * widget.bytesPerRow + col;
    final docLen = widget.controller.document.length;
    if (docLen == 0) return (offset: 0, pane: pane);
    return (offset: rawOffset.clamp(0, docLen), pane: pane);
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }

    // While OS IME is actively composing (e.g. Japanese Kanji conversion),
    // let the IME handle Space/Enter/Arrow/Backspace/Escape.
    if (_imeComposingText.isNotEmpty) {
      return KeyEventResult.ignored;
    }

    final key = event.logicalKey;
    final isCtrlOrCmd =
        HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isMetaPressed;
    final isShift = HardwareKeyboard.instance.isShiftPressed;
    final ctrl = widget.controller;
    final bpr = widget.bytesPerRow;

    // Global shortcuts
    if (isCtrlOrCmd) {
      if (key == LogicalKeyboardKey.keyF) {
        widget.onOpenFind?.call();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyH) {
        widget.onOpenReplace?.call();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyG) {
        widget.onOpenGoto?.call();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyS) {
        widget.onSave?.call();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyZ) {
        if (!widget.readOnly) {
          if (isShift) {
            ctrl.redo();
          } else {
            ctrl.undo();
          }
          widget.onDocumentEdited?.call();
        }
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyY) {
        if (!widget.readOnly) {
          ctrl.redo();
          widget.onDocumentEdited?.call();
        }
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyC) {
        final hex = ctrl.copyHexString();
        if (hex.isNotEmpty) {
          Clipboard.setData(ClipboardData(text: hex));
        }
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyV) {
        if (!widget.readOnly) {
          _pasteFromClipboard();
        }
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.home) {
        ctrl.setCursor(0, extendSelection: isShift);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.end) {
        ctrl.setCursor(math.max(0, ctrl.document.length - 1), extendSelection: isShift);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    // Navigation keys
    if (key == LogicalKeyboardKey.arrowRight) {
      ctrl.setCursor(ctrl.cursorOffset + 1, extendSelection: isShift);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      ctrl.setCursor(ctrl.cursorOffset - 1, extendSelection: isShift);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      ctrl.setCursor(ctrl.cursorOffset + bpr, extendSelection: isShift);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      ctrl.setCursor(ctrl.cursorOffset - bpr, extendSelection: isShift);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageDown) {
      final visibleRows = _scrollController.hasClients
          ? math.max(1, (_scrollController.position.viewportDimension / _rowHeight).floor() - 1)
          : 20;
      ctrl.setCursor(ctrl.cursorOffset + visibleRows * bpr, extendSelection: isShift);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageUp) {
      final visibleRows = _scrollController.hasClients
          ? math.max(1, (_scrollController.position.viewportDimension / _rowHeight).floor() - 1)
          : 20;
      ctrl.setCursor(ctrl.cursorOffset - visibleRows * bpr, extendSelection: isShift);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.home) {
      final rowStart = (ctrl.cursorOffset ~/ bpr) * bpr;
      ctrl.setCursor(rowStart, extendSelection: isShift);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.end) {
      final rowEnd = ((ctrl.cursorOffset ~/ bpr) + 1) * bpr - 1;
      ctrl.setCursor(rowEnd, extendSelection: isShift);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.tab) {
      ctrl.togglePane();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.insert) {
      ctrl.toggleInsertMode();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      ctrl.clearSelection();
      return KeyEventResult.handled;
    }

    if (widget.readOnly) return KeyEventResult.ignored;

    if (key == LogicalKeyboardKey.backspace) {
      ctrl.delete(backspace: true);
      widget.onDocumentEdited?.call();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.delete) {
      ctrl.delete(backspace: false);
      widget.onDocumentEdited?.call();
      return KeyEventResult.handled;
    }

    // Character input
    final char = event.character;
    if (char != null && char.isNotEmpty) {
      if (ctrl.activePane == EditorPane.hex) {
        final nibble = _parseHexNibble(char);
        if (nibble != null) {
          ctrl.inputHexNibble(nibble);
          widget.onDocumentEdited?.call();
          return KeyEventResult.handled;
        }
      } else {
        // When TextInputConnection is attached, let IME / TextInputClient handle text input
        // so Japanese/CJK composition works cleanly without double-typing.
        if (_textInputConnection != null && _textInputConnection!.attached) {
          return KeyEventResult.ignored;
        }
        final code = char.codeUnitAt(0);
        if (code >= 0x20 && code != 0x7F) {
          ctrl.inputTextChar(char, widget.encoding);
          widget.onDocumentEdited?.call();
          return KeyEventResult.handled;
        }
      }
    }

    return KeyEventResult.ignored;
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null || text.isEmpty) return;

    if (widget.controller.activePane == EditorPane.hex) {
      try {
        final bytes = SearchQuery.parseHexBytes(text);
        widget.controller.pasteBytes(bytes);
        widget.onDocumentEdited?.call();
        return;
      } catch (_) {
        // Fallback to text encoding if clipboard isn't valid hex
      }
    }
    final bytes = BinaryTextCodec.encode(text, widget.encoding);
    widget.controller.pasteBytes(bytes);
    widget.onDocumentEdited?.call();
  }

  int? _parseHexNibble(String char) {
    if (char.length != 1) return null;
    final c = char.codeUnitAt(0);
    if (c >= 0x30 && c <= 0x39) return c - 0x30; // 0-9
    if (c >= 0x41 && c <= 0x46) return c - 0x41 + 10; // A-F
    if (c >= 0x61 && c <= 0x66) return c - 0x61 + 10; // a-f
    return null;
  }

  List<Widget> _buildContextMenuChildren() {
    SubmenuButton buildWidthMenu(InspectorEndian endian, InspectorBitWidth width) {
      final items = <Widget>[
        MenuItemButton(
          onPressed: () {
            widget.onInspectValue?.call(InspectorConfig(
              endian: endian,
              bitWidth: width,
              valueType: InspectorValueType.signed,
            ));
          },
          child: Text('符号あり (int${width.bits})'),
        ),
        MenuItemButton(
          onPressed: () {
            widget.onInspectValue?.call(InspectorConfig(
              endian: endian,
              bitWidth: width,
              valueType: InspectorValueType.unsigned,
            ));
          },
          child: Text('符号なし (uint${width.bits})'),
        ),
      ];
      if (width.supportsFloat) {
        items.add(
          MenuItemButton(
            onPressed: () {
              widget.onInspectValue?.call(InspectorConfig(
                endian: endian,
                bitWidth: width,
                valueType: InspectorValueType.float,
              ));
            },
            child: Text('浮動小数 (float${width.bits})'),
          ),
        );
      }
      return SubmenuButton(
        menuChildren: items,
        child: Text(width.label),
      );
    }

    SubmenuButton buildEndianMenu(InspectorEndian endian) {
      return SubmenuButton(
        menuChildren: [
          for (final w in InspectorBitWidth.values) buildWidthMenu(endian, w),
        ],
        child: Text('${endian.label} Endian'),
      );
    }

    return [
      if (widget.onInspectValue != null)
        SubmenuButton(
          leadingIcon: const Icon(Icons.calculate_outlined, size: 17),
          menuChildren: [
            buildEndianMenu(InspectorEndian.little),
            buildEndianMenu(InspectorEndian.big),
          ],
          child: const Text('10進数表示'),
        ),
      MenuItemButton(
        leadingIcon: const Icon(Icons.copy, size: 16),
        onPressed: () {
          final hex = widget.controller.copyHexString();
          if (hex.isNotEmpty) {
            Clipboard.setData(ClipboardData(text: hex));
          }
        },
        child: const Text('16進数をコピー'),
      ),
      if (widget.onOpenGoto != null)
        MenuItemButton(
          leadingIcon: const Icon(Icons.my_location, size: 16),
          onPressed: widget.onOpenGoto,
          child: const Text('アドレスへジャンプ...'),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<HexelColors>()!;
    final metrics = _computeMetrics();

    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: MenuAnchor(
        controller: _contextMenuController,
        menuChildren: _buildContextMenuChildren(),
        child: LayoutBuilder(
        builder: (context, constraints) {
          final viewportWidth = math.max(1.0, constraints.maxWidth - 14);
          final needsHScroll = metrics.totalWidth > viewportWidth;
          final bottomBarHeight = needsHScroll ? 14.0 : 0.0;
          final viewportHeight =
              math.max(1.0, constraints.maxHeight - _headerHeight - bottomBarHeight);
          final contentHeight = math.max(viewportHeight, _totalContentHeight);

          return Container(
            color: colors.editorBg,
            child: Stack(
              children: [
                // Main interactive painted area
                Positioned(
                  top: 0,
                  left: 0,
                  right: 14,
                  bottom: bottomBarHeight,
                  child: Listener(
                    onPointerSignal: (signal) {
                      if (signal is PointerScrollEvent) {
                        final isShift = HardwareKeyboard.instance.isShiftPressed;
                        final dy = isShift ? 0.0 : signal.scrollDelta.dy;
                        final dx = isShift ? signal.scrollDelta.dy : signal.scrollDelta.dx;
                        if (_scrollController.hasClients && dy != 0) {
                          final targetY = (_scrollController.offset + dy)
                              .clamp(0.0, _scrollController.position.maxScrollExtent);
                          _scrollController.jumpTo(targetY);
                        }
                        if (_hScrollController.hasClients && dx != 0) {
                          final targetX = (_hScrollController.offset + dx)
                              .clamp(0.0, _hScrollController.position.maxScrollExtent);
                          _hScrollController.jumpTo(targetX);
                        }
                      }
                    },
                    onPointerPanZoomUpdate: (event) {
                      // Handle macOS / Windows precision trackpad 2-finger scroll
                      final dx = event.panDelta.dx;
                      final dy = event.panDelta.dy;
                      final allowVertical = dy != 0 &&
                          (widget.lockHorizontalTrackpadScroll || dy.abs() >= dx.abs() * 0.6);
                      final allowHorizontal = !widget.lockHorizontalTrackpadScroll &&
                          dx != 0 &&
                          dx.abs() > dy.abs() * 1.5;

                      if (allowVertical && _scrollController.hasClients) {
                        final targetY = (_scrollController.offset - dy)
                            .clamp(0.0, _scrollController.position.maxScrollExtent);
                        _scrollController.jumpTo(targetY);
                      }
                      if (allowHorizontal && _hScrollController.hasClients) {
                        final targetX = (_hScrollController.offset - dx)
                            .clamp(0.0, _hScrollController.position.maxScrollExtent);
                        _hScrollController.jumpTo(targetX);
                      }
                    },
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      supportedDevices: const {
                        PointerDeviceKind.mouse,
                        PointerDeviceKind.touch,
                        PointerDeviceKind.stylus,
                        PointerDeviceKind.invertedStylus,
                      },
                      onSecondaryTapUp: (details) {
                        _focusNode.requestFocus();
                        final hit = _hitTest(details.localPosition, metrics);
                        if (hit != null) {
                          widget.controller.setCursor(hit.offset, pane: hit.pane);
                        }
                        _contextMenuController.open(position: details.localPosition);
                      },
                      onTapDown: (details) {
                        if (_contextMenuController.isOpen) {
                          _contextMenuController.close();
                        }
                        _focusNode.requestFocus();
                        // Clicking the Offset header toggles HEX / DEC address display
                        if (details.localPosition.dy < _headerHeight &&
                            details.localPosition.dx < metrics.hexStartX) {
                          widget.onToggleAddressBase?.call();
                          return;
                        }
                        final hit = _hitTest(details.localPosition, metrics);
                        if (hit != null) {
                          final isShift = HardwareKeyboard.instance.isShiftPressed;
                          widget.controller.setCursor(
                            hit.offset,
                            extendSelection: isShift,
                            pane: hit.pane,
                          );
                        }
                      },
                      onPanStart: (details) {
                        _focusNode.requestFocus();
                        final hit = _hitTest(details.localPosition, metrics);
                        if (hit != null) {
                          _isDragging = true;
                          _dragPane = hit.pane;
                          widget.controller.setCursor(hit.offset, pane: hit.pane);
                        }
                      },
                      onPanUpdate: (details) {
                        if (!_isDragging) return;
                        final hit = _hitTest(details.localPosition, metrics);
                        if (hit != null) {
                          widget.controller.setCursor(
                            hit.offset,
                            extendSelection: true,
                            pane: _dragPane,
                          );
                        }
                      },
                      onPanEnd: (_) => _isDragging = false,
                      child: AnimatedBuilder(
                        animation: Listenable.merge(
                          [_scrollController, _hScrollController, widget.controller],
                        ),
                        builder: (context, _) {
                          final scrollY =
                              _scrollController.hasClients ? _scrollController.offset : 0.0;
                          final scrollX =
                              _hScrollController.hasClients ? _hScrollController.offset : 0.0;
                          return ClipRect(
                            key: _paintAreaKey,
                            child: CustomPaint(
                              painter: _HexEditorPainter(
                                controller: widget.controller,
                                encoding: widget.encoding,
                                addressBase: widget.addressBase,
                                colors: colors,
                                metrics: metrics,
                                scrollY: scrollY,
                                scrollX: scrollX,
                                headerHeight: _headerHeight,
                                fontSize: _fontSize,
                                diffResult: widget.diffResult,
                                isLeftDiffPane: widget.isLeftDiffPane,
                                hasFocus: _focusNode.hasFocus,
                                documentVersion: widget.controller.document.version,
                                imeComposingText: _imeComposingText,
                              ),
                              size: Size(viewportWidth, constraints.maxHeight - bottomBarHeight),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),

                // Dedicated native virtual vertical scrollbar on the right edge
                Positioned(
                  top: _headerHeight,
                  right: 0,
                  bottom: bottomBarHeight,
                  width: 14,
                  child: Scrollbar(
                    controller: _scrollController,
                    thumbVisibility: true,
                    interactive: true,
                    child: SingleChildScrollView(
                      controller: _scrollController,
                      child: SizedBox(
                        width: 14,
                        height: contentHeight,
                      ),
                    ),
                  ),
                ),

                // Optional horizontal scrollbar when rows exceed viewport width (e.g. 24-32 B/row)
                if (needsHScroll)
                  Positioned(
                    left: 0,
                    right: 14,
                    bottom: 0,
                    height: 14,
                    child: Scrollbar(
                      controller: _hScrollController,
                      thumbVisibility: true,
                      interactive: true,
                      child: SingleChildScrollView(
                        controller: _hScrollController,
                        scrollDirection: Axis.horizontal,
                        child: SizedBox(
                          width: metrics.totalWidth,
                          height: 14,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
        ),
      ),
    );
  }
}

class _HexLayoutMetrics {
  const _HexLayoutMetrics({
    required this.padX,
    required this.addrWidth,
    required this.hexStartX,
    required this.byteCellWidth,
    required this.groupGap,
    required this.asciiStartX,
    required this.charWidth,
    required this.rowHeight,
    required this.bytesPerRow,
    required this.addressDigits,
    required this.totalWidth,
  });

  final double padX;
  final double addrWidth;
  final double hexStartX;
  final double byteCellWidth;
  final double groupGap;
  final double asciiStartX;
  final double charWidth;
  final double rowHeight;
  final int bytesPerRow;
  final int addressDigits;
  final double totalWidth;

  double hexByteX(int col) {
    final groupIndex = col ~/ 8;
    return hexStartX + col * byteCellWidth + groupIndex * groupGap;
  }

  double asciiByteX(int col) {
    return asciiStartX + col * charWidth;
  }
}

class _HexEditorPainter extends CustomPainter {
  _HexEditorPainter({
    required this.controller,
    required this.encoding,
    required this.addressBase,
    required this.colors,
    required this.metrics,
    required this.scrollY,
    required this.scrollX,
    required this.headerHeight,
    required this.fontSize,
    required this.diffResult,
    required this.isLeftDiffPane,
    required this.hasFocus,
    required this.documentVersion,
    required this.imeComposingText,
  });

  final HexEditorController controller;
  final TextEncoding encoding;
  final AddressBase addressBase;
  final HexelColors colors;
  final _HexLayoutMetrics metrics;
  final double scrollY;
  final double scrollX;
  final double headerHeight;
  final double fontSize;
  final DiffResult? diffResult;
  final bool isLeftDiffPane;
  final bool hasFocus;
  final int documentVersion;
  final String imeComposingText;

  static const _hexDigits = '0123456789ABCDEF';

  TextStyle _mono(Color color, {FontWeight weight = FontWeight.normal}) {
    return TextStyle(
      fontFamily: HexelTheme.monoFontFamily,
      fontFamilyFallback: HexelTheme.monoFontFallback,
      fontSize: fontSize,
      color: color,
      fontWeight: weight,
      height: 1.0,
    );
  }

  void _drawText(Canvas canvas, String text, Offset offset, TextStyle style) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    tp.paint(canvas, offset);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final m = metrics;
    final bpr = m.bytesPerRow;
    final doc = controller.document;

    canvas.save();
    canvas.translate(-scrollX, 0);

    // 1. Gutter & column dividers background
    canvas.drawRect(
      Rect.fromLTWH(0, headerHeight, m.hexStartX - 6, size.height - headerHeight),
      Paint()..color = colors.gutterBg,
    );

    final dividerPaint = Paint()
      ..color = colors.dividerColor
      ..strokeWidth = 1.0;

    canvas.drawLine(
      Offset(m.hexStartX - 6, headerHeight),
      Offset(m.hexStartX - 6, size.height),
      dividerPaint,
    );
    canvas.drawLine(
      Offset(m.asciiStartX - 9, headerHeight),
      Offset(m.asciiStartX - 9, size.height),
      dividerPaint,
    );

    // 2. Visible row range
    final firstRow = math.max(0, (scrollY / m.rowHeight).floor());
    final visibleRows = ((size.height - headerHeight) / m.rowHeight).ceil() + 1;
    final maxLen = diffResult != null
        ? math.max(doc.length, diffResult!.maxLength)
        : math.max(doc.length, controller.cursorOffset + 1);
    final lastRow = maxLen == 0 ? 0 : (maxLen - 1) ~/ bpr;
    final endRow = math.min(lastRow, firstRow + visibleRows);

    final cursorRow = controller.cursorOffset ~/ bpr;
    final hasSel = controller.hasSelection;
    final selStart = controller.selectionStart;
    final selEnd = controller.selectionEnd;

    final matches = controller.searchMatches;
    final patLen = controller.searchPatternLength;
    final activeMatchOffset =
        (controller.activeMatchIndex >= 0 && controller.activeMatchIndex < matches.length)
            ? matches[controller.activeMatchIndex]
            : -1;

    // Pre-slice visible search matches for fast lookup
    final visibleStartOffset = firstRow * bpr;
    final visibleEndOffset = (endRow + 1) * bpr;
    final visibleMatches = <int>[];
    if (matches.isNotEmpty && patLen > 0) {
      int lo = 0;
      int hi = matches.length;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (matches[mid] + patLen <= visibleStartOffset) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      for (int i = lo; i < matches.length && matches[i] < visibleEndOffset; i++) {
        visibleMatches.add(matches[i]);
      }
    }

    canvas.save();
    canvas.clipRect(
      Rect.fromLTWH(scrollX, headerHeight, size.width, size.height - headerHeight),
    );

    final textVerticalPad = (m.rowHeight - fontSize) / 2.0;

    for (int row = firstRow; row <= endRow; row++) {
      final y = headerHeight + row * m.rowHeight - scrollY;
      final rowOffset = row * bpr;

      // Active row subtle highlight
      if (row == cursorRow) {
        canvas.drawRect(
          Rect.fromLTWH(0, y, math.max(size.width + scrollX, m.totalWidth), m.rowHeight),
          Paint()..color = colors.activeRowBg,
        );
      }

      // Offset address (HEX or DEC)
      final addrStr = addressBase == AddressBase.hex
          ? rowOffset.toRadixString(16).toUpperCase().padLeft(m.addressDigits, '0')
          : rowOffset.toString().padLeft(m.addressDigits, '0');
      _drawText(
        canvas,
        addrStr,
        Offset(m.padX, y + textVerticalPad),
        _mono(colors.offsetText),
      );

      if (rowOffset < doc.length) {
        final slice = doc.readSlice(rowOffset, bpr);
        final bytes = slice.bytes;
        final modFlags = slice.modifiedFlags;

        // Draw cell backgrounds (diff, search, selection, cursor) & Hex bytes
        for (int col = 0; col < bytes.length; col++) {
          final byteOffset = rowOffset + col;
          final bx = m.hexByteX(col);
          final ax = m.asciiByteX(col);
          final hexRect = Rect.fromLTWH(bx - 2, y + 1, m.charWidth * 2 + 4, m.rowHeight - 2);
          final ascRect = Rect.fromLTWH(ax, y + 1, m.charWidth, m.rowHeight - 2);

          // Diff highlight
          if (diffResult != null) {
            final dk = diffResult!.kindAt(byteOffset);
            if (dk != null) {
              final diffColor = dk == DiffKind.modified
                  ? colors.diffModifiedBg
                  : colors.diffExtraBg;
              canvas.drawRect(hexRect, Paint()..color = diffColor);
              canvas.drawRect(ascRect, Paint()..color = diffColor);
            }
          }

          // Search match highlight
          if (visibleMatches.isNotEmpty) {
            for (final mo in visibleMatches) {
              if (byteOffset >= mo && byteOffset < mo + patLen) {
                final isCurrent = mo == activeMatchOffset;
                final paint = Paint()
                  ..color = isCurrent ? colors.activeSearchMatchBg : colors.searchMatchBg;
                canvas.drawRect(hexRect, paint);
                canvas.drawRect(ascRect, paint);
                break;
              }
            }
          }

          // Selection highlight
          final isSelected = hasSel && byteOffset >= selStart && byteOffset <= selEnd;
          if (isSelected) {
            final selPaint = Paint()..color = colors.selectionBg;
            canvas.drawRect(hexRect, selPaint);
            canvas.drawRect(ascRect, selPaint);
          }

          // Cursor highlight
          final isCursor = byteOffset == controller.cursorOffset;
          if (isCursor) {
            if (controller.activePane == EditorPane.hex) {
              canvas.drawRRect(
                RRect.fromRectAndRadius(hexRect, const Radius.circular(3)),
                Paint()..color = colors.cursorBg,
              );
              canvas.drawRect(
                ascRect,
                Paint()
                  ..color = colors.inactivePaneCursorBorder
                  ..style = PaintingStyle.stroke
                  ..strokeWidth = 1.2,
              );
            } else {
              canvas.drawRect(
                hexRect,
                Paint()
                  ..color = colors.inactivePaneCursorBorder
                  ..style = PaintingStyle.stroke
                  ..strokeWidth = 1.2,
              );
              canvas.drawRRect(
                RRect.fromRectAndRadius(ascRect, const Radius.circular(2)),
                Paint()..color = colors.cursorBg,
              );
            }
          }

          // Hex text
          final b = bytes[col];
          final hexStr = '${_hexDigits[(b >> 4) & 0xF]}${_hexDigits[b & 0xF]}';
          final isMod = modFlags[col];
          Color hexColor;
          if (isCursor && controller.activePane == EditorPane.hex) {
            hexColor = colors.cursorText;
          } else if (isMod) {
            hexColor = colors.modifiedText;
          } else if (b == 0x00) {
            hexColor = colors.hexZeroText;
          } else {
            hexColor = colors.hexText;
          }

          _drawText(
            canvas,
            hexStr,
            Offset(bx, y + textVerticalPad),
            _mono(hexColor, weight: isMod ? FontWeight.bold : FontWeight.normal),
          );

          // Low-nibble underline indicator
          if (isCursor && controller.activePane == EditorPane.hex && controller.lowNibble) {
            canvas.drawLine(
              Offset(bx + m.charWidth, y + m.rowHeight - 3),
              Offset(bx + m.charWidth * 2, y + m.rowHeight - 3),
              Paint()
                ..color = colors.cursorText
                ..strokeWidth = 2.0,
            );
          }
        }

        // Draw decoded Text pane
        final spans = BinaryTextCodec.decodeRow(bytes, encoding);
        for (final span in spans) {
          final byteOffset = rowOffset + span.byteStart;
          final ax = m.asciiByteX(span.byteStart);
          final isCursor = controller.cursorOffset >= byteOffset &&
              controller.cursorOffset < byteOffset + span.byteLength;
          final isMod = modFlags[span.byteStart];

          Color textColor;
          if (isCursor && controller.activePane == EditorPane.text) {
            textColor = colors.cursorText;
          } else if (isMod) {
            textColor = colors.modifiedText;
          } else if (span.isPrintable) {
            textColor = colors.asciiText;
          } else {
            textColor = colors.asciiNonPrintable;
          }

          _drawText(
            canvas,
            span.text,
            Offset(ax, y + textVerticalPad),
            _mono(textColor, weight: isMod ? FontWeight.bold : FontWeight.normal),
          );
        }
      } else if (diffResult != null) {
        // Beyond EOF in this pane, but the other diff pane still has bytes
        final missingCols = math.min(bpr, maxLen - rowOffset);
        for (int col = 0; col < missingCols; col++) {
          final bx = m.hexByteX(col);
          final hexRect = Rect.fromLTWH(bx - 2, y + 1, m.charWidth * 2 + 4, m.rowHeight - 2);
          canvas.drawRect(hexRect, Paint()..color = colors.diffExtraBg.withValues(alpha: 0.25));
          _drawText(
            canvas,
            '--',
            Offset(bx, y + textVerticalPad),
            _mono(colors.hexZeroText),
          );
        }
      }

      // EOF caret (when cursor sits at document.length to append a new byte)
      if (diffResult == null &&
          controller.cursorOffset == doc.length &&
          row == doc.length ~/ bpr) {
        final eofCol = doc.length % bpr;
        final bx = m.hexByteX(eofCol);
        final ax = m.asciiByteX(eofCol);
        final hexRect = Rect.fromLTWH(bx - 2, y + 1, m.charWidth * 2 + 4, m.rowHeight - 2);
        final ascRect = Rect.fromLTWH(ax, y + 1, m.charWidth, m.rowHeight - 2);

        if (controller.activePane == EditorPane.hex) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(hexRect, const Radius.circular(3)),
            Paint()..color = colors.cursorBg.withValues(alpha: 0.45),
          );
          _drawText(
            canvas,
            '--',
            Offset(bx, y + textVerticalPad),
            _mono(colors.cursorText),
          );
        } else {
          canvas.drawRRect(
            RRect.fromRectAndRadius(ascRect, const Radius.circular(2)),
            Paint()..color = colors.cursorBg.withValues(alpha: 0.45),
          );
        }

        if (doc.length == 0) {
          _drawText(
            canvas,
            '(空のファイル — 16進数を入力して追加)',
            Offset(m.asciiStartX, y + textVerticalPad),
            _mono(colors.offsetText),
          );
        }
      }
    }

    // Inline IME composing preview pill in Text pane (e.g. Japanese Kanji conversion)
    if (imeComposingText.isNotEmpty && controller.activePane == EditorPane.text) {
      final compRow = controller.cursorOffset ~/ bpr;
      final compCol = controller.cursorOffset % bpr;
      final cx = m.asciiByteX(compCol);
      final cy = headerHeight + compRow * m.rowHeight - scrollY;

      final tp = TextPainter(
        text: TextSpan(
          text: imeComposingText,
          style: _mono(colors.cursorText, weight: FontWeight.w500).copyWith(
            decoration: TextDecoration.underline,
            decorationColor: colors.cursorText,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();

      final pillRect = Rect.fromLTWH(
        cx - 3,
        cy + 1,
        tp.width + 6,
        m.rowHeight - 2,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(pillRect, const Radius.circular(3)),
        Paint()..color = colors.cursorBg,
      );
      tp.paint(canvas, Offset(cx, cy + textVerticalPad));
    }

    canvas.restore();

    // 3. Sticky Header bar
    final headerWidth = math.max(size.width + scrollX, m.totalWidth);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, headerWidth, headerHeight),
      Paint()..color = colors.headerBg,
    );
    canvas.drawLine(
      Offset(0, headerHeight - 0.5),
      Offset(headerWidth, headerHeight - 0.5),
      dividerPaint,
    );

    final headerTextY = (headerHeight - fontSize) / 2.0;
    _drawText(
      canvas,
      addressBase == AddressBase.hex ? 'Offset(H)' : 'Offset(D)',
      Offset(m.padX, headerTextY),
      _mono(colors.offsetText, weight: FontWeight.w600),
    );
    for (int col = 0; col < bpr; col++) {
      final colStr = addressBase == AddressBase.hex
          ? col.toRadixString(16).toUpperCase().padLeft(2, '0')
          : col.toString().padLeft(2, '0');
      final isActiveCol = (controller.cursorOffset % bpr) == col;
      _drawText(
        canvas,
        colStr,
        Offset(m.hexByteX(col), headerTextY),
        _mono(
          isActiveCol ? colors.cursorBg : colors.offsetText,
          weight: isActiveCol ? FontWeight.bold : FontWeight.w600,
        ),
      );
    }
    _drawText(
      canvas,
      encoding.label,
      Offset(m.asciiStartX, headerTextY),
      _mono(colors.offsetText, weight: FontWeight.w600),
    );

    canvas.restore(); // restore horizontal scroll translate
  }

  @override
  bool shouldRepaint(covariant _HexEditorPainter oldDelegate) => true;
}
