import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mdview/core/utils/app_snack.dart';

void main() {
  testWidgets('AppSnack: плашка автоскрывается через 5 секунд', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => AppSnack.show(context, 'Сохранено: x.pdf'),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('go'));
    await tester.pump(); // show
    expect(find.text('Сохранено: x.pdf'), findsOneWidget);

    // на 4,9 с ещё висит, на 5,0+ гаснет
    await tester.pump(const Duration(milliseconds: 4900));
    expect(find.text('Сохранено: x.pdf'), findsOneWidget);
    await tester.pump(AppSnack.duration + const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Сохранено: x.pdf'), findsNothing);
  });

  testWidgets('AppSnack: новая плашка вытесняет предыдущую', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: Column(
              children: [
                ElevatedButton(
                  onPressed: () => AppSnack.show(context, 'первая'),
                  child: const Text('a'),
                ),
                ElevatedButton(
                  onPressed: () => AppSnack.show(context, 'вторая'),
                  child: const Text('b'),
                ),
              ],
            ),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('a'));
    await tester.pump();
    expect(find.text('первая'), findsOneWidget);

    await tester.tap(find.text('b'));
    await tester.pump();
    expect(find.text('вторая'), findsOneWidget);
    expect(find.text('первая'), findsNothing);
  });
}
