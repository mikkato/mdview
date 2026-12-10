import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// ThemeMode ('system'|'light'|'dark') поверх SharedPreferencesAsync — arch-app §4.4.
class SettingsStore {
  // ignore: prefer_initializing_formals — приватное имя параметра запрещено Dart
  SettingsStore({SharedPreferencesAsync? prefs}) : _prefs = prefs;

  static const String key = 'mdview.theme.v1';

  // ignore: prefer_initializing_formals — приватное имя параметра запрещено Dart
  final SharedPreferencesAsync? _prefs;

  SharedPreferencesAsync get _p => _prefs ?? SharedPreferencesAsync();

  /// Дефолт ThemeMode.system.
  Future<ThemeMode> themeMode() async {
    final raw = await _p.getString(key);
    switch (raw) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  Future<void> setThemeMode(ThemeMode mode) {
    final name = switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    };
    return _p.setString(key, name);
  }
}
