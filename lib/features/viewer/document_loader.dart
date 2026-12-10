import 'dart:io';

import 'package:flutter/foundation.dart';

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

  /// Чтение + decode + chunking вне UI-изола (ревью fix #2/#14): байты из
  /// opener'а (doc.initialBytes) переиспользуются без повторного readAsBytes,
  /// inspection из opener'а — без второго inspect. Ошибки → DocumentFailure
  /// (TooLarge/Binary/ReadFailed).
  static Future<LoadedDocument> load(OpenedDocument doc) {
    final bytes = doc.initialBytes;
    if (bytes != null) {
      return _loadBytesIsolate(bytes, doc.name, inspection: doc.inspection);
    }
    // Кэш-копия (локальный файл, всегда читаем): readAsBytes — лёгкий await,
    // decode/chunk уходят в compute().
    return File(doc.localFile)
        .readAsBytes()
        .then((b) => _loadBytesIsolate(b, doc.name))
        .catchError((Object e) {
      if (e is FileSystemException) throw PermissionLost(e.message);
      throw e;
    });
  }

  static Future<LoadedDocument> loadFromPath(String path, String name) =>
      File(path)
          .readAsBytes()
          .then((b) => _loadBytesIsolate(b, name))
          .catchError((Object e) {
        if (e is FileSystemException) throw PermissionLost(e.message);
        throw e;
      });

  static Future<LoadedDocument> loadFromBytes(
          Uint8List bytes, String name) =>
      _loadBytesIsolate(bytes, name);

  /// «Открыть как текст» (fallback NotMarkdown): decode до 20 МБ тоже в
  /// compute() (ревью fix #2).
  static Future<PlainDocument> loadPlainFromBytes(Uint8List bytes) async {
    if (bytes.length > DocumentInspector.maxSizeBytes) throw const TooLarge();
    final text = await compute(_decodePlain, bytes);
    return PlainDocument(text);
  }

  static Future<LoadedDocument> _loadBytesIsolate(
    Uint8List bytes,
    String name, {
    DocumentInspection? inspection,
  }) async {
    if (bytes.length > DocumentInspector.maxSizeBytes) throw const TooLarge();
    // DocumentFailure не бросаем через границу изола (сериализация кастомных
    // исключений хрупкая) — compute возвращает record (doc | failure).
    final out =
        await compute(_decodeAndChunk, _LoadArgs(bytes, name, inspection));
    final failure = out.$2;
    if (failure != null) throw failure;
    return out.$1! as LoadedDocument;
  }
}

class _LoadArgs {
  const _LoadArgs(this.bytes, this.name, this.inspection);
  final Uint8List bytes;
  final String name;
  final DocumentInspection? inspection;
}

/// Точка входа compute(): inspection (если не готов из opener'а) + decode +
/// chunkMarkdown — всё вне UI-изола (ревью fix #2: до 20 МБ decode и chunk
/// вешали isolate потока UI).
(Object?, DocumentFailure?) _decodeAndChunk(_LoadArgs a) {
  final inspection = a.inspection ?? DocumentInspector.inspect(a.bytes, a.name);
  if (inspection.isBinary) return (null, const BinaryFile());
  final String text;
  try {
    text = DocumentInspector.decodeUtf8(a.bytes);
  } on FormatException {
    return (null, const BinaryFile());
  }
  if (!inspection.looksLikeMarkdown) return (PlainDocument(text), null);
  if (shouldChunk(a.bytes.length)) {
    return (ChunkedDocument(chunkMarkdown(text)), null);
  }
  return (SmallDocument(text), null);
}

String _decodePlain(Uint8List bytes) => DocumentInspector.decodeUtf8(bytes);
