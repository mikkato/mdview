import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import '../../core/documents/document_inspector.dart';
import '../../core/documents/opened_document.dart';
import '../../core/storage/file_cache.dart';
import '../../core/storage/recent_files_store.dart';
import '../intents/intent_bridge.dart';
import '../intents/intent_payload.dart';

/// Единая точка входа всех трёх путей открытия — arch-app §3.3.
/// Бросает DocumentFailure.
///
/// Примечание о слоях: спека (§1) кладёт этот файл в features/documents/, но
/// сигнатура openFromIntent берёт IntentPayload из features/intents — импорт
/// внутри features-слоя легален и правило «core не импортирует features» не нарушается.
class DocumentOpener {
  DocumentOpener({required FileCache cache, required RecentFilesStore recents})
      // ignore: prefer_initializing_formals — приватные имена параметров запрещены Dart
      : _cache = cache,
        // ignore: prefer_initializing_formals
        _recents = recents;

  final FileCache _cache;
  final RecentFilesStore _recents;

  /// Путь «из интента»: resolveDisplayName → try takePersistable (fallback молча) →
  /// readUriBytes → FileCache.writeCopy → recent.upsert → OpenedDocument.
  /// Порядок контрактный (§3.3, п.1–6).
  Future<OpenedDocument> openFromIntent(IntentPayload payload) async {
    final uri = payload.uri;

    if (uri.scheme == 'file') {
      // file:// → сначала прямой File.read try/catch, ошибка → PermissionLost (SAF).
      final String path;
      try {
        path = uri.toFilePath();
      } on FormatException {
        throw const PermissionLost('bad file uri');
      }
      Uint8List bytes;
      try {
        bytes = await File(path).readAsBytes();
      } on FileSystemException catch (e) {
        throw PermissionLost(e.message);
      }
      return _finalize(
        id: OpenedDocument.computeId(uri.toString()),
        name: uri.pathSegments.isNotEmpty && uri.pathSegments.last.isNotEmpty
            ? uri.pathSegments.last
            : 'document.md',
        bytes: bytes,
        sourceUri: uri,
        persisted: false,
      );
    }

    // 1. DISPLAY_NAME или lastPathSegment
    var name = await IntentBridge.resolveDisplayName(uri);
    if (name == null || name.isEmpty) {
      name = uri.pathSegments.isNotEmpty && uri.pathSegments.last.isNotEmpty
          ? uri.pathSegments.last
          : 'document.md';
    }

    // 2. try takePersistable; false ≠ ошибка (OEM-ФМ шлют только READ-grant)
    var persisted = false;
    try {
      persisted = await IntentBridge.takePersistableUri(uri);
    } on IntentChannelException {
      persisted = false;
    }

    // 3. побайтовое чтение в память с жёстким лимитом
    final Uint8List bytes;
    try {
      bytes = await IntentBridge.readUriBytes(uri,
          maxBytes: DocumentInspector.maxSizeBytes);
    } on IntentChannelException catch (e) {
      if (e.code == 'too_large') throw const TooLarge();
      throw ReadFailed(e.message);
    }

    // 4. кэш-копия ВСЕГДА; 5. recent; 6. inspection — всё в _finalize
    return _finalize(
      id: OpenedDocument.computeId(uri.toString()),
      name: name,
      bytes: bytes,
      sourceUri: uri,
      persisted: persisted,
    );
  }

  /// Путь «Открыть файл» (file_picker, ACTION_OPEN_DOCUMENT): bytes/path → кэш → recent.
  Future<OpenedDocument> openPicked(PlatformFile picked) async {
    final Uint8List bytes;
    try {
      bytes = await picked.readAsBytes();
    } catch (e) {
      throw ReadFailed(e.toString());
    }
    final pathOrUri = picked.path ?? picked.uri.toString();
    return _finalize(
      id: OpenedDocument.computeId(pathOrUri),
      name: picked.name,
      bytes: bytes,
      sourceUri: picked.uri.scheme == 'file' ? null : picked.uri,
      persisted: false,
    );
  }

  /// Путь «из недавних»: probe live-URI; при неудаче — localFile (cache-only).
  /// Если cache-копия потеряна → PermissionLost.
  Future<OpenedDocument> openRecent(RecentEntry entry) async {
    var persisted = entry.persisted;
    final uri = entry.uri;
    if (uri != null) {
      try {
        persisted = await IntentBridge.probeUriReadable(uri);
      } on IntentChannelException {
        // нет канала — остаёмся на cache-only пути
      }
    }
    final file = await _cache.lookup(entry.id);
    if (file == null) throw const PermissionLost('cache copy missing');
    final Uint8List bytes;
    try {
      bytes = await file.readAsBytes();
    } on FileSystemException catch (e) {
      throw PermissionLost(e.message);
    }
    final doc = OpenedDocument(
      id: entry.id,
      name: entry.name,
      localFile: file.path,
      sizeBytes: bytes.length,
      openedAt: DateTime.now(),
      sourceUri: uri,
      persisted: persisted,
    );
    _checkPolicy(bytes, entry.name);
    await _recents.upsert(_entryOf(doc, file.path));
    return doc;
  }

  Future<OpenedDocument> _finalize({
    required String id,
    required String name,
    required Uint8List bytes,
    required Uri? sourceUri,
    required bool persisted,
  }) async {
    // 6. inspection до показа вьюера
    _checkPolicy(bytes, name);
    // 4. кэш-копия независимо от persisted (reboot/grant-death закрыт копией)
    final file = await _cache.writeCopy(id, bytes);
    final doc = OpenedDocument(
      id: id,
      name: name,
      localFile: file.path,
      sizeBytes: bytes.length,
      openedAt: DateTime.now(),
      sourceUri: sourceUri,
      persisted: persisted,
    );
    // 5. recent (cap 20, LRU — внутри upsert)
    await _recents.upsert(_entryOf(doc, file.path));
    return doc;
  }

  /// Размер/binary-политика (§3.5). NotMarkdown — НЕ отказ: вьюер покажет
  /// NotMarkdownView с «Открыть как текст» по флагу inspection.
  void _checkPolicy(Uint8List bytes, String name) {
    if (bytes.length > DocumentInspector.maxSizeBytes) throw const TooLarge();
    final inspection = DocumentInspector.inspect(bytes, name);
    if (inspection.isBinary) throw const BinaryFile();
  }

  static RecentEntry _entryOf(OpenedDocument doc, String cachePath) => RecentEntry(
        id: doc.id,
        name: doc.name,
        uriString: doc.sourceUri?.toString(),
        cachePath: cachePath,
        sizeBytes: doc.sizeBytes,
        openedAt: doc.openedAt,
        persisted: doc.persisted,
      );
}
