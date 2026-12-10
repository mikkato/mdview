# Research: PDF-экспорт из Markdown во Flutter (без сервера), Android minSdk 31

Дата: 2026-12-10. Исследователь: read-only. Все факты ниже получены проверкой pub.dev API,
tarball-ов пакетов и исходников (не по памяти).

## Вердикт (кратко)

**Основной путь: `pdf` (dart_pdf) + ручная разметка AST пакета `markdown`, шрифты — локальные TTF-ассеты
(`Font.ttf(rootBundle.load(...))`), печать/сохранение — свой код или `printing` только как UI-принтер.**
`markdown_2_pdf` — отвергнут (свежий, 1359 строк кода, сетевые шрифты по 6523 URL на fonts.gstatic.com,
плоские списки, no offline). WebView — запасной путь, не основной. `android.graphics.pdf`/PdfRenderer —
только рендер (чтение), не генерация: не применим.

## 1. dart_pdf: `pdf` + `printing` (DavBfr/dart_pdf)

Проверено: pub.dev API (pdf 3.13.1, printing 5.15.1), LICENSE из репо DavBfr/dart_pdf,
tarball printing 5.15.1, README pdf.

- **Лицензия: Apache-2.0** (подтверждено: файл LICENSE в репо = текст Apache 2.0; бейдж на pub.dev — Apache-2.0).
  Совместима с MIT-репо проекта. Blocked: no.
- **Совместимость**: `pdf` — чистый Dart (deps: xml, bidi, image, crypto, archive, barcode, vector_math...),
  minSdk не ограничен. `printing` требует Flutter >=3.41.0 — свежий Flutter SDK, проверить у владельца воркфлоу.
- **Возможности**: `pw.Table` поддерживает `columnWidths` (Fixed/Flex/Fraction), ячейки — любой виджет,
  перенос слов в `pw.Text` встроен, long text в ячейках работает, вложенные списки — рекурсивная
  разметка из AST (`markdown` 7.3.1, BSD-3-Clause) даёт `ul>li>ul` естественно. Код-блоки —
  `pw.Table`/`pw.Padding` + моноширинный TTF, фон через BoxDecoration.
- **Кириллица**: стандартные Helvetica/Times **не имеют Unicode** — без TTF кириллица молча теряется
  (официальная вики Fonts-Management; issue #866 закрыт «нужен TTF», #1806 открыт — это про сетевые
  subset-шрифты Google). С локальным `pw.Font.ttf()` полной Roboto — кириллица работает корректно.
- **Эмодзи**: `PdfGoogleFonts.notoColorEmoji()` — это **彩色 emoji через fontFallback**, но шрифт тянется
  из сети. Оффлайн-вариант: тот же NotoColorEmoji.ttf как ассет (~10 МБ) в fontFallback; либо emoji
  вырезать/заменять текстом (рекомендую v1: fontFallback с ассетным NotoColorEmoji либо drop — эмодзи
  в PDF второстепенны).
- **Оффлайн (важно!)**: `printing`-овский `PdfGoogleFonts` — это НЕ оффлайн: в `lib/src/fonts/gfonts.dart`
  6523 ссылки на `fonts.gstatic.com`, fetch идёт в рантайме (с in-memory кэшем). Для оффлайн-PDF
  **не использовать PdfGoogleFonts**: скачать Roboto-Regular/Bold/Italic + RobotoMono (OFL/Apache-лицензии,
  google/fonts) в `assets/fonts/` один раз при сборке, грузить `pw.Font.ttf(await rootBundle.load(...))`
  (метод есть в `pdf`; `printing` экспортирует `fontFromAssetBundle`). PdfGoogleFonts оставить только
  как опцию с сетью.
- **Вес**: `pdf` — Dart-код, ~2–3 МБ dex+data в release APK (оценка; реальный delta мерить gate-ком
  `flutter build apk --release` до/после). `printing` добавляет Android-плагин (Kotlin, ~0.5–1 МБ) —
  если нужен только PrintManager через `LayoutPdfDocument`, можно вообще обойтись **без printing**:
  `pdf.save()` → файл + `Intent ACTION_VIEW` FileProvider, это минимум веса.
- **Зрелость**: pdf — стандарт индустрии Flutter-PDF, активен, огромная пользовательская база.

## 2. `markdown_2_pdf` 2.0.0 (rudSarkar/markdown_2_pdf)

Проверено: tarball пакета, весь код (всего 1359 строк Dart), LICENSE, pubspec.

- **Лицензия: MIT** (LICENSE в tarball, Copyright (c) 2024 rudSarkar). Blocked: no.
- **Зрелость: очень низкая** — версии 1.0.0/2.0.0 опубликованы 06–08 октября 2025, два релиза за два дня,
  один контрибьютор, 644 строки в конвертере. Покрытия GitHub-фичей нет.
- **Кириллица**: конвертер жёстко зовёт `PdfGoogleFonts.robotoRegular()` и т.п. — это **сетевой fetch
  с fonts.gstatic.com**. Оффлайн приложение упадёт/fallback-ится на openSans (тоже сетевой).
  Кастомный шрифт снаружи передать **нельзя** (только enum-подобный выбор roboto/opensans/lato).
  Для mdview с требованием «оффлайн» это дисквалифицирующий фактор.
- **Таблицы**: `pw.Table` + `TableRow`, авторасчёт `TableColumnWidth` (Flex/Fraction,
  `enableAdvancedTables`). Перенос слов — да (Text в ячейке). Но широкие колонки: фиксированной
  защиты от переполнения нет, качество на реальных таблицах не тестировалось.
- **Вложенные списки: сломаны** — `case 'li'` рендерит только `_sanitizeText(element.textContent)`
  простым `pw.Text`: вложенный `ul` внутри `li` теряет маркеры и структуру (весь текст одной строкой).
  Для mdview, где вложенные списки — требование, это дефект.
- **Зависимости**: тянет `permission_handler` (в коде не используется!) + `path_provider` + `http` —
  лишний вес и лишние Android-разрешения в манифесте.
- **Вердикт: отвергнут.** Единственный плюс — готовый конвертер «из коробки», но он молодой,
  сетевой и с битыми вложенными списками. Переписывать его внутри проекта дороже, чем написать
  свой AST→pw.Widget (~300–500 строк), который всё равно нужен под кастомные требования.

## 3. WebView + print (html2pdf через Chromium)

- Путь: markdown → HTML (свой CSS) → `webview_flutter` (BSD-3-Clause, blocked: no) →
  `PrintManager`/`createPrintDocumentAdapter` или JS `print()` через нативный WebView-принтер.
- **Вес**: WebView на AOSP — системный компонент (не в APK), `webview_flutter` легковесен (~0.2–0.5 МБ).
  Минимальный вес из «HTML-путей».
- **Кириллица/эмодзи**: рендерит системными шрифтами — из коробки всё, включая цветные эмодзи.
- **Надёжность на AOSP 12 / Harmony: главный риск.** Диалог печати — системный
  (`PRINT_DIALOG`), на Harmony OS (AOSP-совместимых) PrintSpooler/печать в PDF «как файл» ведёт себя
  нестабильно; сохранение «В PDF» зависит от наличия системного PrintToPdf-службы на прошивке.
  Плюс async-гонки: PDF формируется через system print pipeline, перехватить байты «в файл» без UI
  нельзя — нужен выбор папки/шаринг диалога. Полностью фоновая генерация без UI невозможна.
- **Таблицы**: любые CSS — самые красивые; но page-break контроль слабый.
- **Вердикт: не основной.** Годится как опция «Печать…» (кнопка Print), если владелец захочет;
  как экспортер «md → pdf-файл оффлайн детерминированно» — нет.

## 4. `android.graphics.pdf` / `PdfRenderer`

- `PdfRenderer` (API 21+) — **только чтение/рендер** готовых PDF в Bitmap; генерации нет.
- `android.print.pdf.PrintDocumentAdapter` / `PdfDocument` (Canvas-based) — генерация возможна,
  но это ручной Canvas-рисуй-с-нуля с ручным word-wrap, без потоковой разметки; ради этого Android-кода
  нет причин — dart_pdf решает то же на Dart. **Не применять.** Уточнение к вопросу:PdfRenderer —
  использовать позже для превью PDF (view-режим), не для экспорта.

## license_table

- DavBfr/dart_pdf (pub `pdf`) | Apache-2.0 | blocked=no
- DavBfr/dart_pdf (pub `printing`) | Apache-2.0 | blocked=no
- dart-lang/tool (pub `markdown`) | BSD-3-Clause | blocked=no
- rudSarkar/markdown_2_pdf (pub `markdown_2_pdf`) | MIT | blocked=no
- flutter/packages (pub `webview_flutter`) | BSD-3-Clause | blocked=no
- Google fonts Roboto/RobotoMono/Noto (TTF-ассеты) | Apache-2.0 / OFL | blocked=no

(Ни одного GPL/AGPL — GPL-BLOCKED нет.)

## Рекомендуемая архитектура (для архитекторов)

1. `markdown` (BSD) парсит .md → `md.DocumentNode` AST.
2. Свой `PdfDocumentBuilder`: рекурсивный обход AST → `pw.Widget`:
   - заголовки h1–h6 → `pw.Text` со scaled TextStyle (bold);
   - ul/ol → рекурсивный рендер `li`, вложенность через `padding-left = depth*12`;
   - `table` → `pw.Table` с `columnWidths: {i: Flex}` нормализованным по числу колонок
     (широкие колонки — Flex, длинные слова переносятся `pw.Text`);
   - `pre/code` → `pw.Container` (серый фон) + `pw.SelectableText`/`pw.Text` c RobotoMono TTF,
     перенос по словам, подсветку синтаксиса в v1 не делать ( скоуп );
   - image: локальные — decode → `pw.MemoryImage`; сетевые — по наличию кэша, иначе placeholder.
3. Шрифты: `assets/fonts/Roboto-{Regular,Bold,Italic}.ttf`, `RobotoMono-Regular.ttf`,
   `NotoColorEmoji.ttf` (по весу) — грузить `pw.Font.ttf(rootBundle.load())`, registered в
   `pw.ThemeData`; **никакого PdfGoogleFonts в дефолтном пути** (он сетевой).
4. Экспорт: `pdf.save()` → `path_provider` → share via FileProvider `ACTION_SEND`
   (`share_plus` или свой intent — минимум зависимостей). Опционально `printing`
   (`Printing.layoutPdf`) для системной печати.
5. Тесты: golden-тесты — сгенерировать PDF из fixture .md (кириллица, таблица 5 колонок с
   переносами, вложенный список 3 уровня, code-блок) и проверить извлечение текста (pdf package
   умеет перечитывать? — для проверки можно `printing`'s PdfPreview вручную/`pdf` reader минимально,
   либо проверку байтов/поиска строк через archive).

## Риски / открытые вопросы

- `printing` 5.15.1 требует Flutter >=3.41.0 — если воркфлоу владельца на старом Flutter, брать
  `printing` 5.13.x или обходиться без него (экспорт = файл + intent).
- Вес NotoColorEmoji.ttf (~10 МБ) против требования «минимум зависимостей / APK delta»: решить
  владельцу — эмодзи в PDF или нет.
- Замерить реальный APK delta gate-сборкой до/после добавления пакетов (оценки выше — из опыта,
  не из замера).
