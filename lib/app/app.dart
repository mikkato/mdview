import 'package:flutter/material.dart';

import '../core/settings/settings_store.dart';
import '../core/settings/theme_mode_notifier.dart';
import '../core/storage/file_cache.dart';
import '../core/storage/recent_files_store.dart';
import '../features/documents/document_opener.dart';
import '../features/home/home_screen.dart';
import 'theme/app_theme.dart';

/// MdviewApp — MaterialApp, темы, стартовый экран — arch-app §1.
///
/// Wave 1: intents-роутер не подключается (MainActivity дефолтный, VIEW-фильтры
/// добавляются wave 2 — §7 план волн). Каркас готов к wiring: FileCache/
/// RecentFilesStore/DocumentOpener живут здесь и передаются в HomeScreen;
/// IncomingDocumentRouter.init вставится в initState волной 2.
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
    // Wave 2: IncomingDocumentRouter(opener: _opener).init(_navigatorKey.currentState)
  }

  @override
  void dispose() {
    ThemeModeChangeNotifier.mode.removeListener(_syncTheme);
    super.dispose();
  }

  void _syncTheme() {
    if (mounted) setState(() => _themeMode = ThemeModeChangeNotifier.mode.value);
  }

  /// Волна 2 подменит на IntentBridge.releasePersistedUri (core не импортирует
  /// features, wire идёт отсюда).
  Future<void> _releaseUri(Uri uri) async {
    // no-op в wave 1: нативного канала ещё нет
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
