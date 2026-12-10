# ARCH: конвейер конвертеров md → PDF / DOCX / TXT (mdview)

Дата: 2026-12-10. Архитектор, READ-ONLY кроме этого файла.
Обязательные входные ограничения: `docs/PROGRAM-2026-12-10.md`,
`research-pdf-export.md`, `research-docx-txt-export.md`, `research-viewers.md` (тот же каталог).

Факты о AST-именах пакета `markdown` 7.3.1 проверены **живым прогоном** парсера
(`md.Document(extensionSet: ExtensionSet.gitHubFlavored).parseLines(...)` на локальном
tarball pub-кэша), а не по памяти — см. §2 с пометками `[probe]`.

---

## 0. Общая схема конвейера

```
source.md (String)
   │  markdown 7.3.1, ExtensionSet.gitHubFlavored        (BSD-3)
   ▼
md AST (Element/Text/UnparsedContent)
   │  markdown_to_doc.dart  — нормализация (HTML-зачистка, soft-break, footnotes)
   ▼
Doc AST (своё дерево, §1)                                ← единая точка истины
   ├── PdfConverter  → pdf 3.13.x (Apache-2.0) → Uint8List      (§3)
   ├── DocxConverter → archive 4.7.1 (MIT)     → OOXML zip      (§4)
   └── TxtConverter  → pandoc-PlainText правила → String        (§5)
```

Каталоги (план, файлы создаёт кодер):

```
lib/src/converters/
  doc_ast.dart            // §1 — дерево + visitor-интерфейс
  markdown_to_doc.dart    // §2 — маппинг md AST → Doc AST
  pdf_converter.dart      // §3
  docx_converter.dart     // §4 (шаблоны XML — отдельный docx_templates.dart со const-строками)
  txt_converter.dart      // §5
  naming.dart             // §6 — имя выходного файла
  fonts.dart              // PdfFonts / ImageResolver (§7 API)
test/fixtures/            // §8 golden-набор
```

Правила из PROGRAM, зафиксированные здесь как контракт: один парсер на all-экспорты;
никакого `PdfGoogleFonts` в дефолтном пути (шрифты — только локальные TTF-ассеты);
`printing` не тянуть; DOCX — свой OOXML-генератор поверх `archive` (400–700 LOC);
TXT — свои правила pandoc PlainText, код pandoc (GPL) не заимствовать, только правила
из research-отчёта; минимум зависимостей.

---

## 1. Doc AST — общее промежуточное дерево

`lib/src/converters/doc_ast.dart`. Плоское, сериализуемо только в памяти; иммутабельные
классы; без зависимостей от Flutter (чистый Dart — юнит-тесты на vm без binders).

```dart
/// Корень документа.
class DocDocument {
  final List<DocBlock> blocks;
  final List<DocFootnote> footnotes; // собранные сноски (см. §2.4)
  const DocDocument(this.blocks, {this.footnotes = const []});
}

class DocFootnote {
  final int number;            // 1-based, порядок первого упоминания
  final List<DocBlock> blocks; // обычно один Paragraph
}

sealed class DocBlock {}

final class DocHeading extends DocBlock {      // h1..h6
  final int level;                             // 1..6
  final List<DocInline> inlines;
}
final class DocParagraph extends DocBlock {
  final List<DocInline> inlines;
}
final class DocList extends DocBlock {
  final bool ordered;
  final int start;                             // для ol (атрибут не нужен в v1 — всегда 1)
  final List<DocListItem> items;
}
final class DocListItem extends DocBlock {     // вложенные блоки элемента списка
  final bool? checkbox;                        // null = обычный, false = [ ], true = [x]
  final List<DocBlock> blocks;                 // Paragraph/вложенный DocList/...
}
final class DocCodeBlock extends DocBlock {
  final String? language;                      // из language-xxx, иначе null
  final String text;                           // без завершающего \n
}
final class DocTable extends DocBlock {
  final List<TableAlign> aligns;               // длина = число колонок
  final DocTableRow? header;                   // null если thead пустой (в GFM header есть всегда)
  final List<DocTableRow> rows;
}
enum TableAlign { left, center, right, none }
final class DocTableRow {
  final List<DocCell> cells;
}
final class DocCell {
  final List<DocInline> inlines;
  final TableAlign align;                      // из атрибута align ячейки
  final bool isHeader;
}
final class DocQuote extends DocBlock {
  final List<DocBlock> blocks;
}
final class DocThematicBreak extends DocBlock {}   // hr

sealed class DocInline {}
final class DocText extends DocInline { final String text; }        // soft-break уже свёрнут в ' '
final class DocStrong extends DocInline { final List<DocInline> inlines; }
final class DocEmph extends DocInline { final List<DocInline> inlines; }
final class DocStrikethrough extends DocInline { final List<DocInline> inlines; }
final class DocInlineCode extends DocInline { final String text; }
final class DocLink extends DocInline {
  final String url; final String? title; final List<DocInline> inlines;
}
final class DocImage extends DocInline {      // image — inline, как в исходном md
  final String url; final String alt; final String? title;
}
final class DocHardBreak extends DocInline {} // <br> / «два пробела»
final class DocFootnoteRef extends DocInline { final int number; }
```

Visitor (double dispatch; каждый конвертер реализует только нужные `visit*`,
дефолты — рекурсия по детям):

```dart
abstract interface class DocVisitor<R> {
  R visitDocument(DocDocument d);
  R visitHeading(DocHeading n);   R visitParagraph(DocParagraph n);
  R visitList(DocList n);         R visitListItem(DocListItem n);
  R visitCodeBlock(DocCodeBlock n);
  R visitTable(DocTable n);       R visitTableRow(DocTableRow n); R visitCell(DocCell n);
  R visitQuote(DocQuote n);       R visitThematicBreak(DocThematicBreak n);
  R visitText(DocText n);         R visitStrong(DocStrong n);
  R visitEmph(DocEmph n);         R visitStrikethrough(DocStrikethrough n);
  R visitInlineCode(DocInlineCode n);
  R visitLink(DocLink n);         R visitImage(DocImage n);
  R visitHardBreak(DocHardBreak n); R visitFootnoteRef(DocFootnoteRef n);
}
```

Нормализация (гарантии для конвертеров, обеспечиваются §2):
- пустой `DocText` не порождается; соседние `DocText` склеены;
- `url` в `DocLink/DocImage` — уже нормализован пакетом (`%20` и т.п. из normalizeLinkDestination);
- локальный путь картинки — **относительный** из md как есть; разрешение — ответственность
  конвертера через `ImageResolver` (§7), сам AST filesystem не трогает.

---

## 2. markdown → Doc AST: точные имена синтаксисов и узлов

### 2.1 Параметры парсера (ровно так)

```dart
import 'package:markdown/markdown.dart' as md;

final doc = md.Document(
  extensionSet: md.ExtensionSet.gitHubFlavored,
);
final List<md.Node> nodes = doc.parseLines(const LineSplitter().convert(source));
```

`ExtensionSet.gitHubFlavored` (проверено в `lib/src/extension_set.dart` 7.3.1):
- blockSyntaxes: `FencedCodeBlockSyntax`, `TableSyntax`,
  `UnorderedListWithCheckboxSyntax`, `OrderedListWithCheckboxSyntax`, `FootnoteDefSyntax`;
- inlineSyntaxes: `InlineHtmlSyntax`, `StrikethroughSyntax`, `AutolinkExtensionSyntax`;
- плюс дефолтный базис парсера (`HeaderSyntax`, `SetextHeaderSyntax`, `ParagraphSyntax`,
  `HorizontalRuleSyntax`, `UnorderedListSyntax`, `OrderedOrderedListSyntax…` — фактически
  `ListSyntax`-наследники, `BlockquoteSyntax`, `CodeBlockSyntax`, `HtmlBlockSyntax`
  в `block_parser.dart` l.67).

Типы узлов: `md.Element` (`tag`, `attributes`, `children`), `md.Text` (`text`),
`md.UnparsedContent` (встречается только до inline-парсинга — после `parseLines`
детей `UnparsedContent` у блоков нет; на всякий случай трактуем как текст).
`NodeVisitor`-интерфейс пакета (`visitText/visitElementBefore/visitElementAfter`)
как шаблон для наших visitors — см. `HtmlRenderer` в `lib/src/html_renderer.dart`.

### 2.2 Таблица маппинга тегов (все имена подтверждены живым прогоном `[probe]`)

| md-узел (tag, attributes)                      | Doc AST                                | примечания |
|---|---|---|
| `h1`…`h6`                                      | `DocHeading(level=N)`                  | контент уже inline-распарсен |
| `p`                                            | `DocParagraph`                         | |
| `ul` / `ol`                                    | `DocList(ordered:false/true)`          | |
| `li`                                           | `DocListItem`                          | дети — блоки; текст li лежит прямо в `p`-блоке или в `Text` |
| `li[class=task-list-item]` + `input[type=checkbox(,checked=true)]` | `DocListItem(checkbox:false/true)` | узел `input` — void-элемент **первым ребёнком** `li`; не рендерить отдельно. `ul[class=contains-task-list]` — игнорировать как метку |
| `pre` > `code[class=language-dart]`            | `DocCodeBlock(language:'dart')`        | `language-`-префикс в `attributes['class']`; у `pre` может быть `data-metadata`; indented-code даёт `pre>code` без class → `language=null`. Текст кода — `textContent` с завершающим `\n` — срезать |
| `table` > `thead>`tr`>`th[align]`, `tbody>`tr`>`td[align]` | `DocTable` / `DocTableRow` / `DocCell` | `attributes['align']` = `left|right|center`, отсутствие — `none` `[probe]`. Ячейки — inline. `tbody` может не быть при пустых строках — защищаться |
| `blockquote`                                   | `DocQuote`                             | внутри обычно `p` c `\n`-внутри-Text (soft-break) `[probe]` |
| `hr` (void)                                    | `DocThematicBreak`                     | |
| `strong` / `em` / `del`                        | `DocStrong` / `DocEmph` / `DocStrikethrough` | `del` — из `StrikethroughSyntax` (tags `del`,`del`) |
| `code` (inline)                                | `DocInlineCode(textContent)`           | |
| `a[href, title?]`                              | `DocLink(url: href, title, inlines)`   | autolink (`AutolinkExtensionSyntax`) даёт тот же `a`, href уже с `http://` `[probe]` |
| `img` (void, `src, alt, title?`)               | `DocImage`                             | `alt` пакет уже собрал в строку |
| `br` (void)                                    | `DocHardBreak`                         | hard-break = `<br>` из `LineBreakSyntax` |
| `sup[class=footnote-ref] > a[href=#fn-...]`    | `DocFootnoteRef(number)`               | число — из текста `a` `[probe]` |
| `section[class=footnotes] > ol > li[id=fn-*] > p` | собрать в `DocDocument.footnotes`, **не** рендерить в потоке | `↩`-backref (`a[class=footnote-backref]`) выкинуть |
| текст с HTML-разметкой (см. 2.3)               | очищенный `DocText`                    | `InlineHtmlSyntax` — TextSyntax: теги остаются **внутри Text** |
| верхнеуровневые `Text` (HTML-блоки)            | `DocParagraph` из очищенного текста или пропуск | `[probe]`: `<!-- -->`, `<img …>` отдельными строками приходят как верхнеуровневый `Text` |
| прочие неизвестные `Element`                   | дефолт: рекурсивно пролететь детей    | будущие расширения не ломают экспорт |

### 2.3 Зачистка HTML — единый chokepoint (важно!)

`[probe]` подтверждено: при `gitHubFlavored` `InlineHtmlSyntax` матчит теги/комментарии как
текст и **не вырезает** их — в `DocText` попадают сырые `<span class="x">`, `<!-- -->`,
а блок из одних HTML-строк приходит верхнеуровневым `Text`. Значит нормализатор §2
обязан для каждого `DocText` прогнать `_stripHtml`:

```dart
final _commentRe = RegExp(r'<!--[\s\S]*?-->');
final _tagRe = RegExp(r'</?[A-Za-z][A-Za-z0-9-]*(?:\s[^<>]*)?/?>');
String stripHtml(String s) => s.replaceAll(_commentRe, '').replaceAll(_tagRe, '');
// после зачистки схлопнуть 2+ пробела в один, trim; пустой результат → узел удаляется
```

Это же закрывает rule «HTML/комментарии удалить» для TXT и спасает PDF/DOCX от печати тегов.
Применять **только к DocText**, не к коду (code block / inline code не трогаем).

### 2.4 Прочие правила нормализации

- **Soft-break**: внутри `DocText` заменить `\n` на `' '` (pandoc soft-break→space; `[probe]`:
  `> line1\n> line2` приходит одним Text с `\n`).
- **Hard-break**: `br` → `DocHardBreak`.
- **Сноски**: проход №1 собирает `section.footnotes` в `DocDocument.footnotes`; сноска =
  `li[id=fn-*]` → blocks без backref. Число — порядок появления `sup.footnote-ref` (не id).
  Если ref без defs — рендерить `[N]` текстом.
- Пустой источник → `DocDocument([], [])`; все три конвертера обязаны выдать валидный пустой
  артефакт (1-страничный PDF, docx с пустым body, пустая строка txt).

---

## 3. PdfConverter (пакет `pdf`, AST → pw.Widget)

### 3.1 Шрифты (жёстко из research: только локальные TTF, без PdfGoogleFonts)

```dart
class PdfFonts {                       // fonts.dart
  final Future<Uint8List> Function(String assetKey) loader; // по дефолту rootBundle.load
  // ключи: Roboto-Regular/Bold/Italic.ttf, RobotoMono-Regular.ttf, (опц.) NotoColorEmoji.ttf
  Future<pw.Font> get regular/bold/italic/mono;             // кэшируются лениво
  Future<List<pw.Font>> get fallback;  // [NotoColorEmoji] если ассет подключён, иначе []
  static Future<PdfFonts> fromAssets(AssetBundle bundle);   // rootBundle
}
```

Регистрация — в `pw.ThemeData(font: regular, fallbackFont: fallback)` +
`styleFactory`, где bold/italic/mono подставляются по `TextStyle.fontStyle`.
Кириллица без TTF молча теряет глифы — тест `fixtures/table_cyrillic` это ловит только
проверкой извлечения (§8), поэтому fallback-шрифт обязателен в ThemeData, а не в каждом стиле.

### 3.2 Структура документа

```dart
final pdf = pw.Document(title: title, author: 'mdview');
pdf.addPage(pw.MultiPage(
  pageTheme: pw.PageTheme(pageFormat: PdfPageFormat.a4,
      margin: const EdgeInsets.all(36)),
  theme: themeData,
  build: (ctx) => blocks.map(visit).expand((w) => w),  // каждый visit даёт List<pw.Widget>
));
final bytes = await pdf.save();
```

MultiPage выбран вместо ручного Page-break: таблицы/списки должны переноситься между
страницами автоматически (в `pw.Table` это работает только внутри MultiPage).

### 3.3 Стили блоков (базовые константы, body = 11)

| блок | виджет | стиль |
|---|---|---|
| H1..H6 | `pw.Text` bold | fontSize 22/18/15/13/12/11; spacing before 18/14/10/8/6/4, after 8/6/5/4/3/2 |
| Paragraph | `pw.Text.rich` (spans из inline §3.4) | 11, lineSpacing 4, after 6 |
| Quote | `pw.Container` border left 3 серая + bg 0xFFF7F7F7, padding 8 | текст 10.5 серый, дети рекурсивно |
| CodeBlock | `pw.Container` bg 0xFFF5F5F5 padding 8 + Column из `pw.Text` (по одной на строку кода, `softWrap: true`) | RobotoMono 9, leading 2; **без синтаксической подсветки** (v1, скоуп research) |
| ThematicBreak | `pw.Container(height:1, color:0xFFCCCCCC)` + before/after 8 | |
| List | Column, отступ `depth * 18`; bullet `•`(l0)/`–`(l1)/`▪`(l2+); ol — локальный счётчик `$start.` | `pw.Row(crossAxisAlignment: start)`: маркер фикс. ширины 18 + Expanded(children li) — **рекурсивно**, вложенный `DocList` рендерится внутри li (дефект markdown_2_pdf не повторяем) |
| Task list | маркер: `☐`/`☑` (regular), иначе bullet | |
| Table | §3.5 | |
| Image | §3.6 | |

### 3.4 Inline в PDF

strong→bold-шрифт, emph→italic, strikethrough→`decoration: TextDecoration.lineThrough`,
inlineCode→mono 9.5 + bg `0xFFEFEFEF` через `pw.TextSpan` (widgetSpan при проблемах —
упростить до моно-шрифта без фона), hardBreak→`\n` в rich-text.

**Ссылки — решение архитектора: endnotes, а НЕ цветные гиперссылки.**
Текст ссылки рендерится обычным цветом с номером-надстрочником: `текст[n]`, а в конце
документа блок «Ссылки» — нумерованный список `http…` (при дедупе одинаковых url — один номер).
Обоснование: (1) PDF-mdview — «печатный» артефакт; кириллический текст + синий underline —
шум; (2) аннотации-ссылки (`PdfLinkAnnotation`/`link:`) в pdf 3.x имеют нестабильный API и
требуют регистрации на странице внутри build-контекста — риск; текстовые URL гарантированно
работают и копируются; (3) детерминированный golden. Clickable-аннотации — backlog (OQ-2).

Ссылка-картинка (`[![alt](img)](url)`) — картинка без номера. FootnoteRef — `Text(' [N]')`
superScript (`pw.TextSpan` + `fontStyle` имитация: просто `'[N]'` меньшим размером через
TextSpan style fontSize 7 — без true superScript API не гарантируется).

### 3.5 Таблицы в PDF: ширина по контенту с cap и word-wrap

Алгоритм (функция `computeColumnWidths(DocTable, double available, PdfFonts)`):
1. Для каждой колонки `natural_i = max по строкам (включая header) ширины plaintext(cell)`
   + padding 12. Ширину plaintext считать `TextStyle.getMetricForString(text).width`
   (есть в pdf; если в конкретной версии метод называется иначе — см. OQ-1 —
   фолбэк: `monoWidth * runes.length` для mono-оценки либо эвристика `0.5*fontSize/rune`).
   Длиннейшее слово отдельной метрикой.
2. Если `Σ natural ≤ available` → `columnWidths: {i: Fixed(natural_i)}`, остальное —
   последней колонке `Flex(1)` (таблица прижата влево, как в markdown).
3. Иначе scale = available/Σ natural; `Fixed(max(natural_i*scale, wordMax_i + padding))`,
   где wordMax — ширина самого длинного слова (ниже неё сжимать нельзя — переносить нечего);
   колонки, упершиеся в floor, фиксируем, остаток перераспределяем между остальными
   (один проход; если и после floor не влезает — оставшееся место делим поровну `Flex(1)`).
4. Cap любой колонки — `0.45 * available`; всё, что шире, переносится `pw.Text`
   (soft-wrap встроен; длинные слова reflow-ятся по буквам — принимаем).
5. Виджет: `pw.Table(columnWidths: map, border: TableBorder.all(width:.5,color:grey),
   children: [pw.TableRow(cells: [...pw.Container(padding:8, child: pw.Text(cell,
   textAlign: по align, bold для header))...])])`.
   **Почему `pw.Table`+Fixed, а не `pw.TableFlex`:** TableFlex распределяет Flex-коэффициенты,
   но не умеет «natural-по-контенту + floor-по-слову»; наши ширины — абсолютные dxa-подобные
   числа, ложатся ровно в `Fixed`. `TableHelper.fromTextArray` не годится —Cells со стилями.

### 3.6 Изображения

`ImageResolver` (§7): `Future<DecodedImage?> resolve(String url)`; декодер —
`package:image` (уже транзитивная зависимость `pdf`; добавить прямой dep — OQ-3).
- локальный путь → `rootDir` (каталог исходного .md) + normalize; нет файла/сеть off →
  placeholder-блок `[IMG: alt]` серым 9pt (сеть в v1 не качаем — картинку без кэша рисуем
  placeholder'ом; решение за OQ-4);
- `pw.MemoryImage(bytes)` + `pw.SizedBox(width: min(naturalW, contentWidth),
  child: pw.Image(img, fit: pw.BoxFit.contain))`; height не фиксируем — contain масштабирует
  по ширине с сохранением пропорций; caption alt 9pt italic по центру;
- SVG/GIF — placeholder (не декодируем в v1).

---

## 4. DocxConverter: собственный OOXML поверх `archive`

### 4.1 Пакет (OPC) — состав минимального .docx

```
[Content_Types].xml
_rels/.rels
word/document.xml
word/_rels/document.xml.rels
word/styles.xml
word/numbering.xml
word/media/imageN.png ...            (только если подключены картинки, P1)
```

Генерация: `ZipEncoder` из `archive` 4.7.1, все части — UTF-8 XML-строки из const-шаблонов
+ сгенерированные куски. Детерминизм: всем zip-записям фиксированная `date`
(`DateTime.utc(1980,1,1)`), порядок записей — как в списке выше.

### 4.2 Полные шаблоны XML

`[Content_Types].xml`:

```xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
  <Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>
  <Override PartName="/word/numbering.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"/>
</Types>
```

`_rels/.rels`:

```xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
</Relationships>
```

`word/_rels/document.xml.rels` — два статических + динамические гиперссылки
(`rIdH100+N`, `TargetMode="External"`; url экранируется, `Target` — только
`http(s):`, `mailto:`; прочие схемы — рендерить текстом без hyperlinks):

```xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>
  <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering" Target="numbering.xml"/>
  <!-- динамические: -->
  <!-- <Relationship Id="rIdH100" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink" Target="https://example.com" TargetMode="External"/> -->
</Relationships>
```

`word/styles.xml` — минимальный, но с полноценными Heading1–6 (навигация/TOC Word
работают по `w:outlineLvl`), Normal, Code, Quote, Hyperlink и табличным стилем TableGrid:

```xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:docDefaults>
    <w:rPrDefault><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:cs="Calibri"/><w:sz w:val="22"/><w:szCs w:val="22"/><w:lang w:val="en-US" w:eastAsia="ru-RU"/></w:rPr></w:rPrDefault>
    <w:pPrDefault><w:pPr><w:spacing w:after="160" w:line="276" w:lineRule="auto"/></w:pPr></w:pPrDefault>
  </w:docDefaults>
  <w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/></w:style>
  <w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:uiPriority w:val="9"/><w:pPr><w:keepNext/><w:spacing w:before="360" w:after="120"/><w:outlineLvl w:val="0"/></w:pPr><w:rPr><w:b/><w:sz w:val="36"/><w:szCs w:val="36"/></w:rPr></w:style>
  <w:style w:type="paragraph" w:styleId="Heading2"><w:name w:val="heading 2"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:uiPriority w:val="9"/><w:pPr><w:keepNext/><w:spacing w:before="320" w:after="100"/><w:outlineLvl w:val="1"/></w:pPr><w:rPr><w:b/><w:sz w:val="30"/><w:szCs w:val="30"/></w:rPr></w:style>
  <w:style w:type="paragraph" w:styleId="Heading3"><w:name w:val="heading 3"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:uiPriority w:val="9"/><w:pPr><w:keepNext/><w:spacing w:before="280" w:after="80"/><w:outlineLvl w:val="2"/></w:pPr><w:rPr><w:b/><w:sz w:val="26"/><w:szCs w:val="26"/></w:rPr></w:style>
  <w:style w:type="paragraph" w:styleId="Heading4"><w:name w:val="heading 4"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:uiPriority w:val="9"/><w:pPr><w:keepNext/><w:spacing w:before="240" w:after="60"/><w:outlineLvl w:val="3"/></w:pPr><w:rPr><w:b/><w:sz w:val="24"/><w:szCs w:val="24"/></w:rPr></w:style>
  <w:style w:type="paragraph" w:styleId="Heading5"><w:name w:val="heading 5"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:uiPriority w:val="9"/><w:pPr><w:keepNext/><w:spacing w:before="220" w:after="60"/><w:outlineLvl w:val="4"/></w:pPr><w:rPr><w:b/><w:i/><w:sz w:val="22"/></w:rPr></w:style>
  <w:style w:type="paragraph" w:styleId="Heading6"><w:name w:val="heading 6"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:uiPriority w:val="9"/><w:pPr><w:keepNext/><w:spacing w:before="200" w:after="60"/><w:outlineLvl w:val="5"/></w:rPr><w:rPr><w:i/><w:sz w:val="22"/></w:rPr></w:style>
  <w:style w:type="paragraph" w:styleId="Code"><w:name w:val="Code"/><w:basedOn w:val="Normal"/><w:pPr><w:shd w:val="clear" w:color="auto" w:fill="F5F5F5"/><w:spacing w:after="0" w:line="240" w:lineRule="auto"/></w:pPr><w:rPr><w:rFonts w:ascii="Consolas" w:hAnsi="Consolas" w:eastAsia="Consolas" w:cs="Consolas"/><w:sz w:val="18"/><w:szCs w:val="18"/></w:rPr></w:style>
  <w:style w:type="paragraph" w:styleId="Quote"><w:name w:val="Quote"/><w:basedOn w:val="Normal"/><w:pPr><w:pBdr><w:left w:val="single" w:sz="18" w:space="4" w:color="BFBFBF"/></w:pBdr><w:ind w:left="420"/></w:pPr><w:rPr><w:i/><w:color w:val="595959"/></w:rPr></w:style>
  <w:style w:type="paragraph" w:styleId="ListParagraph"><w:name w:val="List Paragraph"/><w:basedOn w:val="Normal"/></w:style>
  <w:style w:type="character" w:styleId="Hyperlink"><w:name w:val="Hyperlink"/><w:rPr><w:color w:val="0563C1"/><w:u w:val="single"/></w:rPr></w:style>
  <w:style w:type="table" w:styleId="TableGrid"><w:name w:val="Table Grid"/><w:basedOn w:val="TableNormal"/><w:pPr><w:spacing w:after="0" w:line="240" w:lineRule="auto"/></w:pPr><w:tblPr><w:tblBorders><w:top w:val="single" w:sz="4" w:space="0" w:color="auto"/><w:left w:val="single" w:sz="4" w:space="0" w:color="auto"/><w:bottom w:val="single" w:sz="4" w:space="0" w:color="auto"/><w:right w:val="single" w:sz="4" w:space="0" w:color="auto"/><w:insideH w:val="single" w:sz="4" w:space="0" w:color="auto"/><w:insideV w:val="single" w:sz="4" w:space="0" w:color="auto"/></w:tblBorders></w:tblPr></w:style>
  <w:style w:type="table" w:default="1" w:styleId="TableNormal"><w:name w:val="Normal Table"/><w:tblPr><w:tblInd w:w="0" w:type="dxa"/><w:tblCellMar><w:top w:w="0" w:type="dxa"/><w:left w:w="108" w:type="dxa"/><w:bottom w:w="0" w:type="dxa"/><w:right w:w="108" w:type="dxa"/></w:tblCellMar></w:tblPr></w:style>
</w:styles>
```

`word/numbering.xml` — два abstractNum: bullet (уровни •/○/▪) и decimal; `w:numId` 1 и 2.
Порядок элементов в numbering: `abstractNum*` → `num*` (схема требует — держать в шаблоне):

```xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:numbering xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:abstractNum w:abstractNumId="0">
    <w:multiLevelType w:val="hybridMultilevel"/>
    <w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="bullet"/><w:lvlText w:val=""/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="720" w:hanging="360"/></w:pPr><w:rPr><w:rFonts w:ascii="Symbol" w:hAnsi="Symbol" w:hint="default"/></w:rPr></w:lvl>
    <w:lvl w:ilvl="1"><w:start w:val="1"/><w:numFmt w:val="bullet"/><w:lvlText w:val="o"/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="1440" w:hanging="360"/></w:pPr><w:rPr><w:rFonts w:ascii="Courier New" w:hAnsi="Courier New" w:hint="default"/></w:rPr></w:lvl>
    <w:lvl w:ilvl="2"><w:start w:val="1"/><w:numFmt w:val="bullet"/><w:lvlText w:val=""/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="2160" w:hanging="360"/></w:pPr><w:rPr><w:rFonts w:ascii="Wingdings" w:hAnsi="Wingdings" w:hint="default"/></w:rPr></w:lvl>
    <w:lvl w:ilvl="3"><w:start w:val="1"/><w:numFmt w:val="bullet"/><w:lvlText w:val="•"/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="2880" w:hanging="360"/></w:pPr></w:lvl>
    <w:lvl w:ilvl="4"><w:start w:val="1"/><w:numFmt w:val="bullet"/><w:lvlText w:val="o"/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="3600" w:hanging="360"/></w:pPr></w:lvl>
    <w:lvl w:ilvl="5"><w:start w:val="1"/><w:numFmt w:val="bullet"/><w:lvlText w:val="▪"/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="4320" w:hanging="360"/></w:pPr></w:lvl>
    <w:lvl w:ilvl="6"><w:start w:val="1"/><w:numFmt w:val="bullet"/><w:lvlText w:val="•"/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="5040" w:hanging="360"/></w:pPr></w:lvl>
    <w:lvl w:ilvl="7"><w:start w:val="1"/><w:numFmt w:val="bullet"/><w:lvlText w:val="o"/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="5760" w:hanging="360"/></w:pPr></w:lvl>
    <w:lvl w:ilvl="8"><w:start w:val="1"/><w:numFmt w:val="bullet"/><w:lvlText w:val="▪"/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="6480" w:hanging="360"/></w:pPr></w:lvl>
  </w:abstractNum>
  <w:abstractNum w:abstractNumId="1">
    <w:multiLevelType w:val="hybridMultilevel"/>
    <w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="decimal"/><w:lvlText w:val="%1."/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="720" w:hanging="360"/></w:pPr></w:lvl>
    <w:lvl w:ilvl="1"><w:start w:val="1"/><w:numFmt w:val="lowerLetter"/><w:lvlText w:val="%2."/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="1440" w:hanging="360"/></w:pPr></w:lvl>
    <w:lvl w:ilvl="2"><w:start w:val="1"/><w:numFmt w:val="lowerRoman"/><w:lvlText w:val="%3."/><w:lvlJc w:val="right"/><w:pPr><w:ind w:left="2160" w:hanging="180"/></w:pPr></w:lvl>
    <w:lvl w:ilvl="3"><w:start w:val="1"/><w:numFmt w:val="decimal"/><w:lvlText w:val="%4."/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="2880" w:hanging="360"/></w:pPr></w:lvl>
    <w:lvl w:ilvl="4"><w:start w:val="1"/><w:numFmt w:val="lowerLetter"/><w:lvlText w:val="%5."/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="3600" w:hanging="360"/></w:pPr></w:lvl>
    <w:lvl w:ilvl="5"><w:start w:val="1"/><w:numFmt w:val="lowerRoman"/><w:lvlText w:val="%6."/><w:lvlJc w:val="right"/><w:pPr><w:ind w:left="4320" w:hanging="180"/></w:pPr></w:lvl>
    <w:lvl w:ilvl="6"><w:start w:val="1"/><w:numFmt w:val="decimal"/><w:lvlText w:val="%7."/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="5040" w:hanging="360"/></w:pPr></w:lvl>
    <w:lvl w:ilvl="7"><w:start w:val="1"/><w:numFmt w:val="lowerLetter"/><w:lvlText w:val="%8."/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="5760" w:hanging="360"/></w:pPr></w:lvl>
    <w:lvl w:ilvl="8"><w:start w:val="1"/><w:numFmt w:val="lowerRoman"/><w:lvlText w:val="%9."/><w:lvlJc w:val="right"/><w:pPr><w:ind w:left="6480" w:hanging="180"/></w:pPr></w:lvl>
  </w:abstractNum>
  <w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num>
  <w:num w:numId="2"><w:abstractNumId w:val="1"/></w:num>
</w:numbering>
```

Контекст lvl-символов bullet: в level 0 `lvlText` — символ Symbol-шрифта F0B7 (•),
level 2 — Wingdings F0A7 (▪). В исходнике Word это приватные глифы; **кодеру для v1
упростить**: во всех уровнях `w:lvlText w:val="•"` без rFonts-подмены (Courier New/Symbol
устройства могут не иметь) — визуально приемлемо, риск нулевой. Шаблон выше — эталон
формы, символы — литеральные `•`, `o`, `▪` UTF-8.

`word/document.xml` — каркас (один `<w:p/>` обязателен перед sectPr, если body пуст):

```xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"
            xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
  <w:body>
    <!-- блоки -->
    <w:sectPr>
      <w:pgSz w:w="11906" w:h="16838"/>
      <w:pgMar w:top="1134" w:right="1134" w:bottom="1134" w:left="1134" w:header="708" w:footer="708" w:gutter="0"/>
    </w:sectPr>
  </w:body>
</w:document>
```

### 4.3 Маппинг Doc AST → WordprocessingML (строгие шаблоны, не конкатенация на живую)

- **Heading** `level`: `<w:p><w:pPr><w:pStyle w:val="Heading{N}"/></w:pPr>{runs}</w:p>`.
- **Paragraph**: `<w:p>{runs}</w:p>`; HardBreak → `<w:br/>` внутри текущего run'а.
- **Runs (inline)**: `<w:r><w:rPr>{rPr}</w:rPr><w:t xml:space="preserve">{xmlEscape(text)}</w:t></w:r>`;
  rPr: strong→`<w:b/>`, emph→`<w:i/>`, strike→`<w:strike/>`, inlineCode→`<w:rFonts w:ascii="Consolas" w:hAnsi="Consolas"/><w:shd w:val="clear" w:color="auto" w:fill="EFEFEF"/><w:sz w:val="20"/>`.
  Порядок внутри `w:rPr` фиксировать в шаблоне: rFonts→b→i→strike→color→shd→sz→u
  (схема — последовательная; отклонения Word «чинит»).
  Порядок `w:pPr`: pStyle→keepNext→pBdr→shd→spacing→ind→numPr→jc.
- **Link**: зарегистрировать rel → `<w:hyperlink r:id="rIdH{n}"><w:r><w:rPr><w:rStyle w:val="Hyperlink"/></w:rPr><w:t xml:space="preserve">…</w:t></w:r></w:hyperlink>` (внутрь — только text-часть, без вложенных strong — достаточно first-pass flattening).
- **List**: для каждого блока li-абзаца (кроме вложенных списков)
  `<w:p><w:pPr><w:pStyle w:val="ListParagraph"/><w:numPr><w:ilvl w:val="{d}"/><w:numId w:val="{1|2}"/></w:numPr></w:pPr>{runs}</w:p>`;
  вложенный DocList увеличивает `ilvl` (cap 8). `ilvl` = глубина относительно корня списка.
  Task: перед runs — `<w:r><w:t xml:space="preserve">☐ /☑ </w:t></w:r>` (символы U+2610/U+2611).
- **CodeBlock**: по абзацу на строку: `<w:p><w:pPr><w:pStyle w:val="Code"/></w:pPr><w:r><w:t xml:space="preserve">{line}</w:t></w:r></w:p>`; пустая строка кода — `<w:t/>` не опускать.
- **Quote**: блоки детей → `<w:p>` со `<w:pStyle w:val="Quote"/>`.
- **ThematicBreak**: `<w:p><w:pPr><w:pBdr><w:bottom w:val="single" w:sz="6" w:space="1" w:color="auto"/></w:pBdr></w:pPr></w:p>`.
- **Image**: v1 — плейсхолдер-абзац `[Изображение: {alt}]` ( italic ). Полноценный
  `w:drawing` (P1): rel `media/imageN.png` + `[Content_Types] <Default Extension="png" .../>`
  + EMU-размер `px*9525`, cap 5486400 EMU (6″); размеры PNG читать из IHDR (bytes 16..24 BE),
  JPEG — SOFn — без пакета `image` на этом пути.
- **Table** (авто-ширины — решение задачи «w:tbl с авто-ширинами»):

```xml
<w:tbl>
  <w:tblPr>
    <w:tblStyle w:val="TableGrid"/>
    <w:tblW w:w="0" w:type="auto"/>
    <w:tblLayout w:type="autofit"/>
    <w:tblLook w:val="04A0" w:firstRow="1" w:lastRow="0" w:firstColumn="1" w:lastColumn="0" w:noHBand="0" w:noVBand="1"/>
  </w:tblPr>
  <w:tblGrid>
    <w:gridCol w:w="{round(naturalFrac_i * 9638)}"/>  <!-- dxa-подсказка; Word пересчитает сам -->
  </w:tblGrid>
  <w:tr>
    <w:trPr><w:tblHeader/></w:trPr>            <!-- только в строке header -->
    <w:tc><w:tcPr><w:tcW w:w="0" w:type="auto"/><w:shd w:val="clear" w:color="auto" w:fill="F2F2F2"/></w:tcPr>
      <w:p><w:pPr><w:jc w:val="right"/></w:pPr>{runs bold}</w:p></w:tc>
  </w:tr>
</w:tbl>
```

  `naturalFrac` — доли из того же алгоритма §3.5 (без cap — Word сам переносит).
  `w:tblStyle` до `w:tblW`, `w:trPr` первым в `w:tr`, `w:tcPr` первым в `w:tc`, в `w:tc`
  минимум один `w:p` — порядок схемы соблюдает шаблон. Выравнивание: jc из TableAlign
  (`left|center|right`, none — не эмитим).
- **FootnoteRef**: v1 без `footnotes.xml`: superscript-заглушка
  `<w:r><w:rPr><w:vertAlign w:val="superscript"/></w:rPr><w:t>[{N}]</w:t></w:r>`;
  в конце body — Heading2 «Сноски» + нумерованные абзацы. Настоящие `w:footnote` — P1/OQ.

### 4.4 Экранирование и защита

```dart
String xmlEscape(String s) {
  final cleaned = s.replaceAllMapped(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), (m) => ''); // C0 — валидация!
  return cleaned.replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;')
      .replaceAll('"','&quot;');   // для атрибутов; в w:t кавычки можно, но единообразно
}
```

`r:id`, `Target` rel'а — экранировать отдельно и запретить `"`/换 строку в url
(иначе rel не валиден → «repair»). Все части собираются из `StringBuffer` + const-шаблонов;
ни одного пользовательского текста вне `xmlEscape`.

---

## 5. TxtConverter — правила pandoc PlainText (фиксировано)

Реализация — `StringBuffer`-walker по Doc AST, ~200–300 LOC. Вход уже нормализован §2
(HTML вырезан, soft-break→space, CRLF→LF при парсинге `LineSplitter`; вывод — LF).

| элемент | правило (фиксация решений) |
|---|---|
| H1 | текст, следующая строка `'=' * len(text)` (setext-style; отклонение от pandoc — по research-таблице) |
| H2 | текст + `'-' * len(text)` |
| H3–H6 | `'${'#' * level} $text` |
| blankline | между всеми блоками ровно одна пустая строка |
| Paragraph | одной физической строкой, **hard-wrap запрещён** (WrapNone) |
| SoftBreak | → `' '` (уже в AST) |
| HardBreak | → `'\n'` |
| strong/emph/strike/inlineCode | текст без маркеров (`**`,`*`,`~~`, `` ` ``) |
| CodeBlock | blankline + каждая строка с `'    '` (4 пробела) + blankline |
| Quote | префикс `'> '` каждой строке блока (фиксация research: > вместо 2 пробелов) |
| BulletList | `- ` + висячий отступ по длине маркера; вложенность +4 пробела к префиксу |
| OrderedList | `1. ` с правильным счётчиком, тот же hang |
| Task list | `- [ ] ` / `- [x] ` |
| Table | см. ниже (не pipe-таблица!) |
| ThematicBreak | `'-' * 80` |
| Link | url == текст (без схемы-различий: сравниваем `url` и plaintext(inlines)) → просто url; иначе `текст (url)` |
| Image | `[alt]` (alt пуст → `[изображение]`) |
| FootnoteRef | `[N]`; в конце `Сноски:` + `[^N]: текст` по одному абзацу |
| Raw HTML | удалён §2.3 (в TXT просто не появляется) |
| Эмодзи/кириллица | как есть, UTF-8 |

**Таблица в TXT** (алгоритм `renderTable`, точная спецификация — кодер пишет golden-тест):
1. plaintext ячеек (строк в ячейке не бывает в GFM; инлайны → текст).
2. `w_i = max display-width(ячеек колонки, включая header)`; width = число code units
   (UTF-16 length — решение v1 из research; emoji surrogate pairs = 2 — допускаем).
3. column width = `w_i + 2` (gutter 2 входит в ширину; т.е. pad до `w_i` + 2 пробела до следующей).
4. Строки: выровнять по align (left — pad справа, right — слева, center — пополам), последняя
   колонка без правого gutter (trailing spaces режем).
5. Под шапкой: `'=' * (w_i + 2)` для каждой колонки, склеенные (trailing trim).
6. Тело — те же pad-строки. Длинных слов внутри ячейки не переносим (hard-wrap нет → 
   колонка просто широкая; таблица всегда шире текста, не ломаем reflow — как pandoc multiline).

---

## 6. Имя выходного файла, кириллица, коллизии

`lib/src/converters/naming.dart`:

```dart
/// 'Контракт v2 (final).md' + 'pdf' → 'Контракт v2 (final).pdf'
String suggestedName(String sourcePath, String newExt, {int maxBase = 80});
String resolveCollision(String path); // 'a.pdf' → 'a (1).pdf' → 'a (2).pdf' (первый свободный)
```

Правила:
1. base = basename(sourcePath) без расширения; если пусто/«.» → `document`.
2. Санитизация (переносимо: SAF-диалог может попасть на FAT/exFAT и будущий десктоп):
   заменить `<>:"/\|?*` и управляющие `\x00-\x1F` на `_`; срезать завершающие точки и пробелы;
   NFC-нормализация (`String.normalize(NFC)` — Dart `Characters`/`package:characters`).
   **Кириллица и пробелы легальны — не трогаем.**
3. base длиннее `maxBase` — урезать по границе grapheme-кластера, расширение добавить после
   (итоговое имя ≤ maxBase + len(ext)).
4. Коллизии: цикл `'$base ($n)$ext'`, n=1.. до несуществующего (проверка `File.exists`).
   При экспорте через SAF (`ACTION_CREATE_DOCUMENT`) имя — только подсказка DISPLAY_NAME,
   уникальность обеспечивает пользователь; `resolveCollision` — для внутреннего кэш-экспорта
   (FileProvider/шаринг), куда mdview пишет сам.

---

## 7. API конвертеров (фасад `Converters`)

```dart
// lib/src/converters/fonts.dart
typedef AssetLoader = Future<Uint8List> Function(String key);
class PdfFonts { /* §3.1 */ }
class DecodedImage { final Uint8List bytes; final int widthPx; final int heightPx; final String ext; }
typedef ImageResolver = Future<DecodedImage?> Function(String url); // url относительный уже разрешён вызывающим

// lib/src/converters/converters.dart
class Converters {
  const Converters._();

  static DocDocument parse(String source);                       // §1–2, для превью/отладки

  static Future<Uint8List> toPdfBytes(String source, {
    required PdfFonts fonts,
    ImageResolver? imageResolver,
    String? title,                                               // метаданные PDF
  });
  static Future<Uint8List> toDocxBytes(String source, {
    ImageResolver? imageResolver,                                // P1; v1 игнорируется
    String? title,
  });
  static String toTxt(String source);                            // детерминирован, синхронно

  // convenience: запись на диск с разрешением коллизий
  static Future<File> toPdf(String source, File out, {required PdfFonts fonts, ImageResolver? imageResolver});
  static Future<File> toDocx(String source, File out, {ImageResolver? imageResolver});
  static Future<File> toTxt(String source, File out);
  // каждая запись: suggestedName(out.path)+resolveCollision → фактический файл; возвращает реальный File
}
```

UI-слой (не здесь): SAF-пикер имени → `toXBytes` → `File(path).writeAsBytes`; кэш-экспорт →
`toX(source, cacheDirFile)`. Конвертеры не знают про Flutter/платформу (PdfFonts — инъекция).

---

## 8. Тестовая стратегия

### 8.1 Fixture-набор (`test/fixtures/`, каждый — golden-триплет `.md` → `.txt.golden` + `.docx.xml.golden`)

1. `basic_headings.md` — H1–H6 atx+setext, кириллица+латиница в заголовках.
2. `table_cyrillic.md` — GFM-таблица 5 колонок: все three align, кириллица, длинные слова,
   inline `code`/`**bold**`/ссылки в ячейках, `|` внутри ячейки (`\|`).
3. `nested_lists.md` — ul→ol→ul три уровня, task list `[ ]/[x]` вперемешку с обычными,
   многострочные li (lazy continuation).
4. `code_blocks.md` — fence dart без/с языком, indented code, inline code, спецсимволы `<>&"`
   внутри и вне кода (ловит двойное экранирование docx и stripHtml PDF/TXT).
5. `images.md` — локальный png (относительный путь, есть в fixtures), отсутствующий файл,
   network-url, alt с кириллицей и markdown-разметкой, картинка-в-ссылке.
6. `links_footnotes.md` — обычный/angle/autolink-www/autolink-схемный mailto, ссылка==текст,
   сноска + backref (должен вычищаться), title у ссылки.
7. `html_mix.md` — inline `<span>`, `<br>`, `<!-- комментарий -->`, блок-HTML целиком,
   `<img>` html-тегом — все three конвертера должны это съесть без печати тегов.
8. `emoji_unicode.md` — эмодзи в тексте/таблице/заголовке, комбининг-акценты, CJK-ширина
   (регресс UTF-16-width в TXT), RTL-фраза.
9. `mixed_gfm.md` — «зверь»: всё сразу + цитата со списком внутри + таблица после списка + hr
   + последовательный GFM-стресс (это же — файл ручной проверки §9).
10. `edge_cases.md` — пустой файл; только пробелы; одна буква; незакрытый fence; незакрытая
    таблица; одиночные `---`/`***`; CRLF-версия того же содержимого (тест CRLF→LF — второй файл
    `edge_cases_crlf.md` с golden = тот же txt).
11. `big_document.md` — сгенерировать скриптом `test/fixtures/gen_big.dart` (commit скрипт,
    не артефакт): ~2000 строк — 30 секций H2, таблицы 8×20, код-блоки; golden **не** для строк,
    только smoke: не упал, PDF > 100 страниц по `/Count`, время < 3 с на vm (perf-guard).

### 8.2 Типы тестов

- **TXT golden** (exact match bytes) — по всем фикстурам, кроме big: детерминирован полностью.
- **DOCX zip-snapshot**: распаковать сгенерированный zip (`archive`), сравнить
  `word/document.xml` со `*.docx.xml.golden` (ровно документ, не весь zip — rel- ids
  гиперссылок стабильны за счёт счётчика rIdH100+); отдельный assert: каждый zip открывается
  `ZipDecoder`'ом, и все XML-части парсятся `package:xml` (`XmlDocument.parse`) —
  well-formedness gate.
- **PDF structural (побайтовый НЕ нужен):** `bytes.length > 512`; префикс `%PDF-1.`;
  содержат `%%EOF`; содержат `/Roboto` (имя встроенного шрифта — ловит потерю кириллицы
  до безликого Helvetica) и `/Image` для images.md; для big — регулярка `/Count` ≥ N.
  Побайтовые golden для PDF запрещены (таймстемпы/UUID в трайлере).
- **Unit**: naming (кириллица/спейсы/коллизии/макс.длина), computeColumnWidths
  (кап 45%, floor по слову, scale), stripHtml, renderTable pad, `parse('')`.

### 8.3 Как кодер проверяет результат на живой машине (реалии: Windows без Word и LibreOffice)

DOCX:
1. Автомат (host, python stdlib — ставится всегда): `zipfile.testzip`, `xml.etree` — парсинг
   всех частей, проверка наличия стилей `Heading1..6/Code/TableGrid` в styles.xml и
   корректного `w:numPr` — это CI-able без тулзов.
2. Структурный round-trip: `pip install python-docx` → открыть файл, посчитать
   `len(doc.paragraphs)/tables`, вытащить текст, сверить с ожидаемым по fixture —
   python-docx ломается на схема-нарушениях, хороший proxy «Word не починит».
3. Финальная визуальная проверка — **владельцем**: открыть `mixed_gfm`-docx в MS Word,
   если есть; при отсутствии Word — Google Docs/OneDrive upload (web, без установки) или
   WPS Office; на Android — тот же документ через WPS/Docs viewer. Зафиксировать скриншот в PR.
   (Word-repair-диалог = блокер релиза, см. риск №3 research-отчёта.)

PDF:
1. Host: открыть в Edge/Chrome (встроенный pdfium — бесплатный валидатор).
2. Эмулятор: `flutter build apk --debug`; в приложении экспорт → `adb pull` выходного файла →
   Edge. Открывание PDF прямо в эмуляторе — опционально (на чистом AOSP 12 просмотрщика нет;
   ставить нельзя — держать host-проверку первичной). Тестировать кириллицу, таблицу
   с переносом, вложенный список, моно-код — чек-листом из `mixed_gfm.md`.

---

## 9. Открытые вопросы (5)

1. **OQ-1 (PDF, метрики шрифта).** Подтвердить у pdf 3.13.x API измерения ширины строки
   (`TextStyle.getMetricForString` vs аналог). Контракт §3.5 предусматривает эвристику-фолбэк,
   но owner может потребовать точности — решить после spike на первом прогоне table_cyrillic.
2. **OQ-2 (PDF, кликабельные ссылки).** Зафиксировано: v1 — текстовые endnotes. Делать ли
   clickable-аннотации (`PdfLinkAnnotation`) в v1, если API окажется стабильным? — backlog,
   ждёт решения владельца.
3. **OQ-3 (вес, пакет `image`).** Для декода картинок в PDF нужен прямой dep `image`
   (он транзитивен у pdf). Альтернатива — парсить IHDR/SOFF руками (как для docx-P1) и
   не плодить прямые зависимости. Рекомендация: парсер заголовков своими силами (~60 LOC,
   PNG+JPEG), `image` в pubspec не добавлять. Подтвердить.
4. **OQ-4 (сеть при экспорте).** Сетевые картинки в PDF/DOCX: всегда placeholder, или
   allow-toggle «скачивать изображения при экспорте» (включён оффлайн-безопасно)?
   v1-дефолт архитектора: placeholder, без сети вообще.
5. **OQ-5 (NotoColorEmoji ~10 МБ в APK).** Цветные эмодзи в PDF против требования APK-delta:
   включать ассет в v1 или рендерить эмодзи текстом/выкидывать? (из research-pdf-export,
   требует владельца.)
