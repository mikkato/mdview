/// Экспорт-диспетчер волны 3: md-текст → байты формата → сохранение.
/// Спека: docs/swarm/2026-12-10/arch-converters.md §7-§8 + решение владельца
/// 10.12: экспорт = SAF «Сохранить как…» (дефолт) + быстрый «В Downloads»
/// (MediaStore, без разрешений в манифесте); картинки — локальные файлы рядом с
/// документом, сеть/отсутствующие — placeholder (OQ-4).
library;

import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';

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

  /// Сгенерировать байты формата в temp-файл. Конвертация (парсинг, шрифты,
  /// PDF-layout, zip) уходит в compute() — UI-изол не блокируется (ревью fix #1).
  /// Каналу сохранения отдаются готовые байты.
  static Future<File> renderToTemp(
      String markdown, ExportFormat format, String documentName,
      {ImageResolver? imageResolver}) async {
    // imageResolver — замыкание, через границу изола не едет: реальный
    // экспорт-путь — renderToTempFromPath (резолвер строится внутри изола
    // из imageDir). Этот метод остаётся для тестов/hot-path без картинок.
    final fileName = suggestedName(documentName, extOf(format));
    final tmp = File(
        resolveCollision('${Directory.systemTemp.path}/$fileName'));
    final bytes = await _convertBytes(
        _ExportJob(
            markdown: markdown,
            formatIndex: format.index,
            documentName: documentName,
            fontBytes: format == ExportFormat.pdf
                ? await loadPdfFontBytes()
                : const {},
            imageDir: null),
        inlineResolver: imageResolver);
    await tmp.writeAsBytes(bytes, flush: true);
    return tmp;
  }

  /// Основной путь UI-экспорта: файл читается, декодируется и конвертируется
  /// целиком в worker-изоле; локальные картинки резолвятся от [imageDir]
  /// внутри изола (dart:io там доступен). (ревью fix #1)
  static Future<File> renderToTempFromPath(
      String sourcePath, ExportFormat format, String documentName) async {
    final fileName = suggestedName(documentName, extOf(format));
    final tmp = File(
        resolveCollision('${Directory.systemTemp.path}/$fileName'));
    final bytes = await _convertBytes(_ExportJob(
      markdown: null,
      sourcePath: sourcePath,
      formatIndex: format.index,
      documentName: documentName,
      fontBytes:
          format == ExportFormat.pdf ? await loadPdfFontBytes() : const {},
      imageDir: File(sourcePath).parent.path,
    ));
    await tmp.writeAsBytes(bytes, flush: true);
    return tmp;
  }

  /// Один compute()-вызов на экспорт. Возвращает готовые байты формата.
  static Future<Uint8List> _convertBytes(_ExportJob job,
      {ImageResolver? inlineResolver}) async {
    if (inlineResolver != null) {
      // тестовый путь с инъекционным резолвером: конвертация без картинок из
      // файловой системы, но тоже в изоле (шрифты уже байтами в job).
      return compute(_runExportWithResolver, _JobWithResolver(job, inlineResolver));
    }
    return compute(_runExport, job);
  }

  /// Байты 5 TTF из ассетов — только на UI-изоле (rootBundle недоступен в
  /// compute), дальше едут в job как `Map<String, Uint8List>`.
  static Future<Map<String, Uint8List>> loadPdfFontBytes() async {
    final fonts = await PdfFonts.fromAssets();
    return {
      PdfFonts.regularKey: (await fonts.ttfByteData(PdfFonts.regularKey))
          .buffer
          .asUint8List(),
      PdfFonts.boldKey:
          (await fonts.ttfByteData(PdfFonts.boldKey)).buffer.asUint8List(),
      PdfFonts.italicKey:
          (await fonts.ttfByteData(PdfFonts.italicKey)).buffer.asUint8List(),
      PdfFonts.monoKey:
          (await fonts.ttfByteData(PdfFonts.monoKey)).buffer.asUint8List(),
      PdfFonts.monoBoldKey:
          (await fonts.ttfByteData(PdfFonts.monoBoldKey)).buffer.asUint8List(),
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

// ---------------------------------------------------------------------------
// compute()-контур (ревью fix #1): весь CPU — read→decode→markdown-парсинг→
// PDF-layout/zip→байты — в worker-изоле. Замыкания через границу не передаются,
// поэтому вместо ImageResolver-замыкания едет imageDir, а резолвер строится внутри
// изола; шрифты — готовые байты TTF из UI-изола (rootBundle там недоступен).
// ---------------------------------------------------------------------------

class _ExportJob {
  const _ExportJob({
    required this.markdown,
    required this.formatIndex,
    required this.documentName,
    required this.fontBytes,
    required this.imageDir,
    this.sourcePath,
  });

  final String? markdown;
  final String? sourcePath;
  final int formatIndex;
  final String documentName;
  final Map<String, Uint8List> fontBytes;
  final String? imageDir;
}

class _JobWithResolver {
  const _JobWithResolver(this.job, this.resolver);
  final _ExportJob job;
  final ImageResolver resolver;
}

Future<Uint8List> _runExport(_ExportJob job) =>
    _runExportShared(job, job.imageDir == null ? null : _fsResolver(job.imageDir!));

Future<Uint8List> _runExportWithResolver(_JobWithResolver w) =>
    _runExportShared(w.job, w.resolver);

Future<Uint8List> _runExportShared(
    _ExportJob job, ImageResolver? resolver) async {
  final markdown = job.markdown ??
      utf8.decode(await File(job.sourcePath!).readAsBytes(),
          allowMalformed: true);
  switch (ExportFormat.values[job.formatIndex]) {
    case ExportFormat.pdf:
      final fonts = PdfFonts.fromLoader(
          (key) async => job.fontBytes[key] ?? Uint8List(0));
      return Converters.toPdfBytes(markdown,
          fonts: fonts, imageResolver: resolver, title: job.documentName);
    case ExportFormat.docx:
      return Converters.toDocxBytes(markdown, title: job.documentName);
    case ExportFormat.txt:
      return Uint8List.fromList(utf8.encode(Converters.toTxt(markdown)));
  }
}

/// ImageResolver §7 внутри worker-изола: относительный путь резолвится от
/// папки кэш-копии; сеть и отсутствующие файлы → null (placeholder). SVG/GIF —
/// null (sniffImage их отсекает). OQ-4: без сети при экспорте.
ImageResolver _fsResolver(String dir) {
  return (url) async {
    if (url.startsWith('http://') ||
        url.startsWith('https://') ||
        url.startsWith('data:')) {
      return null;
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
