import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/encoding.dart';
import '../core/search_engine.dart';
import '../theme/hexel_theme.dart';
import 'hex_editor_controller.dart';

/// Docked Search & Replace bar supporting Hex (with `??` wildcards) and
/// Text (ASCII / UTF-8 / Shift-JIS) search and replacement.
class SearchReplaceBar extends StatefulWidget {
  const SearchReplaceBar({
    super.key,
    required this.controller,
    required this.encoding,
    required this.showReplace,
    required this.onClose,
    required this.onJumpToOffset,
    this.onReplaced,
  });

  final HexEditorController controller;
  final TextEncoding encoding;
  final bool showReplace;
  final VoidCallback onClose;
  final ValueChanged<int> onJumpToOffset;
  final VoidCallback? onReplaced;

  @override
  State<SearchReplaceBar> createState() => _SearchReplaceBarState();
}

class _SearchReplaceBarState extends State<SearchReplaceBar> {
  final _findCtrl = TextEditingController();
  final _replaceCtrl = TextEditingController();
  final _findFocus = FocusNode();

  SearchMode _mode = SearchMode.hex;
  TextEncoding _searchEncoding = TextEncoding.utf8;
  bool _caseInsensitive = false;
  late bool _showReplace;

  String? _errorText;
  String? _statusText;
  List<int> _matches = const [];
  int _activeIndex = -1;

  @override
  void initState() {
    super.initState();
    _showReplace = widget.showReplace;
    _searchEncoding = widget.encoding;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _findFocus.requestFocus();
    });
  }

  @override
  void didUpdateWidget(covariant SearchReplaceBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.showReplace != oldWidget.showReplace && widget.showReplace) {
      _showReplace = true;
    }
    if (widget.controller != oldWidget.controller) {
      _recomputeMatches(jump: false);
    }
  }

  @override
  void dispose() {
    _findCtrl.dispose();
    _replaceCtrl.dispose();
    _findFocus.dispose();
    super.dispose();
  }

  SearchQuery? _buildQuery() {
    final text = _findCtrl.text;
    if (text.isEmpty) {
      setState(() {
        _errorText = null;
        _statusText = null;
        _matches = const [];
        _activeIndex = -1;
      });
      widget.controller.clearSearchResults();
      return null;
    }

    try {
      final query = _mode == SearchMode.hex
          ? SearchQuery.parseHex(text)
          : SearchQuery.fromText(text, _searchEncoding, caseInsensitive: _caseInsensitive);
      setState(() => _errorText = null);
      return query;
    } on FormatException catch (e) {
      setState(() {
        _errorText = e.message;
        _statusText = null;
        _matches = const [];
        _activeIndex = -1;
      });
      widget.controller.clearSearchResults();
      return null;
    }
  }

  Uint8List? _buildReplacementBytes() {
    final text = _replaceCtrl.text;
    if (text.isEmpty) return Uint8List(0);
    try {
      final bytes = _mode == SearchMode.hex
          ? SearchQuery.parseHexBytes(text)
          : BinaryTextCodec.encode(text, _searchEncoding);
      setState(() => _errorText = null);
      return bytes;
    } on FormatException catch (e) {
      setState(() => _errorText = e.message);
      return null;
    }
  }

  void _recomputeMatches({bool jump = true}) {
    final query = _buildQuery();
    if (query == null || query.isEmpty) return;

    final matches = BinarySearchEngine.findAll(widget.controller.document, query);
    int idx = -1;
    if (matches.isNotEmpty) {
      final cur = widget.controller.cursorOffset;
      idx = matches.indexWhere((m) => m >= cur);
      if (idx == -1) idx = 0;
    }

    setState(() {
      _matches = matches;
      _activeIndex = idx;
      _statusText = matches.isEmpty ? '一致なし' : '${idx + 1} / ${matches.length} 件';
    });

    widget.controller.setSearchResults(matches, query.length, idx);
    if (jump && idx >= 0) {
      final target = matches[idx];
      widget.controller.selectRange(target, query.length);
      widget.onJumpToOffset(target);
    }
  }

  void _findNext() {
    final query = _buildQuery();
    if (query == null || query.isEmpty) return;

    if (_matches.isEmpty) {
      _recomputeMatches(jump: true);
      return;
    }

    final startAfter = widget.controller.hasSelection
        ? widget.controller.selectionStart + 1
        : widget.controller.cursorOffset + 1;
    final found = BinarySearchEngine.findNext(widget.controller.document, query, startAfter);
    if (found == null) {
      setState(() => _statusText = '一致なし');
      return;
    }

    final idx = _matches.indexOf(found);
    setState(() {
      _activeIndex = idx;
      _statusText = idx >= 0
          ? '${idx + 1} / ${_matches.length} 件'
          : '0x${found.toRadixString(16).toUpperCase()}';
    });
    widget.controller.setSearchResults(_matches, query.length, idx);
    widget.controller.selectRange(found, query.length);
    widget.onJumpToOffset(found);
  }

  void _findPrev() {
    final query = _buildQuery();
    if (query == null || query.isEmpty) return;

    if (_matches.isEmpty) {
      _recomputeMatches(jump: true);
      return;
    }

    final startBefore = widget.controller.hasSelection
        ? widget.controller.selectionStart - 1
        : widget.controller.cursorOffset - 1;
    final found = BinarySearchEngine.findPrevious(widget.controller.document, query, startBefore);
    if (found == null) {
      setState(() => _statusText = '一致なし');
      return;
    }

    final idx = _matches.indexOf(found);
    setState(() {
      _activeIndex = idx;
      _statusText = idx >= 0
          ? '${idx + 1} / ${_matches.length} 件'
          : '0x${found.toRadixString(16).toUpperCase()}';
    });
    widget.controller.setSearchResults(_matches, query.length, idx);
    widget.controller.selectRange(found, query.length);
    widget.onJumpToOffset(found);
  }

  void _replaceCurrent() {
    final query = _buildQuery();
    if (query == null || query.isEmpty) return;
    final replacement = _buildReplacementBytes();
    if (replacement == null) return;

    if (_activeIndex < 0 || _activeIndex >= _matches.length) {
      _findNext();
      return;
    }

    final matchOffset = _matches[_activeIndex];
    widget.controller.document.replaceRange(
      matchOffset,
      query.length,
      replacement,
      cursorOffset: matchOffset,
    );
    widget.controller.notifyExternalChange();
    widget.onReplaced?.call();

    // Advance cursor past replacement and find next
    widget.controller.setCursor(matchOffset + replacement.length);
    _recomputeMatches(jump: true);
  }

  void _replaceAll() {
    final query = _buildQuery();
    if (query == null || query.isEmpty) return;
    final replacement = _buildReplacementBytes();
    if (replacement == null) return;

    final count = BinarySearchEngine.replaceAll(
      widget.controller.document,
      query,
      replacement,
      cursorOffset: widget.controller.cursorOffset,
    );
    widget.controller.notifyExternalChange();
    widget.onReplaced?.call();
    _recomputeMatches(jump: false);
    setState(() {
      _statusText = '$count 件を置換しました';
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<HexelColors>()!;
    final monoStyle = TextStyle(
      fontFamily: HexelTheme.monoFontFamily,
      fontFamilyFallback: HexelTheme.monoFontFallback,
      fontSize: 13,
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colors.headerBg,
        border: Border(
          bottom: BorderSide(color: colors.dividerColor),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              // Toggle replace row
              IconButton(
                icon: Icon(
                  _showReplace ? Icons.expand_less : Icons.expand_more,
                  size: 18,
                ),
                tooltip: '置換を表示/非表示',
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() => _showReplace = !_showReplace),
              ),
              const SizedBox(width: 4),
              // Mode toggle: Hex / Text
              SegmentedButton<SearchMode>(
                segments: const [
                  ButtonSegment(value: SearchMode.hex, label: Text('Hex')),
                  ButtonSegment(value: SearchMode.text, label: Text('Text')),
                ],
                selected: {_mode},
                style: ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onSelectionChanged: (sel) {
                  setState(() => _mode = sel.first);
                  _recomputeMatches(jump: false);
                },
              ),
              const SizedBox(width: 8),
              if (_mode == SearchMode.text) ...[
                DropdownButton<TextEncoding>(
                  value: _searchEncoding,
                  isDense: true,
                  underline: const SizedBox.shrink(),
                  items: TextEncoding.values
                      .map((e) => DropdownMenuItem(value: e, child: Text(e.label)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) {
                      setState(() => _searchEncoding = v);
                      _recomputeMatches(jump: false);
                    }
                  },
                ),
                const SizedBox(width: 6),
                FilterChip(
                  label: const Text('Aa'),
                  tooltip: '大文字・小文字を区別しない',
                  selected: _caseInsensitive,
                  visualDensity: VisualDensity.compact,
                  onSelected: (v) {
                    setState(() => _caseInsensitive = v);
                    _recomputeMatches(jump: false);
                  },
                ),
                const SizedBox(width: 8),
              ],
              // Find input
              Expanded(
                child: SizedBox(
                  height: 34,
                  child: TextField(
                    controller: _findCtrl,
                    focusNode: _findFocus,
                    style: monoStyle,
                    decoration: InputDecoration(
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      hintText: _mode == SearchMode.hex
                          ? '16進数検索 (例: 4D 5A ?? 00)'
                          : '文字列検索 (${_searchEncoding.label})',
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (_) => _recomputeMatches(jump: true),
                    onSubmitted: (_) => _findNext(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (_statusText != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text(
                    _statusText!,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              IconButton(
                icon: const Icon(Icons.keyboard_arrow_up, size: 20),
                tooltip: '前を検索',
                visualDensity: VisualDensity.compact,
                onPressed: _findPrev,
              ),
              IconButton(
                icon: const Icon(Icons.keyboard_arrow_down, size: 20),
                tooltip: '次を検索',
                visualDensity: VisualDensity.compact,
                onPressed: _findNext,
              ),
              IconButton(
                icon: const Icon(Icons.close, size: 18),
                tooltip: '閉じる',
                visualDensity: VisualDensity.compact,
                onPressed: () {
                  widget.controller.clearSearchResults();
                  widget.onClose();
                },
              ),
            ],
          ),
          if (_showReplace) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                const SizedBox(width: 38),
                Expanded(
                  child: SizedBox(
                    height: 34,
                    child: TextField(
                      controller: _replaceCtrl,
                      style: monoStyle,
                      decoration: InputDecoration(
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        hintText: _mode == SearchMode.hex
                            ? '置換バイト (例: 90 90 90 90)'
                            : '置換文字列 (${_searchEncoding.label})',
                        border: const OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => _replaceCurrent(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: _replaceCurrent,
                  style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                  child: const Text('置換'),
                ),
                const SizedBox(width: 6),
                FilledButton.tonal(
                  onPressed: _replaceAll,
                  style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                  child: const Text('すべて置換'),
                ),
              ],
            ),
          ],
          if (_errorText != null) ...[
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                _errorText!,
                style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
