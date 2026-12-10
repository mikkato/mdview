/// Экспорт-диспетчер волны 3: md-текст → байты формата → сохранение.
/// Спека: docs/swarm/2026-12-10/arch-converters.md §7-§8 + решение владельца
/// 10.12: экспорт = SAF «Сохранить как…» (дефолт) + быстрый «В Downloads»
/// (MediaStore, без разрешений в манифесте); картинки — локальные файлы рядом с
/// документом, сеть/отсутствующие — placeholder (OQ-4).
library;

import 'dart:io';

import 'package:file_picker/file_picker.dart';

import '../../core/documents/opened_document.dart';
import '../../src/converters/converters.dart';
import '../../src/converters/fonts.dart';
import '../../src/converters/naming.dart';
import '../intents/intent_bridge.dart';
import 'export_menu.dart';

class ExportException implements Exception {
  const ExportException(this.code, [this.message]);
  final String code;
  final String? message;
  @override
  String toString() => 'ExportException($code${message == null ? '' : ': $message'})';
}

class ExportResult {
  const ExportResult({required this.displayName, required this.tempFile});

  /// Как файл реально называется после сохранения (SAF/MediaStore могли
  /// скорректировать имя при коллизии).
  final String displayName;

  /// Временная копия результата (для share_plus после успеха).
  final File tempFile;
}

class ExportService {
  ExportService._();

  static String mimeOf(ExportFormat f) => switch (f) {
        ExportFormat.pdf => 'application/pdf',
        ExportFormat.docx =>
          'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        ExportFormat.txt => 'text/plain',
      };

  static String extOf(ExportFormat f) => switch (f) {
        ExportFormat.pdf => 'pdf',
        ExportFormat.docx => 'docx',
        ExportFormat.txt => 'txt',
      };

  /// Сгенерировать байты формата в temp-файл. Возвращает File (расширение
  /// гарантировано, base — suggestedName от имени документа).
  static Future<File> renderToTemp(
      String markdown, ExportFormat format, String documentName,
      {ImageResolver? imageResolver}) async {
    final fileName = suggestedName(documentName, extOf(format));
    final tmp = File(
        resolveCollision('${Directory.systemTemp.path}/$fileName'));
    switch (format) {
      case ExportFormat.pdf:
        final fonts = await PdfFonts.fromAssets();
        final bytes = await Converters.toPdfBytes(markdown,
            fonts: fonts,
            imageResolver: imageResolver,
            title: documentName);
        await tmp.writeAsBytes(bytes, flush: true);
      case ExportFormat.docx:
        final bytes =
            await Converters.toDocxBytes(markdown, title: documentName);
        await tmp.writeAsBytes(bytes, flush: true);
      case ExportFormat.txt:
        await tmp.writeAsString(Converters.toTxt(markdown), flush: true);
    }
    return tmp;
  }

  /// Рендер с резолвом картинок от папки исходного документа (§7).
  static Future<File> renderToTempWithImages(
          String markdown, ExportFormat format, OpenedDocument document) =>
      renderToTemp(markdown, format, document.name,
          imageResolver: localImageResolver(document));

  /// ImageResolver §7: относительный путь резолвится от папки исходного
  /// документа; сеть и отсутствующие файлы → null (placeholder). SVG/GIF —
  /// null (sniffImage их отсекает).
  static ImageResolver localImageResolver(OpenedDocument document) {
    final dir = File(document.localFile).parent.path;
    return (url) async {
      if (url.startsWith('http://') ||
          url.startsWith('https://') ||
          url.startsWith('data:')) {
        return null; // OQ-4: без сети при экспорте
      }
      try {
        final clean = Uri.tryParse(url)?.path ?? url;
        final f = File(clean.startsWith('/')
            ? clean
            : '$dir/${clean.replaceAll(r'\', '/')}');
        if (!f.existsSync()) return null;
        final len = f.statSync().size;
        if (len == 0 || len > 20 * 1024 * 1024) return null;
        return sniffImage(await f.readAsBytes());
      } catch (_) {
        return null;
      }
    };
  }

  /// Быстрый путь «В Downloads» (нативный MediaStore через mdview/intents).
  static Future<ExportResult> saveToDownloads(
      File rendered, ExportFormat format, String suggestedName) async {
    final bytes = await rendered.readAsBytes();
    final name = await IntentBridge.saveToDownloads(
        fileName: suggestedName, mime: mimeOf(format), bytes: bytes);
    return ExportResult(displayName: name, tempFile: rendered);
  }

  /// SAF «Сохранить как…» — file_picker.saveFile() (ACTION_CREATE_DOCUMENT
  /// под капотом android_file_picker; обоснование выбора — в отчёте волны).
  static Future<ExportResult?> saveWithDialog(
      File rendered, ExportFormat format, String suggestedName) async {
    final bytes = await rendered.readAsBytes();
    final uri = await FilePicker.saveFile(
      fileName: suggestedName,
      bytes: bytes,
      mimeType: mimeOf(format),
      dialogTitle: 'Сохранить как…',
    );
    if (uri == null) return null; // пользователь отменил
    // SAF мог сменить расширение (диалог принуждает mime-фильтр) — уточняем
    final name = uri.scheme == 'content'
        ? (await IntentBridge.resolveDisplayName(uri)) ?? suggestedName
        : uri.path.split('/').last;
    return ExportResult(displayName: name, tempFile: rendered);
  }
}
