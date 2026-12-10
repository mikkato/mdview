/// Golden-тесты конвертеров: TXT exact-match, DOCX zip-snapshot +
/// well-formedness, PDF structural. Спека arch-converters.md §8.
///
/// Перогенерация goldens:  dart --define=update_goldens=true ...
/// либо env UPDATE_GOLDEN=1 flutter test (записывает отсутствующие файлы).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mdview/src/converters/converters.dart';
import 'package:mdview/src/converters/doc_ast.dart';
import 'package:mdview/src/converters/docx_converter.dart' show xmlEscape;
import 'package:mdview/src/converters/fonts.dart';
import 'package:mdview/src/converters/markdown_to_doc.dart' show stripHtml;
import 'package:mdview/src/converters/naming.dart';
import 'package:mdview/src/converters/pdf_converter.dart';
import 'package:mdview/src/converters/txt_converter.dart' show renderTable;
import 'package:xml/xml.dart';

final fixturesDir = File('test/fixtures/mixed_gfm.md').parent;
final goldensDir = Directory('test/goldens');
final updateGolden = Platform.environment['UPDATE_GOLDEN'] == '1';

String fixture(String name) =>
    File('${fixturesDir.path}/$name').readAsStringSync();

void expectGolden(String name, String content) {
  final f = File('${goldensDir.path}/$name');
  if (updateGolden || !f.existsSync()) {
    goldensDir.createSync(recursive: true);
    f.writeAsStringSync(content);
    return; // первый прогон — запись (закоммитить после ревью)
  }
  expect(content, equals(f.readAsStringSync()),
      reason: 'golden $name расходится');
}

/// Тестовый PdfFonts: TTF прямо с диска (host-тесты без Flutter binding).
PdfFonts testFonts() => PdfFonts.fromLoader((key) async {
      return File(key).readAsBytesSync();
    });

Future<Uint8List> pdfBytesOf(String source) => Converters.toPdfBytes(source,
    fonts: testFonts(), title: 'fixture');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const txtFixtures = [
    'basic_headings.md',
    'table_cyrillic.md',
    'nested_lists.md',
    'code_blocks.md',
    'images.md',
    'links_footnotes.md',
    'html_mix.md',
    'emoji_unicode.md',
    'mixed_gfm.md',
    'edge_cases.md',
    'edge_cases_crlf.md',
    'whitespace_only.md',
  ];

  const docxFixtures = [
    'basic_headings.md',
    'table_cyrillic.md',
    'nested_lists.md',
    'code_blocks.md',
    'images.md',
    'links_footnotes.md',
    'html_mix.md',
    'emoji_unicode.md',
    'mixed_gfm.md',
    'edge_cases.md',
    'whitespace_only.md',
  ];

  group('TXT golden (exact bytes)', () {
    for (final f in txtFixtures) {
      test(f, () {
        final txt = Converters.toTxt(fixture(f));
        expectGolden('${f.replaceAll('.md', '')}.txt.golden', txt);
      });
    }
  });

  test('CRLF-пара даёт идентичный TXT', () {
    expect(Converters.toTxt(fixture('edge_cases_crlf.md')),
        equals(Converters.toTxt(fixture('edge_cases.md'))));
  });

  // Ревью fix #7: два отдельных нумерованных списка не должны продолжать
  // нумерацию друг друга в Word — каждый получает свой <w:num> numId со
  // startOverride=1, и document.xml ссылается на разные numId.
  test('DOCX: два ordered списка — разные numId + startOverride', () async {
    const src = '1. раз\n2. два\n\nтекст между\n\n'
        '1. снова раз\n2. снова два\n';
    final bytes = await Converters.toDocxBytes(src);
    final archive = ZipDecoder().decodeBytes(bytes);
    String part(String name) =>
        utf8.decode(archive.firstWhere((e) => e.name == name).content);

    final numbering = part('word/numbering.xml');
    final document = part('word/document.xml');

    // numId=1 (bullet) + numId=2 и numId=3 (по одному на ordered list),
    // каждый decimal-numId со startOverride=1
    final nums =
        RegExp(r'<w:num w:numId="(\d+)">').allMatches(numbering).map((m) => m.group(1)!).toList();
    expect(nums, containsAll(<String>['1', '2', '3']));
    expect(
        RegExp(r'<w:num w:numId="[23]"><w:abstractNumId w:val="1"/>'
                r'<w:lvlOverride w:ilvl="0"><w:startOverride w:val="1"/></w:lvlOverride></w:num>')
            .allMatches(numbering)
            .length,
        2);

    // в document.xml абзацы двух списков ссылаются на РАЗНЫЕ numId
    final usedIds = RegExp(r'<w:ilvl w:val="0"/><w:numId w:val="(\d+)"/>')
        .allMatches(document)
        .map((m) => m.group(1)!)
        .toSet();
    expect(usedIds, containsAll(<String>['2', '3']));

    // well-formed (package:xml) — обе части
    XmlDocument.parse(numbering);
    XmlDocument.parse(document);
  });

  group('DOCX zip-snapshot + well-formedness', () {
    for (final f in docxFixtures) {
      test(f, () async {
        final bytes = await Converters.toDocxBytes(fixture(f));
        final archive = ZipDecoder().decodeBytes(bytes);
        // каждая XML-часть — well-formed (package:xml)
        for (final entry in archive) {
          if (entry.isFile &&
              (entry.name.endsWith('.xml') || entry.name.endsWith('.rels'))) {
            final text = utf8.decode(entry.content);
            expect(() => XmlDocument.parse(text), returnsNormally,
                reason: 'не well-formed: ${entry.name}');
          }
        }
        final docXml = utf8.decode(
            archive.findFile('word/document.xml')!.content);
        expectGolden('${f.replaceAll('.md', '')}.docx.xml.golden',
            _prettyXml(docXml));
      });
    }
  });

  group('PDF structural', () {
    for (final f in [...txtFixtures, 'big_document.md']) {
      test(f, () async {
        final bytes = await pdfBytesOf(fixture(f));
        final s = latin1.decode(bytes, allowInvalid: true);
        expect(bytes.length, greaterThan(512));
        expect(s.startsWith('%PDF-1.'), isTrue, reason: 'нет %PDF-1.');
        expect(s, contains('%%EOF'));
        if (f != 'whitespace_only.md') {
          // пустой документ: текста нет — шрифт не встраивается (норма)
          expect(s, contains('/Roboto'),
              reason: 'шрифт Roboto не встроен (кириллица потеряется)');
        }
        if (f == 'images.md') {
          expect(s, contains('/Image'), reason: 'нет /Image объекта');
        }
        if (f == 'big_document.md') {
          final counts = RegExp(r'/Count (\d+)')
              .allMatches(s)
              .map((m) => int.parse(m.group(1)!))
              .toList();
          expect(counts.reduce((a, b) => a > b ? a : b), greaterThanOrEqualTo(2),
              reason: 'big_document должен многостраничным, /Count=$counts');
        }
      });
    }

    test('big_document: perf < 20 с (host-диск, не CI-guard жёсткий)', () async {
      final sw = Stopwatch()..start();
      final bytes = await pdfBytesOf(fixture('big_document.md'));
      sw.stop();
      // ignore: avoid_print
      print('big_document PDF: ${bytes.length} Б за ${sw.elapsedMilliseconds} мс');
      expect(sw.elapsedMilliseconds, lessThan(20000));
    });

    test('пустой источник → валидный PDF 1 страница', () async {
      final bytes = await pdfBytesOf('');
      final s = latin1.decode(bytes, allowInvalid: true);
      expect(s, contains('%PDF-1.'));
      expect(s, contains('/Count 1'));
    });
  });

  group('Unit', () {
    test('stripHtml (chokepoint §2.3)', () {
      expect(stripHtml('a <span class="x">b</span> c'), 'a b c');
      expect(stripHtml('x <!-- comment --> y'), 'x  y');
      expect(stripHtml('<br/>ok<br>'), 'ok');
      expect(stripHtml('a &lt;b&gt; c'), 'a &lt;b&gt; c'); // сущности — не теги
    });

    test('parse(\'\') → пустой документ', () {
      final d = Converters.parse('');
      expect(d.blocks, isEmpty);
      expect(d.footnotes, isEmpty);
    });

    test('naming: кириллица/спейсы/санитизация/коллизии/длина', () {
      expect(suggestedName('/tmp/Контракт v2 (final).md', 'pdf'),
          'Контракт v2 (final).pdf');
      expect(sanitizeBase(r'bad<>:"/\|?*name'), 'bad${'_' * 9}name');
      expect(suggestedName('trailing...   ', 'txt'), 'trailing.txt');
      expect(suggestedName('.', 'pdf'), 'document.pdf');
      expect(suggestedName('', 'pdf'), 'document.pdf');
      final long = 'д' * 100;
      final n = suggestedName('$long.md', 'pdf', maxBase: 80);
      expect(n, '${'д' * 80}.pdf');
    });

    test('resolveCollision в temp', () {
      final dir = Directory.systemTemp.createTempSync('mdview_naming');
      try {
        final a = '${dir.path}/a.pdf';
        expect(resolveCollision(a), a);
        File(a).writeAsStringSync('x');
        expect(resolveCollision(a), '${dir.path}/a (1).pdf');
        File('${dir.path}/a (1).pdf').writeAsStringSync('x');
        expect(resolveCollision(a), '${dir.path}/a (2).pdf');
      } finally {
        dir.deleteSync(recursive: true);
      }
    });

    test('computeColumnWidths: cap 45%, floor по слову, scale', () {
      DocTable table() => Converters.parse(
              '| a | b |\n|---|---|\n| ${'длинное' * 40} | коротк |')
          .blocks
          .whereType<DocTable>()
          .first;
      double m(String t, {bool bold = false}) => t.length * 5.0;
      final w = computeColumnWidths(table(), 500, m);
      expect(w.length, 2);
      for (final width in w) {
        if (width != null) {
          expect(width, lessThanOrEqualTo(500 * 0.45 + 0.001),
              reason: 'cap 45% нарушен');
        }
      }
      // узкая таблица: natural, последняя колонка — Flex(null)
      final narrow = Converters.parse('| a | b |\n|---|---|\n| 1 | 2 |')
          .blocks
          .whereType<DocTable>()
          .first;
      final wn = computeColumnWidths(narrow, 500, m);
      expect(wn.last, isNull);
      expect(wn.first, isNotNull);
    });

    test('xmlEscape: сущности + вырезание C0', () {
      expect(xmlEscape('a<b>&"c"'), 'a&lt;b&gt;&amp;&quot;c&quot;');
      expect(xmlEscape('a\u0000b\u0007c'), 'abc');
    });

    test('renderTable pad (§5)', () {
      final t = Converters.parse(
              '| имя | число |\n|:----|------:|\n| Вася | 7 |')
          .blocks
          .whereType<DocTable>()
          .first;
      final lines = renderTable(t);
      expect(lines[0], 'имя   число');
      expect(lines[1], '=' * 11); // w0+gutter + w1 = (4+2)+5 — сплошная
      expect(lines[2], 'Вася      7'); // 4w+2 gutter + right-pad до 5w
    });
  });
}

/// Детерминированное «pretty» представление document.xml: без изменений
/// содержимого, только переносы между тегами верхнего уровня body — чтобы
/// golden был читаемым. (Храним как есть, но одна строка => шум в диффе.)
String _prettyXml(String xml) {
  return xml
      .replaceAll('<w:body>', '<w:body>\n')
      .replaceAll('<w:p>', '\n<w:p>')
      .replaceAll('<w:tbl>', '\n<w:tbl>')
      .replaceAll('<w:sectPr>', '\n<w:sectPr>');
}
