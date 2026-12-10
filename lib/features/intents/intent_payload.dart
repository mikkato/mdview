import 'dart:convert';

/// Модель входящего VIEW/SEND-интента (JSON от MainActivity) — arch-app §3.1.
class IntentPayload {
  const IntentPayload({required this.uri, required this.action, this.mime});

  final Uri uri;
  final String action; // 'android.intent.action.VIEW' | 'android.intent.action.SEND'
  final String? mime; // null если нативный слой не смог разрешить тип

  bool get isSend => action == 'android.intent.action.SEND';

  static const String viewAction = 'android.intent.action.VIEW';
  static const String sendAction = 'android.intent.action.SEND';

  /// Парсинг контракта канала; null при битом JSON (не кидать — интент может быть чужим).
  static IntentPayload? tryParse(String? jsonSource) {
    if (jsonSource == null || jsonSource.isEmpty) return null;
    try {
      final Object? decoded = jsonDecode(jsonSource);
      if (decoded is! Map) return null;
      final Object? uriString = decoded['uri'];
      final Object? action = decoded['action'];
      if (uriString is! String || uriString.isEmpty) return null;
      if (action is! String || (action != viewAction && action != sendAction)) {
        return null;
      }
      final Object? mime = decoded['mime'];
      return IntentPayload(
        uri: Uri.parse(uriString),
        action: action,
        mime: mime is String ? mime : null,
      );
    } catch (_) {
      return null;
    }
  }
}
