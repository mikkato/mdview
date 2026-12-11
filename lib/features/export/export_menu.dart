import 'package:flutter/material.dart';

/// Форматы экспорта — arch-app §4.5; конвертеры подключены волной 3
/// (docs/swarm/2026-12-10/arch-converters.md).
enum ExportFormat { pdf, docx, txt }

extension ExportFormatLabel on ExportFormat {
  String get label => switch (this) {
        ExportFormat.pdf => 'PDF',
        ExportFormat.docx => 'DOCX',
        ExportFormat.txt => 'TXT',
      };

  IconData get icon => switch (this) {
        ExportFormat.pdf => Icons.picture_as_pdf_outlined,
        ExportFormat.docx => Icons.description_outlined,
        ExportFormat.txt => Icons.text_snippet_outlined,
      };
}

/// Popup-меню выбора формата экспорта (волна 3 — пункты активны, выбор
/// обрабатывает ViewerScreen._export → ExportService).
class ExportMenu {
  ExportMenu._();

  /// Показать меню форматов; вернуть выбранный формат или null (отмена).
  static Future<ExportFormat?> show(
      BuildContext context, RelativeRect position) {
    return showMenu<ExportFormat>(
      context: context,
      position: position,
      items: [
        for (final f in ExportFormat.values)
          PopupMenuItem<ExportFormat>(
            value: f,
            child: Row(
              children: [
                Icon(_icon(f), size: 18),
                const SizedBox(width: 10),
                Text(f.label),
              ],
            ),
          ),
      ],
    );
  }

  static IconData _icon(ExportFormat f) => switch (f) {
        ExportFormat.pdf => Icons.picture_as_pdf_outlined,
        ExportFormat.docx => Icons.description_outlined,
        ExportFormat.txt => Icons.text_snippet_outlined,
      };
}
