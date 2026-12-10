import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import '../code_highlight_builder.dart';
import 'markdown_view.dart'
    show MarkdownImagePlaceholder, MarkdownView;

/// Ленивый sliver-рендер >1 МБ — arch-app §4.3.
///
/// Чанк i рендерится MarkdownBody только при попадании в viewport (ленивость
/// sliver'а), addAutomaticKeepAlives: false, RepaintBoundary на чанк.
/// Паттерн sliver-рендера — donor-идеи (не код): gpt_markdown/lib/plusparse/sliver.dart,
/// flutter-smooth-markdown «viewport-based rendering».
class ChunkedMarkdownView extends StatelessWidget {
  const ChunkedMarkdownView({super.key, required this.chunks});

  final List<String> chunks;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final styleSheet = MarkdownView.styleSheetFor(context);
    final highlighter =
        MarkdownCodeHighlighter(brightness: theme.brightness);

    return CustomScrollView(
      slivers: [
        SliverList.builder(
          itemCount: chunks.length,
          addAutomaticKeepAlives: false,
          addRepaintBoundaries: false,
          itemBuilder: (context, index) => RepaintBoundary(
            key: ValueKey(index),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: MarkdownBody(
                data: chunks[index],
                selectable: true,
                extensionSet: md.ExtensionSet.gitHubFlavored,
                styleSheet: styleSheet,
                syntaxHighlighter: highlighter,
                imageBuilder: (uri, title, alt) =>
                    MarkdownImagePlaceholder(uri: uri, alt: alt),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
