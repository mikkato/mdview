import 'dart:convert';
import 'dart:typed_data';

/// Детект: binary / markdown / размер / политика — arch-app §3.5.
class DocumentInspection {
  const DocumentInspection({
    required this.isBinary,
    required this.looksLikeMarkdown,
    required this.sizeBytes,
  });

  /// NUL в первых 8 КБ или Unicode-decode fail.
  final bool isBinary;

  /// Расширение ИЛИ сигнатура содержимого.
  final bool looksLikeMarkdown;

  final int sizeBytes;
}

class DocumentInspector {
  DocumentInspector._();

  /// >20 МБ — отказ (PROGRAM-контракт).
  static const int maxSizeBytes = 20 * 1024 * 1024;

  /// >1 МБ — chunked-рендер (§4.3).
  static const int lazyThresholdBytes = 1024 * 1024;

  static const Set<String> mdExtensions = {
    '.md',
    '.markdown',
    '.mdown',
    '.mdtxt',
  };

  static const int _binaryProbeBytes = 8192;
  static const int _mdProbeBytes = 4096;

  // Преамбула: ≥1 строку, матвящую заголовок/список/цитату/таблицу/код/ссылку.
  static final List<RegExp> _mdSignatures = <RegExp>[
    RegExp(r'^#{1,6} '),
    RegExp(r'^\s*[-*+] '),
    RegExp(r'^\s*\d+\. '),
    RegExp(r'^> '),
    RegExp(r'^\|'),
    RegExp(r'^```'),
    RegExp(r'\[.+\]\(.+\)'),
  ];

  static DocumentInspection inspect(Uint8List bytes, String displayName) {
    final size = bytes.length;
    // Отказ по размеру — до декодирования (решает вызывающий код через maxSizeBytes).
    final probeLen = size < _binaryProbeBytes ? size : _binaryProbeBytes;

    var isBinary = false;
    for (var i = 0; i < probeLen; i++) {
      if (bytes[i] == 0) {
        isBinary = true;
        break;
      }
    }
    if (!isBinary && probeLen > 0) {
      // Не режем многобайтную последовательность посередине: отступаем назад
      // через хвост continuation-байтов, иначе валидный UTF-8 даст ложный binary.
      var safeLen = probeLen;
      var backed = 0;
      while (safeLen > 0 && backed < 4 && (bytes[safeLen - 1] & 0xC0) == 0x80) {
        safeLen--;
        backed++;
      }
      // Если оставшийся лидирующий байт обещает больше байт, чем есть в пробе — исключаем.
      if (safeLen > 0) {
        final lead = bytes[safeLen - 1];
        int seqLen;
        if ((lead & 0xE0) == 0xC0) {
          seqLen = 2;
        } else if ((lead & 0xF0) == 0xE0) {
          seqLen = 3;
        } else if ((lead & 0xF8) == 0xF0) {
          seqLen = 4;
        } else {
          seqLen = 1;
        }
        if (seqLen > 1) safeLen--; // отбрасываем незавершённый хвост
      }
      try {
        utf8.decode(bytes.sublist(0, safeLen), allowMalformed: false);
      } catch (_) {
        isBinary = true;
      }
    }

    var looksLikeMarkdown = false;
    if (!isBinary) {
      final lower = displayName.toLowerCase();
      for (final ext in mdExtensions) {
        if (lower.endsWith(ext)) {
          looksLikeMarkdown = true;
          break;
        }
      }
      if (!looksLikeMarkdown) {
        looksLikeMarkdown = _hasMarkdownSignature(bytes);
      }
    }

    return DocumentInspection(
      isBinary: isBinary,
      looksLikeMarkdown: looksLikeMarkdown,
      sizeBytes: size,
    );
  }

  /// Преамбула (первые 4 КБ): ≥1 markdown-строка.
  static bool _hasMarkdownSignature(Uint8List bytes) {
    if (bytes.isEmpty) return false; // пустой файл — не markdown
    final end = bytes.length < _mdProbeBytes ? bytes.length : _mdProbeBytes;
    String text;
    try {
      text = utf8.decode(bytes.sublist(0, end), allowMalformed: true);
    } catch (_) {
      return false;
    }
    for (final line in const LineSplitter().convert(text)) {
      for (final re in _mdSignatures) {
        if (re.hasMatch(line)) return true;
      }
    }
    return false;
  }

  /// Полный decode (для вьюера); бросает FormatException на битых байтах.
  static String decodeUtf8(Uint8List bytes) =>
      utf8.decode(bytes, allowMalformed: false);
}
