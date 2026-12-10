import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import '../code_highlight_builder.dart';
import '../table_builder.dart';

/// Полный рендер документа ≤1 МБ — arch-app §4.2.
class MarkdownView extends StatelessWidget {
  const MarkdownView({super.key, required this.data});

  final String data;

  static MarkdownStyleSheet styleSheetFor(BuildContext context) {
    final theme = Theme.of(context);
    final base = MarkdownStyleSheet.fromTheme(theme).copyWith(
      p: theme.textTheme.bodyMedium,
    );
    return applyGfmTableLayout(base);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return MarkdownBody(
      data: data,
      selectable: true,
      // GFM: таблицы, task list, strikethrough, autolink — явный set обязателен.
      extensionSet: md.ExtensionSet.gitHubFlavored,
      styleSheet: styleSheetFor(context),
      syntaxHighlighter:
          MarkdownCodeHighlighter(brightness: theme.brightness),
      imageBuilder: (uri, title, alt) => MarkdownImagePlaceholder(
        uri: uri,
        alt: alt,
      ),
    );
  }
}

/// Изображения: сетевые — Image.network с errorWidget; относительные локальные
/// пути не резолвятся из content:// — placeholder с alt (v1).
/// Паттерн errorWidget: gpt_markdown/lib/custom_widgets/custom_error_image.dart
/// (BSD-3, donor-идея).
class MarkdownImagePlaceholder extends StatelessWidget {
  const MarkdownImagePlaceholder({
    super.key,
    required this.uri,
    this.alt,
  });

  final Uri uri;
  final String? alt;

  bool get _isNetwork => uri.scheme == 'http' || uri.scheme == 'https';

  @override
  Widget build(BuildContext context) {
    if (!_isNetwork) {
      return _placeholder(context,
          message: alt == null || alt!.isEmpty ? 'изображение' : alt!);
    }
    return Image.network(
      uri.toString(),
      semanticLabel: alt,
      errorBuilder: (context, error, stack) =>
          _placeholder(context, message: alt ?? 'изображение недоступно'),
      loadingBuilder: (context, child, progress) =>
          progress == null ? child : const _ImageLoadingBox(),
    );
  }

  Widget _placeholder(BuildContext context, {required String message}) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      constraints: const BoxConstraints(maxHeight: 240),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.image_not_supported_outlined, color: scheme.outline),
          const SizedBox(width: 8),
          Flexible(
            child: Text(message,
                style: Theme.of(context).textTheme.bodySmall),
          ),
        ],
      ),
    );
  }
}

class _ImageLoadingBox extends StatelessWidget {
  const _ImageLoadingBox();

  @override
  Widget build(BuildContext context) => const SizedBox(
        height: 80,
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
}
