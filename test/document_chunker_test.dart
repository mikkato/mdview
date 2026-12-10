import 'package:flutter_test/flutter_test.dart';
import 'package:mdview/features/viewer/document_chunker.dart';

void main() {
  group('chunkMarkdown — инварианты', () {
    test('пустой вход → пустой список', () {
      expect(chunkMarkdown(''), isEmpty);
    });

    test('join == исходный текст (проза)', () {
      final text = List.generate(
          500, (i) => 'Paragraph $i lorem ipsum dolor sit amet consectetur.').join('\n\n');
      final chunks = chunkMarkdown(text, targetBytes: 1024);
      expect(chunks.length, greaterThan(1));
      expect(chunks.join(), text);
    });

    test('чанк может быть крупнее цели, но единица не режется', () {
      final big = 'x' * 2000; // одна giant-строка = одна единица
      final chunks = chunkMarkdown(big, targetBytes: 100);
      expect(chunks, [big]);
    });

    test('fenced code — атомарная единица, не режется', () {
      final fence = '```dart\n${List.generate(300, (i) => 'int x$i = $i;').join('\n')}\n```\n';
      final text = 'intro\n\n$fence\noutro\n';
      final chunks = chunkMarkdown(text, targetBytes: 256);
      // ни один чанк не содержит незакрытый фенс
      for (final c in chunks) {
        final opens = '```'.allMatches(c).length;
        expect(opens % 2, 0, reason: 'нечётное число ``` в чанке:\n$c');
      }
      expect(chunks.join(), text);
    });

    test('фенс ~~~ и вложенные ``` внутри', () {
      final text = '~~~\n```\nnot closed here\n~~~\nafter\n';
      final chunks = chunkMarkdown(text, targetBytes: 8);
      expect(chunks.join(), text);
      // весь фенс (~~~...~~~) в первом чанке целиком
      expect(chunks.first.contains('~~~\nafter') ||
          chunks.first.trimRight().endsWith('~~~'), isTrue);
    });

    test('заголовки — границы единиц', () {
      final text = 'aaa\n\n# H1\nbody1\n\n# H2\nbody2\n';
      final chunks = chunkMarkdown(text, targetBytes: 1);
      expect(chunks.any((c) => c.startsWith('# H1')), isTrue);
      expect(chunks.any((c) => c.startsWith('# H2')), isTrue);
      expect(chunks.join(), text);
    });

    test('таблицы: начало новой таблицы — новая единица', () {
      final table = '| a | b |\n|---|---|\n| 1 | 2 |\n';
      final text = '$table\npara\n\n$table\n';
      final chunks = chunkMarkdown(text, targetBytes: 24);
      expect(chunks.join(), text);
      // каждая таблица целиком в одном чанке (все её строки вместе)
      for (final c in chunks) {
        if (c.contains('| a | b |')) {
          expect(c.contains('| 1 | 2 |'), isTrue,
              reason: 'шапка таблицы оторвана от тела:\n$c');
        }
      }
    });

    test('CRLF: join сохраняет \r\n, фенсы работают', () {
      final text = '# H\r\n\r\n```py\r\nprint(1)\r\n```\r\n\r\ntext\r\n';
      final chunks = chunkMarkdown(text, targetBytes: 16);
      expect(chunks.join(), text);
      for (final c in chunks) {
        expect('```'.allMatches(c).length % 2, 0, reason: c);
      }
    });

    test('текст без перевода строки в конце — join точен', () {
      final text = 'a\n\nb\n\nc';
      final chunks = chunkMarkdown(text, targetBytes: 1);
      expect(chunks.join(), text);
    });

    test('малый текст ≤ цели → один чанк', () {
      expect(chunkMarkdown('# hi\n', targetBytes: 64 * 1024), ['# hi\n']);
    });

    test('shouldChunk: порог 1 МБ строгий >', () {
      expect(shouldChunk(1024 * 1024), isFalse);
      expect(shouldChunk(1024 * 1024 + 1), isTrue);
    });

    test('fence посреди абзаца не открывает code block (fix #13)', () {
      // CommonMark: без пустой строки перед ``` это lazy continuation —
      // строка остаётся текстом абзаца. Раньше чанкер открывал фенс и склеивал
      // всё до следующего фенса/конца в одну атомарную единицу (chunks=1).
      final text = 'абзац без разрыва\n```\ncode-like text\n'
          'more lines\n\nвторой абзац\n';
      final chunks = chunkMarkdown(text, targetBytes: 1);
      // ключевое отличие от старого поведения: строка ``` остаётся в единице
      // абзаца (lazy continuation), а не открывает атомарную единицу-фенс,
      // которая глотала всё до конца текста
      expect(chunks.first, contains('```'));
      expect(chunks.length, greaterThan(1));
      expect(chunks.join(), text);
    });

    test('fence с пустой строки перед ним — по-прежнему атомарен', () {
      final text = 'абзац\n\n```\ncode\n```\n\nпосле\n';
      final chunks = chunkMarkdown(text, targetBytes: 1);
      expect(chunks, contains('```\ncode\n```\n'));
      expect(chunks.join(), text);
    });
  });
}
