/// Стратегия «построчно-по-блочная», без Rust/FFI — arch-app §4.3.
///
/// Чистая функция. Инварианты:
/// - `chunks.join()` == исходный текст;
/// - fenced code (```/~~~) — атомарная единица, никогда не режется;
/// - каждый чанк — валидный самостоятельный markdown-документ
///   (чанк не может оборвать фенс: фенс-единица цельная).
library;

import '../../core/documents/document_inspector.dart';

final RegExp _headerRe = RegExp(r'^ {0,3}#{1,6}(\s|$)');
final RegExp _tableRe = RegExp(r'^ {0,3}\|');
final RegExp _fenceRe = RegExp(r'^ {0,3}(`{3,}|~{3,})');

/// Байты UTF-8 без аллокации sublist.
int _utf8Length(String s) {
  var n = 0;
  for (final rune in s.runes) {
    if (rune < 0x80) {
      n += 1;
    } else if (rune < 0x800) {
      n += 2;
    } else if (rune < 0x10000) {
      n += 3;
    } else {
      n += 4;
    }
  }
  return n;
}

/// Режет на блочные единицы и жадно группирует в чанки ≈ [targetBytes].
/// Чанк может быть крупнее цели, если единица крупнее — не режем никогда.
List<String> chunkMarkdown(String text, {int targetBytes = 64 * 1024}) {
  if (text.isEmpty) return const <String>[];
  final units = _blockUnits(text);
  if (units.length <= 1) return units;

  final chunks = <String>[];
  final current = StringBuffer();
  var currentBytes = 0;
  for (final unit in units) {
    final unitBytes = _utf8Length(unit);
    if (current.isNotEmpty && currentBytes + unitBytes > targetBytes) {
      chunks.add(current.toString());
      current.clear();
      currentBytes = 0;
    }
    current.write(unit);
    currentBytes += unitBytes;
  }
  if (current.isNotEmpty) chunks.add(current.toString());
  assert(chunks.join() == text);
  return chunks;
}

/// Границы «блочных единиц»: пустые строки вне code-fence, строки заголовков
/// `^#{1,6} `, начало/конец таблиц; fenced code (``` / ~~~) — атомарная
/// единица от открывающей до закрывающей строки.
List<String> _blockUnits(String text) {
  final units = <String>[];
  final buf = StringBuffer();

  void flush() {
    if (buf.isNotEmpty) {
      units.add(buf.toString());
      buf.clear();
    }
  }

  var inFence = false;
  String? fenceMarker;
  var atUnitStart = true; // буфер пуст → следующая строка начинает единицу
  var prevWasTable = false;
  var i = 0;

  while (i < text.length) {
    final nl = text.indexOf('\n', i);
    final end = nl == -1 ? text.length : nl + 1; // включая \n
    final line = text.substring(i, end);
    // содержимое строки без перевода и без \r (CRLF-совместимость)
    var content = line.endsWith('\n') ? line.substring(0, line.length - 1) : line;
    if (content.endsWith('\r')) {
      content = content.substring(0, content.length - 1);
    }

    if (inFence) {
      final m = _fenceRe.firstMatch(content);
      final marker = fenceMarker;
      final closes = m != null &&
          marker != null &&
          m.group(1)![0] == marker[0] &&
          m.group(1)!.length >= marker.length &&
          content.substring(m.end).trim().isEmpty;
      buf.write(line);
      if (closes) {
        flush(); // фенс — атомарная единица, закрываем её вместе с фенсом
        inFence = false;
        fenceMarker = null;
        atUnitStart = true;
        prevWasTable = false;
      }
      i = end;
      continue;
    }

    final fm = _fenceRe.firstMatch(content);
    final isFenceOpen = fm != null && content.trim().isNotEmpty;
    final isEmpty = content.trim().isEmpty;
    final isHeader = _headerRe.hasMatch(content);
    final isTable = _tableRe.hasMatch(content);

    if (isFenceOpen) {
      // Ревью fix #13 (CommonMark): fence НЕ может начинать code block
      // посреди незакрытой единицы (абзаца) — это lazy continuation,
      // строка остаётся текстом абзаца и единицу не завершает.
      if (!atUnitStart) {
        buf.write(line);
        prevWasTable = false;
        i = end;
        continue;
      }
      flush();
      buf.write(line);
      inFence = true;
      fenceMarker = fm.group(1);
      atUnitStart = true;
      prevWasTable = false;
      i = end;
      continue;
    }

    if (isEmpty) {
      // пустая строка завершает текущую единицу (включая саму себя)
      buf.write(line);
      flush();
      atUnitStart = true;
      prevWasTable = false;
      i = end;
      continue;
    }

    // новая единица начинается перед заголовком / началом таблицы / строкой
    // после конца таблицы
    final startsNewUnit = (isHeader && !atUnitStart) ||
        (isTable && !atUnitStart && !prevWasTable) ||
        (!isTable && prevWasTable && !atUnitStart);
    if (startsNewUnit) flush();

    buf.write(line);
    atUnitStart = false;
    prevWasTable = isTable;
    i = end;
  }
  flush();
  return units;
}

/// Решение «полный или чанковый рендер» — единая точка для loader.
bool shouldChunk(int sizeBytes) => sizeBytes > DocumentInspector.lazyThresholdBytes;
