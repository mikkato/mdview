/// TxtConverter: Doc AST → pandoc-PlainText-подобный текст.
/// Спека: docs/swarm/2026-12-10/arch-converters.md §5.
/// Правила зафиксированы в спеке (код pandoc не заимствован — GPL);
/// вывод — LF, без hard-wrap, HTML уже удалён §2.3.
library;

import 'doc_ast.dart';

class TxtConverter {
  TxtConverter._();

  static String convert(DocDocument doc) {
    final conv = TxtConverter._();
    return conv._run(doc);
  }

  final List<String> _lines = [];

  String _run(DocDocument doc) {
    for (final b in doc.blocks) {
      _block(b, indent: 0);
    }
    if (doc.footnotes.isNotEmpty) {
      _blank();
      _lines.add('Сноски:');
      for (final fn in doc.footnotes) {
        final text = fn.blocks
            .map((b) => b is DocParagraph
                ? _inlinePlainText(b.inlines)
                : _blockPlainText(b))
            .join(' ')
            .trim();
        _lines.add('[^${fn.number}]: $text');
      }
    }
    var out = _lines.join('\n');
    if (out.isNotEmpty) out += '\n';
    return out;
  }

  // -- вывод -------------------------------------------------------------------

  void _blank() {
    if (_lines.isNotEmpty && _lines.last.isNotEmpty) _lines.add('');
  }

  void _block(DocBlock b, {required int indent}) {
    switch (b) {
      case DocHeading n:
        _blank();
        final text = _inlinePlainText(n.inlines);
        switch (n.level) {
          case 1:
            _lines.add(_pad(indent) + text);
            _lines.add(_pad(indent) + '=' * text.length);
          case 2:
            _lines.add(_pad(indent) + text);
            _lines.add(_pad(indent) + '-' * text.length);
          default:
            _lines.add('${_pad(indent)}${'#' * n.level} $text');
        }
      case DocParagraph n:
        _blank();
        final text = _inlineToText(n.inlines);
        if (text.trim().isEmpty) break;
        _lines.add(_wrapIndent(indent) + text.replaceAll('\n', '\n${_pad(indent)}'));
      case DocList n:
        _list(n, indent: indent, blank: _lines.isNotEmpty);
      case DocCodeBlock n:
        _blank();
        for (final line in n.text.split('\n')) {
          _lines.add(line.isEmpty ? '' : '    $line');
        }
        _blank();
      case DocQuote n:
        _blank();
        final inner = TxtConverter._();
        for (final c in n.blocks) {
          inner._block(c, indent: 0);
        }
        final text = inner._lines.join('\n');
        for (final line in text.split('\n')) {
          _lines.add(line.isEmpty ? '>' : '> $line');
        }
      case DocThematicBreak():
        _blank();
        _lines.add('-' * 80);
      case DocTable n:
        _blank();
        _lines.addAll(renderTable(n));
      case DocListItem n:
        for (final c in n.blocks) {
          _block(c, indent: indent);
        }
    }
  }

  void _list(DocList list, {required int indent, bool blank = true}) {
    if (blank) _blank();
    var counter = list.start;
    for (final item in list.items) {
      final marker = item.checkbox != null
          ? (item.checkbox! ? '- [x] ' : '- [ ] ')
          : list.ordered
              ? '${counter++}. '
              : '- ';
      final hang = ' ' * marker.length;
      var markerUsed = false;
      void emit(String text) {
        // текст блока li: первая физическая строка — на строку маркера
        final physical = text.split('\n');
        for (final l in physical) {
          if (!markerUsed) {
            _lines.add(_pad(indent) + marker + l);
            markerUsed = true;
          } else {
            _lines.add(_pad(indent) + hang + l);
          }
        }
      }

      for (final b in item.blocks) {
        if (b is DocList) {
          if (!markerUsed) {
            _lines.add(_pad(indent) + marker.trimRight());
            markerUsed = true;
          }
          _list(b, indent: indent + 4, blank: false);
        } else if (b is DocParagraph) {
          final text = _inlineToText(b.inlines);
          if (text.trim().isEmpty) continue;
          emit(text);
        } else if (b is DocCodeBlock) {
          if (!markerUsed) {
            _lines.add(_pad(indent) + marker.trimRight());
            markerUsed = true;
          }
          for (final l in b.text.split('\n')) {
            _lines.add(l.isEmpty ? '' : '    $l');
          }
        } else {
          final text = _blockPlainText(b);
          if (text.trim().isNotEmpty) emit(text);
        }
      }
      if (!markerUsed) _lines.add(_pad(indent) + marker.trimRight());
    }
  }

  String _pad(int n) => ' ' * n;
  String _wrapIndent(int n) => _pad(n);

  // -- inline → текст ---------------------------------------------------------------

  /// HardBreak → '\n'; всё остальное — без маркеров.
  String _inlineToText(List<DocInline> inlines) {
    final sb = StringBuffer();
    for (final i in inlines) {
      sb.write(_inline(i));
    }
    return sb.toString();
  }

  String _inline(DocInline i) => switch (i) {
        DocText n => n.text,
        DocStrong n => _inlineToText(n.inlines),
        DocEmph n => _inlineToText(n.inlines),
        DocStrikethrough n => _inlineToText(n.inlines),
        DocInlineCode n => n.text,
        DocHardBreak() => '\n',
        DocFootnoteRef n => '[${n.number}]',
        DocImage n => '[${n.alt.isEmpty ? 'изображение' : n.alt}]',
        DocLink n => _link(n),
      };

  String _link(DocLink n) {
    final text = _inlineToText(n.inlines);
    if (text == n.url) return n.url;
    return '$text (${n.url})';
  }

  /// Плоский текст (для ширины колонок и подписей).
  static String _inlinePlainText(List<DocInline> inlines) {
    final sb = StringBuffer();
    for (final i in inlines) {
      switch (i) {
        case DocHardBreak():
          break; // в ячейках таблиц hard-break нет; в подписях — пробел
        default:
          sb.write(docInlinePlainText(i));
      }
    }
    return sb.toString();
  }
}

String _blockPlainText(DocBlock b) => switch (b) {
      DocParagraph n => TxtConverter._inlinePlainText(n.inlines),
      DocHeading n => TxtConverter._inlinePlainText(n.inlines),
      DocList n => n.items
          .map((it) => it.blocks.map(_blockPlainText).join(' '))
          .join('; '),
      DocCodeBlock n => n.text,
      DocQuote n => n.blocks.map(_blockPlainText).join(' '),
      DocTable n => [
          if (n.header != null)
            n.header!.cells.map((c) => TxtConverter._inlinePlainText(c.inlines)).join(' | '),
          ...n.rows.map((r) =>
              r.cells.map((c) => TxtConverter._inlinePlainText(c.inlines)).join(' | ')),
        ].join('; '),
      DocThematicBreak() => '',
      DocListItem n => n.blocks.map(_blockPlainText).join(' '),
    };

// ---------------------------------------------------------------------------
// Таблица в TXT (спека §5, алгоритм renderTable — golden-фиксируемый)
// ---------------------------------------------------------------------------

/// @visibleForTesting
List<String> renderTable(DocTable t) {
  final cols = t.aligns.length;
  if (cols == 0) return const [];
  String cellText(List<DocInline> inlines) =>
      TxtConverter._inlinePlainText(inlines);

  final header = t.header?.cells.map((c) => cellText(c.inlines)).toList();
  final rows = [
    for (final r in t.rows)
      [
        for (var i = 0; i < cols; i++)
          i < r.cells.length ? cellText(r.cells[i].inlines) : ''
      ],
  ];
  // 2) w_i = max display-width (UTF-16 length — решение v1 из research)
  final w = List<int>.filled(cols, 0);
  void acc(String? s, int i) {
    if (s == null) return;
    if (s.length > w[i]) w[i] = s.length;
  }

  if (header != null) {
    for (var i = 0; i < cols && i < header.length; i++) {
      acc(header[i], i);
    }
  }
  for (final r in rows) {
    for (var i = 0; i < cols; i++) {
      acc(r[i], i);
    }
  }

  String pad(String s, int i) {
    final width = w[i];
    final align = i < t.aligns.length ? t.aligns[i] : TableAlign.none;
    final gap = width - s.length;
    if (gap <= 0) return s;
    switch (align) {
      case TableAlign.right:
        return ' ' * gap + s;
      case TableAlign.center:
        final left = gap ~/ 2;
        return ' ' * left + s + ' ' * (gap - left);
      case TableAlign.left:
      case TableAlign.none:
        return s + ' ' * gap;
    }
  }

  String line(List<String>? cells) {
    if (cells == null) return '';
    final parts = <String>[];
    for (var i = 0; i < cols; i++) {
      final s = pad(i < cells.length ? cells[i] : '', i);
      // 4) последняя колонка без правого gutter
      parts.add(i == cols - 1 ? s.trimRight() : '$s  ');
    }
    return parts.join('').trimRight();
  }

  final out = <String>[];
  if (header != null) {
    out.add(line(header));
    // 5) '=' * (w_i + gutter) под шапкой — правило покрывает всю ширину
    final rule = <String>[];
    for (var i = 0; i < cols; i++) {
      rule.add(i == cols - 1 ? '=' * w[i] : '=' * (w[i] + 2));
    }
    out.add(rule.join('').trimRight());
  }
  for (final r in rows) {
    out.add(line(r));
  }
  return out;
}
