import 'dart:io';
import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../core/app_info.dart';
import '../core/binary_document.dart';
import '../core/encoding.dart';
import '../core/value_inspector.dart';
import '../theme/hexel_theme.dart';
import '../widgets/about_dialog.dart';
import '../widgets/diff_view.dart';
import '../widgets/goto_dialog.dart';
import '../widgets/hex_editor_controller.dart';
import '../widgets/hex_editor_view.dart';
import '../widgets/search_replace_bar.dart';
import '../widgets/value_inspector_bar.dart';

class HexelHomeScreen extends StatefulWidget {
  const HexelHomeScreen({
    super.key,
    required this.isDarkMode,
    required this.onToggleTheme,
  });

  final bool isDarkMode;
  final VoidCallback onToggleTheme;

  @override
  State<HexelHomeScreen> createState() => _HexelHomeScreenState();
}

class _HexelHomeScreenState extends State<HexelHomeScreen> {
  final List<HexEditorController> _tabs = [];
  int _activeTabIndex = -1;

  TextEncoding _encoding = TextEncoding.utf8;
  int _bytesPerRow = 16;
  AddressBase _addressBase = AddressBase.hex;

  bool _showSearchBar = false;
  bool _showReplaceRow = false;
  bool _showInspectorBar = false;
  InspectorConfig _inspectorConfig = const InspectorConfig(
    endian: InspectorEndian.little,
    bitWidth: InspectorBitWidth.bits16,
    valueType: InspectorValueType.signed,
  );
  bool _isDiffMode = false;
  bool _isDraggingFile = false;

  final _editorViewKey = GlobalKey<HexEditorViewState>();

  HexEditorController? get _activeController =>
      (_activeTabIndex >= 0 && _activeTabIndex < _tabs.length) ? _tabs[_activeTabIndex] : null;

  @override
  void dispose() {
    for (final tab in _tabs) {
      tab.document.dispose();
      tab.dispose();
    }
    super.dispose();
  }

  void _addTab(BinaryDocument doc, {bool activate = true}) {
    final ctrl = HexEditorController(doc);
    ctrl.addListener(_onActiveTabChanged);
    setState(() {
      _tabs.add(ctrl);
      if (activate || _activeTabIndex < 0) {
        _activeTabIndex = _tabs.length - 1;
      }
    });
  }

  void _onActiveTabChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _openFile() async {
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      dialogTitle: 'バイナリーファイルを開く',
    );
    if (result == null || result.files.isEmpty) return;

    for (final f in result.files) {
      if (f.path != null) {
        await _openPath(f.path!);
      }
    }
  }

  Future<int?> _openFileForDiff() async {
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: false,
      dialogTitle: '比較するファイルを開く',
    );
    if (result == null || result.files.isEmpty || result.files.first.path == null) {
      return null;
    }
    await _openPath(result.files.first.path!);
    return _tabs.length - 1;
  }

  Future<void> _openPath(String path) async {
    // Focus existing tab if already open
    final existingIdx = _tabs.indexWhere((t) => t.document.filePath == path);
    if (existingIdx >= 0) {
      setState(() => _activeTabIndex = existingIdx);
      return;
    }
    try {
      final doc = await BinaryDocument.openFile(path);
      _addTab(doc);
    } catch (e) {
      _showSnack('ファイルを開けませんでした: $e', isError: true);
    }
  }

  void _createNewFile() {
    final idx = _tabs.length + 1;
    final doc = BinaryDocument.empty(name: 'Untitled_$idx.bin');
    _addTab(doc);
  }

  void _loadSampleFiles() {
    // Create two ~4 KB sample binaries with header, UTF-8, Shift-JIS, and
    // structured payload blocks + scattered diffs so scrolling and diff-jumping
    // can be tested immediately.
    final header = <int>[
      0x89, 0x48, 0x45, 0x58, 0x45, 0x4C, 0x0D, 0x0A, // .HEXEL..
      0x00, 0x01, 0x02, 0x03, 0xDE, 0xAD, 0xBE, 0xEF,
    ];
    final utf8MsgA = BinaryTextCodec.encode('Hello Hexel! 令和のバイナリーエディター v1.0\n', TextEncoding.utf8);
    final utf8MsgB = BinaryTextCodec.encode('Hello Hexel! 令和のバイナリーエディター v2.0\n', TextEncoding.utf8);
    final sjisMsg = BinaryTextCodec.encode('Shift-JISテスト: スターリング世代の次世代機!', TextEncoding.shiftJis);

    final prefixA = <int>[...header, ...utf8MsgA, ...sjisMsg];
    final prefixB = <int>[...header, ...utf8MsgB, ...sjisMsg];

    // Pad header section to 0x100 (256 bytes)
    while (prefixA.length < 256) {
      prefixA.add(0x00);
    }
    while (prefixB.length < 256) {
      prefixB.add(0x00);
    }

    // Add 3,840 bytes of deterministic binary records (total 4,096 B for v1)
    final bodyA = Uint8List(3840);
    final bodyB = Uint8List(3840);
    for (int i = 0; i < bodyA.length; i++) {
      final v = (i * 13 + (i ~/ 16) * 7) & 0xFF;
      bodyA[i] = v;
      bodyB[i] = v;
    }

    // Plant realistic differences across the file so "Next/Prev Diff" scrolls across pages
    final markers = <(int, List<int>, List<int>)>[
      (0x140, [0x11, 0x22, 0x33, 0x44], [0x11, 0x99, 0x88, 0x44]),
      (0x4A0, [0xAA, 0xBB, 0xCC], [0xDE, 0xAD, 0xCC]),
      (0x880, BinaryTextCodec.encode('CHECKSUM=OK', TextEncoding.ascii),
          BinaryTextCodec.encode('CHECKSUM=NG', TextEncoding.ascii)),
      (0xC20, [0x00, 0x01, 0x02, 0x03], [0xFF, 0xFE, 0x02, 0x03]),
      (0xE80, [0x12, 0x34, 0x56, 0x78], [0x12, 0x34, 0x99, 0x00]),
    ];
    for (final (offset, aBytes, bBytes) in markers) {
      bodyA.setRange(offset, offset + aBytes.length, aBytes);
      bodyB.setRange(offset, offset + bBytes.length, bBytes);
    }

    final bytesA = Uint8List.fromList([...prefixA, ...bodyA]);
    final bytesB = Uint8List.fromList([...prefixB, ...bodyB, 0xCA, 0xFE, 0xBA, 0xBE]);

    _addTab(BinaryDocument.fromBytes(bytesA, name: 'sample_v1.bin'));
    _addTab(BinaryDocument.fromBytes(bytesB, name: 'sample_v2.bin'), activate: false);
    _showSnack('サンプル2ファイル (sample_v1.bin 4KB / sample_v2.bin) を開きました');
  }

  Future<void> _saveActive({bool saveAs = false}) async {
    final ctrl = _activeController;
    if (ctrl == null) return;

    String? targetPath = saveAs ? null : ctrl.document.filePath;
    if (targetPath == null) {
      targetPath = await FilePicker.platform.saveFile(
        dialogTitle: '名前を付けて保存',
        fileName: ctrl.document.name,
      );
      if (targetPath == null) return;
    }

    try {
      await ctrl.document.save(targetPath: targetPath);
      ctrl.notifyExternalChange();
      _showSnack('保存しました: ${ctrl.document.name}');
    } catch (e) {
      _showSnack('保存に失敗しました: $e', isError: true);
    }
  }

  Future<void> _closeTab(int index) async {
    final tab = _tabs[index];
    if (tab.document.isDirty) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('未保存の変更があります'),
          content: Text('「${tab.document.name}」の変更を破棄して閉じますか？'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('キャンセル'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('破棄して閉じる'),
            ),
          ],
        ),
      );
      if (confirm != true) return;
    }

    tab.removeListener(_onActiveTabChanged);
    await tab.document.dispose();
    tab.dispose();

    setState(() {
      _tabs.removeAt(index);
      if (_tabs.isEmpty) {
        _activeTabIndex = -1;
        _isDiffMode = false;
        _showSearchBar = false;
      } else if (_activeTabIndex >= _tabs.length) {
        _activeTabIndex = _tabs.length - 1;
      }
    });
  }

  Future<void> _openGotoDialog() async {
    final ctrl = _activeController;
    if (ctrl == null) return;
    final target = await showDialog<int>(
      context: context,
      builder: (_) => GotoOffsetDialog(
        currentOffset: ctrl.cursorOffset,
        documentLength: ctrl.document.length,
      ),
    );
    if (target != null) {
      ctrl.setCursor(target);
      _editorViewKey.currentState?.scrollToOffset(target);
      _editorViewKey.currentState?.requestFocus();
    }
  }

  void _toggleAddressBase() {
    setState(() {
      _addressBase = _addressBase == AddressBase.hex ? AddressBase.dec : AddressBase.hex;
    });
  }

  Future<void> _openBytesPerRowDialog() async {
    final textCtrl = TextEditingController(text: '$_bytesPerRow');
    final result = await showDialog<int>(
      context: context,
      builder: (ctx) {
        String? error;
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            void submit() {
              final v = int.tryParse(textCtrl.text.trim());
              if (v == null || v < 1 || v > 64) {
                setDialogState(() => error = '1〜64 の整数で指定してください');
                return;
              }
              Navigator.of(ctx).pop(v);
            }

            return AlertDialog(
              title: const Text('1行あたりのバイト数'),
              content: SizedBox(
                width: 340,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: textCtrl,
                      autofocus: true,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: 'バイト数 (1〜64)',
                        hintText: '例: 16, 18 (IMU), 24, 32',
                        errorText: error,
                        border: const OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => submit(),
                    ),
                    const SizedBox(height: 12),
                    const Text('プリセット:', style: TextStyle(fontSize: 12.5)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [8, 12, 16, 18, 24, 32, 48, 64]
                          .map((n) => ActionChip(
                                label: Text('$n B'),
                                visualDensity: VisualDensity.compact,
                                onPressed: () => Navigator.of(ctx).pop(n),
                              ))
                          .toList(),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('キャンセル'),
                ),
                FilledButton(
                  onPressed: submit,
                  child: const Text('適用'),
                ),
              ],
            );
          },
        );
      },
    );
    textCtrl.dispose();
    if (result != null) {
      setState(() => _bytesPerRow = result);
    }
  }

  void _openInspectorWithConfig(InspectorConfig config) {
    final ctrl = _activeController;
    if (ctrl == null) return;
    final baseOffset = ctrl.hasSelection ? ctrl.selectionStart : ctrl.cursorOffset;
    setState(() {
      _inspectorConfig = config;
      _showInspectorBar = true;
    });
    if (ctrl.document.length > 0) {
      ctrl.selectRange(baseOffset, config.bitWidth.byteLength);
    }
  }

  void _stepInspector(int direction) {
    final ctrl = _activeController;
    if (ctrl == null || ctrl.document.length == 0) return;
    final step = _inspectorConfig.bitWidth.byteLength;
    final baseOffset = ctrl.hasSelection ? ctrl.selectionStart : ctrl.cursorOffset;
    final nextOffset = (baseOffset + direction * step).clamp(0, ctrl.document.length - 1);
    ctrl.selectRange(nextOffset, step);
    _editorViewKey.currentState?.scrollToOffset(nextOffset);
  }

  void _toggleDiffMode() {
    if (_tabs.isEmpty) {
      _showSnack('比較するファイルをまず開いてください');
      return;
    }
    setState(() {
      _isDiffMode = !_isDiffMode;
      if (_isDiffMode) _showSearchBar = false;
    });
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? Theme.of(context).colorScheme.error : null,
        duration: const Duration(seconds: 3),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(2)} KB ($bytes B)';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<HexelColors>()!;
    final activeCtrl = _activeController;

    return DropTarget(
      onDragEntered: (_) => setState(() => _isDraggingFile = true),
      onDragExited: (_) => setState(() => _isDraggingFile = false),
      onDragDone: (details) async {
        setState(() => _isDraggingFile = false);
        int opened = 0;
        for (final xf in details.files) {
          if (await File(xf.path).exists()) {
            await _openPath(xf.path);
            opened++;
          }
        }
        if (opened == 2 && _tabs.length >= 2) {
          setState(() => _isDiffMode = true);
        }
      },
      child: Scaffold(
        body: Stack(
          children: [
            Column(
              children: [
                _buildToolbar(colors, activeCtrl),
                if (_tabs.isNotEmpty && !_isDiffMode) _buildTabBar(colors),
                if (_showSearchBar && activeCtrl != null && !_isDiffMode)
                  SearchReplaceBar(
                    controller: activeCtrl,
                    encoding: _encoding,
                    showReplace: _showReplaceRow,
                    onClose: () {
                      setState(() => _showSearchBar = false);
                      _editorViewKey.currentState?.requestFocus();
                    },
                    onJumpToOffset: (offset) {
                      _editorViewKey.currentState?.scrollToOffset(offset);
                    },
                  ),
                Expanded(
                  child: _tabs.isEmpty
                      ? _buildEmptyState(colors)
                      : _isDiffMode
                          ? BinaryDiffView(
                              tabs: _tabs,
                              initialLeftIndex: _activeTabIndex,
                              initialRightIndex: _tabs.length > 1
                                  ? (_activeTabIndex + 1) % _tabs.length
                                  : _activeTabIndex,
                              encoding: _encoding,
                              bytesPerRow: _bytesPerRow,
                              addressBase: _addressBase,
                              onOpenFileForDiff: _openFileForDiff,
                              onCloseDiff: () => setState(() => _isDiffMode = false),
                            )
                          : HexEditorView(
                              key: _editorViewKey,
                              controller: activeCtrl!,
                              encoding: _encoding,
                              bytesPerRow: _bytesPerRow,
                              addressBase: _addressBase,
                              onToggleAddressBase: _toggleAddressBase,
                              onInspectValue: _openInspectorWithConfig,
                              onOpenFind: () => setState(() {
                                _showSearchBar = true;
                                _showReplaceRow = false;
                              }),
                              onOpenReplace: () => setState(() {
                                _showSearchBar = true;
                                _showReplaceRow = true;
                              }),
                              onOpenGoto: _openGotoDialog,
                              onSave: _saveActive,
                            ),
                ),
                if (_showInspectorBar && activeCtrl != null && !_isDiffMode)
                  ValueInspectorBar(
                    controller: activeCtrl,
                    config: _inspectorConfig,
                    onConfigChanged: _openInspectorWithConfig,
                    onStepPrev: () => _stepInspector(-1),
                    onStepNext: () => _stepInspector(1),
                    onClose: () {
                      setState(() => _showInspectorBar = false);
                      activeCtrl.clearSelection();
                      _editorViewKey.currentState?.requestFocus();
                    },
                  ),
                _buildStatusBar(colors, activeCtrl),
              ],
            ),
            if (_isDraggingFile)
              Positioned.fill(
                child: Container(
                  color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.18),
                  child: Center(
                    child: Card(
                      elevation: 8,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: const [
                            Icon(Icons.file_download_outlined, size: 42),
                            SizedBox(height: 8),
                            Text(
                              'ファイルをドロップして開く（2ファイル同時ドロップでDiff比較）',
                              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildToolbar(HexelColors colors, HexEditorController? ctrl) {
    return Container(
      height: 46,
      decoration: BoxDecoration(
        color: colors.headerBg,
        border: Border(bottom: BorderSide(color: colors.dividerColor)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: constraints.maxWidth),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: IntrinsicWidth(
                  child: Row(
                    children: [
          // App Brand
          Row(
            children: [
              Icon(Icons.grid_4x4, size: 20, color: colors.cursorBg),
              const SizedBox(width: 6),
              const Text(
                'Hexel',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, letterSpacing: 0.5),
              ),
            ],
          ),
          const VerticalDivider(width: 22, indent: 10, endIndent: 10),

          _ToolbarButton(
            icon: Icons.folder_open,
            tooltip: 'ファイルを開く',
            onPressed: _openFile,
          ),
          _ToolbarButton(
            icon: Icons.note_add_outlined,
            tooltip: '新規作成',
            onPressed: _createNewFile,
          ),
          _ToolbarButton(
            icon: Icons.save_outlined,
            tooltip: '保存 (Ctrl/Cmd+S)',
            onPressed: ctrl == null ? null : () => _saveActive(),
          ),
          _ToolbarButton(
            icon: Icons.save_as_outlined,
            tooltip: '名前を付けて保存',
            onPressed: ctrl == null ? null : () => _saveActive(saveAs: true),
          ),

          const VerticalDivider(width: 18, indent: 10, endIndent: 10),

          _ToolbarButton(
            icon: Icons.undo,
            tooltip: '元に戻す (Ctrl/Cmd+Z)',
            onPressed: (ctrl != null && ctrl.document.canUndo) ? ctrl.undo : null,
          ),
          _ToolbarButton(
            icon: Icons.redo,
            tooltip: 'やり直す (Ctrl/Cmd+Y)',
            onPressed: (ctrl != null && ctrl.document.canRedo) ? ctrl.redo : null,
          ),

          const VerticalDivider(width: 18, indent: 10, endIndent: 10),

          _ToolbarButton(
            icon: Icons.search,
            tooltip: '検索 (Ctrl/Cmd+F)',
            active: _showSearchBar && !_showReplaceRow,
            onPressed: (ctrl == null || _isDiffMode)
                ? null
                : () => setState(() {
                      _showSearchBar = true;
                      _showReplaceRow = false;
                    }),
          ),
          _ToolbarButton(
            icon: Icons.find_replace,
            tooltip: '置換 (Ctrl/Cmd+H)',
            active: _showSearchBar && _showReplaceRow,
            onPressed: (ctrl == null || _isDiffMode)
                ? null
                : () => setState(() {
                      _showSearchBar = true;
                      _showReplaceRow = true;
                    }),
          ),
          _ToolbarButton(
            icon: Icons.my_location,
            tooltip: 'アドレスへジャンプ (Ctrl/Cmd+G)',
            onPressed: (ctrl == null || _isDiffMode) ? null : _openGotoDialog,
          ),
          _ToolbarButton(
            icon: Icons.compare_arrows,
            tooltip: 'バイナリ比較 (Diff)',
            active: _isDiffMode,
            onPressed: _tabs.isEmpty ? null : _toggleDiffMode,
          ),

          const Spacer(),

          // Insert / Overwrite mode pill
          if (ctrl != null) ...[
            Tooltip(
              message: '上書き(OVR) / 挿入(INS) 切替 (Insertキー)',
              child: InkWell(
                onTap: ctrl.toggleInsertMode,
                borderRadius: BorderRadius.circular(4),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: ctrl.insertMode
                        ? Colors.amber.withValues(alpha: 0.22)
                        : colors.dividerColor.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    ctrl.insertMode ? 'INS' : 'OVR',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: ctrl.insertMode ? Colors.amber : null,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
          ],

          // Address base toggle (HEX / DEC)
          Tooltip(
            message: 'アドレス表示の進数切替 (HEX / DEC)',
            child: InkWell(
              onTap: _toggleAddressBase,
              borderRadius: BorderRadius.circular(4),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: _addressBase == AddressBase.dec
                      ? colors.cursorBg.withValues(alpha: 0.2)
                      : colors.dividerColor.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  'Addr:${_addressBase.label}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: _addressBase == AddressBase.dec ? colors.cursorBg : null,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),

          // Flexible Bytes per row stepper + direct input / presets (1..64)
          Container(
            decoration: BoxDecoration(
              border: Border.all(color: colors.dividerColor),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                InkWell(
                  onTap: _bytesPerRow > 1 ? () => setState(() => _bytesPerRow--) : null,
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 5, vertical: 3),
                    child: Icon(Icons.remove, size: 14),
                  ),
                ),
                Tooltip(
                  message: 'クリックして任意のバイト数(1〜64)やプリセットを選択',
                  child: InkWell(
                    onTap: _openBytesPerRowDialog,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                      child: Text(
                        '$_bytesPerRow B/行',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ),
                InkWell(
                  onTap: _bytesPerRow < 64 ? () => setState(() => _bytesPerRow++) : null,
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 5, vertical: 3),
                    child: Icon(Icons.add, size: 14),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),

          // Encoding selector
          Tooltip(
            message: '右ペインの文字コード',
            child: DropdownButton<TextEncoding>(
              value: _encoding,
              isDense: true,
              underline: const SizedBox.shrink(),
              items: TextEncoding.values
                  .map((e) => DropdownMenuItem(
                        value: e,
                        child: Text(e.label, style: const TextStyle(fontSize: 12.5)),
                      ))
                  .toList(),
              onChanged: (v) {
                if (v != null) setState(() => _encoding = v);
              },
            ),
          ),
          const SizedBox(width: 6),

          _ToolbarButton(
            icon: widget.isDarkMode ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
            tooltip: widget.isDarkMode ? 'ライトテーマへ切替' : 'ダークテーマへ切替',
            onPressed: widget.onToggleTheme,
          ),
          _ToolbarButton(
            icon: Icons.info_outline,
            tooltip: 'Hexel について / Donate / ライセンス',
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => const HexelAboutDialog(),
            ),
          ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildTabBar(HexelColors colors) {
    return Container(
      height: 34,
      decoration: BoxDecoration(
        color: colors.gutterBg,
        border: Border(bottom: BorderSide(color: colors.dividerColor)),
      ),
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        itemCount: _tabs.length,
        itemBuilder: (context, index) {
          final tab = _tabs[index];
          final isActive = index == _activeTabIndex;
          return InkWell(
            onTap: () => setState(() => _activeTabIndex = index),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: isActive ? colors.editorBg : Colors.transparent,
                border: Border(
                  right: BorderSide(color: colors.dividerColor),
                  top: BorderSide(
                    color: isActive ? colors.cursorBg : Colors.transparent,
                    width: 2,
                  ),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    tab.document.isDirty ? '● ${tab.document.name}' : tab.document.name,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: isActive ? FontWeight.w600 : FontWeight.normal,
                      color: tab.document.isDirty ? colors.modifiedText : null,
                    ),
                  ),
                  const SizedBox(width: 8),
                  InkWell(
                    onTap: () => _closeTab(index),
                    borderRadius: BorderRadius.circular(10),
                    child: const Padding(
                      padding: EdgeInsets.all(2),
                      child: Icon(Icons.close, size: 14),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildEmptyState(HexelColors colors) {
    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 460),
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(
              'assets/icon.png',
              width: 88,
              height: 88,
              filterQuality: FilterQuality.medium,
            ),
            const SizedBox(height: 16),
            const Text(
              'Hexel',
              style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold, letterSpacing: 1.0),
            ),
            const SizedBox(height: 6),
            Text(
              '高速・モダンなクロスプラットフォーム バイナリーエディター',
              style: TextStyle(color: colors.offsetText, fontSize: 14),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 28),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: _openFile,
                  icon: const Icon(Icons.folder_open),
                  label: const Text('ファイルを開く'),
                ),
                OutlinedButton.icon(
                  onPressed: _createNewFile,
                  icon: const Icon(Icons.note_add_outlined),
                  label: const Text('新規バイナリー'),
                ),
                OutlinedButton.icon(
                  onPressed: _loadSampleFiles,
                  icon: const Icon(Icons.science_outlined),
                  label: const Text('サンプルで試す（2ファイル）'),
                ),
              ],
            ),
            const SizedBox(height: 24),
            Text(
              'ヒント: ウィンドウにファイルをドラッグ＆ドロップして開けます。\n2つのファイルを同時にドロップすると自動でバイナリ比較(Diff)が開きます。',
              style: TextStyle(color: colors.offsetText, fontSize: 12.5, height: 1.5),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusBar(HexelColors colors, HexEditorController? ctrl) {
    final mono = TextStyle(
      fontFamily: HexelTheme.monoFontFamily,
      fontFamilyFallback: HexelTheme.monoFontFallback,
      fontSize: 12,
      color: colors.offsetText,
    );

    if (ctrl == null) {
      return Container(
        height: 26,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: colors.statusBarBg,
          border: Border(top: BorderSide(color: colors.dividerColor)),
        ),
        child: Row(
          children: [
            Text('Ready', style: mono),
            const Spacer(),
            Text('Hexel v${HexelAppInfo.version}', style: mono),
          ],
        ),
      );
    }

    final offset = ctrl.cursorOffset;
    final byteVal = ctrl.document.byteAt(offset);
    final hexOff = '0x${offset.toRadixString(16).toUpperCase().padLeft(8, '0')}';
    final byteInfo = byteVal == null
        ? 'EOF'
        : '0x${byteVal.toRadixString(16).toUpperCase().padLeft(2, '0')}  '
            'Dec: $byteVal  '
            'Bin: ${byteVal.toRadixString(2).padLeft(8, '0')}';

    return Container(
      height: 26,
      decoration: BoxDecoration(
        color: colors.statusBarBg,
        border: Border(top: BorderSide(color: colors.dividerColor)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: constraints.maxWidth),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: IntrinsicWidth(
                  child: Row(
                    children: [
                      Text('Offset: $hexOff ($offset)', style: mono),
                      if (ctrl.hasSelection) ...[
                        const SizedBox(width: 16),
                        Text(
                          'Sel: 0x${ctrl.selectionStart.toRadixString(16).toUpperCase()}..'
                          '0x${ctrl.selectionEnd.toRadixString(16).toUpperCase()} '
                          '(${ctrl.selectionLength} B)',
                          style: mono.copyWith(color: colors.cursorBg),
                        ),
                      ],
                      const SizedBox(width: 16),
                      Text('Byte: $byteInfo', style: mono),
                      const Spacer(),
                      const SizedBox(width: 16),
                      Text('Size: ${_formatSize(ctrl.document.length)}', style: mono),
                      const SizedBox(width: 16),
                      Text(ctrl.activePane == EditorPane.hex ? 'HEX' : 'TEXT', style: mono),
                      const SizedBox(width: 12),
                      Text(ctrl.insertMode ? 'INS' : 'OVR', style: mono),
                      const SizedBox(width: 12),
                      Text(_encoding.label, style: mono),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ToolbarButton extends StatelessWidget {
  const _ToolbarButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.active = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<HexelColors>()!;
    return IconButton(
      icon: Icon(icon, size: 18),
      tooltip: tooltip,
      padding: const EdgeInsets.all(4),
      constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
      visualDensity: VisualDensity.compact,
      color: active ? colors.cursorBg : null,
      style: active
          ? IconButton.styleFrom(
              backgroundColor: colors.cursorBg.withValues(alpha: 0.14),
            )
          : null,
      onPressed: onPressed,
    );
  }
}
