import 'dart:io';
import 'dart:typed_data';

import '../../core/documents/document_inspector.dart';
import '../../core/documents/opened_document.dart';
import 'document_chunker.dart';

/// Что DocumentLoader отдаёт вьюеру — arch-app §4.1.
sealed class LoadedDocument {
  const LoadedDocument();
}

/// ≤1 МБ — полный рендер.
class SmallDocument extends LoadedDocument {
  const SmallDocument(this.text);
  final String text;
}

/// >1 МБ — ленивый sliver-рендер по чанкам.
class ChunkedDocument extends LoadedDocument {
  const ChunkedDocument(this.chunks);
  final List<String> chunks;
}

/// not-md fallback («открыть как текст»).
class PlainDocument extends LoadedDocument {
  const PlainDocument(this.text);
  final String text;
}

class DocumentLoader {
  DocumentLoader._();

  /// Чтение UTF-8 + inspection с document.localFile (кэш-копия; grant-смерть на
  /// неё не влияет). Ошибки → DocumentFailure (TooLarge/Binary/ReadFailed).
  static Future<LoadedDocument> load(OpenedDocument doc) =>
      loadFromPath(doc.localFile, doc.name);

  static Future<LoadedDocument> loadFromPath(String path, String name) async {
    final Uint8List bytes;
    try {
      bytes = await File(path).readAsBytes();
    } on FileSystemException catch (e) {
      throw PermissionLost(e.message);
    }
    return loadFromBytes(bytes, name);
  }

  static Future<LoadedDocument> loadFromBytes(
      Uint8List bytes, String name) async {
    if (bytes.length > DocumentInspector.maxSizeBytes) throw const TooLarge();
    final inspection = DocumentInspector.inspect(bytes, name);
    if (inspection.isBinary) throw const BinaryFile();
    final String text;
    try {
      text = DocumentInspector.decodeUtf8(bytes);
    } on FormatException {
      throw const BinaryFile();
    }
    if (!inspection.looksLikeMarkdown) return PlainDocument(text);
    if (shouldChunk(bytes.length)) {
      return ChunkedDocument(chunkMarkdown(text));
    }
    return SmallDocument(text);
  }
}
