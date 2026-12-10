# Исследование: открытые Flutter-рендереры Markdown для заимствований (mdview)

Дата: 2026-12-10. Исследователь read-only. Проверено живыми запросами к GitHub API, pub.dev API и raw-файлам репозиториев (не по памяти).

## 0. Главный факт: flutter_markdown официально прекращён ✅

Проверено по живым страницам:
- `https://pub.dev/packages/flutter_markdown` — на странице стоит плашка **discontinued** (grep по HTML нашёл «discontinued» ×3).
- Документация: «flutter_markdown has been discontinued and replaced by **flutter_markdown_plus**».
- Последняя версия 0.7.7+1 опубликована 2025-05-06, развития нет.
- Наследник: `foresightmobile/flutter_markdown_plus` — прямаяcontinue того же кода, BSD-3, активно поддерживается.

**Вывод:** брать голый `flutter_markdown` нельзя; брать `flutter_markdown_plus` — можно.

---

## 1. flutter_markdown_plus (преемник flutter_markdown)

- Repo: `https://github.com/foresightmobile/flutter_markdown_plus` · pub: `flutter_markdown_plus` v1.0.12
- **Лицензия: BSD-3-Clause** (GitHub API + pub.dev tag `license:bsd-3-clause`) → не blocked
- **Поддержка: активна.** Push 2026-12-04, релиз 1.0.12 (2026-07-10), README заявляет активный триаж PR; 158 likes / 160 pub-points.
- Зависимости минимальны: только `markdown ^7.3.1`, `meta`, `path` — идеально под правило «минимум зависимостей».
- Архитектура: `lib/src/builder.dart` (MarkdownBody → widget-билдеры на каждый элемент), `lib/src/style_sheet.dart` (MarkdownStyleSheet — единая точка темизации), `lib/src/widget.dart`.
- **Таблицы:** рендерит через Table-билдер; для GFM-таблиц и strikethrough нужно явно `extensionSet: markdown.ExtensionSet.gitHubFlavored` в `data:`. Качество среднее: колонки не auto-fit по ширине контента — это чинится своим `tableCellsBuilder`/переопределением строки в builder.dart (публичный хук есть).
- Код/LaTeX/изображения: подсветка кода — через `syntaxHighlighter:` колбэк (подключать `highlight`/`flutter_highlight`, MIT). LaTeX из коробки нет. Изображения — стандартный Image.network; хуки `imageClickBuilder`, `bulletKey`, `selectable` есть.
- **Заимствовать:** сам пакет как рендерер; паттерн `MarkdownStyleSheet.fromTheme` (lib/src/style_sheet.dart) для light/dark; паттерн кастомных билдеров (`builders:` map tag→Widget) для таблиц/картинок.

## 2. dart `markdown` (парсер, dart-lang/tools)

- Repo: `https://github.com/dart-lang/tools` (pkgs/markdown) · pub: `markdown` v7.3.1 (2026-03-18)
- **Лицензия: BSD-3-Clause** → не blocked. Dart team, активен (push 2026-12-10).
- Чистый парсер Markdown→AST/HTML без Flutter. `ExtensionSet.gitHubFlavored` даёт таблицы, task list, strikethrough, autolink.
- **Заимствовать:** для **экспорта в TXT/DOCX/PDF** не парсить повторно, а ходить по AST: `markdownDocument(context: Context(...), extensionSet: ExtensionSet.gitHubFlavored)` → `Node`-древо; табличные узлы — `TableSyntax` (lib/src/block_syntax.dart в пакете). AST — общая основа рендера и конвертеров (один парсер на viewer + exporters).

## 3. flutter_smooth_markdown (JackCaow/flutter-smooth-markdown)

- Repo: `https://github.com/JackCaow/flutter-smooth-markdown` · pub: v0.12.1 (2026-11-23)
- **Лицензия: MIT** (и Rust-ядро `JackCaow/smooth-rust-core` — тоже MIT) → не blocked
- **Поддержка: очень активна** (push 2026-11-23, changelog с детальными релизами 0.11/0.12 — ноябрь 2026). Ранний пакет: 19 likes, v0.x.
- Особенности: CommonMark/GFM через **нативное Rust-ядро (dart:ffi + code_assets/hooks)**; LaTeX (flutter_math_fork), Mermaid-диаграммы, SVG, сноски, collapsible, diff-view, редактор.
- **Минусы для mdview:** требует Flutter ≥3.38 / Dart ≥3.10; Rust-тулчейн и .so в APK конфликтуют с «минимум зависимостей, минимум APK delta»; v0.x API нестабилен.
- **Заимствовать (идеи+MIT-код допустим):**
  - `lib/src/renderer/builders/table_builder.dart` — таблица с горизонтальным скроллом и выравниванием колонок;
  - `lib/src/renderer/stream_block_cache.dart` + «viewport-based rendering for long documents» (0.11.0) — рендер блоков по видимой области через slivers для больших файлов;
  - структура «один блок = один builder-файл» (`lib/src/renderer/builders/*.dart`);
  - `lib/src/config/style_sheet.dart` — пресеты GitHub/VS Code тем.
  - Бенчмарки в `benchmarks/` — методология стресс-теста длинных документов.

## 4. gpt_markdown (useval/gpt_markdown)

- Repo: `https://github.com/useval/gpt_markdown` · pub: v1.4.1 (2026-11-04), push 2026-12-09
- **Лицензия: BSD-3-Clause** → не blocked. Активен. 347 likes / 160 points.
- Позиционирование: рендерер AI-вывода. Свой парсер `plusparse` (инкрементальный, без Rust), LaTeX (val_latex_flutter, BSD-3), таблицы с выровненными колонками, lazy sliver-рендер, RTL, graceful на битом входе.
- **Минусы:** жёсткое требование Flutter ≥3.44 / Dart ≥3.12 (самый свежий тулчейн — риск для CI); тянет пачку own-зависимостей (val_highlight, val_latex_flutter, material_ui — все BSD-3).
- **Заимствовать:**
  - `lib/html_table.dart` + `lib/styles/table_style.dart` — таблица с выравниванием колонок по GFM-разметке (`:---:`) и компактным стилем — прямой эталон для таблицы вьюера и для TXT-раскладки колонок;
  - `lib/plusparse/sliver.dart` + `lib/plusparse/incremental.dart` — ленивый sliver-рендер;
  - `lib/styles/gpt_markdown_style_sheet.dart` — дизайн-токены стилей блоков (образец для нашего MarkdownStyleSheet);
  - `lib/custom_widgets/custom_error_image.dart` — фолбэк разбитого изображения.

## 5. markdown_widget (asjqkkkk/markdown_widget)

- Repo: `https://github.com/asjqkkkk/markdown_widget` · pub: v2.3.2+8 (2025-04-26)
- **Лицензия: MIT** → не blocked. Popular (411 likes), но **замедлился**: последний релиз апрель 2025, push 2026-01-17, надIssues копятся.
- Плюсы: TOC (lib/config/toc.dart), подсветка кода, LaTeX-секция в README. Минусы: собственные widgets-абстракции, тяжёлый public API, таблицы базовые (`lib/widget/blocks/container/table.dart`).
- **Заимствовать:** идею TOC/оглавления из заголовков (`lib/config/toc.dart` + scroll_to_index) — кандидат в roadmap mdview; не брать пакет как основу (риск поддержки).

## 6. FlutterMarkdownEditor (adeeteya) — приложение-референс, не пакет

- Repo: `https://github.com/adeeteya/FlutterMarkdownEditor` · **MIT** → не blocked. Активно (push 2026-04-14, v2.1.0, fastlane-релизы).
- Это F-Droid-приложение редактор+вьюер: открыто видно, **как они собирают md-приложение**: `markdown` + `markdown_widget` (preview) + `flutter_widget_from_html_core` (MIT) + экспорт PDF через `pdf` + `printing` + `htmltopdfwidgets`, открытие файлов `file_picker`/`permission_handler`.
- **Заимствовать (app-level паттерны):** pipeline «markdown AST → pdf widgets» для нашего PDF-экспорта; share/sheet-поток (`share_plus`); обработка картинок JPEG/PNG/GIF/WebP/BMP в preview; структура dark/light + dynamic color.

## 7. Вспомогательные пакеты (не рендереры целиком)

| Пакет | Лицензия | Статус | Зачем |
|---|---|---|---|
| `highlight` / `flutter_highlight` (pd4d10) | MIT | pub v0.7.0 (2021), repo push 2026-03-30 | подсветка кода для flutter_markdown_plus |
| `flutter_math_fork` | Apache-2.0 | v0.7.4 (2025-05) | LaTeX, если понадобится (в v1 — non-goal) |
| `flutter_widget_from_html_core` | MIT | v0.17.4 (2026-09) | если понадобится HTML-фолбэк |

---

## 8. GPL/AGPL-скан

Все проверенные репозитории: **BSD-3-Clause, MIT или Apache-2.0**. GPL/AGPL не обнаружено ни в одном кандидате и ни в одной транзитивной зависимости первой линии (val_* — BSD-3, material_ui — BSD-3 из flutter/packages, super_clipboard — MIT). **GPL-BLOCKED: нет.**

## 9. Таблица сравнения

| Пакет | Лицензия | Блок | Активность (проверено) | Таблицы | Код | LaTeX | Изобр. | Годен как основа |
|---|---|---|---|---|---|---|---|---|
| flutter_markdown (Google) | BSD-3 | no | **DISCONTINUED** (pub.dev) | GFM базово | хук | нет | std | нет (закрыт) |
| flutter_markdown_plus | BSD-3 | no | жив (push 2026-12-04) | GFM, хуки | хук | нет | хуки | **да — основа** |
| markdown (dart-lang) | BSD-3 | no | жив (push 2026-12-10) | AST | — | — | — | да (парсер для экспорта) |
| flutter_smooth_markdown | MIT | no | очень жив, v0.x | хорошие, fit | Rust-подсветка | да | да+SVG | донор идей |
| gpt_markdown | BSD-3 | no | очень жив | выр. колонки | да | да | да | донор идей (тулчейн 3.44) |
| markdown_widget | MIT | no | замедлился (04.2025) | базово | да | да | да | нет (риск поддержки) |
| adeeteya/FlutterMarkdownEditor | MIT (app) | no | жив | — | — | — | да | донор app-паттернов |

## 10. Вердикт: основной рендерер

**flutter_markdown_plus ^1.0.12** + явный `ExtensionSet.gitHubFlavored`, темы через `MarkdownStyleSheet`, подсветка кода через `flutter_highlight` (MIT).

Почему, под наш профиль (вьюер, Android minSdk 31, MIT, минимум зависимостей):
1. Единственный «промышленный» рендерер с BSD-3 и активной поддержкой после смерти flutter_markdown; код = тот же проверенный многолетний билдер.
2. Транзитивные зависимости = `markdown` + `meta` + `path` → минимальный APK delta (в отличие от smooth_markdown с Rust FFI и gpt_markdown с 5 собственными пакетами и требованием Flutter 3.44).
3. Публикуемые хуки закрывают наши слабые места: кастомный builder для таблиц (возьмём раскладку колонок из гpt_markdown `lib/html_table.dart` / smooth `table_builder.dart`, оба разрешённых лицензий), `imageClickBuilder` + `cached_network_image` для картинок.
4. minSdk 31: никаких ограничений — пакет чистый Dart, ограничение только Flutter SDK (>=3.27.1), что ниже наших инструментов.
5. LaTeX в v1 не нужен; при добавлении — `flutter_math_fork` (Apache-2.0) паттерном из smooth_markdown (`lib/src/renderer/builders/inline_math_builder.dart`).

План заимствований (каждое с указанием источника в коде): таблица-билдер (gpt_markdown/smooth, BSD-3/MIT), sliver-рендер длинных файлов (gpt_markdown `plusparse/sliver.dart`), TOC-идея (markdown_widget, MIT, v2), PDF-экспорт-паттерн (adeeteya app, MIT).
