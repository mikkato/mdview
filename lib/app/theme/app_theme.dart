import 'package:flutter/material.dart';

/// Material 3 light/dark темы + хуки MarkdownStyleSheet (arch-app §4.4).
///
/// Seed — фирменный индиго mdview; правки markdown-стилей собираются от
/// активной темы через [markdownStyleSheetFor].
ThemeData lightTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF3F51B5));
  return ThemeData(colorScheme: scheme, useMaterial3: true);
}

ThemeData darkTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF7986CB),
    brightness: Brightness.dark,
  );
  return ThemeData(colorScheme: scheme, useMaterial3: true);
}
