/// Doc AST — общее промежуточное дерево конвертеров.
/// Спека: docs/swarm/2026-12-10/arch-converters.md §1.
/// Чистый Dart (без Flutter): сериализуем только в памяти, иммутабельно.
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

/// Visitor (double dispatch); дефолты — рекурсия по детям ([DocWalker]).
abstract interface class DocVisitor<R> {
  R visitDocument(DocDocument d);
  R visitHeading(DocHeading n);
  R visitParagraph(DocParagraph n);
  R visitList(DocList n);
  R visitListItem(DocListItem n);
  R visitCodeBlock(DocCodeBlock n);
  R visitTable(DocTable n);
  R visitTableRow(DocTableRow n);
  R visitCell(DocCell n);
  R visitQuote(DocQuote n);
  R visitThematicBreak(DocThematicBreak n);
  R visitText(DocText n);
  R visitStrong(DocStrong n);
  R visitEmph(DocEmph n);
  R visitStrikethrough(DocStrikethrough n);
  R visitInlineCode(DocInlineCode n);
  R visitLink(DocLink n);
  R visitImage(DocImage n);
  R visitHardBreak(DocHardBreak n);
  R visitFootnoteRef(DocFootnoteRef n);
}

/// Базовый обходчик: конвертеру достаточно переопределить нужные visit*.
abstract class DocWalker<R> implements DocVisitor<R> {
  @override
  R visitDocument(DocDocument d) {
    for (final b in d.blocks) {
      visitBlock(b);
    }
    return voidResult();
  }

  R visitBlock(DocBlock b) => switch (b) {
        DocHeading n => visitHeading(n),
        DocParagraph n => visitParagraph(n),
        DocList n => visitList(n),
        DocListItem n => visitListItem(n),
        DocCodeBlock n => visitCodeBlock(n),
        DocTable n => visitTable(n),
        DocQuote n => visitQuote(n),
        DocThematicBreak n => visitThematicBreak(n),
      };

  R visitInline(DocInline i) => switch (i) {
        DocText n => visitText(n),
        DocStrong n => visitStrong(n),
        DocEmph n => visitEmph(n),
        DocStrikethrough n => visitStrikethrough(n),
        DocInlineCode n => visitInlineCode(n),
        DocLink n => visitLink(n),
        DocImage n => visitImage(n),
        DocHardBreak n => visitHardBreak(n),
        DocFootnoteRef n => visitFootnoteRef(n),
      };

  @override
  R visitHeading(DocHeading n) {
    for (final i in n.inlines) {
      visitInline(i);
    }
    return voidResult();
  }

  @override
  R visitParagraph(DocParagraph n) {
    for (final i in n.inlines) {
      visitInline(i);
    }
    return voidResult();
  }

  @override
  R visitList(DocList n) {
    for (final i in n.items) {
      visitListItem(i);
    }
    return voidResult();
  }

  @override
  R visitListItem(DocListItem n) {
    for (final b in n.blocks) {
      visitBlock(b);
    }
    return voidResult();
  }

  @override
  R visitCodeBlock(DocCodeBlock n) => voidResult();

  @override
  R visitTable(DocTable n) {
    if (n.header != null) visitTableRow(n.header!);
    for (final r in n.rows) {
      visitTableRow(r);
    }
    return voidResult();
  }

  @override
  R visitTableRow(DocTableRow n) {
    for (final c in n.cells) {
      visitCell(c);
    }
    return voidResult();
  }

  @override
  R visitCell(DocCell n) {
    for (final i in n.inlines) {
      visitInline(i);
    }
    return voidResult();
  }

  @override
  R visitQuote(DocQuote n) {
    for (final b in n.blocks) {
      visitBlock(b);
    }
    return voidResult();
  }

  @override
  R visitThematicBreak(DocThematicBreak n) => voidResult();

  @override
  R visitText(DocText n) => voidResult();

  @override
  R visitStrong(DocStrong n) {
    for (final i in n.inlines) {
      visitInline(i);
    }
    return voidResult();
  }

  @override
  R visitEmph(DocEmph n) {
    for (final i in n.inlines) {
      visitInline(i);
    }
    return voidResult();
  }

  @override
  R visitStrikethrough(DocStrikethrough n) {
    for (final i in n.inlines) {
      visitInline(i);
    }
    return voidResult();
  }

  @override
  R visitInlineCode(DocInlineCode n) => voidResult();

  @override
  R visitLink(DocLink n) {
    for (final i in n.inlines) {
      visitInline(i);
    }
    return voidResult();
  }

  @override
  R visitImage(DocImage n) => voidResult();

  @override
  R visitHardBreak(DocHardBreak n) => voidResult();

  @override
  R visitFootnoteRef(DocFootnoteRef n) => voidResult();

  /// Значение по умолчанию для void-обходов (R может быть Object?/Unit).
  R voidResult() => null as R;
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
