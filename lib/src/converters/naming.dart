/// Имя выходного файла, кириллица, коллизии.
/// Спека: docs/swarm/2026-12-10/arch-converters.md §6.
library;

import 'dart:io';

import 'package:characters/characters.dart';

/// 'Контракт v2 (final).md' + 'pdf' → 'Контракт v2 (final).pdf'
///
/// Правила §6: base без расширения; пустой/«.» → `document`; санитизация
/// переносимых запрещённых символов (FAT/exFAT/будущий десктоп); кириллица и
/// пробелы легальны — не трогаем; усечение по границе grapheme-кластера.
String suggestedName(String sourcePath, String newExt, {int maxBase = 80}) {
  var base = _basenameWithoutExtension(sourcePath);
  base = sanitizeBase(base);
  if (base.isEmpty) base = 'document';
  if (base.length > maxBase) {
    base = _truncateGraphemes(base, maxBase);
  }
  final ext = newExt.startsWith('.') ? newExt : '.$newExt';
  return '$base$ext';
}

/// Санитизация base (§6.2): `<>:"/\|?*` и управляющие \x00–\x1F → `_`;
/// срезать завершающие точки/пробелы; NFC-нормализация.
String sanitizeBase(String base) {
  final cleaned = base.replaceAllMapped(
      RegExp(r'[<>:"/\\|?*\x00-\x1F]'), (_) => '_');
  // завершающие точки и пробелы (легальны на ext4, ломают FAT/Windows)
  return cleaned.replaceFirst(RegExp(r'[. ]+$'), '');
  // NFC-нормализация (спека §6.2) опущена: dart:core не имеет NFC, а
  // package:intl ради одной функции — лишний вес APK; файловые имена на
  // Android приходят уже нормализованными, grapheme-усечение — через
  // package:characters ниже.
}

/// 'a.pdf' → 'a (1).pdf' → 'a (2).pdf' (первый несуществующий путь).
/// Для SAF-экспорта имя — только подсказка DISPLAY_NAME (уникальность — за
/// пользователем); это — для внутреннего кэш-экспорта, куда mdview пишет сам.
String resolveCollision(String path) {
  if (!_exists(path)) return path;
  final dir = _dirOf(path);
  final name = _basenameWithoutExtension(path);
  final ext = _extOf(path);
  for (var n = 1;; n++) {
    final candidate =
        dir.isEmpty ? '$name ($n)$ext' : '$dir/$name ($n)$ext';
    if (!_exists(candidate)) return candidate;
  }
}

// -- утилиты путей (posix-совместимый разбор, без package:path) --------------

String _basenameWithoutExtension(String path) {
  final name = _basename(path);
  final dot = name.lastIndexOf('.');
  // ведущая точка («.md» — скрытое имя без base) не считается расширением
  return dot <= 0 ? name : name.substring(0, dot);
}

String _extOf(String path) {
  final name = _basename(path);
  final dot = name.lastIndexOf('.');
  return dot <= 0 ? '' : name.substring(dot);
}

String _basename(String path) {
  final i = path.lastIndexOf(RegExp(r'[/\\]'));
  return i < 0 ? path : path.substring(i + 1);
}

String _dirOf(String path) {
  final i = path.lastIndexOf(RegExp(r'[/\\]'));
  return i < 0 ? '' : path.substring(0, i);
}

bool _exists(String path) {
  try {
    return File(path).existsSync();
  } on FileSystemException {
    return false;
  }
}

String _truncateGraphemes(String s, int max) {
  final chars = s.characters.take(max).join();
  // после усечения могут открыться завершающие точка/пробел
  return chars.replaceFirst(RegExp(r'[. ]+$'), '');
}
