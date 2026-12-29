import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/value_inspector.dart';
import '../theme/hexel_theme.dart';
import 'hex_editor_controller.dart';

/// Compact 1-line bottom inspector bar for stepping through fixed-width
/// (8/16/24/32/64 bit) and custom sub-bit (e.g. 12/14 bit + right shift)
/// signed/unsigned/float values in Little or Big Endian.
class ValueInspectorBar extends StatelessWidget {
  const ValueInspectorBar({
    super.key,
    required this.controller,
    required this.config,
    required this.onConfigChanged,
    required this.onStepPrev,
    required this.onStepNext,
    required this.onClose,
  });

  final HexEditorController controller;
  final InspectorConfig config;
  final ValueChanged<InspectorConfig> onConfigChanged;
  final VoidCallback onStepPrev;
  final VoidCallback onStepNext;
  final VoidCallback onClose;

  List<int> _effectiveBitPresets(int maxBits) {
    const candidates = [64, 48, 32, 24, 22, 20, 18, 16, 14, 12, 10, 8, 6, 4];
    final list = <int>[maxBits];
    for (final c in candidates) {
      if (c < maxBits && !list.contains(c)) {
        list.add(c);
      }
    }
    if (!list.contains(config.effectiveBits) && config.effectiveBits <= maxBits) {
      list.add(config.effectiveBits);
      list.sort((a, b) => b.compareTo(a));
    }
    return list;
  }

  Future<void> _openCustomBitsDialog(BuildContext context) async {
    final maxBits = config.bitWidth.bits;
    final ctrl = TextEditingController(text: '${config.effectiveBits}');
    final result = await showDialog<int>(
      context: context,
      builder: (ctx) {
        String? error;
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            void submit() {
              final v = int.tryParse(ctrl.text.trim());
              if (v == null || v < 1 || v > maxBits) {
                setDialogState(() => error = '1〜$maxBits の整数で入力してください');
                return;
              }
              Navigator.of(ctx).pop(v);
            }

            return AlertDialog(
              title: const Text('有効ビット数を指定'),
              content: SizedBox(
                width: 320,
                child: TextField(
                  controller: ctrl,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: '有効ビット数 (1〜$maxBits)',
                    hintText: '例: 12 (BM1422), 14 (STM IMU), 24 (ADS1294)',
                    errorText: error,
                    border: const OutlineInputBorder(),
                  ),
                  onSubmitted: (_) => submit(),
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
    ctrl.dispose();
    if (result != null) {
      onConfigChanged(config.copyWith(effectiveBits: result));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<HexelColors>()!;
    final baseOffset = controller.hasSelection ? controller.selectionStart : controller.cursorOffset;
    final result = ValueInspectorEngine.decode(controller.document, baseOffset, config);
    final byteLen = config.bitWidth.byteLength;

    final mono = TextStyle(
      fontFamily: HexelTheme.monoFontFamily,
      fontFamilyFallback: HexelTheme.monoFontFallback,
      fontSize: 13,
    );

    final availableTypes = config.bitWidth.supportsFloat
        ? InspectorValueType.values
        : const [InspectorValueType.signed, InspectorValueType.unsigned];

    final presets = _effectiveBitPresets(config.bitWidth.bits);

    return Container(
      height: 42,
      decoration: BoxDecoration(
        color: colors.headerBg,
        border: Border(top: BorderSide(color: colors.dividerColor)),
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
                      Icon(Icons.calculate_outlined, size: 17, color: colors.cursorBg),
                      const SizedBox(width: 6),

                      // Endian selector
                      DropdownButton<InspectorEndian>(
                        value: config.endian,
                        isDense: true,
                        underline: const SizedBox.shrink(),
                        items: InspectorEndian.values
                            .map((e) => DropdownMenuItem(
                                  value: e,
                                  child: Text(e.label, style: const TextStyle(fontSize: 12.5)),
                                ))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) onConfigChanged(config.copyWith(endian: v));
                        },
                      ),
                      const SizedBox(width: 6),

                      // Container bit width selector (8/16/24/32/64)
                      DropdownButton<InspectorBitWidth>(
                        value: config.bitWidth,
                        isDense: true,
                        underline: const SizedBox.shrink(),
                        items: InspectorBitWidth.values
                            .map((w) => DropdownMenuItem(
                                  value: w,
                                  child: Text(
                                    '${w.label} (${w.byteLength}B)',
                                    style: const TextStyle(fontSize: 12.5),
                                  ),
                                ))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) onConfigChanged(config.copyWith(bitWidth: v));
                        },
                      ),
                      const SizedBox(width: 6),

                      // Signed / Unsigned / Float selector
                      DropdownButton<InspectorValueType>(
                        value: config.valueType,
                        isDense: true,
                        underline: const SizedBox.shrink(),
                        items: availableTypes
                            .map((t) => DropdownMenuItem(
                                  value: t,
                                  child: Text(t.label, style: const TextStyle(fontSize: 12.5)),
                                ))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) onConfigChanged(config.copyWith(valueType: v));
                        },
                      ),

                      // Effective bits & right shift (for integer / sensor bit-fields)
                      if (config.valueType != InspectorValueType.float) ...[
                        const SizedBox(width: 6),
                        Tooltip(
                          message: '有効ビット数（12bit/14bitセンサー等の符号拡張ビット幅）',
                          child: DropdownButton<int>(
                            value: config.effectiveBits,
                            isDense: true,
                            underline: const SizedBox.shrink(),
                            items: [
                              for (final b in presets)
                                DropdownMenuItem(
                                  value: b,
                                  child: Text(
                                    '有効:${b}b',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: b != config.bitWidth.bits ? colors.cursorBg : null,
                                    ),
                                  ),
                                ),
                              const DropdownMenuItem(
                                value: -1,
                                child: Text('任意指定...', style: TextStyle(fontSize: 12)),
                              ),
                            ],
                            onChanged: (v) {
                              if (v == null) return;
                              if (v == -1) {
                                _openCustomBitsDialog(context);
                              } else {
                                onConfigChanged(config.copyWith(effectiveBits: v));
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 4),
                        Tooltip(
                          message: '右シフト量（左詰めデータ用：例 14bit左詰め → >>2）',
                          child: DropdownButton<int>(
                            value: config.rightShift,
                            isDense: true,
                            underline: const SizedBox.shrink(),
                            items: [
                              for (int s = 0; s <= 7; s++)
                                DropdownMenuItem(
                                  value: s,
                                  child: Text(
                                    '>>$s',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: s > 0 ? colors.cursorBg : null,
                                    ),
                                  ),
                                ),
                            ],
                            onChanged: (v) {
                              if (v != null) onConfigChanged(config.copyWith(rightShift: v));
                            },
                          ),
                        ),
                      ],

                      const VerticalDivider(width: 18, indent: 8, endIndent: 8),

                      // Offset + raw hex + decoded decimal value
                      Text(
                        '0x${baseOffset.toRadixString(16).toUpperCase()}',
                        style: mono.copyWith(color: colors.offsetText, fontSize: 12),
                      ),
                      if (result.hexBytes.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Text(
                          '[${result.hexBytes}]',
                          style: mono.copyWith(color: colors.offsetText, fontSize: 12),
                        ),
                      ],
                      const SizedBox(width: 10),
                      SelectableText(
                        result.formattedValue,
                        style: mono.copyWith(
                          fontSize: 14.5,
                          fontWeight: FontWeight.bold,
                          color: result.insufficientBytes ? colors.modifiedText : colors.cursorBg,
                        ),
                      ),
                      if (!result.insufficientBytes) ...[
                        const SizedBox(width: 4),
                        IconButton(
                          icon: const Icon(Icons.copy, size: 15),
                          tooltip: '値をコピー (${result.rawValue})',
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.all(4),
                          constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: result.rawValue));
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('コピーしました: ${result.rawValue}'),
                                duration: const Duration(seconds: 2),
                                behavior: SnackBarBehavior.floating,
                              ),
                            );
                          },
                        ),
                      ],

                      const Spacer(),
                      const SizedBox(width: 12),

                      // Step Prev / Next by byteLength
                      OutlinedButton.icon(
                        onPressed: baseOffset >= byteLen ? onStepPrev : null,
                        icon: const Icon(Icons.chevron_left, size: 16),
                        label: Text('前へ (-${byteLen}B)', style: const TextStyle(fontSize: 12)),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        ),
                      ),
                      const SizedBox(width: 6),
                      FilledButton.tonalIcon(
                        onPressed: baseOffset + byteLen < controller.document.length ? onStepNext : null,
                        icon: const Icon(Icons.chevron_right, size: 16),
                        iconAlignment: IconAlignment.end,
                        label: Text('次へ (+${byteLen}B)', style: const TextStyle(fontSize: 12)),
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton(
                        icon: const Icon(Icons.close, size: 17),
                        tooltip: 'インスペクタを閉じる',
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.all(4),
                        constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                        onPressed: onClose,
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
}
