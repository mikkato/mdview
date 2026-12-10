/// PdfConverter: Doc AST → `pdf` 3.13.x pw.Widget → PDF bytes.
/// Спека: docs/swarm/2026-12-10/arch-converters.md §3.
///
/// OQ-1 — РЕШЕНО spike-прогоном на фикстуре table_cyrillic (pdf 3.13.1):
/// в API пакета НЕТ `TextStyle.getMetricForString` (спека §3.5 допускала
/// переименование). Точный измерительный API: `PdfFont.stringMetrics(s)` →
/// `PdfFontMetrics.advanceWidth` в em (проверено живьём: Roboto «0» =
/// 0.5620 em, «MMMM» = 3.4922 em, кириллица читается unicode-cmap).
/// Измерение — через throwaway-PdfDocument c PdfTtfFont (createFontMeasure);
/// эвристика 0.5*fontSize/rune — только catch-фолбэк спеки.
///
/// OQ-2 — endnotes вместо clickable-ссылок (фиксация архитектора): текст
/// ссылки + `[n]` кеглем 7, в конце блока «Ссылки» (дедуп по url).
/// OQ-3 — оглавки PNG/JPEG читаются сами (sniffImage), пакет `image` не добавлен.
/// OQ-4 — без сети при экспорте; OQ-5 — без цветного эмодзи (решения владельца).
library;

import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'doc_ast.dart';
import 'fonts.dart';

/// Доступная ширина текста на A4 с полями 36.
final double kContentWidth = PdfPageFormat.a4.width - 72;

typedef FontMeasure = double Function(String text, {bool bold});

/// Измеритель ширины строки метриками реальных TTF (OQ-1; заголовок файла).
Future<FontMeasure> createFontMeasure(PdfFonts fonts) async {
  final doc = PdfDocument(); // throwaway — только под метрики
  final regularFont = PdfTtfFont(doc, await fonts.ttfByteData(PdfFonts.regularKey));
  final boldFont = PdfTtfFont(doc, await fonts.ttfByteData(PdfFonts.boldKey));
  double measure(String text, {bool bold = false}) {
    if (text.isEmpty) return 0;
    try {
      // advanceWidth в em; базовый кегль тела/ячеек по спеке — 11
      return (bold ? boldFont : regularFont)
              .stringMetrics(text)
              .advanceWidth *
          11.0;
    } catch (_) {
      return text.runes.length * 0.5 * 11.0; // фолбэк спеки §3.5
    }
  }

  return measure;
}

// ---------------------------------------------------------------------------
// §3.5 — ширина колонок: natural → scale → floor(longest word) → cap 45%
// ---------------------------------------------------------------------------

/// Возвращает ширину каждой колонки в pt либо `null` = Flex(1)
/// (остаток места; таблица прижата влево, как в markdown).
List<double?> computeColumnWidths(
  DocTable table,
  double available,
  FontMeasure measure, {
  double padding = 12,
}) {
  final cols = table.aligns.length;
  if (cols == 0) return const [];
  final natural = List<double>.filled(cols, padding);
  final wordMax = List<double>.filled(cols, padding);
  final allRows = <DocTableRow>[
    if (table.header != null) table.header!,
    ...table.rows,
  ];
  for (final row in allRows) {
    for (var i = 0; i < cols && i < row.cells.length; i++) {
      final cell = row.cells[i];
      final text = docInlinesPlainText(cell.inlines);
      final w = measure(text, bold: cell.isHeader) + padding;
      if (w > natural[i]) natural[i] = w;
      for (final word in text.split(_wsRe)) {
        if (word.isEmpty) continue;
        final ww = measure(word, bold: cell.isHeader) + padding;
        if (ww > wordMax[i]) wordMax[i] = ww;
      }
    }
  }
  final cap = available * 0.45;
  for (var i = 0; i < cols; i++) {
    if (natural[i] > cap) natural[i] = cap; // 4) cap любой колонки
    if (wordMax[i] > cap) wordMax[i] = cap;
  }

  double sum(List<double> l) => l.fold(0.0, (a, b) => a + b);

  // 2) всё влезает — Fixed(natural), остаток последней колонке Flex(1)
  if (sum(natural) <= available) {
    final widths = <double?>[...natural];
    widths[cols - 1] = null;
    return widths;
  }

  // 3) scale; floor = длиннейшее слово (ниже сжимать нечем — переносить нечего)
  final scale = available / sum(natural);
  final widths = List<double>.filled(cols, 0);
  final floored = List<bool>.filled(cols, false);
  for (var i = 0; i < cols; i++) {
    final scaled = natural[i] * scale;
    if (wordMax[i] >= scaled) {
      widths[i] = wordMax[i];
      floored[i] = true;
    } else {
      widths[i] = scaled;
    }
  }
  // один проход: упирающиеся в floor фиксированы, остаток — остальным
  final flooredTotal = widths.fold(0.0, (a, b) => a + b);
  final rest = available - flooredTotal;
  var scaledFlex = 0.0;
  for (var i = 0; i < cols; i++) {
    if (!floored[i]) scaledFlex += natural[i] * scale;
  }
  if (rest > 0 && scaledFlex > 0) {
    for (var i = 0; i < cols; i++) {
      if (!floored[i]) widths[i] += rest * (natural[i] * scale / scaledFlex);
    }
  } else if (rest < 0) {
    final flooredOnly =
        widths.fold(0.0, (a, b) => a + b) - scaledFlex; // сумма floor
    final room = available - flooredOnly;
    if (room <= 0 || scaledFlex <= 0) {
      // не влезает даже после floor — всё делим поровну Flex(1)
      return List<double?>.filled(cols, null);
    }
    for (var i = 0; i < cols; i++) {
      if (!floored[i]) widths[i] = room * (natural[i] * scale / scaledFlex);
    }
  }
  const minWidth = 24.0; // минимум на посимвольный reflow
  for (var i = 0; i < cols; i++) {
    if (widths[i] > cap) widths[i] = cap;
    if (widths[i] < minWidth) widths[i] = minWidth;
  }
  return widths;
}

final RegExp _wsRe = RegExp(r'\s+'); // hoisted (rev fix #9)

/// Натуральные доли колонок для DOCX tblGrid (§4.3: тот же алгоритм §3.5
/// без cap — Word сам переносит). [measure] необязателен: без метрик TTF
/// используется грубая оценка 5.6 pt/символ (Calibri 11).
List<double> naturalFractions(DocTable table,
    {FontMeasure? measure}) {
  final cols = table.aligns.length;
  if (cols == 0) return const [];
  double m(String text, {bool bold = false}) =>
      measure?.call(text, bold: bold) ?? text.length * (bold ? 6.2 : 5.6);
  final natural = List<double>.filled(cols, 1);
  final allRows = <DocTableRow>[
    if (table.header != null) table.header!,
    ...table.rows,
  ];
  for (final row in allRows) {
    for (var i = 0; i < cols && i < row.cells.length; i++) {
      final cell = row.cells[i];
      final w = m(docInlinesPlainText(cell.inlines), bold: cell.isHeader) + 12;
      if (w > natural[i]) natural[i] = w;
    }
  }
  final total = natural.fold(0.0, (a, b) => a + b);
  return [for (final v in natural) v / total];
}

// ---------------------------------------------------------------------------
// Конвертер
// ---------------------------------------------------------------------------

class PdfConverter {
  PdfConverter._(
    this._doc,
    this._fonts, {
    this.title,
    ImageResolver? imageResolver,
  }) : _resolver = imageResolver;

  final DocDocument _doc;
  final PdfFonts _fonts;
  final String? title;
  final ImageResolver? _resolver;

  static Future<Uint8List> convert(
    DocDocument doc,
    PdfFonts fonts, {
    String? title,
    ImageResolver? imageResolver,
  }) async {
    final conv = PdfConverter._(doc, fonts,
        title: title, imageResolver: imageResolver);
    return conv._run();
  }

  /// url → номер endnote (дедуп одинаковых url, §3.4).
  final Map<String, int> _linkNumbers = {};

  /// url → декодированное изображение (pre-pass; null = placeholder).
  final Map<String, DecodedImage?> _images = {};

  FontMeasure _measure = (text, {bool bold = false}) =>
      text.runes.length * 0.5 * 11.0;

  pw.Font? _monoFont;

  Future<Uint8List> _run() async {
    _collectLinks(_doc);
    await _resolveImages();
    _measure = await createFontMeasure(_fonts);
    _monoFont = await _fonts.mono;

    final base = await _fonts.regular;
    final bold = await _fonts.bold;
    final italic = await _fonts.italic;
    final fallback = await _fonts.fallback;
    final theme = pw.ThemeData.withFont(
      base: base,
      bold: bold,
      italic: italic,
      boldItalic: italic,
      fontFallback: fallback.isEmpty ? null : fallback,
    );

    final pdf = pw.Document(title: title, author: 'mdview');
    pdf.addPage(pw.MultiPage(
      pageTheme: pw.PageTheme(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(36),
        theme: theme,
      ),
      maxPages: 400, // big_document ~2000 строк; дефолт 20 — assert-ловушка
      build: (ctx) {
        final widgets = <pw.Widget>[];
        void addAll(List<pw.Widget> ws) {
          for (final w in ws) {
            widgets.add(w);
            widgets.add(pw.SizedBox(height: 6));
          }
        }

        for (final b in _doc.blocks) {
          addAll(_visitBlock(b, inQuote: false, depth: 0));
        }
        if (_doc.footnotes.isNotEmpty) {
          widgets.addAll(_footnotesSection());
        }
        if (_linkNumbers.isNotEmpty) {
          widgets.addAll(_linksSection());
        }
        if (widgets.isEmpty) {
          widgets.add(pw.SizedBox(height: 1));
        }
        return widgets;
      },
    ));
    return pdf.save();
  }

  // -- pre-pass: ссылки и картинки ---------------------------------------------

  void _collectLinks(DocDocument doc) {
    void inline(DocInline i) {
      switch (i) {
        case DocLink():
          // картинка-в-ссылке — номер НЕ получаем (спека §3.4)
          final imageOnly = i.inlines.isNotEmpty &&
              i.inlines.every((c) => c is DocImage || c is DocText && c.text.trim().isEmpty);
          if (!imageOnly && i.url.isNotEmpty && !_linkNumbers.containsKey(i.url)) {
            _linkNumbers[i.url] = _linkNumbers.length + 1;
          }
          for (final c in i.inlines) {
            inline(c);
          }
        case DocStrong():
          for (final c in i.inlines) {
            inline(c);
          }
        case DocEmph():
          for (final c in i.inlines) {
            inline(c);
          }
        case DocStrikethrough():
          for (final c in i.inlines) {
            inline(c);
          }
        default:
          break;
      }
    }

    void block(DocBlock b) {
      switch (b) {
        case DocHeading():
          for (final i in b.inlines) {
            inline(i);
          }
        case DocParagraph():
          for (final i in b.inlines) {
            inline(i);
          }
        case DocList():
          for (final it in b.items) {
            for (final bb in it.blocks) {
              block(bb);
            }
          }
        case DocQuote():
          for (final bb in b.blocks) {
            block(bb);
          }
        case DocTable():
          for (final row in [
            if (b.header != null) b.header!,
            ...b.rows,
          ]) {
            for (final cell in row.cells) {
              for (final i in cell.inlines) {
                inline(i);
              }
            }
          }
        default:
          break;
      }
    }

    for (final b in doc.blocks) {
      block(b);
    }
    for (final fn in doc.footnotes) {
      for (final b in fn.blocks) {
        block(b);
      }
    }
  }

  Future<void> _resolveImages() async {
    final urls = <String>{};
    void inline(DocInline i) {
      switch (i) {
        case DocImage():
          urls.add(i.url);
        case DocLink():
          for (final c in i.inlines) {
            inline(c);
          }
        case DocStrong():
          for (final c in i.inlines) {
            inline(c);
          }
        case DocEmph():
          for (final c in i.inlines) {
            inline(c);
          }
        case DocStrikethrough():
          for (final c in i.inlines) {
            inline(c);
          }
        default:
          break;
      }
    }

    void block(DocBlock b) {
      switch (b) {
        case DocHeading():
          for (final i in b.inlines) {
            inline(i);
          }
        case DocParagraph():
          for (final i in b.inlines) {
            inline(i);
          }
        case DocList():
          for (final it in b.items) {
            for (final bb in it.blocks) {
              block(bb);
            }
          }
        case DocQuote():
          for (final bb in b.blocks) {
            block(bb);
          }
        case DocTable():
          for (final row in [
            if (b.header != null) b.header!,
            ...b.rows,
          ]) {
            for (final cell in row.cells) {
              for (final i in cell.inlines) {
                inline(i);
              }
            }
          }
        default:
          break;
      }
    }

    for (final b in _doc.blocks) {
      block(b);
    }
    if (_resolver == null || urls.isEmpty) return;
    for (final url in urls) {
      try {
        _images[url] = await _resolver(url);
      } catch (_) {
        _images[url] = null; // сеть off / битый файл → placeholder
      }
    }
  }

  // -- блоки ---------------------------------------------------------------------

  List<pw.Widget> _visitBlock(DocBlock b,
      {required bool inQuote, required int depth}) {
    return switch (b) {
      DocHeading n => _heading(n, inQuote),
      DocParagraph n => _paragraph(n, inQuote),
      DocList n => _list(n, inQuote, depth),
      DocCodeBlock n => _codeBlock(n),
      DocTable n => _table(n),
      DocQuote n => _quote(n, depth),
      DocThematicBreak() => [
          pw.SizedBox(height: 8),
          pw.Container(height: 1, color: _greyLine),
          pw.SizedBox(height: 8),
        ],
      DocListItem() => const [], // не встречается в потоке блоков документа
    };
  }

  static const PdfColor _greyLine = PdfColor(0.8, 0.8, 0.8);

  List<pw.Widget> _heading(DocHeading n, bool inQuote) {
    const sizes = [22.0, 18.0, 15.0, 13.0, 12.0, 11.0];
    const before = [18.0, 14.0, 10.0, 8.0, 6.0, 4.0];
    const after = [8.0, 6.0, 5.0, 4.0, 3.0, 2.0];
    final level = n.level.clamp(1, 6);
    return [
      pw.Padding(
        padding: pw.EdgeInsets.only(
            left: inQuote ? 8 : 0, top: before[level - 1], bottom: after[level - 1]),
        child: pw.RichText(
          text: _spanText(n.inlines, base: pw.TextStyle(fontSize: sizes[level - 1], fontWeight: pw.FontWeight.bold)),
        ),
      ),
    ];
  }

  List<pw.Widget> _paragraph(DocParagraph n, bool inQuote) {
    final base = pw.TextStyle(
      fontSize: inQuote ? 10.5 : 11,
      lineSpacing: 4,
      color: inQuote ? PdfColors.grey700 : null,
    );
    // Картинки-инлайны рвут абзац на текстовые сегменты + image-блоки.
    final out = <pw.Widget>[];
    var run = <DocInline>[];
    void flush() {
      if (run.isEmpty) return;
      if (run.any((i) => i is! DocImage)) {
        out.add(pw.Padding(
          padding: pw.EdgeInsets.only(left: inQuote ? 8 : 0, bottom: 6),
          child: pw.RichText(text: _spanText(run, base: base)),
        ));
      }
      run = <DocInline>[];
    }

    for (final i in n.inlines) {
      if (i is DocImage) {
        flush();
        out.add(_imageWidget(i));
      } else {
        run.add(i);
      }
    }
    flush();
    if (out.isEmpty) {
      out.add(pw.Padding(
        padding: pw.EdgeInsets.only(left: inQuote ? 8 : 0, bottom: 6),
        child: pw.RichText(text: _spanText(n.inlines, base: base)),
      ));
    }
    return out;
  }

  List<pw.Widget> _codeBlock(DocCodeBlock n) {
    final mono = _monoFont!;
    final lines = n.text.split('\n');
    return [
      pw.Container(
        decoration: pw.BoxDecoration(
          color: const PdfColor(0.961, 0.961, 0.961), // 0xFFF5F5F5
          border: pw.Border.all(color: const PdfColor(0.88, 0.88, 0.88), width: 0.5),
        ),
        padding: const pw.EdgeInsets.all(8),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            for (final line in lines)
              pw.Text(
                line.isEmpty ? ' ' : line,
                style: pw.TextStyle(
                    font: mono, fontSize: 9, lineSpacing: 2),
                softWrap: true,
              ),
          ],
        ),
      ),
    ];
  }

  List<pw.Widget> _quote(DocQuote n, int depth) {
    final children = <pw.Widget>[];
    for (final b in n.blocks) {
      children.addAll(_visitBlock(b, inQuote: true, depth: depth));
    }
    return [
      pw.Container(
        decoration: pw.BoxDecoration(
          color: const PdfColor(0.969, 0.969, 0.969), // 0xFFF7F7F7
          border: const pw.Border(
              left: pw.BorderSide(width: 3, color: PdfColor(0.75, 0.75, 0.75))),
        ),
        padding: const pw.EdgeInsets.all(8),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: children,
        ),
      ),
    ];
  }

  List<pw.Widget> _list(DocList n, bool inQuote, int depth) {
    final rows = <pw.Widget>[];
    var counter = n.start;
    for (final item in n.items) {
      final marker = item.checkbox != null
          ? (item.checkbox! ? '☑' : '☐')
          : n.ordered
              ? '$counter.'
              : depth == 0
                  ? '•'
                  : depth == 1
                      ? '–'
                      : '▪';
      if (n.ordered) counter++;
      final kids = <pw.Widget>[];
      for (final b in item.blocks) {
        if (b is DocList) {
          kids.addAll(_list(b, inQuote, depth + 1));
        } else {
          final ws = _visitBlock(b, inQuote: inQuote, depth: depth + 1);
          kids.addAll(ws);
        }
      }
      if (kids.isEmpty) {
        kids.add(pw.Text('', style: pw.TextStyle(fontSize: inQuote ? 10.5 : 11)));
      }
      rows.add(pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.SizedBox(
            width: 18,
            child: pw.Text(marker,
                textAlign: pw.TextAlign.right,
                style: pw.TextStyle(fontSize: inQuote ? 10.5 : 11)),
          ),
          pw.Expanded(child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: kids,
          )),
        ],
      ));
    }
    return [
      pw.Padding(
        padding: pw.EdgeInsets.only(left: depth * 18.0),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: rows,
        ),
      ),
    ];
  }

  List<pw.Widget> _table(DocTable n) {
    final widths = computeColumnWidths(n, kContentWidth, _measure);
    final columnWidths = <int, pw.TableColumnWidth>{};
    for (var i = 0; i < widths.length; i++) {
      final w = widths[i];
      columnWidths[i] = w == null ? pw.FlexColumnWidth(1) : pw.FixedColumnWidth(w);
    }
    pw.TableRow row(DocTableRow r, {bool header = false}) => pw.TableRow(
          repeat: header,
          children: [
            for (final cell in r.cells)
              pw.Container(
                padding: const pw.EdgeInsets.all(8),
                child: pw.RichText(
                  text: _spanText(
                    cell.inlines,
                    base: pw.TextStyle(
                      fontSize: 11,
                      fontWeight:
                          cell.isHeader ? pw.FontWeight.bold : pw.FontWeight.normal,
                    ),
                  ),
                  textAlign: _textAlign(cell.align),
                ),
              ),
          ],
        );

    return [
      pw.Table(
        columnWidths: columnWidths,
        border: pw.TableBorder.all(width: 0.5, color: PdfColors.grey600),
        children: [
          if (n.header != null) row(n.header!, header: true),
          ...n.rows.map((r) => row(r)),
        ],
      ),
    ];
  }

  static pw.TextAlign _textAlign(TableAlign a) => switch (a) {
        TableAlign.left => pw.TextAlign.left,
        TableAlign.center => pw.TextAlign.center,
        TableAlign.right => pw.TextAlign.right,
        TableAlign.none => pw.TextAlign.start,
      };

  // -- inline → InlineSpan ---------------------------------------------------------

  pw.InlineSpan _spanText(List<DocInline> inlines, {required pw.TextStyle base}) {
    return pw.TextSpan(
      style: base,
      children: [for (final i in inlines) _span(i, base)],
    );
  }

  List<pw.InlineSpan> _spans(List<DocInline> inlines, pw.TextStyle base) =>
      [for (final i in inlines) _span(i, base)];

  pw.InlineSpan _span(DocInline i, pw.TextStyle base) {
    switch (i) {
      case DocText n:
        return pw.TextSpan(text: n.text, style: base);
      case DocStrong n:
        return pw.TextSpan(
            children: _spans(
                n.inlines, base.copyWith(fontWeight: pw.FontWeight.bold)));
      case DocEmph n:
        return pw.TextSpan(
            children: _spans(n.inlines, base.copyWith(fontStyle: pw.FontStyle.italic)));
      case DocStrikethrough n:
        return pw.TextSpan(
            children: _spans(n.inlines,
                base.copyWith(decoration: pw.TextDecoration.lineThrough)));
      case DocInlineCode n:
        // §3.4: mono 9.5 + фон (TextSpan.style.background поддерживается pdf 3.x;
        // фолбэк без фона не нужен — API проверен spike-прогоном)
        return pw.TextSpan(
            text: n.text,
            style: base.copyWith(
                font: _monoFont, fontSize: 9.5, background: const pw.BoxDecoration(color: PdfColor(0.937, 0.937, 0.937))));
      case DocHardBreak():
        return pw.TextSpan(text: '\n', style: base);
      case DocFootnoteRef n:
        return pw.TextSpan(
            text: ' [${n.number}]',
            style: base.copyWith(fontSize: (base.fontSize ?? 11) * 0.65));
      case DocLink n:
        final number = _linkNumbers[n.url];
        final spans = _spans(n.inlines, base);
        if (number != null) {
          spans.add(pw.TextSpan(
              text: '[$number]',
              style: base.copyWith(fontSize: (base.fontSize ?? 11) * 0.65)));
        }
        return pw.TextSpan(children: spans);
      case DocImage n:
        // в rich-text картинка не встраивается — placeholder-метка
        return pw.TextSpan(
            text: '[IMG: ${n.alt}]',
            style: base.copyWith(fontSize: 9, color: PdfColors.grey600));
    }
  }

  pw.Widget _imageWidget(DocImage img) {
    final decoded = _images[img.url];
    if (decoded == null) {
      return pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 4),
        child: pw.Text('[IMG: ${img.alt}]',
            style: pw.TextStyle(fontSize: 9, color: PdfColors.grey600)),
      );
    }
    final w = decoded.widthPx.toDouble() < kContentWidth
        ? decoded.widthPx.toDouble()
        : kContentWidth;
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 4),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.SizedBox(
            width: w,
            child: pw.Image(pw.MemoryImage(decoded.bytes), fit: pw.BoxFit.contain),
          ),
          if (img.alt.isNotEmpty)
            pw.Center(
                child: pw.Text(img.alt,
                    style: const pw.TextStyle(
                        fontSize: 9, fontStyle: pw.FontStyle.italic))),
        ],
      ),
    );
  }

  // -- endnotes -----------------------------------------------------------------------

  List<pw.Widget> _footnotesSection() {
    final items = <pw.Widget>[];
    for (final fn in _doc.footnotes) {
      final blocks = <pw.Widget>[];
      for (final b in fn.blocks) {
        blocks.addAll(_visitBlock(b, inQuote: false, depth: 0));
      }
      items.add(pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.SizedBox(
              width: 24,
              child: pw.Text('${fn.number}.', style: const pw.TextStyle(fontSize: 9))),
          pw.Expanded(child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start, children: blocks)),
        ],
      ));
    }
    return [
      pw.SizedBox(height: 12),
      pw.Text('Сноски',
          style: const pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
      pw.SizedBox(height: 4),
      pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            for (final w in items) ...[w, pw.SizedBox(height: 3)],
          ]),
    ];
  }

  List<pw.Widget> _linksSection() {
    final entries = _linkNumbers.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    return [
      pw.SizedBox(height: 12),
      pw.Text('Ссылки',
          style: const pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
      pw.SizedBox(height: 4),
      pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          for (final e in entries)
            pw.Text('${e.value}. ${e.key}',
                style: const pw.TextStyle(fontSize: 9), softWrap: true),
        ],
      ),
    ];
  }
}

/// Удобный вход: Doc AST → PDF bytes.
Future<Uint8List> docToPdfBytes(
  DocDocument doc, {
  required PdfFonts fonts,
  ImageResolver? imageResolver,
  String? title,
}) =>
    PdfConverter.convert(doc, fonts,
        title: title, imageResolver: imageResolver);
