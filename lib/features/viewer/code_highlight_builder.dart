import 'package:flutter/material.dart';
import 'package:flutter_highlight/themes/atom-one-dark.dart';
import 'package:flutter_highlight/themes/atom-one-light.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
// Полная версия: этот экземпляр регистрирует allLanguages (в отличие от
// highlight_core, где реестр пуст).
import 'package:highlight/highlight.dart' show highlight, Node;

/// syntaxHighlighter → flutter_highlight — arch-app §4.2.
///
/// flutter_markdown_plus вызывает format(source) БЕЗ языка (класс `language-x`
/// теряется в его внутреннем pre-билдере), поэтому язык определяется
/// auto-detection'ом highlight.js; неизвестный язык/сбой разбора — monospace
/// без подсветки (в highlight parse() неизвестный язык легален: fallback plaintext).
///
/// AtomOneDark-подобная тема в dark, AtomOneLight в light.
class MarkdownCodeHighlighter implements SyntaxHighlighter {
  MarkdownCodeHighlighter({required this.brightness, this.fontSize = 13.5});

  final Brightness brightness;
  final double fontSize;

  /// Точка входа SyntaxHighlighter: мягкий auto-detect языка по содержимому.
  @override
  TextSpan format(String source) {
    // Ревью fix #4: highlight.parse(autoDetection: true) возвращает Result с
    // nodes уже победившего языка (_parseAuto прогоняет кандидатов и отдаёт
    // лучший результат целиком) — повторный parse(language: detected) был
    // вторым полным разбором того же блока и убран.
    try {
      final result = highlight.parse(source, autoDetection: true);
      if ((result.relevance ?? 0) <= 0 ||
          result.language == null ||
          result.nodes == null) {
        return _plain(source);
      }
      return TextSpan(style: _base(), children: _convert(result.nodes!, _theme()));
    } catch (_) {
      return _plain(source);
    }
  }

  /// Подсветка с явным языком (если вызывающий код его извлёк из AST).
  TextSpan formatWithLanguage(String source, String? language) {
    if (language == null) return _plain(source);
    try {
      final nodes = highlight.parse(source, language: language).nodes;
      if (nodes == null) return _plain(source);
      return TextSpan(style: _base(), children: _convert(nodes, _theme()));
    } catch (_) {
      // битый/неизвестный разбор — monospace без подсветки
      return _plain(source);
    }
  }

  Map<String, TextStyle> _theme() =>
      brightness == Brightness.dark ? atomOneDarkTheme : atomOneLightTheme;

  TextStyle _base() {
    final theme = _theme();
    return TextStyle(
      fontFamily: 'monospace',
      fontSize: fontSize,
      color: theme['root']?.color ??
          (brightness == Brightness.dark
              ? const Color(0xFFABB2BF)
              : const Color(0xFF383A42)),
    );
  }

  TextSpan _plain(String source) => TextSpan(style: _base(), text: source);

  List<TextSpan> _convert(List<Node> nodes, Map<String, TextStyle> theme) {
    final spans = <TextSpan>[];
    for (final node in nodes) {
      final className = node.className;
      final value = node.value;
      final children = node.children;
      if (value != null) {
        spans.add(TextSpan(
            text: value, style: className == null ? null : theme[className]));
      } else if (children != null) {
        spans.add(TextSpan(
          style: className == null ? null : theme[className],
          children: _convert(children, theme),
        ));
      }
    }
    return spans;
  }
}
