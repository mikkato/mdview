/// markdown AST (пакет `markdown` 7.3.1) → Doc AST.
/// Спека: docs/swarm/2026-12-10/arch-converters.md §2.
/// Имена тегов/атрибутов подтверждены живым прогоном парсера (§2.2 [probe]):
///  - `p`/`h1..h6`/`ul|ol`>`li`/`pre`>`code[class=language-x]`/`table`>`thead|tbody`
///    >`tr`>`th|td[align]`/`blockquote`/`hr`;
///  - task-list: `li[class=task-list-item]` c void-`input[type=checkbox(,checked)]`
///    ПЕРВЫМ ребёнком `li`;
///  - сноски: `sup[class=footnote-ref]>a[href=#fn-N]` +
///    `section[class=footnotes]>ol>li[id=fn-*]` с backref `a[class=footnote-backref]`
///    (выкидывается);
///  - InlineHtmlSyntax оставляет сырые теги/комментарии ВНУТРИ md.Text, а
///    блок из одних HTML-строк приходит верхнеуровневым Text — отсюда
///    обязательный chokepoint §2.3;
///  - код (`code`, `pre>code`) парсер экранирует (escapeHtml); в обычном
///    тексте numeric-сущности декодирует парсер, именованные (`&amp;` `&lt;`)
///    остаются — декодируем сами ОДНИМ проходом ПОСЛЕ stripHtml (иначе
///    буквальный `&lt;br&gt;` из исходника ошибочно сожрётся как тег).
library;

import 'dart:convert';

import 'package:markdown/markdown.dart' as md;

import 'doc_ast.dart';

/// Парсер ровно по спеке §2.1: единый для всех экспортов.
DocDocument markdownToDoc(String source) {
  final parser = md.Document(extensionSet: md.ExtensionSet.gitHubFlavored);
  final nodes = parser.parseLines(const LineSplitter().convert(source));
  return _Mapper().run(nodes);
}

// ---------------------------------------------------------------------------
// §2.3 Зачистка HTML — единый chokepoint (только DocText; код — никогда).
// ---------------------------------------------------------------------------

final RegExp _commentRe = RegExp(r'<!--[\s\S]*?-->');
final RegExp _tagRe = RegExp(r'</?[A-Za-z][A-Za-z0-9-]*(?:\s[^<>]*)?/?>');

String stripHtml(String s) =>
    s.replaceAll(_commentRe, '').replaceAll(_tagRe, '');

// ---------------------------------------------------------------------------
// Декодирование HTML-сущностей, один проход (&-безопасно: нераспознанные
// сущности остаются как есть — двойного декодирования не получается).
// ---------------------------------------------------------------------------

final RegExp _entityRe =
    RegExp(r'&(?:[A-Za-z][A-Za-z0-9]*|#[0-9]+|#[xX][0-9A-Fa-f]+);');

final RegExp _hwsRe = RegExp(r'[ \t]{2,}'); // hoisted (rev fix #9)
final RegExp _wsRe = RegExp(r'\s+'); // hoisted (rev fix #9)
final RegExp _leadSpRe = RegExp(r'^ +'); // hoisted (rev fix #9)
final RegExp _trailSpRe = RegExp(r' +$'); // hoisted (rev fix #9)

/// Именованные сущности, релевантные md-документам (ядро XML/HTML + частая
/// типографика). Числовые обрабатываются универсально.
const Map<String, String> _namedEntities = {
  'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'",
  'nbsp': '\u00A0', 'copy': '\u00A9', 'reg': '\u00AE', 'trade': '\u2122',
  'hellip': '\u2026', 'mdash': '\u2014', 'ndash': '\u2013',
  'lsquo': '\u2018', 'rsquo': '\u2019', 'ldquo': '\u201C', 'rdquo': '\u201D',
  'laquo': '\u00AB', 'raquo': '\u00BB', 'times': '\u00D7',
  'divide': '\u00F7', 'middot': '\u00B7', 'bull': '\u2022', 'deg': '\u00B0',
  'plusmn': '\u00B1', 'frac12': '\u00BD', 'frac14': '\u00BC',
  'frac34': '\u00BE', 'euro': '\u20AC', 'pound': '\u00A3', 'sect': '\u00A7',
  'para': '\u00B6', 'dagger': '\u2020', 'permil': '\u2030',
  'prime': '\u2032', 'Prime': '\u2033', 'larr': '\u2190', 'uarr': '\u2191',
  'rarr': '\u2192', 'darr': '\u2193', 'harr': '\u2194', 'ne': '\u2260',
  'le': '\u2264', 'ge': '\u2265', 'infin': '\u221E', 'thinsp': '\u2009',
};

String decodeEntities(String s) => s.replaceAllMapped(_entityRe, (m) {
      final raw = m[0]!;
      if (raw[1] == '#') {
        try {
          final isHex = raw.startsWith('&#x') || raw.startsWith('&#X');
          final value = int.parse(raw.substring(isHex ? 3 : 2, raw.length - 1),
              radix: isHex ? 16 : 10);
          if (value <= 0 ||
              value > 0x10FFFF ||
              (value >= 0xD800 && value <= 0xDFFF)) {
            return raw;
          }
          return String.fromCharCode(value);
        } on FormatException {
          return raw;
        }
      }
      return _namedEntities[raw.substring(1, raw.length - 1)] ?? raw;
    });

/// Нормализация DocText: stripHtml → soft-break `\n`→' ' (§2.4) → схлопнуть
/// 2+ пробела/таба → decodeEntities. Пустой результат ⇒ узел удаляется (§2.3).
String normalizeText(String raw) {
  var s = stripHtml(raw);
  s = s.replaceAll('\n', ' ');
  s = s.replaceAll(_hwsRe, ' ');
  return decodeEntities(s);
}

// ---------------------------------------------------------------------------

class _Mapper {
  final List<DocBlock> _blocks = [];

  /// id → блоки определения сноски (проход №1, до основного обхода).
  final Map<String, List<DocBlock>> _fnDefs = {};

  /// id → номер 1-based; назначается по порядку ПЕРВОГО sup.footnote-ref
  /// в тексте (§2.4), не по id.
  final Map<String, int> _fnNumbers = {};

  /// Неизвестные Element могут «разворачиваться» в несколько блоков;
  /// продолжение — здесь (вставляется сразу за текущим блоком).
  final List<DocBlock> _extraBlocks = [];

  DocDocument run(List<md.Node> nodes) {
    // Проход №1 (§2.4): собрать section.footnotes раньше потока.
    for (final n in nodes) {
      if (n is md.Element &&
          n.tag == 'section' &&
          n.attributes['class'] == 'footnotes') {
        _collectFootnotes(n);
      }
    }
    for (final n in nodes) {
      final b = _block(n);
      if (b != null) _blocks.add(b);
      if (_extraBlocks.isNotEmpty) {
        _blocks.addAll(_extraBlocks);
        _extraBlocks.clear();
      }
    }
    // Def'ы без ссылки в тексте получают номера после всех refs.
    for (final id in _fnDefs.keys) {
      _fnNumbers.putIfAbsent(id, () => _fnNumbers.length + 1);
    }
    final footnotes = <DocFootnote>[
      for (final e in _fnDefs.entries)
        DocFootnote(number: _fnNumbers[e.key]!, blocks: e.value),
    ]..sort((a, b) => a.number.compareTo(b.number));
    return DocDocument(_blocks, footnotes: footnotes);
  }

  // -- сноски (§2.4) ----------------------------------------------------------

  void _collectFootnotes(md.Element section) {
    for (final ol in section.children ?? const <md.Node>[]) {
      if (ol is! md.Element || ol.tag != 'ol') continue;
      for (final li in ol.children ?? const <md.Node>[]) {
        if (li is! md.Element || li.tag != 'li') continue;
        final id = li.attributes['id'] ?? '';
        if (!id.startsWith('fn-')) continue;
        final blocks = <DocBlock>[];
        for (final c in li.children ?? const <md.Node>[]) {
          // backref-`a` выбрасывается на уровне inline (_inline case 'a').
          final b = _block(c);
          if (b != null) blocks.add(b);
        }
        _fnDefs[id] = blocks.isEmpty ? const [DocParagraph([])] : blocks;
      }
    }
  }

  /// sup>a.footnote-ref → номер. Для def'а — по порядку первой ссылки;
  /// ref без defs — число из href/text (рендер `[N]` текстом в конвертерах).
  int? _numberForRef(md.Element a) {
    final href = a.attributes['href'] ?? '';
    final id = href.startsWith('#') ? href.substring(1) : href;
    if (_fnDefs.containsKey(id)) {
      return _fnNumbers.putIfAbsent(id, () => _fnNumbers.length + 1);
    }
    return int.tryParse(a.textContent.trim()) ??
        int.tryParse(id.replaceFirst('fn-', ''));
  }

  // -- блоки ------------------------------------------------------------------

  DocBlock? _block(md.Node n) {
    if (n is md.Text || n is md.UnparsedContent) {
      // Верхнеуровневый Text — HTML-блок/комментарий (§2.2 [probe]):
      // DocParagraph из очищенного текста или пропуск.
      final t = normalizeText(n.textContent).trim();
      if (t.isEmpty) return null;
      return DocParagraph([DocText(t)]);
    }
    if (n is! md.Element) return null;
    switch (n.tag) {
      case 'h1':
      case 'h2':
      case 'h3':
      case 'h4':
      case 'h5':
      case 'h6':
        final inl = _inlines(n.children);
        if (inl.isEmpty) return null;
        return DocHeading(level: int.parse(n.tag.substring(1)), inlines: inl);
      case 'p':
        final inl = _inlines(n.children);
        if (inl.isEmpty) return null;
        return DocParagraph(inl);
      case 'ul':
      case 'ol':
        final items = _listItems(n.children);
        if (items.isEmpty) return null;
        return DocList(ordered: n.tag == 'ol', items: items);
      case 'pre':
        return _codeBlock(n);
      case 'table':
        return _table(n);
      case 'blockquote':
        final blocks = <DocBlock>[];
        for (final c in n.children ?? const <md.Node>[]) {
          final b = _block(c);
          if (b != null) blocks.add(b);
        }
        return blocks.isEmpty ? null : DocQuote(blocks);
      case 'hr':
        return const DocThematicBreak();
      case 'section':
        if (n.attributes['class'] == 'footnotes') return null; // собрано выше
        return _fallbackBlocks(n);
      default:
        return _fallbackBlocks(n);
    }
  }

  /// Прочие неизвестные Element: дефолт — рекурсивно пролететь детей (§2.2);
  /// будущие расширения не ломают экспорт.
  DocBlock? _fallbackBlocks(md.Element n) {
    final kids = <DocBlock>[];
    for (final c in n.children ?? const <md.Node>[]) {
      final b = _block(c);
      if (b != null) kids.add(b);
    }
    if (kids.length > 1) {
      _extraBlocks.addAll(kids.skip(1));
      return kids.first;
    }
    if (kids.length == 1) return kids.first;
    // Блочный HTML без блочных детей: абзац из зачищенного текста (§2.3).
    final t = normalizeText(n.textContent).trim();
    return t.isEmpty ? null : DocParagraph([DocText(t)]);
  }

  DocCodeBlock _codeBlock(md.Element pre) {
    md.Element? code;
    for (final c in pre.children ?? const <md.Node>[]) {
      if (c is md.Element && c.tag == 'code') code = c;
    }
    String? language;
    String text;
    if (code == null) {
      text = pre.textContent;
    } else {
      language = _languageFromClasses(code.attributes['class'] ?? '');
      // Парсер экранировал код escapeHtml — один decode возвращает оригинал.
      // HTML-зачистку к коду НЕ применяем (§2.3).
      text = decodeEntities(code.textContent);
    }
    if (text.endsWith('\n')) text = text.substring(0, text.length - 1);
    return DocCodeBlock(text: text, language: language);
  }

  static String? _languageFromClasses(String classAttr) {
    for (final part in classAttr.split(_wsRe)) {
      if (part.startsWith('language-')) {
        final lang = part.substring('language-'.length);
        if (lang.isNotEmpty) return lang;
      }
    }
    return null;
  }

  List<DocListItem> _listItems(List<md.Node>? children) {
    final items = <DocListItem>[];
    for (final c in children ?? const <md.Node>[]) {
      if (c is! md.Element || c.tag != 'li') continue;
      bool? checkbox;
      final contentChildren = <md.Node>[];
      var first = true;
      for (final k in c.children ?? const <md.Node>[]) {
        if (first && k is md.Element && k.tag == 'input') {
          first = false;
          if (k.attributes['type'] == 'checkbox') {
            // void-элемент ПЕРВЫМ ребёнком li — не рендерить отдельно.
            checkbox = k.attributes.containsKey('checked');
            continue;
          }
        }
        first = false;
        contentChildren.add(k);
      }
      // Tight list: текст li лежит прямо в Text/inline-детях — группируем
      // подряд идущие инлайны в Paragraph; loose: блоки p/ul/ol/… через _block.
      final blocks = <DocBlock>[];
      var run = <md.Node>[];
      void flushRun() {
        if (run.isEmpty) return;
        final inl = _inlines(run);
        run = <md.Node>[];
        if (inl.isNotEmpty) blocks.add(DocParagraph(inl));
      }

      for (final k in contentChildren) {
        if (_isBlockChild(k)) {
          flushRun();
          final b = _block(k);
          if (b != null) blocks.add(b);
        } else {
          run.add(k);
        }
      }
      flushRun();
      if (blocks.isEmpty && checkbox == null) continue;
      if (blocks.isEmpty) blocks.add(const DocParagraph([]));
      items.add(DocListItem(blocks: blocks, checkbox: checkbox));
    }
    return items;
  }

  static bool _isBlockChild(md.Node k) =>
      k is md.Element && _blockTags.contains(k.tag);

  static const Set<String> _blockTags = {
    'p', 'ul', 'ol', 'blockquote', 'pre', 'table', 'div', 'section',
    'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'hr', 'dl', 'figure',
  };

  DocTable? _table(md.Element table) {
    DocTableRow? header;
    final rows = <DocTableRow>[];
    final aligns = <TableAlign>[];
    for (final sec in table.children ?? const <md.Node>[]) {
      if (sec is! md.Element) continue;
      if (sec.tag == 'thead') {
        for (final tr in sec.children ?? const <md.Node>[]) {
          if (tr is md.Element && tr.tag == 'tr' && header == null) {
            header = _row(tr, true, aligns);
          }
        }
      } else if (sec.tag == 'tbody' || sec.tag == 'tr') {
        // tbody может не быть при пустых строках — защищаемся (§2.2).
        final trs = sec.tag == 'tr'
            ? <md.Node>[sec]
            : sec.children ?? const <md.Node>[];
        for (final tr in trs) {
          if (tr is md.Element && tr.tag == 'tr') {
            rows.add(_row(tr, false, aligns));
          }
        }
      }
    }
    if (header == null && rows.isEmpty) return null;
    final cols = header?.cells.length ??
        (rows.isEmpty ? aligns.length : rows.first.cells.length);
    while (aligns.length < cols) {
      aligns.add(TableAlign.none);
    }
    return DocTable(aligns: aligns, header: header, rows: rows);
  }

  DocTableRow _row(md.Element tr, bool isHeader, List<TableAlign> alignsSeen) {
    final cells = <DocCell>[];
    for (final c in tr.children ?? const <md.Node>[]) {
      if (c is! md.Element || (c.tag != 'td' && c.tag != 'th')) continue;
      final align = switch (c.attributes['align']) {
        'left' => TableAlign.left,
        'center' => TableAlign.center,
        'right' => TableAlign.right,
        _ => TableAlign.none,
      };
      cells.add(DocCell(
          inlines: _inlines(c.children), align: align, isHeader: isHeader));
    }
    if (isHeader) alignsSeen.addAll(cells.map((c) => c.align));
    return DocTableRow(cells);
  }

  // -- инлайны ------------------------------------------------------------------

  List<DocInline> _inlines(List<md.Node>? children) {
    final out = <DocInline>[];
    for (final c in children ?? const <md.Node>[]) {
      _inline(c, out);
    }
    return _normalizeRuns(out);
  }

  void _inline(md.Node n, List<DocInline> out) {
    if (n is md.Text || n is md.UnparsedContent) {
      final t = normalizeText(n.textContent);
      // Пустой после зачистки — узел удалён (§2.3). Пробел-только НЕ удаляем:
      // это разделители слов (схлопнуты normalizeText в один пробел).
      if (t.isEmpty) return;
      out.add(DocText(t));
      return;
    }
    if (n is! md.Element) return;
    switch (n.tag) {
      case 'strong':
        final kids = _inlines(n.children);
        if (kids.isNotEmpty) out.add(DocStrong(kids));
      case 'em':
        final kids = _inlines(n.children);
        if (kids.isNotEmpty) out.add(DocEmph(kids));
      case 'del':
        final kids = _inlines(n.children);
        if (kids.isNotEmpty) out.add(DocStrikethrough(kids));
      case 'code':
        // Парсер экранировал инлайн-код — decode одним проходом; HTML НЕ режем.
        out.add(DocInlineCode(decodeEntities(n.textContent)));
      case 'br':
        out.add(const DocHardBreak());
      case 'img':
        out.add(DocImage(
          url: n.attributes['src'] ?? '',
          alt: decodeEntities(n.attributes['alt'] ?? ''),
          title: n.attributes['title'],
        ));
      case 'a':
        if (n.attributes['class'] == 'footnote-backref') break; // `↩` — вон
        out.add(DocLink(
          url: n.attributes['href'] ?? '',
          title: n.attributes['title'],
          inlines: _inlines(n.children),
        ));
      case 'sup':
        if (n.attributes['class'] == 'footnote-ref') {
          final a = (n.children ?? const <md.Node>[])
              .whereType<md.Element>()
              .where((e) => e.tag == 'a')
              .firstOrNull;
          if (a != null) {
            final number = _numberForRef(a);
            if (number != null) {
              out.add(DocFootnoteRef(number));
              break;
            }
          }
        }
        _inlineChildren(n, out);
      default:
        // span/u/sub и пр. — прозрачные обёртки; неизвестные — рекурсия детей.
        _inlineChildren(n, out);
    }
  }

  void _inlineChildren(md.Element n, List<DocInline> out) {
    for (final c in n.children ?? const <md.Node>[]) {
      _inline(c, out);
    }
  }

  /// Гарантии §1: пустой DocText не порождается, соседние DocText склеены;
  /// внешние пробельные границы срезаны (после зачистки HTML-обёрток бывают).
  static List<DocInline> _normalizeRuns(List<DocInline> inlines) {
    final out = <DocInline>[];
    for (final i in inlines) {
      if (i is DocText) {
        if (i.text.isEmpty) continue;
        if (out.isNotEmpty && out.last is DocText) {
          out[out.length - 1] = DocText((out.last as DocText).text + i.text);
          continue;
        }
      }
      out.add(i);
    }
    if (out.isEmpty) return out;
    if (out.first is DocText) {
      final t = (out.first as DocText).text.replaceFirst(_leadSpRe, '');
      if (t.isEmpty) {
        out.removeAt(0);
        if (out.isEmpty) return out;
      } else {
        out[0] = DocText(t);
      }
    }
    if (out.isNotEmpty && out.last is DocText) {
      final last = out.length - 1;
      final t = (out[last] as DocText).text.replaceFirst(_trailSpRe, '');
      if (t.isEmpty) {
        out.removeLast();
      } else {
        out[last] = DocText(t);
      }
    }
    return out;
  }
}
