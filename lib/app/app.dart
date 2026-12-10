import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../core/documents/opened_document.dart';
import '../core/settings/settings_store.dart';
import '../core/settings/theme_mode_notifier.dart';
import '../core/storage/file_cache.dart';
import '../core/storage/recent_files_store.dart';
import '../features/documents/document_opener.dart';
import '../features/home/home_screen.dart';
import '../features/intents/incoming_document_router.dart';
import '../features/intents/intent_bridge.dart';
import 'theme/app_theme.dart';

/// MdviewApp — MaterialApp, темы, стартовый экран — arch-app §1.
///
/// Wave 2: intents-роутер подключён. Порядок (§3.6): setOnIntent → getInitialIntent
/// → handle → acknowledge. Нативный кэш cold-start интента живёт в MainActivity,
/// поэтому init допустим сразу после первого кадра (navigatorKey.currentState).
/// Каркас: FileCache/RecentFilesStore/DocumentOpener живут здесь и передаются
/// в HomeScreen и роутеру.
class MdviewApp extends StatefulWidget {
  const MdviewApp({super.key});

  @override
  State<MdviewApp> createState() => _MdviewAppState();
}

class _MdviewAppState extends State<MdviewApp> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  final SettingsStore _settings = SettingsStore();
  late final FileCache _cache = FileCache();
  late final RecentFilesStore _recents = RecentFilesStore(
    onRemoved: _releaseUri,
  );
  late final DocumentOpener _opener =
      DocumentOpener(cache: _cache, recents: _recents);

  late final IncomingDocumentRouter _router = IncomingDocumentRouter(
    opener: _opener,
    onFailure: _showFailure,
  );

  ThemeMode _themeMode = ThemeMode.system;

  @override
  void initState() {
    super.initState();
    _settings.themeMode().then((m) {
      if (mounted) setState(() => _themeMode = m);
    });
    // info_sheet переключает тему через этот нотификатор (модалка живёт вне
    // state MdviewApp и не имеет прямого доступа к setState).
    ThemeModeChangeNotifier.mode.addListener(_syncTheme);
    // setOnIntent должен встать ДО getInitialIntent — это делает сам router.init;
    // вызов после первого кадра нужен, чтобы _navigatorKey.currentState уже жил.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _router.init(_navigatorKey.currentState);
      // Ревью fix #3: кап 64 МБ / ротация 30 дней раньше были мёртвым кодом —
      // prune не вызывался нигде. Зовём после router.init, живые recent-id не
      // трогаем; id, который роутер может читать прямо сейчас, защищён тем же
      // recent-списком (openRecent/upsert обновляет mtime копии).
      unawaited(_pruneCache());
    });
  }

  /// Фоновая ротация кэша: liveIds = id из recent (пользователь может открыть
  /// любой из них в любой момент). Ошибки ФС глушим — кэш не критичен.
  Future<void> _pruneCache() async {
    try {
      final entries = await _recents.load();
      await _cache.prune(liveIds: entries.map((e) => e.id).toSet());
    } catch (_) {
      // prefs/ФС недоступны — попробуем при следующем старте
    }
  }

  @override
  void dispose() {
    ThemeModeChangeNotifier.mode.removeListener(_syncTheme);
    super.dispose();
  }

  void _syncTheme() {
    if (mounted) setState(() => _themeMode = ThemeModeChangeNotifier.mode.value);
  }

  /// Волна 2: wire — core не импортирует features, канал зовётся отсюда.
  Future<void> _releaseUri(Uri uri) async {
    try {
      await IntentBridge.releasePersistedUri(uri);
    } on IntentChannelException {
      // нет канала / не наш grant — нечего освобождать
    }
  }

  /// Отказ роутера (интент прочитался, но открыть не вышло) — снэк на текущем
  /// экране. Контекст root-навигатора: снэк переживает push/pop вьюера.
  void _showFailure(DocumentFailure failure) {
    final ctx = _navigatorKey.currentContext;
    if (ctx == null) return;
    ScaffoldMessenger.of(ctx)
        .showSnackBar(SnackBar(content: Text(failure.userMessage())));
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'mdview',
      debugShowCheckedModeBanner: false,
      navigatorKey: _navigatorKey,
      theme: lightTheme(),
      darkTheme: darkTheme(),
      themeMode: _themeMode,
      home: HomeScreen(opener: _opener, recents: _recents),
    );
  }
}
