import 'package:flutter_test/flutter_test.dart';
import 'package:mdview/features/intents/intent_payload.dart';

void main() {
  group('IntentPayload.tryParse — контракт канала §2.2', () {
    test('полный VIEW-payload', () {
      final p = IntentPayload.tryParse(
          '{"uri":"content://com.provider/docs/a.md","mime":"text/markdown","action":"android.intent.action.VIEW"}');
      expect(p, isNotNull);
      expect(p!.uri.toString(), 'content://com.provider/docs/a.md');
      expect(p.mime, 'text/markdown');
      expect(p.isSend, isFalse);
    });

    test('SEND без mime (JSONObject.NULL)', () {
      final p = IntentPayload.tryParse(
          '{"uri":"file:///sdcard/x.markdown","mime":null,"action":"android.intent.action.SEND"}');
      expect(p, isNotNull);
      expect(p!.isSend, isTrue);
      expect(p.mime, isNull);
    });

    test('null/пустой вход → null', () {
      expect(IntentPayload.tryParse(null), isNull);
      expect(IntentPayload.tryParse(''), isNull);
    });

    test('битый JSON → null (не кидает — интент может быть чужим)', () {
      expect(IntentPayload.tryParse('{not json'), isNull);
      expect(IntentPayload.tryParse('[1,2,3]'), isNull);
      expect(IntentPayload.tryParse('"string"'), isNull);
    });

    test('нет uri → null', () {
      expect(
          IntentPayload.tryParse(
              '{"mime":"text/plain","action":"android.intent.action.VIEW"}'),
          isNull);
      expect(
          IntentPayload.tryParse(
              '{"uri":"","action":"android.intent.action.VIEW"}'),
          isNull);
    });

    test('чужое action (не VIEW/SEND) → null', () {
      expect(
          IntentPayload.tryParse(
              '{"uri":"content://a/b","action":"android.intent.action.EDIT"}'),
          isNull);
      expect(
          IntentPayload.tryParse(
              '{"uri":"content://a/b","action":"MAIN"}'),
          isNull);
      expect(
          IntentPayload.tryParse(
              '{"uri":"content://a/b","action":42}'),
          isNull);
    });

    test('mime не-строка трактуется как null, payload валиден', () {
      final p = IntentPayload.tryParse(
          '{"uri":"content://a/b.md","mime":123,"action":"android.intent.action.VIEW"}');
      expect(p, isNotNull);
      expect(p!.mime, isNull);
    });
  });
}
