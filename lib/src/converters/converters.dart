/// Фасад конвертеров — спека arch-converters.md §7.
/// Конвертеры не знают про платформу: PdfFonts/ImageResolver — инъекция.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'doc_ast.dart';
import 'docx_converter.dart';
import 'fonts.dart';
import 'markdown_to_doc.dart';
import 'naming.dart';
import 'pdf_converter.dart';
import 'txt_converter.dart';

class Converters {
  const Converters._();

  /// §1–2: markdown → Doc AST (для превью/отладки).
  static DocDocument parse(String source) => markdownToDoc(source);

  static Future<Uint8List> toPdfBytes(
    String source, {
    required PdfFonts fonts,
    ImageResolver? imageResolver,
    String? title,
  }) =>
      docToPdfBytes(markdownToDoc(source),
          fonts: fonts, imageResolver: imageResolver, title: title);

  static Future<Uint8List> toDocxBytes(
    String source, {
    ImageResolver? imageResolver, // P1; v1 игнорируется (image — placeholder)
    String? title,
  }) =>
      DocxConverter.convert(markdownToDoc(source), title: title);

  /// Детерминирован, синхронно.
  static String toTxt(String source) => TxtConverter.convert(markdownToDoc(source));

  // -- convenience: запись на диск с разрешением коллизий ----------------------

  /// Каждая запись: suggestedName(out.path) + resolveCollision → фактический
  /// файл; возвращает реальный File.
  static Future<File> toPdf(String source, File out,
      {required PdfFonts fonts, ImageResolver? imageResolver}) async {
    final bytes = await toPdfBytes(source,
        fonts: fonts,
        title: _basename(out.path),
        imageResolver: imageResolver);
    return _writeResolved(out, bytes);
  }

  static Future<File> toDocx(String source, File out,
      {ImageResolver? imageResolver}) async {
    final bytes = await toDocxBytes(source,
        imageResolver: imageResolver, title: _basename(out.path));
    return _writeResolved(out, bytes);
  }

  static Future<File> toTxtFile(String source, File out) async =>
      _writeResolved(out, Uint8List.fromList(utf8.encode(toTxt(source))));

  static Future<File> _writeResolved(File out, Uint8List bytes) async {
    final ext = out.path.contains('.')
        ? out.path.substring(out.path.lastIndexOf('.') + 1)
        : 'dat';
    final name = suggestedName(out.path, ext);
    final dir = out.parent.path;
    final target = File(resolveCollision('$dir${Platform.pathSeparator}$name'));
    await target.parent.create(recursive: true);
    await target.writeAsBytes(bytes, flush: true);
    return target;
  }

  static String _basename(String path) {
    final i = path.lastIndexOf(RegExp(r'[/\\]'));
    return i < 0 ? path : path.substring(i + 1);
  }
}
