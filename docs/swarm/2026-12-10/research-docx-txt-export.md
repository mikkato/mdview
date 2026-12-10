# Research: DOCX и читабельный TXT из Markdown внутри Flutter (mdview)

Дата: 2026-12-10. Исследователь, READ-ONLY. Контекст: `docs/PROGRAM-2026-12-10.md` (MIT, Android minSdk 31, минимум зависимостей, без сервера).

Проверенные источники: pub.dev (страницы пакетов + API `pub.dev/api/packages/*` + tarball-архивы), GitHub raw (`jgm/pandoc@main`: `src/Text/Pandoc/Writers/Markdown.hs`, `Writers/Markdown/Inline.hs`, `Writers/Markdown/Table.hs`, `Extensions.hs`, `Options.hs`), github.com (insinfo/docx_dart, PavelS0/docx_template_dart, storytold/wordcraft).

---

## 1. Пакет `docx` (dart) — его больше нет

`pub.dev/packages/docx` → **404**. Пакет снят/никогда не существовал под этим именем в актуальном виде. Живые аналоги:

| Пакет | Версия | Дата | Лицензия | Суть |
|---|---|---|---|---|
| `docx_dart` (insinfo/docx_dart) | 1.2.0 | 2026-06-17 | MIT | Порт python-docx: создание/чтение/редактирование .docx, таблицы, заголовки, картинки, TOC |
| `docx_creator` | 2.0.0 | 2026-11-30 | MIT | Тяжёлый комбайн: docx+pdf, свой markdown-парсер, html, pointycastle… |

### `docx_dart` — детальная оценка
- **Поддержка**: заголовки (`addHeading(level)`), абзацы/раны, жирный/курсив, **таблицы** (`addTable(r,c, style:'Table Grid')`, merged cells, вложенные таблицы), списки, hyperlinks, картинки (пакет `image` для метаданных), sections/headers/footers, TOC.
- **Кириллица**: OK. OOXML — это UTF-8 XML через пакет `xml`; тесты python-docx-наследника с unicode. Проблем нет.
- **Стили**: работает через встроенный default-шаблон (`lib/src/default_docx_data.dart`, ~51 КБ base64-встроенного .docx со стилями Word — Heading1-9, Normal, Table Grid и т.д.).
- **Вес**: `lib/` = 94 файла, ~22 000 строк Dart (чистый Dart, tree-shake-able). Зависимости: `xml ^6.5, meta, path, image >=4.0 <4.5.2, crypto, collection` — 6 шт, из них `image` самый жирный. Ориентировочный APK delta: 200–500 КБ (проверить на release-гейте, PROGRAM требует дельту).
- **Риск**: молодой проект (порт 2025→2026), один мейнтейнер, min Dart SDK ^3.6.0. Для наших нужд API достаточен, но тянет `image`+`crypto` даже если картинки не нужны.

### `docx_creator` — почему не берём
MIT, нативный markdown-парсер и tables/PDF из коробки, **но** 11 runtime-зависимостей (`html`, `http`, `uuid`, `image`, `pointycastle`, `archive`, `markdown`, `equatable`,…) и 45 К строк — прямо противоречит «минимум зависимостей» PROGRAM. Зафиксировано как alternative-кандидат только если самописный путь провалится.

## 2. `docx_template` (PavelS0/docx_template_dart) — НЕ подходит для произвольного md

- Лицензия **Apache-2.0** (не blocked). Версия 0.4.0, опубликована **3 года назад (сен. 2023)** — фактически мёртв; deps на старых мажорах (`archive ^3.3`, `xml ^6.4`).
- Это **шаблонный движок**: требует заранее размеченный в **Microsoft Word** .docx с content control tags (`list`, `table`, `text`, `plain`, `img`). README прямо: «LibreOffice and other office programs are not supported». 
- Для произвольного Markdown нужен фиксированный набор тегов — структура md (N заголовков, M таблиц, вложенные списки неограниченной глубины) в статический шаблон не ложится: пришлось бы генерировать сам шаблон под каждый документ, т.е. писать WordprocessingML всё равно руками. Вывод: **не использовать**.

## 3. Нативная сборка OOXML: `archive` + string-шаблоны `document.xml` — рекомендуемый путь

DOCX = OPC-пакет (zip) с минимум 5 файлами:
```
[Content_Types].xml, _rels/.rels,
word/document.xml, word/_rels/document.xml.rels, word/styles.xml
```
Word принимает минимальный `document.xml` без styles.xml (всё инлайнится в `w:pPr/w:rPr`), но styles.xml с Heading1–6 + Normal + Code нужен, чтобы навигация Word и оглавление работали.

Достаточный минимум маппинга md → WordprocessingML:
- H1–H6 → `<w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr>` + runs;
- bold/italic → `<w:rPr><w:b/><w:i/></w:rPr>`;
- списки → `<w:numPr>` с двумя abstractNum (bullet/decimal) в numbering.xml **или** проще: табы+маркеры через `w:ind`/`w:tab` (приемлемо для v1);
- таблица → `w:tbl` (tblPr+tblGrid+`w:tr`>`w:tc`>`w:p`), сетка через `tblBorders`;
- code-блок → моноширинный параграф `Consolas` + `w:shd` фон + zero-spacing;
- гиперссылка → rel в document.xml.rels + `w:hyperlink`.

**Трудозатраты**: 400–700 строк Dart (генератор XML-строк + `ZipEncoder` из `archive`), 1–3 дня вместе с golden-тестами (распаковка и diff document.xml; открытие в MS Word/LibreOffice/Google Docs — хотя бы ручная проверка 1 документа-«зверя» со всеми фичами).
**Риски** (все митигируемы):
1. Жёсткий порядок элементов в схеме Word (pPr до r, rPr до t, tblPr первым в tbl) — лечится шаблонами-константами, не конкатенацией «на живую».
2. Ошибки экранирования `& < >` — один общий `xmlEscape()`, UTF-8 для кириллицы тривиален.
3. «Word repair» при битом XML — det-детект: открыть сгенерированный golden-файл в реальном Word перед релизом (CI может только LibreOffice/python-docx round-trip).
4. `archive` (MIT, 4.7.1, активен) — единственная новая зависимость, ~150–300 КБ delta; в проекте и так будет нужен (он уже транзитивен у кучи flutter-пакетов).

**Вердикт: этот путь — основной.** Один small dependency, полный контроль, нулевой GPL-риск, APK delta минимальна.

**Fallback**: если на практике Word начнёт «чинить» документы чаще, чем приемлемо — подключить `docx_dart` (MIT) как drop-in с готовым шаблоном стилей, не переписывая md→AST слой (держим промежуточный doc AST, независимый от backend).

## 4. `wordcraft-cli` (storytold/wordcraft) — зафиксировано: НЕ подходит

Rust-десктоп/CLI word processor (Apache-2.0) + headless `wordcraft-cli` бинарь. Не встраивается в Flutter/Android (нет Dart-библиотеки, нет Android-сборки; распространяется zip-бинарями macOS/Windows). v1 = только Android → **отклонено по платформе**, заимствуем нечего. Флаг GPL-BLOCKED не нужен (Apache-2.0), просто platform mismatch.

## 5. TXT «читабельный» рендер: конкретные правила по образцу Pandoc plain

**Ключевой факт (из исходников, а не из манаула):** `writePlain` = тот же Markdown-writer, но с `envVariant = PlainText` (`src/Text/Pandoc/Writers/Markdown.hs:72-74`). Расширения вывода — `plainExtensions` (`src/Text/Pandoc/Extensions.hs:265-281`): `simple_tables, multiline_tables, grid_tables, table_captions, fancy_lists, definition_lists, strikeout`… — **`pipe_tables` там НЕТ**. Значит Pandoc plain выводит таблицы **выравниваемыми колонками с pad-пробелами** (pandoc "simple/multiline table"), а НЕ markdown-трубой. `pandocTable` (`Writers/Markdown/Table.hs:84-125`): ширина колонки = max(ширина ячейки)+2, заголовок отделён линией `=` (multiline — ещё `-`), выравнивание через `lblock/cblock/rblock`, перенос длинных ячеек внутри колонок (multiline).

Поведение PlainText-варианта по элементам (цитаты из источников):

| Элемент | Pandoc plain (`Markdown.hs` / `Inline.hs`, main@2026) | Правило mdview (v1) |
|---|---|---|
| H1–H6 | level 1–2: `contents <> blankline` без маркеров; level ≥3: тоже без `#` (`Markdown.hs:568-585`) — уровень теряется | **Отступаемся от pandoc ради читабельности:** H1 — текст + строка `=` по длине; H2 — текст + `-` по длине (setext-style, как markdown-writer при `setext`); H3–H6 — префикс `###…` . Blankline до/после |
| Para | wrap до `writerColumns` (default **72**, `Options.hs:412`) при `WrapAuto`; при `WrapNone` — без переносов | **No hard-wrap** (`WrapNone`): мобильные экраны, hard-wrap ломает reflow. Один физический длинный абзац |
| SoftBreak | → space (`Inline.hs` SoftBreak) | → space (мягкие переносы сворачиваем) |
| LineBreak (жёсткий `\`/2 пробела) | → `cr` (`Inline.hs:616-620`) | → LF |
| Strong/Emph/Underline | текст как есть, маркеры удаляются (`Inline.hs:388-410`) | удалять маркеры (`**`, `*`, `__`) |
| Inline code | `return $ literal str` — без бэктиков (`Inline.hs:501-502`) | текст без бэктиков |
| CodeBlock (без attr) | каждая строка с indent `writerTabStop` = **4 пробела** + blankline (`Markdown.hs:606-609`) | 4-пробельный отступ, blankline до/после |
| BlockQuote | leader `"  "` + prefix на каждую строку (`Markdown.hs:629-637`) | **`> ` prefix** (читаемее в txt; pandoc-вариант «2 пробела» тоже ок — фиксируем `> ` как решение владельца-реализации) |
| BulletList | `- ` + hang на длину маркера (`Inline`/`Markdown.hs:722, bulletListItemToMarkdown`) | `- ` + висячий отступ по маркеру; вложенность — +4 |
| OrderedList | маркеры `1. 2. …`, hang indent (`orderedListItemToMarkdown`) | как pandoc |
| Table | pandoc simple/multiline: колонки pad-пробелами, gutter 2, `====` под заголовком, перенос в колонках; caption строкой | **выравниваемые колонки pad-пробелами + `====` под шапкой** (не pipe-таблица). Ширина колонки = max display-width + 2. Cyrillic/East-Asian: считать ширину через `runes` unicode-классы (в v1 — просто UTF-16 length) |
| HorizontalRule | `-` × `writerColumns` (`Markdown.hs:519-523`) | фикс. 80 `-` (width не зависит от wrap) |
| Link | autolink (текст==URL) → URL; иначе **только текст ссылки** (`Inline.hs:751-754`) | текуче для читалки: URL==текст → URL; иначе `текст (url)` — lossless; это осознанное отклонение от pandoc |
| Image | `[alt]` (`Inline.hs:752` PlainText: `"[" <> linkPart <> "]"`) | `[alt]`, путь/URL не печатаем |
| RawBlock/RawInline HTML | `f=="plain"` → str, **иначе пусто + BlockNotRendered** (`Markdown.hs:485-505`, `Inline.hs:538-560`) | HTML и HTML-комментарии **удалять** целиком |
| Footnote | номер ссылки, текст в конце | v1: `[N]` + секция Snoski внизу |
| CRLF | pandoc всегда печатает `\n` | нормализация: вход CRLF/CR→LF при парсинге, вывод LF |

Дефолт ширины: pandoc 72 (`Options.hs:412`); берём **no-hard-wrap** как primary (программный критерий «читабельные колонки» относится к таблицам — их считаем по content-ширине без ограничения). Опция `--width N` (80) на будущее.

Реализация: свой plain-renderer поверх того же AST, что и DOCX-рендерер (общий md→AST, два visitor'а). ~200–300 строк Dart. Парсер md — `markdown` (dart-lang/tools, **BSD-3-Clause**, без зависимостей кроме `args/meta` при runtime) — уже, вероятно, в проекте для viewer'а; его `Document().parseLines` даёт блок/инлайн-узлы, достаточные для обоих рендереров.

## 6. license_table (проверено web_extract/pub.dev/GitHub API, 2026-12-10)

| репо/пакет | лицензия | blocked |
|---|---|---|
| jgm/pandoc (исходники Writers/Markdown*) | GPL-2.0+ | **yes** (GPL-BLOCKED: код не заимствуем, только правила рендера как public knowledge) |
| dart-lang/tools — пакет `markdown` | BSD-3-Clause | no |
| brendan-duncan/archive | MIT | no |
| rexxers/xml (renggli) | MIT | no |
| insinfo/docx_dart | MIT | no |
| PavelS0/docx_template_dart | Apache-2.0 | no (отклонён по назначению) |
| linhdj/docx_creator (docx_creator) | MIT | no (отклонён по весу) |
| storytold/wordcraft (wordcraft-cli) | Apache-2.0 | no (отклонён по платформе: desktop/Rust) |

## 7. Рекомендация (итог)

1. **DOCX**: нативная сборка OOXML (`archive` + шаблонные XML-константы), промежуточный doc-AST; объём 400–700 LOC, 1–3 дня; fallback — `docx_dart` (MIT).
2. **TXT**: собственный plain-renderer по таблице правил §5 (образец — pandoc PlainText-writer: pad-колонки с `====`, 4-пробельные code-блоки, HTML выкидывать, soft-break→space, no hard-wrap, LF), ~200–300 LOC поверх общего AST.
3. `docx_template`, `docx_creator`, `wordcraft-cli` — зафиксировать как отвергнутые (причины в §2–4).
