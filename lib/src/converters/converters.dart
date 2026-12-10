/// Фасад конвертеров — спека arch-converters.md §7.
/// Конвертеры не знают про платформу: PdfFonts/ImageResolver — инъекция.
library;

import 'dart:typed_data';

import 'doc_ast.dart';
import 'docx_converter.dart';
import 'fonts.dart';
import 'markdown_to_doc.dart';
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

  // Ревью fix #11: convenience-обёртки toPdf/toDocx/toTxtFile (запись на диск
  // с разрешением коллизий) удалены — мёртвый код: экспорт-путь
  // (ExportService) пишет temp-файл сам, коллизии разрешает naming.resolveCollision.
}
