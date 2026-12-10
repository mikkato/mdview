import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Кэш-копии байтов: `<ApplicationDocuments>/mdview_docs/<id>.md` (+ ротация по капе)
/// — arch-app §3.4.
///
/// [dirResolver] инжектируется для тестов; в проде — getApplicationDocumentsDirectory.
class FileCache {
  FileCache({Future<String> Function()? dirResolver})
      : _dirResolver = dirResolver ?? _defaultDir;

  static const String dirName = 'mdview_docs';
  static const String ext = '.md';

  final Future<String> Function() _dirResolver;

  static Future<String> _defaultDir() async {
    final docs = await getApplicationDocumentsDirectory();
    return docs.path;
  }

  Future<Directory> _root() async {
    final base = await _dirResolver();
    final dir = Directory(join2(base, dirName));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<File> writeCopy(String id, Uint8List bytes) async {
    final dir = await _root();
    final file = File(join2(dir.path, '$id$ext'));
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  Future<File?> lookup(String id) async {
    final dir = await _root();
    final file = File(join2(dir.path, '$id$ext'));
    return await file.exists() ? file : null;
  }

  Future<void> remove(String id) async {
    final file = await lookup(id);
    if (file != null) {
      try {
        await file.delete();
      } on FileSystemException {
        // уже удалён — ок
      }
    }
  }

  /// Удалять записи, не открытые дольше [maxAge], пока общий размер ≤ капы;
  /// id из живых recent-записей ([liveIds]) не удалять, пока recent их держит.
  Future<void> prune({
    int maxTotalBytes = 64 * 1024 * 1024,
    Set<String> liveIds = const <String>{},
    Duration maxAge = const Duration(days: 30),
  }) async {
    final dir = await _root();
    final entries = <_CacheEntry>[];
    await for (final entity in dir.list()) {
      if (entity is! File || !entity.path.endsWith(ext)) continue;
      final stat = await entity.stat();
      final id = entity.uri.pathSegments.last.substring(
          0, entity.uri.pathSegments.last.length - ext.length);
      entries.add(_CacheEntry(id, entity, stat.size, stat.modified));
    }
    // свежие — первыми; старые и сверх капы — удаляем, live-записи не трогаем
    entries.sort((a, b) => b.modified.compareTo(a.modified));
    var total = 0;
    final now = DateTime.now();
    for (final e in entries) {
      final stale = now.difference(e.modified) > maxAge;
      final overCap = total + e.size > maxTotalBytes;
      if (!liveIds.contains(e.id) && (stale || overCap)) {
        try {
          await e.file.delete();
        } on FileSystemException {
          // гонка удалений — не критично
        }
      } else {
        total += e.size;
      }
    }
  }
}

class _CacheEntry {
  const _CacheEntry(this.id, this.file, this.size, this.modified);
  final String id;
  final File file;
  final int size;
  final DateTime modified;
}

/// join без импорта package:path (он транзитивный; path_provider его тянет,
/// но прямое использование проще и без новой прямой зависимости).
@visibleForTesting
String join2(String a, String b) {
  final sep = Platform.pathSeparator;
  if (a.isEmpty) return b;
  return a.endsWith(sep) || a.endsWith('/') || a.endsWith('\\')
      ? '$a$b'
      : '$a$sep$b';
}
