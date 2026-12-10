import 'package:flutter/material.dart';

/// Единый сигнал смены темы: модалка info_sheet (features) пишет сюда,
/// MdviewApp (app) слушает. Слои не пересекаются напрямую (arch-app §1).
class ThemeModeChangeNotifier {
  ThemeModeChangeNotifier._();

  static final ValueNotifier<ThemeMode> mode = ValueNotifier(ThemeMode.system);

  static void notify(ThemeMode m) => mode.value = m;
}
