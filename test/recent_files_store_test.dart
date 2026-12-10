import 'package:flutter_test/flutter_test.dart';
import 'package:mdview/core/storage/recent_files_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

RecentEntry entry(String id, {DateTime? at, String? uri, bool persisted = false}) =>
    RecentEntry(
      id: id,
      name: '$id.md',
      cachePath: '/cache/$id.md',
      sizeBytes: 100,
      openedAt: at ?? DateTime(2026, 12, 10, 12),
      uriString: uri,
      persisted: persisted,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferencesAsync prefs;
  late RecentFilesStore store;
  late List<Uri> released;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    prefs = SharedPreferencesAsync();
    released = [];
    store = RecentFilesStore(
      prefs: prefs,
      onRemoved: (u) async => released.add(u),
    );
  });

  group('RecentFilesStore', () {
    test('пустой store → пустой список', () async {
      expect(await store.load(), isEmpty);
    });

    test('upsert + load: сортировка openedAt desc', () async {
      await store.upsert(entry('a', at: DateTime(2026, 1, 1)));
      await store.upsert(entry('b', at: DateTime(2026, 6, 1)));
      await store.upsert(entry('c', at: DateTime(2026, 3, 1)));
      final all = await store.load();
      expect(all.map((e) => e.id), ['b', 'c', 'a']);
    });

    test('upsert дедуплицирует по id (перезапись, не дубль)', () async {
      await store.upsert(entry('a', at: DateTime(2026, 1, 1)));
      await store.upsert(entry('a', at: DateTime(2026, 5, 1)));
      final all = await store.load();
      expect(all.length, 1);
      expect(all.single.openedAt, DateTime(2026, 5, 1));
    });

    test('cap 20: 25 upsert → 20 самых свежих, LRU вытеснен', () async {
      for (var i = 0; i < 25; i++) {
        await store.upsert(
            entry('f$i', at: DateTime(2026).add(Duration(minutes: i))));
      }
      final all = await store.load();
      expect(all.length, RecentFilesStore.cap);
      expect(all.first.id, 'f24');
      expect(all.last.id, 'f5'); // f0..f4 вытеснены
      expect(all.any((e) => e.id == 'f0'), isFalse);
    });

    test('remove удаляет запись', () async {
      await store.upsert(entry('a'));
      await store.upsert(entry('b'));
      await store.remove('a');
      final all = await store.load();
      expect(all.map((e) => e.id), ['b']);
    });

    test('remove persisted-записи вызывает releasePersistedUri-hook', () async {
      await store.upsert(
          entry('a', uri: 'content://x/a.md', persisted: true));
      await store.upsert(entry('b', uri: 'content://x/b.md', persisted: false));
      await store.remove('a');
      await store.remove('b');
      expect(released.map((u) => u.toString()), ['content://x/a.md']);
    });

    test('clear', () async {
      await store.upsert(entry('a'));
      await store.clear();
      expect(await store.load(), isEmpty);
    });

    test('persisted/uriString roundtrip через JSON', () async {
      await store.upsert(entry('a',
          uri: 'content://m/a.md', at: DateTime(2026, 7, 4, 9, 30), persisted: true));
      final e = (await store.load()).single;
      expect(e.name, 'a.md');
      expect(e.uriString, 'content://m/a.md');
      expect(e.cachePath, '/cache/a.md');
      expect(e.sizeBytes, 100);
      expect(e.openedAt, DateTime(2026, 7, 4, 9, 30));
      expect(e.persisted, isTrue);
      expect(e.uri.toString(), 'content://m/a.md');
    });

    test('битый JSON в prefs → пустой список, не падение', () async {
      await prefs.setString(RecentFilesStore.key, '{broken');
      expect(await store.load(), isEmpty);
      // и store остаётся рабочим
      await store.upsert(entry('a'));
      expect((await store.load()).length, 1);
    });

    test('битая запись внутри массива пропускается', () async {
      await prefs.setString(RecentFilesStore.key, '["{oops","{\\"id\\":\\"g\\",\\"name\\":\\"g.md\\",\\"cachePath\\":\\"/c\\",\\"sizeBytes\\":1,\\"openedAt\\":\\"2026-01-01T00:00:00.000\\"}"]');
      final all = await store.load();
      expect(all.length, 1);
      expect(all.single.id, 'g');
    });
  });
}
