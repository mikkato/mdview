import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mdview/core/documents/document_inspector.dart';

Uint8List b(String s) => Uint8List.fromList(utf8.encode(s));

void main() {
  group('DocumentInspector — binary', () {
    test('NUL в первых 8 КБ → isBinary', () {
      final bytes = Uint8List(100)..[50] = 0;
      final r = DocumentInspector.inspect(bytes, 'file.md');
      expect(r.isBinary, isTrue);
      expect(r.looksLikeMarkdown, isFalse);
    });

    test('битый UTF-8 → isBinary', () {
      final bytes = Uint8List.fromList([0xFF, 0xFE, 0x41, 0x42]);
      final r = DocumentInspector.inspect(bytes, 'file.md');
      expect(r.isBinary, isTrue);
    });

    test('валидный UTF-8 с кириллицей и эмодзи → не binary', () {
      final r = DocumentInspector.inspect(b('# Заголовок 🚀\ntext'), 'f.md');
      expect(r.isBinary, isFalse);
      expect(r.looksLikeMarkdown, isTrue);
    });

    test('многобайтная последовательность на границе пробы 8192 → не binary', () {
      // '€' = 3 байта; ставим так, чтобы лид попал ровно на границу 8192
      final prefix = List<int>.filled(8190, 0x41); // 'A' * 8190
      final bytes = Uint8List.fromList([...prefix, 0xE2, 0x82, 0xAC, 0x41]);
      final r = DocumentInspector.inspect(bytes, 'euro.md');
      expect(r.isBinary, isFalse);
    });
  });

  group('DocumentInspector — looksLikeMarkdown', () {
    test('расширение .md, пустое содержимое → md по расширению', () {
      final r = DocumentInspector.inspect(b('just prose'), 'notes.md');
      expect(r.looksLikeMarkdown, isTrue);
    });

    test('регистр расширения: .MD тоже markdown', () {
      final r = DocumentInspector.inspect(b('prose'), 'NOTES.MD');
      expect(r.looksLikeMarkdown, isTrue);
    });

    test('сигнатура заголовка без md-расширения', () {
      final r = DocumentInspector.inspect(b('# Title\nbody'), 'file.txt');
      expect(r.looksLikeMarkdown, isTrue);
    });

    test('сигнатуры: список, порядок, цитата, таблица, код, ссылка', () {
      for (final sample in [
        '- item',
        '  1. item',
        '> quoted',
        '| a | b |',
        '```dart\ncode\n```',
        'see [link](https://x.io)',
      ]) {
        final r = DocumentInspector.inspect(b(sample), 'file.txt');
        expect(r.looksLikeMarkdown, isTrue, reason: sample);
      }
    });

    test('обычный текст без md-синтаксиса и расширения → не markdown', () {
      final r = DocumentInspector.inspect(
          b('hello world\nsecond line only'), 'file.txt');
      expect(r.isBinary, isFalse);
      expect(r.looksLikeMarkdown, isFalse);
    });

    test('пустой файл → не markdown', () {
      final r = DocumentInspector.inspect(Uint8List(0), 'file.txt');
      expect(r.looksLikeMarkdown, isFalse);
    });

    test('размер пробрасывается', () {
      final bytes = b('x' * 1234);
      final r = DocumentInspector.inspect(bytes, 'f.md');
      expect(r.sizeBytes, 1234);
    });

    test('константы политики по спеке', () {
      expect(DocumentInspector.maxSizeBytes, 20 * 1024 * 1024);
      expect(DocumentInspector.lazyThresholdBytes, 1024 * 1024);
      expect(DocumentInspector.mdExtensions,
          containsAll({'.md', '.markdown', '.mdown', '.mdtxt'}));
    });
  });
}
