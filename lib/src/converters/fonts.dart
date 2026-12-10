///PdfFonts / ImageResolver — API инъекции ресурсов в конвертеры.
/// Спека: docs/swarm/2026-12-10/arch-converters.md §3.1, §3.6, §7.
///
/// Шрифты — только локальные TTF-ассеты (PROGRAM: PdfGoogleFonts запрещён).
/// Фолбэка NotoColorEmoji нет по решению владельца (OQ-5 / PROGRAM 10.12):
/// эмодзи рендерятся как есть текстом (в Roboto части глифов может не быть —
/// это осознанный трейдоф, цветной шрифт в APK не тянем).
library;

import 'dart:typed_data';

import 'package:flutter/services.dart' show AssetBundle, rootBundle;
import 'package:pdf/widgets.dart' as pw;

typedef AssetLoader = Future<Uint8List> Function(String key);

/// Лениво кэшируемые шрифты PDF из TTF-ассетов.
class PdfFonts {
  PdfFonts(this._loader);

  /// Дефолт-путь: rootBundle (ассеты объявлены в pubspec).
  static Future<PdfFonts> fromAssets([AssetBundle? bundle]) async {
    final b = bundle ?? rootBundle;
    return PdfFonts((key) async => (await b.load(key)).buffer.asUint8List());
  }

  /// Тестовый путь: загрузка с диска (host, без Flutter binding).
  static PdfFonts fromLoader(AssetLoader loader) => PdfFonts(loader);

  final AssetLoader _loader;

  static const String regularKey = 'assets/fonts/Roboto-Regular.ttf';
  static const String boldKey = 'assets/fonts/Roboto-Bold.ttf';
  static const String italicKey = 'assets/fonts/Roboto-Italic.ttf';
  static const String monoKey = 'assets/fonts/RobotoMono-Regular.ttf';
  static const String monoBoldKey = 'assets/fonts/RobotoMono-Bold.ttf';

  Future<pw.Font>? _regular;
  Future<pw.Font>? _bold;
  Future<pw.Font>? _italic;
  Future<pw.Font>? _mono;
  Future<pw.Font>? _monoBold;
  List<pw.Font>? _fallback;

  Future<Uint8List> _bytes(String key) => _loader(key);

  Future<pw.Font> get regular =>
      _regular ??= _bytes(regularKey).then((b) => pw.Font.ttf(_view(b)));
  Future<pw.Font> get bold =>
      _bold ??= _bytes(boldKey).then((b) => pw.Font.ttf(_view(b)));
  Future<pw.Font> get italic =>
      _italic ??= _bytes(italicKey).then((b) => pw.Font.ttf(_view(b)));
  Future<pw.Font> get mono =>
      _mono ??= _bytes(monoKey).then((b) => pw.Font.ttf(_view(b)));
  Future<pw.Font> get monoBold =>
      _monoBold ??= _bytes(monoBoldKey).then((b) => pw.Font.ttf(_view(b)));

  /// Байты ассета как ByteData (для PdfTtfFont-метрик в измерителе ширины).
  Future<ByteData> ttfByteData(String key) async => _view(await _bytes(key));

  /// §3.1: fallback обязателен в ThemeData. Цветного эмодзи-шрифта нет
  /// (решение владельца) → пустой список; hook оставлен для будущего P1.
  Future<List<pw.Font>> get fallback async => _fallback ??= const [];

  static ByteData _view(Uint8List bytes) =>
      ByteData.view(bytes.buffer, bytes.offsetInBytes, bytes.lengthInBytes);
}

/// Расшифрованное изображение для вставки в PDF/DOCX.
class DecodedImage {
  const DecodedImage({
    required this.bytes,
    required this.widthPx,
    required this.heightPx,
    required this.ext,
  });

  final Uint8List bytes;
  final int widthPx;
  final int heightPx;

  /// 'png' | 'jpg' | …
  final String ext;
}

/// Разрешение URL изображения; url уже разрешён вызывающим (относительный
/// путь → абсолютный). null ⇒ placeholder (нет файла / сеть / SVG / GIF).
/// Сеть в v1 не качаем (OQ-4: без сети при экспорте).
typedef ImageResolver = Future<DecodedImage?> Function(String url);

/// Оглавки PNG/JPEG читаем сами (§9 OQ-3: пакет `image` в pubspec НЕ
/// добавляем; декодирование пикселей не нужно — pdf вставляет файл как есть,
/// а размеры нужны только для соотношения сторон).
///
/// Возвращает null для SVG/GIF/WebP и прочего мусора → placeholder.
DecodedImage? sniffImage(Uint8List bytes, {String? hintExt}) {
  if (bytes.length < 24) return null;
  // PNG: 89 50 4E 47 0D 0A 1A 0A, IHDR сразу после сигнатуры+CRC
  if (bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47) {
    final w = _be32(bytes, 16);
    final h = _be32(bytes, 20);
    if (w <= 0 || h <= 0) return null;
    return DecodedImage(
        bytes: bytes, widthPx: w, heightPx: h, ext: 'png');
  }
  // JPEG: FFD8, далее скан сегментов до SOFn (FFC0…FFCF, кроме C4/C8/CC)
  if (bytes[0] == 0xFF && bytes[1] == 0xD8) {
    var i = 2;
    while (i + 9 < bytes.length) {
      if (bytes[i] != 0xFF) {
        i++;
        continue;
      }
      final marker = bytes[i + 1];
      if (marker == 0xD8 || marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
        i += 2; // standalone markers
        continue;
      }
      if (marker >= 0xC0 &&
          marker <= 0xCF &&
          marker != 0xC4 &&
          marker != 0xC8 &&
          marker != 0xCC) {
        // SOFn: len(2) precision(1) height(2) width(2)
        final h = _be16(bytes, i + 5);
        final w = _be16(bytes, i + 7);
        if (w <= 0 || h <= 0) return null;
        return DecodedImage(
            bytes: bytes, widthPx: w, heightPx: h, ext: 'jpg');
      }
      final len = _be16(bytes, i + 2);
      if (len < 2) return null;
      i += 2 + len;
    }
    return null;
  }
  // GIF/SVG/другое — в v1 не декодируем (placeholder).
  return null;
}

int _be16(Uint8List b, int o) => (b[o] << 8) | b[o + 1];

int _be32(Uint8List b, int o) =>
    (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];
