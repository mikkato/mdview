import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Recent-запись = {id, name, uriString?, cachePath, sizeBytes, openedAt}
/// — arch-app §3.4.
class RecentEntry {
  const RecentEntry({
    required this.id,
    required this.name,
    required this.cachePath,
    required this.sizeBytes,
    required this.openedAt,
    this.uriString,
    this.persisted = false,
  });

  final String id;
  final String name;
  final String? uriString;
  final String cachePath;
  final int sizeBytes;
  final DateTime openedAt;

  /// Успех takePersistableUri на момент открытия (live/cache-only статус).
  final bool persisted;

  Uri? get uri => uriString == null ? null : Uri.tryParse(uriString!);

  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'name': name,
        'uriString': uriString,
        'cachePath': cachePath,
        'sizeBytes': sizeBytes,
        'openedAt': openedAt.toIso8601String(),
        'persisted': persisted,
      };

  static RecentEntry fromJson(Map<String, Object?> j) {
    final openedAtRaw = j['openedAt'];
    return RecentEntry(
      id: j['id'] as String? ?? '',
      name: j['name'] as String? ?? '',
      uriString: j['uriString'] as String?,
      cachePath: j['cachePath'] as String? ?? '',
      sizeBytes: (j['sizeBytes'] as num?)?.toInt() ?? 0,
      openedAt: openedAtRaw is String
          ? (DateTime.tryParse(openedAtRaw) ?? DateTime.fromMillisecondsSinceEpoch(0))
          : DateTime.fromMillisecondsSinceEpoch(0),
      persisted: j['persisted'] as bool? ?? false,
    );
  }
}

/// Recent-список поверх SharedPreferencesAsync (ключ 'mdview.recent.v1',
/// JSON-массив String) — arch-app §3.4.
/// shared_preferences достаточно: ≤20 записей, атомарность не нужна.
class RecentFilesStore {
  // ignore: prefer_initializing_formals — приватные имена параметров запрещены Dart
  RecentFilesStore({SharedPreferencesAsync? prefs, Future<void> Function(Uri uri)? onRemoved})
      // ignore: prefer_initializing_formals
      : _prefs = prefs,
        // ignore: prefer_initializing_formals
        _onRemoved = onRemoved;

  static const String key = 'mdview.recent.v1';
  static const int cap = 20;

  final SharedPreferencesAsync? _prefs;

  /// Хук releasePersistedUri (wire из features-слоя: core не импортирует features,
  /// но контракт §3.4 требует отзыва grant при удалении из recent).
  final Future<void> Function(Uri uri)? _onRemoved;

  SharedPreferencesAsync get _p => _prefs ?? SharedPreferencesAsync();

  /// Отсортирован по openedAt desc.
  Future<List<RecentEntry>> load() async {
    final raw = await _p.getString(key);
    if (raw == null || raw.isEmpty) return <RecentEntry>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <RecentEntry>[];
      final entries = <RecentEntry>[];
      for (final item in decoded) {
        if (item is! String) continue;
        try {
          final map = jsonDecode(item);
          if (map is Map<String, Object?>) entries.add(RecentEntry.fromJson(map));
        } on FormatException {
          // битая запись — пропускаем, не роняем весь список
        }
      }
      entries.sort((a, b) => b.openedAt.compareTo(a.openedAt));
      return entries;
    } on FormatException {
      return <RecentEntry>[];
    }
  }

  /// Dedupe by id, cap 20 (LRU).
  Future<void> upsert(RecentEntry entry) async {
    final all = await load();
    all.removeWhere((e) => e.id == entry.id);
    all.insert(0, entry);
    if (all.length > cap) all.removeRange(cap, all.length);
    await _save(all);
  }

  /// Удаление + отзыв persistable-grant (через [onRemoved]-хук).
  Future<void> remove(String id) async {
    final all = await load();
    final doomed = all.where((e) => e.id == id).toList(growable: false);
    all.removeWhere((e) => e.id == id);
    await _save(all);
    for (final e in doomed) {
      final uri = e.uri;
      if (uri != null && e.persisted) {
        try {
          await _onRemoved?.call(uri);
        } catch (_) {
          // grant уже мёртв/нет нативного слоя — молча
        }
      }
    }
  }

  Future<void> clear() => _p.remove(key);

  Future<void> _save(List<RecentEntry> entries) => _p.setString(
        key,
        jsonEncode(entries
            .map((e) => jsonEncode(e.toJson()))
            .toList(growable: false)),
      );
}
