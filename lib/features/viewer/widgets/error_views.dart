import 'package:flutter/material.dart';

/// Экраны ошибок вьюера — arch-app §4.6.
/// Все — с PopScope-совместимым поведением (обычный back, никакого кастома).
class ErrorViews {
  ErrorViews._();

  static Widget binary(BuildContext context) => _ErrorScaffold(
        icon: Icons.memory,
        title: 'Файл не является текстовым',
        message: 'mdview открывает только текстовые Markdown-файлы.',
        actionLabel: 'Закрыть',
        onAction: () => Navigator.of(context).maybePop(),
      );

  static Widget tooLarge(BuildContext context) => _ErrorScaffold(
        icon: Icons.compress,
        title: 'Файл больше 20 МБ',
        message: 'Такие файлы не поддерживаются просмотрщиком.',
        actionLabel: 'Закрыть',
        onAction: () => Navigator.of(context).maybePop(),
      );

  /// «Похоже, это не Markdown» + «Открыть как текст» (переход на PlainDocument
  /// обрабатывает вьюер через onOpenAsText).
  static Widget notMarkdown(BuildContext context,
          {required VoidCallback onOpenAsText}) =>
      _ErrorScaffold(
        icon: Icons.help_outline,
        title: 'Похоже, это не Markdown',
        message: 'Расширение или содержимое не похоже на Markdown-документ.',
        actionLabel: 'Открыть как текст',
        onAction: onOpenAsText,
      );
}

class _ErrorScaffold extends StatelessWidget {
  const _ErrorScaffold({
    required this.icon,
    required this.title,
    required this.message,
    required this.actionLabel,
    required this.onAction,
  });

  final IconData icon;
  final String title;
  final String message;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 56, color: scheme.outline),
            const SizedBox(height: 16),
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(message,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: 24),
            FilledButton.tonal(onPressed: onAction, child: Text(actionLabel)),
          ],
        ),
      ),
    );
  }
}
