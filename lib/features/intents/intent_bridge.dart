import 'package:flutter/services.dart';

import 'intent_payload.dart';

/// Тонкая обёртка над MethodChannel 'mdview/intents' — arch-app §3.2.
/// Статический класс, без состояния, кроме установленного обработчика.
/// Все ошибки нативного слоя → IntentChannelException; MissingPluginException
/// (тест-среда/десктоп) трактуется как «интентов нет», чтобы виджет-тесты не падали.
class IntentBridge {
  IntentBridge._();

  static const String channelName = 'mdview/intents';

  static MethodChannel get _channel => const MethodChannel(channelName);

  static void Function(IntentPayload payload)? _onIntent;

  /// Установить обработчик hot-start интентов. Вызывать РОВНО ОДИН раз до getInitialIntent.
  static void setOnIntent(void Function(IntentPayload payload) handler) {
    _onIntent = handler;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onIntent' && call.arguments is String) {
        final payload = IntentPayload.tryParse(call.arguments as String);
        if (payload != null) _onIntent?.call(payload);
      }
      return null;
    });
  }

  /// Cold-start: закэшированный MainActivity интент или null (запуск с лаунчера).
  static Future<IntentPayload?> getInitialIntent() async {
    try {
      final raw = await _channel.invokeMethod<String>('getInitialIntent');
      return IntentPayload.tryParse(raw);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      throw IntentChannelException(e.code, e.message);
    }
  }

  /// Подтвердить обработку cold-start интента (нативный кэш очищается только здесь).
  static Future<void> acknowledgeIntent() async {
    try {
      await _channel.invokeMethod<bool>('acknowledgeIntent');
    } on MissingPluginException {
      // интентов нет — подтверждать нечего
    } on PlatformException catch (e) {
      throw IntentChannelException(e.code, e.message);
    }
  }

  /// try takePersistableUriPermission. true — grant переживёт reboot;
  /// false — отправитель не предложил PERSISTABLE (частый случай OEM-ФМ), живой только
  /// текущий grant → обязательна кэш-копия (DocumentOpener делает её ВСЕГДА).
  static Future<bool> takePersistableUri(Uri uri) =>
      _invokeBool('takePersistableUri', uri);

  /// Отзываем свой persistable-grant при удалении из recent.
  static Future<void> releasePersistedUri(Uri uri) async {
    try {
      await _channel.invokeMethod<bool>(
          'releasePersistedUri', <String, Object>{'uri': uri.toString()});
    } on MissingPluginException {
      // нет нативного слоя — нечего освобождать
    } on PlatformException catch (e) {
      throw IntentChannelException(e.code, e.message);
    }
  }

  /// OpenableColumns.DISPLAY_NAME, fallback — lastPathSegment (делает нативная сторона).
  static Future<String?> resolveDisplayName(Uri uri) async {
    try {
      return await _channel.invokeMethod<String>(
          'resolveDisplayName', <String, Object>{'uri': uri.toString()});
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      throw IntentChannelException(e.code, e.message);
    }
  }

  static Future<Uint8List> readUriBytes(Uri uri,
      {int maxBytes = 20 * 1024 * 1024}) async {
    try {
      final bytes = await _channel.invokeMethod<Uint8List>(
          'readUriBytes', <String, Object>{
        'uri': uri.toString(),
        'maxBytes': maxBytes,
      });
      if (bytes == null) {
        throw IntentChannelException('unreadable', 'null bytes for $uri');
      }
      return bytes;
    } on MissingPluginException {
      throw IntentChannelException('MissingPluginException',
          'native intents channel unavailable');
    } on PlatformException catch (e) {
      throw IntentChannelException(e.code, e.message);
    }
  }

  /// Пробное чтение для пометки recent-записи live/cache-only.
  static Future<bool> probeUriReadable(Uri uri) => _invokeBool('probeUriReadable', uri);

  /// Быстрый экспорт «В Downloads» — MediaStore Downloads, без разрешений.
  /// Возвращает фактический DISPLAY_NAME (MediaProvider сам разрешает коллизию).
  /// MissingPluginException (тест-среда/десктоп) → ExportSaveException.
  static Future<String> saveToDownloads(
      {required String fileName,
      required String mime,
      required Uint8List bytes}) async {
    try {
      final name = await _channel.invokeMethod<String>('saveToDownloads',
          <String, Object>{'fileName': fileName, 'mime': mime, 'bytes': bytes});
      return name ?? fileName;
    } on MissingPluginException {
      throw IntentChannelException('MissingPluginException',
          'native intents channel unavailable');
    } on PlatformException catch (e) {
      throw IntentChannelException(e.code, e.message);
    }
  }

  static Future<bool> _invokeBool(String method, Uri uri) async {
    try {
      final ok = await _channel.invokeMethod<bool>(
          method, <String, Object>{'uri': uri.toString()});
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      throw IntentChannelException(e.code, e.message);
    }
  }
}

class IntentChannelException implements Exception {
  const IntentChannelException(this.code, [this.message]);

  /// 'too_large' | 'unreadable' | 'intent_error' | MissingPluginException
  final String code;
  final String? message;

  @override
  String toString() =>
      'IntentChannelException($code${message == null ? '' : ': $message'})';
}
