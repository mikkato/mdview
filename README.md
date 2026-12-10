# mdview

Быстрый просмотрщик Markdown для Android (MIT).

Открывает `.md`/`.markdown`/`.mdown`/`.mdtxt` из любого приложения через
«Открыть в…» и из встроенного выборщика; рендерит GFM (таблицы, task list,
подсветка кода), тёмная/светлая тема. Конвертация в PDF/DOCX/TXT — волна 3.

- Минимум: AOSP 12 / API 31 (HarmonyOS 1–4 совместимы; HarmonyOS NEXT — вне цели v1)
- Цель: Android 15 / targetSdk 36
- Ноль `<uses-permission>`: приём файлов через intent-grants, отдача через FileProvider,
  сохранение через SAF.

Стек: Flutter 3.47.8 / Dart 3.13.7, `flutter_markdown_plus` + `markdown` +
`flutter_highlight`. План работ и архитектуры — `docs/`.

## Сборка и гейты

```
flutter pub get
flutter analyze        # 0 issues
flutter test
flutter build apk --debug
```
