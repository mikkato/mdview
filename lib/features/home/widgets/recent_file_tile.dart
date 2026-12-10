import 'package:flutter/material.dart';

import '../../../core/storage/recent_files_store.dart';

/// Плитка недавнего файла — arch-app §5: имя, «2 дня назад · 12 КБ»,
/// чип «cache» если URI мёртв/нет; dismiss = удаление из recent.
class RecentFileTile extends StatelessWidget {
  const RecentFileTile({
    super.key,
    required this.entry,
    required this.onTap,
    required this.onDismissed,
  });

  final RecentEntry entry;
  final VoidCallback onTap;
  final VoidCallback onDismissed;

  static String humanSize(int bytes) {
    final kb = bytes / 1024;
    if (kb < 1) return '<1 КБ';
    if (kb < 1024) return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} КБ';
    return '${(kb / 1024).toStringAsFixed(1)} МБ';
  }

  static String humanAge(DateTime openedAt, {DateTime? now}) {
    final delta = (now ?? DateTime.now()).difference(openedAt);
    if (delta.inMinutes < 1) return 'только что';
    if (delta.inMinutes < 60) return '${delta.inMinutes} мин назад';
    if (delta.inHours < 24) return '${delta.inHours} ч назад';
    final days = delta.inDays;
    if (days == 1) return '1 день назад';
    if (days < 5) return '$days дня назад';
    return '$days дней назад';
  }

  @override
  Widget build(BuildContext context) {
    return Dismissible(
      key: ValueKey('recent_${entry.id}'),
      direction: DismissDirection.endToStart,
      onDismissed: (_) => onDismissed(),
      background: Container(
        color: Theme.of(context).colorScheme.errorContainer,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        child: Icon(Icons.delete_outline,
            color: Theme.of(context).colorScheme.onErrorContainer),
      ),
      child: ListTile(
        leading: const Icon(Icons.description_outlined),
        title: Text(entry.name,
            maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(
            '${humanAge(entry.openedAt)} · ${humanSize(entry.sizeBytes)}'),
        trailing: entry.uriString == null || !entry.persisted
            ? Tooltip(
                message: 'Открывается из кэш-копии',
                child: Chip(
                  label: const Text('cache'),
                  visualDensity: VisualDensity.compact,
                  labelStyle: Theme.of(context).textTheme.labelSmall,
                ),
              )
            : null,
        onTap: onTap,
      ),
    );
  }
}
