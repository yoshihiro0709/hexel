import 'package:flutter/material.dart';

import 'screens/hexel_home.dart';
import 'theme/hexel_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const HexelApp());
}

class HexelApp extends StatefulWidget {
  const HexelApp({super.key});

  @override
  State<HexelApp> createState() => _HexelAppState();
}

class _HexelAppState extends State<HexelApp> {
  bool _isDarkMode = true;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Hexel',
      debugShowCheckedModeBanner: false,
      theme: HexelTheme.light(),
      darkTheme: HexelTheme.dark(),
      themeMode: _isDarkMode ? ThemeMode.dark : ThemeMode.light,
      home: HexelHomeScreen(
        isDarkMode: _isDarkMode,
        onToggleTheme: () => setState(() => _isDarkMode = !_isDarkMode),
      ),
    );
  }
}
