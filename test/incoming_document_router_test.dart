import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mdview/core/storage/file_cache.dart';
import 'package:mdview/core/storage/recent_files_store.dart';
import 'package:mdview/features/documents/document_opener.dart';
import 'package:mdview/features/intents/incoming_document_router.dart';
import 'package:mdview/features/intents/intent_bridge.dart';
import 'package:mdview/features/viewer/viewer_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

/// Контракт wave 2 (§7): порядок getInitialIntent → handle → acknowledgeIntent
/// на моке канала 'mdview/intents' + hot-start onIntent → push ViewerScreen.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('mdview/intents');
  late Directory tmp;
  late File mdFile;
  late List<String> calls;
  late String? initialJson;

  void mockChannel() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'getInitialIntent':
          return initialJson;
        case 'acknowledgeIntent':
          return true;
        case 'resolveDisplayName':
          return 'тест.md';
        case 'takePersistableUri':
          return false;
        case 'probeUriReadable':
          return false;
        case 'readUriBytes':
          return mdFile.readAsBytesSync();
        default:
          return null;
      }
    });
  }

  String payloadFor(String uri) => jsonEncode({
        'uri': uri,
        'mime': 'text/markdown',
        'action': 'android.intent.action.VIEW',
      });

  late RecentFilesStore recents;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    SharedPreferences.setMockInitialValues({});
    tmp = await Directory.systemTemp.createTemp('mdview_router_test');
    mdFile = File('${tmp.path}/тестовый.md')
      ..writeAsStringSync('# Заголовок\n\n| Колонка |\n|---|\n| значение |\n');
    calls = [];
    initialJson = null;
    recents = RecentFilesStore();
    mockChannel();
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    // Windows: кэш-файл может ещё держаться IO-изолитом — чистим терпеливо.
    for (var i = 0; i < 10 && await tmp.exists(); i++) {
      try {
        await tmp.delete(recursive: true);
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
  });

  DocumentOpener makeOpener() =>
      DocumentOpener(cache: FileCache(dirResolver: () async => tmp.path),
          recents: recents);

  /// DocumentLoader/FileCache делают реальный файловый IO — под FakeAsync
  /// зоной он не завершается. Цепочки, порождающие IO (init с интентом,
  /// onIntent), стартуют в [before] внутри runAsync (real-зона + выдержка),
  /// затем pump перерисовывает готовое дерево. Nested runAsync запрещён —
  /// одно окно на шаг.
  Future<void> realWindow(WidgetTester tester,
      {int ms = 150, void Function()? before}) async {
    await tester.runAsync(() async {
      before?.call();
      await Future<void>.delayed(Duration(milliseconds: ms));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> sendOnIntent(String uriString) async {
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
      IntentBridge.channelName,
      const StandardMethodCodec().encodeMethodCall(
          MethodCall('onIntent', payloadFor(uriString))),
      (_) {},
    );
  }

  Future<NavigatorState> pumpHost(WidgetTester tester) async {
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: key,
      home: const Scaffold(body: Text('home')),
    ));
    await tester.pumpAndSettle();
    return key.currentState!;
  }

  testWidgets(
      'cold start: getInitialIntent → открывает документ; '
      'acknowledgeIntent — после закрытия вьюера (handle ждёт pop)',
      (tester) async {
    // file:// путь читается напрямую (без канала) — контрактный cold-start
    initialJson = payloadFor(Uri.file(mdFile.path).toString());
    final nav = await pumpHost(tester);
    final router = IncomingDocumentRouter(opener: makeOpener());

    // init порождает реальный файловый IO (readAsBytes + кэш-копия) — окно
    // runAsync; handle ждёт pop вьюера, поэтому init не await-ится.
    await realWindow(tester, before: () => unawaited(router.init(nav)));

    // канал видел ровно getInitialIntent (setOnIntent навешан до него — §3.6);
    // acknowledge ещё нет — вьюер сверху, handle ждёт pop
    expect(calls, ['getInitialIntent']);
    expect(find.byType(ViewerScreen), findsOneWidget);
    // DocumentLoader читает кэш-копию в initState вьюера — реальный IO вне
    // runAsync не завершается (ограничение FakeAsync, не баг приложения: на
    // устройстве рендер проверен живьём). Проверяем заголовок app bar — он
    // берётся из OpenedDocument и доказывает, что открыт именно наш файл.
    expect(find.text('тестовый.md'), findsOneWidget);
    expect(find.text('# Заголовок'), findsNothing);

    // закрываем вьюер → handle завершается → acknowledgeIntent (нативный кэш чист).
    // Цепочка futures init/handle создана в real-зоне runAsync — дренаж microtask
    // идёт только в real-окне; анимацию pop досчитывает pumpAndSettle в конце.
    nav.pop();
    await tester.pumpAndSettle(); // анимация pop: push-будущее резолвится на её конце
    await realWindow(tester, ms: 50); // handle-цепочка в real-зоне — дренаж real-циклом
    expect(calls, ['getInitialIntent', 'acknowledgeIntent']);
    expect(find.byType(ViewerScreen), findsNothing);
  });

  testWidgets('cold start без интента: только getInitialIntent, остаёмся на home',
      (tester) async {
    initialJson = null;
    final nav = await pumpHost(tester);
    await IncomingDocumentRouter(opener: makeOpener()).init(nav);
    await tester.pumpAndSettle();

    expect(calls, ['getInitialIntent']);
    expect(find.text('home'), findsOneWidget);
    expect(find.byType(ViewerScreen), findsNothing);
  });

  testWidgets('hot start: onIntent из канала → push ViewerScreen', (tester) async {
    final nav = await pumpHost(tester);
    await IncomingDocumentRouter(opener: makeOpener()).init(nav);
    await tester.pumpAndSettle();
    expect(find.byType(ViewerScreen), findsNothing);

    // нативная сторона шлёт onIntent (контракт §2.2); IO обработчика — в real-зоне
    final fileUri = Uri.file(mdFile.path).toString();
    await realWindow(tester, before: () => unawaited(sendOnIntent(fileUri)));

    expect(find.byType(ViewerScreen), findsOneWidget);
  });

  testWidgets('тот же документ сверху — повторный onIntent не множит страницы',
      (tester) async {
    final nav = await pumpHost(tester);
    await IncomingDocumentRouter(opener: makeOpener()).init(nav);
    await tester.pumpAndSettle();

    final fileUri = Uri.file(mdFile.path).toString();
    await realWindow(tester, before: () => unawaited(sendOnIntent(fileUri)));
    await realWindow(tester, before: () => unawaited(sendOnIntent(fileUri)));

    expect(find.byType(ViewerScreen), findsOneWidget);
  });

  testWidgets('стек вьюеров: pop верхней не теряет нижнюю — повтор A поверх '
      'A не дублирует (fix #10)', (tester) async {
    final mdFile2 = File('${tmp.path}/второй.md')
      ..writeAsStringSync('# Второй\n\nтекст\n');
    final nav = await pumpHost(tester);
    await IncomingDocumentRouter(opener: makeOpener()).init(nav);
    await tester.pumpAndSettle();

    final uriA = Uri.file(mdFile.path).toString();
    final uriB = Uri.file(mdFile2.path).toString();
    await realWindow(tester, before: () => unawaited(sendOnIntent(uriA)));
    await realWindow(tester, before: () => unawaited(sendOnIntent(uriB)));
    expect(find.byType(ViewerScreen), findsNWidgets(2));

    // pop B (верхний) — handle(B) снимает B со стека, остаётся [A]
    nav.pop();
    await tester.pumpAndSettle();
    await realWindow(tester, ms: 50);
    expect(find.byType(ViewerScreen), findsOneWidget);

    // повторно прислали A — он Сверху стека, дублировать нельзя
    await realWindow(tester, before: () => unawaited(sendOnIntent(uriA)));
    expect(find.byType(ViewerScreen), findsOneWidget);
  });
}
