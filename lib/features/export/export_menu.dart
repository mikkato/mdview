import 'package:flutter/material.dart';

/// Форматы экспорта — arch-app §4.5 (полные конвертеры и SAF-сохранение — волна 3).
enum ExportFormat { pdf, docx, txt }

extension ExportFormatLabel on ExportFormat {
  String get label => switch (this) {
        ExportFormat.pdf => 'PDF',
        ExportFormat.docx => 'DOCX',
        ExportFormat.txt => 'TXT',
      };
}

/// Заглушка экспорт-меню для волн 1–2: popup с disabled-пунктами и tooltip
/// «появится позже» (wave 1–2 — заглушки кнопок, §7 план волн).
class ExportMenu {
  ExportMenu._();

  static const String unavailableTooltip = 'Появится позже';

  /// Показать disabled-меню форматов. Возвращает null всегда (wave 1–2):
  /// ни один пункт не активен.
  static Future<ExportFormat?> show(
      BuildContext context, RelativeRect position) async {
    await showMenu<void>(
      context: context,
      position: position,
      items: [
        for (final f in ExportFormat.values)
          PopupMenuItem<void>(
            enabled: false,
            child: Tooltip(
              message: unavailableTooltip,
              child: Row(
                children: [
                  Icon(_icon(f), size: 18),
                  const SizedBox(width: 10),
                  Text(f.label),
                  const Spacer(),
                  const Icon(Icons.lock_outline, size: 14),
                ],
              ),
            ),
          ),
      ],
    );
    return null;
  }

  static IconData _icon(ExportFormat f) => switch (f) {
        ExportFormat.pdf => Icons.picture_as_pdf_outlined,
        ExportFormat.docx => Icons.description_outlined,
        ExportFormat.txt => Icons.text_snippet_outlined,
      };
}
