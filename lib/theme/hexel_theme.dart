import 'dart:io';

import 'package:flutter/material.dart';

class HexelColors extends ThemeExtension<HexelColors> {
  const HexelColors({
    required this.editorBg,
    required this.headerBg,
    required this.gutterBg,
    required this.dividerColor,
    required this.offsetText,
    required this.hexText,
    required this.hexZeroText,
    required this.asciiText,
    required this.asciiNonPrintable,
    required this.modifiedText,
    required this.activeRowBg,
    required this.selectionBg,
    required this.cursorBg,
    required this.cursorText,
    required this.inactivePaneCursorBorder,
    required this.searchMatchBg,
    required this.activeSearchMatchBg,
    required this.diffModifiedBg,
    required this.diffExtraBg,
    required this.statusBarBg,
  });

  final Color editorBg;
  final Color headerBg;
  final Color gutterBg;
  final Color dividerColor;
  final Color offsetText;
  final Color hexText;
  final Color hexZeroText;
  final Color asciiText;
  final Color asciiNonPrintable;
  final Color modifiedText;
  final Color activeRowBg;
  final Color selectionBg;
  final Color cursorBg;
  final Color cursorText;
  final Color inactivePaneCursorBorder;
  final Color searchMatchBg;
  final Color activeSearchMatchBg;
  final Color diffModifiedBg;
  final Color diffExtraBg;
  final Color statusBarBg;

  static const dark = HexelColors(
    editorBg: Color(0xFF141820),
    headerBg: Color(0xFF1B212C),
    gutterBg: Color(0xFF171C26),
    dividerColor: Color(0xFF2B3445),
    offsetText: Color(0xFF7B8AA6),
    hexText: Color(0xFFE2E8F0),
    hexZeroText: Color(0xFF536076),
    asciiText: Color(0xFF9CD6B8),
    asciiNonPrintable: Color(0xFF475266),
    modifiedText: Color(0xFFFF6B6B),
    activeRowBg: Color(0xFF1D2432),
    selectionBg: Color(0x553B82F6),
    cursorBg: Color(0xFF38BDF8),
    cursorText: Color(0xFF0B1120),
    inactivePaneCursorBorder: Color(0xAA38BDF8),
    searchMatchBg: Color(0x55F59E0B),
    activeSearchMatchBg: Color(0xCCF59E0B),
    diffModifiedBg: Color(0x55EF4444),
    diffExtraBg: Color(0x5510B981),
    statusBarBg: Color(0xFF10141B),
  );

  static const light = HexelColors(
    editorBg: Color(0xFFFAFAFC),
    headerBg: Color(0xFFEDF1F7),
    gutterBg: Color(0xFFF3F5F9),
    dividerColor: Color(0xFFD5DCE6),
    offsetText: Color(0xFF5C6B82),
    hexText: Color(0xFF1E293B),
    hexZeroText: Color(0xFFA0AEC0),
    asciiText: Color(0xFF0F766E),
    asciiNonPrintable: Color(0xFFB8C4D4),
    modifiedText: Color(0xFFDC2626),
    activeRowBg: Color(0xFFEFF4FB),
    selectionBg: Color(0x442563EB),
    cursorBg: Color(0xFF2563EB),
    cursorText: Color(0xFFFFFFFF),
    inactivePaneCursorBorder: Color(0x992563EB),
    searchMatchBg: Color(0x55F59E0B),
    activeSearchMatchBg: Color(0xBBF59E0B),
    diffModifiedBg: Color(0x44EF4444),
    diffExtraBg: Color(0x4410B981),
    statusBarBg: Color(0xFFE5EAF2),
  );

  @override
  HexelColors copyWith({
    Color? editorBg,
    Color? headerBg,
    Color? gutterBg,
    Color? dividerColor,
    Color? offsetText,
    Color? hexText,
    Color? hexZeroText,
    Color? asciiText,
    Color? asciiNonPrintable,
    Color? modifiedText,
    Color? activeRowBg,
    Color? selectionBg,
    Color? cursorBg,
    Color? cursorText,
    Color? inactivePaneCursorBorder,
    Color? searchMatchBg,
    Color? activeSearchMatchBg,
    Color? diffModifiedBg,
    Color? diffExtraBg,
    Color? statusBarBg,
  }) {
    return HexelColors(
      editorBg: editorBg ?? this.editorBg,
      headerBg: headerBg ?? this.headerBg,
      gutterBg: gutterBg ?? this.gutterBg,
      dividerColor: dividerColor ?? this.dividerColor,
      offsetText: offsetText ?? this.offsetText,
      hexText: hexText ?? this.hexText,
      hexZeroText: hexZeroText ?? this.hexZeroText,
      asciiText: asciiText ?? this.asciiText,
      asciiNonPrintable: asciiNonPrintable ?? this.asciiNonPrintable,
      modifiedText: modifiedText ?? this.modifiedText,
      activeRowBg: activeRowBg ?? this.activeRowBg,
      selectionBg: selectionBg ?? this.selectionBg,
      cursorBg: cursorBg ?? this.cursorBg,
      cursorText: cursorText ?? this.cursorText,
      inactivePaneCursorBorder: inactivePaneCursorBorder ?? this.inactivePaneCursorBorder,
      searchMatchBg: searchMatchBg ?? this.searchMatchBg,
      activeSearchMatchBg: activeSearchMatchBg ?? this.activeSearchMatchBg,
      diffModifiedBg: diffModifiedBg ?? this.diffModifiedBg,
      diffExtraBg: diffExtraBg ?? this.diffExtraBg,
      statusBarBg: statusBarBg ?? this.statusBarBg,
    );
  }

  @override
  HexelColors lerp(ThemeExtension<HexelColors>? other, double t) {
    if (other is! HexelColors) return this;
    return HexelColors(
      editorBg: Color.lerp(editorBg, other.editorBg, t)!,
      headerBg: Color.lerp(headerBg, other.headerBg, t)!,
      gutterBg: Color.lerp(gutterBg, other.gutterBg, t)!,
      dividerColor: Color.lerp(dividerColor, other.dividerColor, t)!,
      offsetText: Color.lerp(offsetText, other.offsetText, t)!,
      hexText: Color.lerp(hexText, other.hexText, t)!,
      hexZeroText: Color.lerp(hexZeroText, other.hexZeroText, t)!,
      asciiText: Color.lerp(asciiText, other.asciiText, t)!,
      asciiNonPrintable: Color.lerp(asciiNonPrintable, other.asciiNonPrintable, t)!,
      modifiedText: Color.lerp(modifiedText, other.modifiedText, t)!,
      activeRowBg: Color.lerp(activeRowBg, other.activeRowBg, t)!,
      selectionBg: Color.lerp(selectionBg, other.selectionBg, t)!,
      cursorBg: Color.lerp(cursorBg, other.cursorBg, t)!,
      cursorText: Color.lerp(cursorText, other.cursorText, t)!,
      inactivePaneCursorBorder:
          Color.lerp(inactivePaneCursorBorder, other.inactivePaneCursorBorder, t)!,
      searchMatchBg: Color.lerp(searchMatchBg, other.searchMatchBg, t)!,
      activeSearchMatchBg: Color.lerp(activeSearchMatchBg, other.activeSearchMatchBg, t)!,
      diffModifiedBg: Color.lerp(diffModifiedBg, other.diffModifiedBg, t)!,
      diffExtraBg: Color.lerp(diffExtraBg, other.diffExtraBg, t)!,
      statusBarBg: Color.lerp(statusBarBg, other.statusBarBg, t)!,
    );
  }
}

class HexelTheme {
  static String get monoFontFamily {
    if (Platform.isMacOS) return 'Menlo';
    if (Platform.isWindows) return 'Consolas';
    return 'monospace';
  }

  static List<String> get monoFontFallback => const [
        'JetBrains Mono',
        'Cascadia Mono',
        'Consolas',
        'Menlo',
        'Courier New',
        'monospace',
      ];

  static ThemeData dark() {
    final base = ThemeData.dark(useMaterial3: true);
    return base.copyWith(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF38BDF8),
        brightness: Brightness.dark,
        surface: const Color(0xFF141820),
      ),
      scaffoldBackgroundColor: const Color(0xFF141820),
      extensions: const [HexelColors.dark],
    );
  }

  static ThemeData light() {
    final base = ThemeData.light(useMaterial3: true);
    return base.copyWith(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF2563EB),
        brightness: Brightness.light,
        surface: const Color(0xFFFAFAFC),
      ),
      scaffoldBackgroundColor: const Color(0xFFFAFAFC),
      extensions: const [HexelColors.light],
    );
  }
}
