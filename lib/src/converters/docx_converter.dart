/// DocxConverter: Doc AST → OOXML (zip через `archive`).
/// Спека: docs/swarm/2026-12-10/arch-converters.md §4.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'doc_ast.dart';
import 'docx_templates.dart';
import 'pdf_converter.dart' show naturalFractions;

/// §4.4 Экранирование: C0-управляющие вырезаются (XML их не принимает),
/// затем & < > ". Пользовательский текст вне xmlEscape не попадает никогда.
String xmlEscape(String s) {
  final cleaned =
      s.replaceAll(RegExp('[\\x00-\\x08\\x0B\\x0C\\x0E-\\x1F]'), '');
  return cleaned
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');
}

/// Гиперссылка легальна только для http(s)/mailto (§4.2 rels).
bool _externalUrlOk(String url) =>
    url.startsWith('http://') ||
    url.startsWith('https://') ||
    url.startsWith('mailto:');

class DocxConverter {
  /// url → rIdH{n}; регистрируется один раз на url.
  final Map<String, String> _relIds = {};

  /// Динамические rel'ы документа (вставляются в document.xml.rels).
  final StringBuffer _relsBuf = StringBuffer();

  int _relCounter = 100;

  static Future<Uint8List> convert(DocDocument doc, {String? title}) async {
    final conv = DocxConverter();
    return conv._build(doc);
  }

  Uint8List _build(DocDocument doc) {
    final body = StringBuffer();
    for (final b in doc.blocks) {
      _block(body, b, depth: 0);
    }
    if (doc.footnotes.isNotEmpty) {
      _footnotesSection(body, doc.footnotes);
    }
    if (body.isEmpty) body.write(emptyParagraph);

    final documentXml = '$documentHead$body$documentTail';
    final relsXml =
        '$documentRelsHead$_relsBuf$documentRelsTail';

    // Детерминизм zip (§4.1): фиксированная дата, порядок записей как в спеке.
    final epoch = DateTime.utc(1980, 1, 1);
    Archive archive() {
      final a = Archive();
      void add(String name, String content) {
        final bytes = utf8.encode(content);
        final f = ArchiveFile.bytes(name, bytes);
        f.lastModTime = epoch.millisecondsSinceEpoch ~/ 1000;
        f.creationTime = f.lastModTime;
        a.add(f);
      }

      add('[Content_Types].xml', contentTypesXml);
      add('_rels/.rels', rootRelsXml);
      add('word/document.xml', documentXml);
      add('word/_rels/document.xml.rels', relsXml);
      add('word/styles.xml', stylesXml);
      add('word/numbering.xml', numberingXml);
      return a;
    }

    return Uint8List.fromList(ZipEncoder().encode(archive()));
  }

  String _registerLink(String url) {
    final existing = _relIds[url];
    if (existing != null) return existing;
    final id = 'rIdH${_relCounter++}';
    _relIds[url] = id;
    _relsBuf.write(
        '<Relationship Id="$id" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink" Target="${xmlEscape(url)}" TargetMode="External"/>');
    return id;
  }

  // -- блоки ---------------------------------------------------------------------

  void _block(StringBuffer sb, DocBlock b, {required int depth}) {
    switch (b) {
      case DocHeading n:
        sb.write('<w:p><w:pPr><w:pStyle w:val="Heading${n.level}"/></w:pPr>');
        _inlines(sb, n.inlines);
        sb.write('</w:p>');
      case DocParagraph n:
        sb.write('<w:p>');
        _inlines(sb, n.inlines);
        sb.write('</w:p>');
      case DocList n:
        _list(sb, n, depth);
      case DocCodeBlock n:
        for (final line in n.text.split('\n')) {
          sb.write(
              '<w:p><w:pPr><w:pStyle w:val="Code"/></w:pPr><w:r><w:t xml:space="preserve">${xmlEscape(line)}</w:t></w:r></w:p>');
        }
      case DocQuote n:
        for (final c in n.blocks) {
          _quoteBlock(sb, c);
        }
      case DocThematicBreak():
        sb.write(thematicBreakXml);
      case DocTable n:
        _table(sb, n);
      case DocListItem n:
        // ListItem вне DocList не встречается; защита — блоки детей
        for (final c in n.blocks) {
          _block(sb, c, depth: depth);
        }
    }
  }

  void _quoteBlock(StringBuffer sb, DocBlock b) {
    // Цитата: абзацы детей → pStyle Quote; списки/код внутри цитаты — как есть.
    if (b is DocParagraph) {
      sb.write('<w:p><w:pPr><w:pStyle w:val="Quote"/></w:pPr>');
      _inlines(sb, b.inlines);
      sb.write('</w:p>');
    } else if (b is DocHeading) {
      sb.write('<w:p><w:pPr><w:pStyle w:val="Quote"/></w:pPr>');
      _inlines(sb, b.inlines);
      sb.write('</w:p>');
    } else {
      _block(sb, b, depth: 0);
    }
  }

  void _list(StringBuffer sb, DocList list, int depth) {
    final numId = list.ordered ? 2 : 1;
    final ilvl = depth > 8 ? 8 : depth;
    for (final item in list.items) {
      // Первый абзац элемента — с numPr; вложенный список после — своим _list.
      var firstPara = true;
      for (final b in item.blocks) {
        if (b is DocList) {
          _list(sb, b, depth + 1);
          continue;
        }
        if (b is DocParagraph && firstPara) {
          firstPara = false;
          sb.write(
              '<w:p><w:pPr><w:pStyle w:val="ListParagraph"/><w:numPr><w:ilvl w:val="$ilvl"/><w:numId w:val="$numId"/></w:numPr></w:pPr>');
          if (item.checkbox != null) {
            sb.write(
                '<w:r><w:t xml:space="preserve">${item.checkbox! ? '\u2611' : '\u2610'} </w:t></w:r>');
          }
          _inlines(sb, b.inlines);
          sb.write('</w:p>');
        } else if (b is DocParagraph) {
          // продолжение loose-элемента — тот же numPr (абзацы одного li
          // визуально единый элемент)
          sb.write(
              '<w:p><w:pPr><w:pStyle w:val="ListParagraph"/><w:numPr><w:ilvl w:val="$ilvl"/><w:numId w:val="$numId"/></w:numPr></w:pPr>');
          _inlines(sb, b.inlines);
          sb.write('</w:p>');
        } else {
          _block(sb, b, depth: depth + 1);
        }
      }
      if (firstPara) {
        // пустой элемент с checkbox
        sb.write(
            '<w:p><w:pPr><w:pStyle w:val="ListParagraph"/><w:numPr><w:ilvl w:val="$ilvl"/><w:numId w:val="$numId"/></w:numPr></w:pPr>');
        if (item.checkbox != null) {
          sb.write(
              '<w:r><w:t xml:space="preserve">${item.checkbox! ? '\u2611' : '\u2610'} </w:t></w:r>');
        }
        sb.write('</w:p>');
      }
    }
  }

  void _table(StringBuffer sb, DocTable t) {
    final fractions = naturalFractions(t, measure: _plainWidthHint);
    sb.write('<w:tbl><w:tblPr><w:tblStyle w:val="TableGrid"/>'
        '<w:tblW w:w="0" w:type="auto"/><w:tblLayout w:type="autofit"/>'
        '<w:tblLook w:val="04A0" w:firstRow="1" w:lastRow="0" w:firstColumn="1" w:lastColumn="0" w:noHBand="0" w:noVBand="1"/>'
        '</w:tblPr><w:tblGrid>');
    for (final f in fractions) {
      sb.write('<w:gridCol w:w="${(f * 9638).round()}"/>');
    }
    sb.write('</w:tblGrid>');
    void row(DocTableRow r, {bool header = false}) {
      sb.write('<w:tr>');
      if (header) sb.write('<w:trPr><w:tblHeader/></w:trPr>');
      for (final cell in r.cells) {
        sb.write('<w:tc><w:tcPr><w:tcW w:w="0" w:type="auto"/>');
        if (cell.isHeader) {
          sb.write('<w:shd w:val="clear" w:color="auto" w:fill="F2F2F2"/>');
        }
        sb.write('</w:tcPr><w:p><w:pPr>');
        final jc = switch (cell.align) {
          TableAlign.left => 'left',
          TableAlign.center => 'center',
          TableAlign.right => 'right',
          TableAlign.none => null,
        };
        if (jc != null) sb.write('<w:jc w:val="$jc"/>');
        sb.write('</w:pPr>');
        _inlines(sb, cell.inlines, forceBold: cell.isHeader);
        sb.write('</w:p></w:tc>');
      }
      sb.write('</w:tr>');
    }

    if (t.header != null) row(t.header!, header: true);
    for (final r in t.rows) {
      row(r);
    }
    sb.write('</w:tbl>');
    // после таблицы — обязательный пустой абзац (иначе соседний p «слипается»)
    sb.write(emptyParagraph);
  }

  static double _plainWidthHint(String text, {bool bold = false}) =>
      text.length * (bold ? 6.2 : 5.6);

  // -- inline → runs ---------------------------------------------------------------

  void _inlines(StringBuffer sb, List<DocInline> inlines,
      {bool forceBold = false}) {
    for (final i in inlines) {
      _inline(sb, i, '', forceBold: forceBold, italic: false, strike: false);
    }
  }

  /// Сильные теги копятся флагами; порядок внутри w:rPr фиксирован схемой:
  /// rFonts→b→i→strike→color→shd→sz→u (§4.3).
  void _inline(StringBuffer sb, DocInline i, String prefixRPr,
      {required bool forceBold,
      required bool italic,
      required bool strike}) {
    final bold = forceBold;
    switch (i) {
      case DocText n:
        sb.write(_run(prefixRPr, bold, italic, strike, n.text));
      case DocStrong n:
        for (final c in n.inlines) {
          _inline(sb, c, prefixRPr,
              forceBold: true, italic: italic, strike: strike);
        }
      case DocEmph n:
        for (final c in n.inlines) {
          _inline(sb, c, prefixRPr,
              forceBold: bold, italic: true, strike: strike);
        }
      case DocStrikethrough n:
        for (final c in n.inlines) {
          _inline(sb, c, prefixRPr,
              forceBold: bold, italic: italic, strike: true);
        }
      case DocInlineCode n:
        // inlineCode: свой rFonts+shd+sz ПОСЛЕ сильных тегов (порядок схемы)
        final rpr = '$prefixRPr'
            '<w:rFonts w:ascii="Consolas" w:hAnsi="Consolas"/>'
            '<w:shd w:val="clear" w:color="auto" w:fill="EFEFEF"/>'
            '<w:sz w:val="20"/>';
        sb.write(_runRaw(rpr, n.text));
      case DocHardBreak():
        sb.write('<w:r>$prefixRPr<w:br/></w:r>');
      case DocFootnoteRef n:
        sb.write('<w:r><w:rPr><w:vertAlign w:val="superscript"/></w:rPr>'
            '<w:t>[${n.number}]</w:t></w:r>');
      case DocImage n:
        // v1 — плейсхолдер-абзац (спека §4.3): здесь inline — курсив-метка
        sb.write('<w:r><w:rPr><w:i/></w:rPr>'
            '<w:t xml:space="preserve">[Изображение: ${xmlEscape(n.alt)}]</w:t></w:r>');
      case DocLink n:
        if (_externalUrlOk(n.url)) {
          final id = _registerLink(n.url);
          sb.write('<w:hyperlink r:id="$id">');
          // first-pass flattening: внутрь — только текст (спека §4.3)
          final text = docInlinesPlainText(n.inlines);
          sb.write('<w:r><w:rPr><w:rStyle w:val="Hyperlink"/></w:rPr>'
              '<w:t xml:space="preserve">${xmlEscape(text)}</w:t></w:r>');
          sb.write('</w:hyperlink>');
        } else {
          // прочие схемы — рендер текстом без hyperlinks
          final text = docInlinesPlainText(n.inlines);
          sb.write(_run(prefixRPr, bold, italic, strike, text));
        }
    }
  }

  String _run(String prefixRPr, bool bold, bool italic, bool strike,
          String text) =>
      _runRaw(
          '<w:rPr>$prefixRPr'
          '${bold ? '<w:b/>' : ''}${italic ? '<w:i/>' : ''}${strike ? '<w:strike/>' : ''}</w:rPr>',
          text);

  String _runRaw(String rpr, String text) =>
      '<w:r>$rpr<w:t xml:space="preserve">${xmlEscape(text)}</w:t></w:r>';

  // -- сноски: Heading2 «Сноски» + нумерованные абзацы (v1 без footnotes.xml) --------

  void _footnotesSection(StringBuffer sb, List<DocFootnote> footnotes) {
    sb.write('<w:p><w:pPr><w:pStyle w:val="Heading2"/></w:pPr>'
        '<w:r><w:t xml:space="preserve">Сноски</w:t></w:r></w:p>');
    for (final fn in footnotes) {
      final text = fn.blocks
          .map((b) => b is DocParagraph
              ? docInlinesPlainText(b.inlines)
              : docBlockPlainText(b))
          .join(' ')
          .trim();
      sb.write('<w:p><w:r><w:t xml:space="preserve">'
          '[${fn.number}] ${xmlEscape(text)}</w:t></w:r></w:p>');
    }
  }
}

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
            n.header!.cells.map((c) => docInlinesPlainText(c.inlines)).join(' | '),
          ...n.rows.map((r) => r.cells.map((c) => docInlinesPlainText(c.inlines)).join(' | ')),
        ].join('\n'),
      DocThematicBreak() => '',
      DocListItem n => n.blocks.map(docBlockPlainText).join(' '),
    };
