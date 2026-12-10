import 'package:flutter/material.dart';

import '../../../core/documents/opened_document.dart';
import '../../../core/settings/settings_store.dart';
import '../../../core/settings/theme_mode_notifier.dart';

/// Модалка «инфо» — arch-app §4.5: имя, размер, кол-во строк, источник,
/// режим доступа, переключатель темы.
class InfoSheet extends StatefulWidget {
  const InfoSheet({
    super.key,
    required this.document,
    required this.settings,
    this.lineCount,
    this.sourceLabel = 'файл',
  });

  final OpenedDocument document;
  final SettingsStore settings;
  final int? lineCount;
  final String sourceLabel;

  static Future<void> show(BuildContext context,
      {required OpenedDocument document,
      required SettingsStore settings,
      int? lineCount,
      String sourceLabel = 'файл'}) {
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => InfoSheet(
        document: document,
        settings: settings,
        lineCount: lineCount,
        sourceLabel: sourceLabel,
      ),
    );
  }

  @override
  State<InfoSheet> createState() => _InfoSheetState();
}

class _InfoSheetState extends State<InfoSheet> {
  ThemeMode _mode = ThemeMode.system;

  @override
  void initState() {
    super.initState();
    widget.settings.themeMode().then((m) {
      if (mounted) setState(() => _mode = m);
    });
  }

  String get _sizeLabel {
    final kb = widget.document.sizeBytes / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} КБ';
    return '${(kb / 1024).toStringAsFixed(2)} МБ';
  }

  String get _accessLabel {
    final doc = widget.document;
    if (doc.persisted) return 'persistable';
    if (doc.sourceUri != null) return 'grant-only';
    return 'cache-only';
  }

  @override
  Widget build(BuildContext context) {
    final doc = widget.document;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(doc.name,
                style: Theme.of(context).textTheme.titleMedium,
                maxLines: 2,
                overflow: TextOverflow.ellipsis),
            const SizedBox(height: 12),
            _row(context, 'Размер', _sizeLabel),
            if (widget.lineCount != null)
              _row(context, 'Строк', '${widget.lineCount}'),
            _row(context, 'Источник', widget.sourceLabel),
            _row(context, 'Доступ', _accessLabel),
            const Divider(height: 28),
            Text('Тема', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 8),
            SegmentedButton<ThemeMode>(
              segments: const [
                ButtonSegment(
                    value: ThemeMode.system,
                    icon: Icon(Icons.brightness_auto),
                    label: Text('Система')),
                ButtonSegment(
                    value: ThemeMode.light,
                    icon: Icon(Icons.light_mode_outlined),
                    label: Text('Светлая')),
                ButtonSegment(
                    value: ThemeMode.dark,
                    icon: Icon(Icons.dark_mode_outlined),
                    label: Text('Тёмная')),
              ],
              selected: {_mode},
              onSelectionChanged: (sel) {
                setState(() => _mode = sel.first);
                widget.settings.setThemeMode(sel.first);
                // MdviewApp слушает ту же настройку через ValueNotifier в app.dart.
                ThemeModeChangeNotifier.notify(sel.first);
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            SizedBox(
              width: 96,
              child: Text(k,
                  style: Theme.of(context)
                      .textTheme
                      .bodyMedium
                      ?.copyWith(color: Theme.of(context).colorScheme.outline)),
            ),
            Expanded(
                child: Text(v, style: Theme.of(context).textTheme.bodyMedium)),
          ],
        ),
      );
}
