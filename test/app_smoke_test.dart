import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mdview/app/app.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  testWidgets('smoke: приложение стартует, показывает home с кнопкой открытия',
      (tester) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    await tester.pumpWidget(const MdviewApp());
    await tester.pumpAndSettle();

    expect(find.text('mdview'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Открыть файл'), findsOneWidget);
    expect(
        find.text('или откройте .md из любого приложения через «Открыть в…»'),
        findsOneWidget);
  });
}
