import 'package:flutter/material.dart';

import '../core/diff_engine.dart';
import '../core/encoding.dart';
import '../theme/hexel_theme.dart';
import 'hex_editor_controller.dart';
import 'hex_editor_view.dart';

/// Side-by-side synchronized binary comparison view with diff highlighting
/// and Previous/Next diff region navigation.
class BinaryDiffView extends StatefulWidget {
  const BinaryDiffView({
    super.key,
    required this.tabs,
    required this.initialLeftIndex,
    required this.initialRightIndex,
    required this.encoding,
    required this.bytesPerRow,
    required this.addressBase,
    required this.onOpenFileForDiff,
    required this.onCloseDiff,
  });

  final List<HexEditorController> tabs;
  final int initialLeftIndex;
  final int initialRightIndex;
  final TextEncoding encoding;
  final int bytesPerRow;
  final AddressBase addressBase;
  final Future<int?> Function() onOpenFileForDiff;
  final VoidCallback onCloseDiff;

  @override
  State<BinaryDiffView> createState() => _BinaryDiffViewState();
}

class _BinaryDiffViewState extends State<BinaryDiffView> {
  late int _leftIndex;
  late int _rightIndex;

  final _leftScroll = ScrollController();
  final _rightScroll = ScrollController();
  final _leftHScroll = ScrollController();
  final _rightHScroll = ScrollController();
  bool _syncingScroll = false;
  bool _syncingHScroll = false;

  final _leftViewKey = GlobalKey<HexEditorViewState>();
  final _rightViewKey = GlobalKey<HexEditorViewState>();

  DiffResult? _diffResult;
  int _currentDiffIndex = -1;

  @override
  void initState() {
    super.initState();
    _leftIndex = widget.initialLeftIndex.clamp(0, widget.tabs.length - 1);
    _rightIndex = widget.initialRightIndex.clamp(0, widget.tabs.length - 1);

    _leftScroll.addListener(() => _syncV(_leftScroll, _rightScroll));
    _rightScroll.addListener(() => _syncV(_rightScroll, _leftScroll));
    _leftHScroll.addListener(() => _syncH(_leftHScroll, _rightHScroll));
    _rightHScroll.addListener(() => _syncH(_rightHScroll, _leftHScroll));

    _recomputeDiff();
  }

  @override
  void didUpdateWidget(covariant BinaryDiffView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_leftIndex >= widget.tabs.length) _leftIndex = 0;
    if (_rightIndex >= widget.tabs.length) _rightIndex = widget.tabs.length - 1;
    _recomputeDiff();
  }

  @override
  void dispose() {
    _leftScroll.dispose();
    _rightScroll.dispose();
    _leftHScroll.dispose();
    _rightHScroll.dispose();
    super.dispose();
  }

  void _syncV(ScrollController source, ScrollController target) {
    if (_syncingScroll || !target.hasClients || !source.hasClients) return;
    _syncingScroll = true;
    final clamped = source.offset.clamp(0.0, target.position.maxScrollExtent);
    if ((target.offset - clamped).abs() > 0.5) {
      target.jumpTo(clamped);
    }
    _syncingScroll = false;
  }

  void _syncH(ScrollController source, ScrollController target) {
    if (_syncingHScroll || !target.hasClients || !source.hasClients) return;
    _syncingHScroll = true;
    final clamped = source.offset.clamp(0.0, target.position.maxScrollExtent);
    if ((target.offset - clamped).abs() > 0.5) {
      target.jumpTo(clamped);
    }
    _syncingHScroll = false;
  }

  void _recomputeDiff() {
    if (widget.tabs.isEmpty) {
      setState(() {
        _diffResult = null;
        _currentDiffIndex = -1;
      });
      return;
    }
    final left = widget.tabs[_leftIndex].document;
    final right = widget.tabs[_rightIndex].document;
    final result = BinaryDiffEngine.compare(left, right);
    setState(() {
      _diffResult = result;
      if (result.regions.isEmpty) {
        _currentDiffIndex = -1;
      } else if (_currentDiffIndex >= result.regions.length) {
        _currentDiffIndex = result.regions.length - 1;
      }
    });
  }

  void _jumpToNextDiff() {
    final diff = _diffResult;
    if (diff == null || diff.isIdentical) return;

    int nextIdx;
    if (_currentDiffIndex >= 0 && _currentDiffIndex < diff.regions.length) {
      nextIdx = (_currentDiffIndex + 1) % diff.regions.length;
    } else {
      final cur = widget.tabs[_leftIndex].cursorOffset;
      nextIdx = diff.regions.indexWhere((r) => r.start > cur);
      if (nextIdx == -1) nextIdx = 0;
    }

    setState(() => _currentDiffIndex = nextIdx);
    _jumpBoth(diff.regions[nextIdx].start);
  }

  void _jumpToPrevDiff() {
    final diff = _diffResult;
    if (diff == null || diff.isIdentical) return;

    int prevIdx;
    if (_currentDiffIndex >= 0 && _currentDiffIndex < diff.regions.length) {
      prevIdx = (_currentDiffIndex - 1 + diff.regions.length) % diff.regions.length;
    } else {
      final cur = widget.tabs[_leftIndex].cursorOffset;
      prevIdx = diff.regions.lastIndexWhere((r) => r.start < cur);
      if (prevIdx == -1) prevIdx = diff.regions.length - 1;
    }

    setState(() => _currentDiffIndex = prevIdx);
    _jumpBoth(diff.regions[prevIdx].start);
  }

  void _jumpBoth(int offset) {
    final leftCtrl = widget.tabs[_leftIndex];
    final rightCtrl = widget.tabs[_rightIndex];
    if (leftCtrl.document.length > 0) {
      leftCtrl.setCursor(offset.clamp(0, leftCtrl.document.length - 1));
    }
    if (rightCtrl.document.length > 0) {
      rightCtrl.setCursor(offset.clamp(0, rightCtrl.document.length - 1));
    }
    _leftViewKey.currentState?.scrollToOffset(offset);
    _rightViewKey.currentState?.scrollToOffset(offset);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<HexelColors>()!;
    final diff = _diffResult;

    return Column(
      children: [
        // Diff toolbar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: colors.headerBg,
            border: Border(bottom: BorderSide(color: colors.dividerColor)),
          ),
          child: Row(
            children: [
              const Icon(Icons.compare_arrows, size: 18),
              const SizedBox(width: 8),
              const Text('バイナリ比較 (Diff)', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(width: 16),
              if (diff != null)
                Chip(
                  avatar: Icon(
                    diff.isIdentical ? Icons.check_circle : Icons.difference,
                    size: 16,
                    color: diff.isIdentical ? Colors.green : colors.modifiedText,
                  ),
                  label: Text(
                    diff.isIdentical
                        ? '完全一致'
                        : _currentDiffIndex >= 0
                            ? '${_currentDiffIndex + 1} / ${diff.regions.length}${diff.truncated ? '+' : ''} 箇所 (${diff.diffByteCount}${diff.truncated ? '+' : ''} B 相違)'
                            : '${diff.regions.length}${diff.truncated ? '+' : ''} 箇所 / ${diff.diffByteCount}${diff.truncated ? '+' : ''} B 相違',
                    style: const TextStyle(fontSize: 12),
                  ),
                  visualDensity: VisualDensity.compact,
                ),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                onPressed: (diff == null || diff.isIdentical) ? null : _jumpToPrevDiff,
                icon: const Icon(Icons.arrow_upward, size: 16),
                label: const Text('前の差分'),
                style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
              ),
              const SizedBox(width: 6),
              OutlinedButton.icon(
                onPressed: (diff == null || diff.isIdentical) ? null : _jumpToNextDiff,
                icon: const Icon(Icons.arrow_downward, size: 16),
                label: const Text('次の差分'),
                style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: widget.onCloseDiff,
                icon: const Icon(Icons.close, size: 16),
                label: const Text('通常表示へ戻る'),
              ),
            ],
          ),
        ),

        // Side-by-side panes
        Expanded(
          child: Row(
            children: [
              Expanded(
                child: _buildDiffPane(
                  label: '左 (A)',
                  selectedIndex: _leftIndex,
                  isLeft: true,
                  scrollController: _leftScroll,
                  horizontalScrollController: _leftHScroll,
                  viewKey: _leftViewKey,
                  onSelected: (idx) {
                    setState(() => _leftIndex = idx);
                    _recomputeDiff();
                  },
                ),
              ),
              Container(width: 2, color: colors.dividerColor),
              Expanded(
                child: _buildDiffPane(
                  label: '右 (B)',
                  selectedIndex: _rightIndex,
                  isLeft: false,
                  scrollController: _rightScroll,
                  horizontalScrollController: _rightHScroll,
                  viewKey: _rightViewKey,
                  onSelected: (idx) {
                    setState(() => _rightIndex = idx);
                    _recomputeDiff();
                  },
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDiffPane({
    required String label,
    required int selectedIndex,
    required bool isLeft,
    required ScrollController scrollController,
    required ScrollController horizontalScrollController,
    required GlobalKey<HexEditorViewState> viewKey,
    required ValueChanged<int> onSelected,
  }) {
    final colors = Theme.of(context).extension<HexelColors>()!;
    final controller = widget.tabs[selectedIndex];

    return Column(
      children: [
        Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: colors.gutterBg,
            border: Border(bottom: BorderSide(color: colors.dividerColor)),
          ),
          child: Row(
            children: [
              Text('$label: ', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
              Expanded(
                child: DropdownButton<int>(
                  value: selectedIndex,
                  isExpanded: true,
                  isDense: true,
                  underline: const SizedBox.shrink(),
                  items: [
                    for (int i = 0; i < widget.tabs.length; i++)
                      DropdownMenuItem(
                        value: i,
                        child: Text(
                          '${widget.tabs[i].document.name} (${widget.tabs[i].document.length} B)',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      ),
                  ],
                  onChanged: (v) {
                    if (v != null) onSelected(v);
                  },
                ),
              ),
              IconButton(
                icon: const Icon(Icons.folder_open, size: 17),
                tooltip: '比較用にファイルを開く',
                visualDensity: VisualDensity.compact,
                onPressed: () async {
                  final newIdx = await widget.onOpenFileForDiff();
                  if (newIdx != null) {
                    onSelected(newIdx);
                  }
                },
              ),
            ],
          ),
        ),
        Expanded(
          child: HexEditorView(
            key: viewKey,
            controller: controller,
            encoding: widget.encoding,
            bytesPerRow: widget.bytesPerRow,
            addressBase: widget.addressBase,
            scrollController: scrollController,
            horizontalScrollController: horizontalScrollController,
            lockHorizontalTrackpadScroll: true,
            diffResult: _diffResult,
            isLeftDiffPane: isLeft,
            onDocumentEdited: _recomputeDiff,
          ),
        ),
      ],
    );
  }
}
