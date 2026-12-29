import 'package:flutter/material.dart';

/// Dialog for jumping to a hex, decimal, or relative offset (Ctrl/Cmd+G).
class GotoOffsetDialog extends StatefulWidget {
  const GotoOffsetDialog({
    super.key,
    required this.currentOffset,
    required this.documentLength,
  });

  final int currentOffset;
  final int documentLength;

  @override
  State<GotoOffsetDialog> createState() => _GotoOffsetDialogState();
}

class _GotoOffsetDialogState extends State<GotoOffsetDialog> {
  final _controller = TextEditingController();
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller.text = '0x${widget.currentOffset.toRadixString(16).toUpperCase()}';
    _controller.selection = TextSelection(baseOffset: 0, extentOffset: _controller.text.length);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final raw = _controller.text.trim();
    if (raw.isEmpty) return;

    int? target;
    if (raw.startsWith('+') || raw.startsWith('-')) {
      final sign = raw.startsWith('-') ? -1 : 1;
      final rest = raw.substring(1).trim();
      final delta = _parseNumber(rest);
      if (delta != null) {
        target = widget.currentOffset + sign * delta;
      }
    } else if (raw.startsWith('#')) {
      target = int.tryParse(raw.substring(1));
    } else {
      target = _parseNumber(raw);
    }

    if (target == null) {
      setState(() => _error = '無効なオフセットです（例: 1A00, 0x1A00, #4096, +16）');
      return;
    }

    final maxOff = widget.documentLength > 0 ? widget.documentLength - 1 : 0;
    Navigator.of(context).pop(target.clamp(0, maxOff));
  }

  int? _parseNumber(String s) {
    if (s.startsWith('0x') || s.startsWith('0X')) {
      return int.tryParse(s.substring(2), radix: 16);
    }
    return int.tryParse(s, radix: 16);
  }

  @override
  Widget build(BuildContext context) {
    final maxHex = (widget.documentLength > 0 ? widget.documentLength - 1 : 0)
        .toRadixString(16)
        .toUpperCase();

    return AlertDialog(
      title: const Text('アドレスへジャンプ'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _controller,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'オフセット（16進数 / #10進数 / ±相対）',
                hintText: '例: 0x100, 1A00, #256, +16',
                errorText: _error,
                border: const OutlineInputBorder(),
              ),
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 8),
            Text(
              '有効範囲: 0x0 〜 0x$maxHex (${widget.documentLength} bytes)',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('キャンセル'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('移動'),
        ),
      ],
    );
  }
}
