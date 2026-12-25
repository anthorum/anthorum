import 'package:anthorum/widgets/ds/ds.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late bool unsaved;

  Future<void> open(
    WidgetTester tester, {
    Future<bool> Function()? save,
  }) async {
    unsaved = true;
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: Text('first'))),
    );
    tester
        .state<NavigatorState>(find.byType(Navigator))
        .push(
          MaterialPageRoute<bool>(
            builder: (_) => UnsavedGuard(
              unsaved: () => unsaved,
              save: save,
              child: Scaffold(appBar: AppBar(title: const Text('form'))),
            ),
          ),
        );
    await tester.pumpAndSettle();
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  testWidgets('nothing unsaved: Back closes', (tester) async {
    await open(tester);
    unsaved = false;
    await back(tester);
    expect(find.text('form'), findsNothing);
  });

  testWidgets('unsaved: Back and the arrow ask, Keep editing stays', (
    tester,
  ) async {
    await open(tester);
    await back(tester);
    expect(find.text('Discard your changes?'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(find.text('form'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.text('form'), findsNothing);
    expect(find.text('first'), findsOneWidget);
  });

  testWidgets('it saves first and asks only when that fails', (tester) async {
    await open(tester, save: () async => true);
    await back(tester);
    expect(find.text('form'), findsNothing);

    await open(tester, save: () async => false);
    await back(tester);
    expect(find.text('Discard your changes?'), findsOneWidget);
  });

  testWidgets('a save that throws asks too, even with an Error', (
    tester,
  ) async {
    await open(tester, save: () async => throw StateError('x'));
    await back(tester);
    expect(find.text('Discard your changes?'), findsOneWidget);
  });
}
