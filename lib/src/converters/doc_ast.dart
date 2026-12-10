/// Doc AST — общее промежуточное дерево конвертеров.
/// Спека: docs/swarm/2026-12-10/arch-converters.md §1.
/// Чистый Dart (без Flutter): сериализуем только в памяти, иммутабельно.
///
/// Visitor/DocWalker из спеки удалены (ревью fix #11): конвертеры обходят
/// дерево switch-паттернами, double-dispatch не использовался нигде.
library;

/// Корень документа.
class DocDocument {
  const DocDocument(this.blocks, {this.footnotes = const []});

  final List<DocBlock> blocks;

  /// Собранные сноски (§2.4): номер — порядок первого упоминания, 1-based.
  final List<DocFootnote> footnotes;
}

class DocFootnote {
  const DocFootnote({required this.number, required this.blocks});

  final int number; // 1-based, порядок первого упоминания
  final List<DocBlock> blocks; // обычно один Paragraph
}

sealed class DocBlock {
  const DocBlock();
}

final class DocHeading extends DocBlock {
  const DocHeading({required this.level, required this.inlines});

  final int level; // 1..6
  final List<DocInline> inlines;
}

final class DocParagraph extends DocBlock {
  const DocParagraph(this.inlines);

  final List<DocInline> inlines;
}

final class DocList extends DocBlock {
  const DocList(
      {required this.ordered, required this.items, this.start = 1});

  final bool ordered;
  final int start; // для ol; v1 всегда 1
  final List<DocListItem> items;
}

final class DocListItem extends DocBlock {
  const DocListItem({required this.blocks, this.checkbox});

  /// null = обычный, false = [ ], true = [x]
  final bool? checkbox;
  final List<DocBlock> blocks; // Paragraph / вложенный DocList / ...
}

final class DocCodeBlock extends DocBlock {
  const DocCodeBlock({required this.text, this.language});

  final String? language; // из language-xxx, иначе null
  final String text; // без завершающего \n
}

enum TableAlign { left, center, right, none }

final class DocTable extends DocBlock {
  const DocTable({
    required this.aligns,
    required this.rows,
    this.header,
  });

  final List<TableAlign> aligns; // длина = число колонок
  final DocTableRow? header; // null если thead пустой
  final List<DocTableRow> rows;
}

final class DocTableRow {
  const DocTableRow(this.cells);

  final List<DocCell> cells;
}

final class DocCell {
  const DocCell({
    required this.inlines,
    this.align = TableAlign.none,
    this.isHeader = false,
  });

  final List<DocInline> inlines;
  final TableAlign align;
  final bool isHeader;
}

final class DocQuote extends DocBlock {
  const DocQuote(this.blocks);

  final List<DocBlock> blocks;
}

final class DocThematicBreak extends DocBlock {
  const DocThematicBreak();
}

sealed class DocInline {
  const DocInline();
}

/// Soft-break уже свёрнут в ' ' (гарантия §2.4).
final class DocText extends DocInline {
  const DocText(this.text);

  final String text;
}

final class DocStrong extends DocInline {
  const DocStrong(this.inlines);

  final List<DocInline> inlines;
}

final class DocEmph extends DocInline {
  const DocEmph(this.inlines);

  final List<DocInline> inlines;
}

final class DocStrikethrough extends DocInline {
  const DocStrikethrough(this.inlines);

  final List<DocInline> inlines;
}

final class DocInlineCode extends DocInline {
  const DocInlineCode(this.text);

  final String text;
}

final class DocLink extends DocInline {
  const DocLink({required this.url, required this.inlines, this.title});

  final String url; // уже нормализован пакетом
  final String? title;
  final List<DocInline> inlines;
}

/// image — inline, как в исходном md. Локальный путь относительный «как есть».
final class DocImage extends DocInline {
  const DocImage({required this.url, required this.alt, this.title});

  final String url;
  final String alt;
  final String? title;
}

/// <br> / «два пробела».
final class DocHardBreak extends DocInline {
  const DocHardBreak();
}

final class DocFootnoteRef extends DocInline {
  const DocFootnoteRef(this.number);

  final int number;
}

/// Плоский текст инлайнов (для метрик ширины, TXT-ячеек, endnote-подписей).
String docInlinesPlainText(List<DocInline> inlines) {
  final sb = StringBuffer();
  for (final i in inlines) {
    sb.write(docInlinePlainText(i));
  }
  return sb.toString();
}

String docInlinePlainText(DocInline i) => switch (i) {
      DocText n => n.text,
      DocStrong n => docInlinesPlainText(n.inlines),
      DocEmph n => docInlinesPlainText(n.inlines),
      DocStrikethrough n => docInlinesPlainText(n.inlines),
      DocInlineCode n => n.text,
      DocLink n => docInlinesPlainText(n.inlines),
      DocImage n => n.alt,
      DocHardBreak() => '',
      DocFootnoteRef n => '[${n.number}]',
    };

/// Плоский текст блока — ОДНА версия для TXT/DOCX (ревью fix #12: раньше был
/// дубль docBlockPlainText в docx_converter и _blockPlainText в txt_converter;
/// различались лишь разделители строк таблиц, ни один golden от этого не
/// зависел — оставлен '; ').
String docBlockPlainText(DocBlock b) => switch (b) {
      DocParagraph n => docInlinesPlainText(n.inlines),
      DocHeading n => docInlinesPlainText(n.inlines),
      DocList n => n.items
          .map((it) => it.blocks.map(docBlockPlainText).join(' '))
          .join('; '),
      DocCodeBlock n => n.text,
      DocQuote n => n.blocks.map(docBlockPlainText).join(' '),
      DocTable n => [
          if (n.header != null)
            n.header!.cells
                .map((c) => docInlinesPlainText(c.inlines))
                .join(' | '),
          ...n.rows.map((r) =>
              r.cells.map((c) => docInlinesPlainText(c.inlines)).join(' | ')),
        ].join('; '),
      DocThematicBreak() => '',
      DocListItem n => n.blocks.map(docBlockPlainText).join(' '),
    };
