import 'dart:async';

import 'package:anthorum/widgets/ds/ds.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<void> pump(
    WidgetTester tester,
    Future<String> Function() load, {
    Object? reloadOn,
  }) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: LoadView<String>(
          load: load,
          doing: 'open the report',
          reloadOn: reloadOn,
          builder: (_, value) => Text(value),
        ),
      ),
    ),
  );

  testWidgets('spins, then shows what it loaded, once', (tester) async {
    var loads = 0;
    final answer = Completer<String>();
    Future<String> load() {
      loads++;
      return answer.future;
    }

    await pump(tester, load);
    expect(find.byType(LoadingIndicator), findsOneWidget);
    answer.complete('report');
    await tester.pump();
    expect(find.text('report'), findsOneWidget);
    await pump(tester, load);
    expect(loads, 1);
  });

  testWidgets('an error stops the spinner and can be tried again', (
    tester,
  ) async {
    var broken = true;
    await pump(tester, () {
      // Before any await, too.
      if (broken) throw StateError('_debugLocked');
      return Future.value('report');
    });
    await tester.pump();
    expect(find.byType(LoadingIndicator), findsNothing);
    expect(find.text('Could not open the report'), findsOneWidget);
    expect(find.textContaining('_debugLocked'), findsNothing);
    broken = false;
    await tester.tap(find.text('Try again').last);
    await tester.pump();
    await tester.pump();
    expect(find.text('report'), findsOneWidget);
  });

  testWidgets('a late answer to an older question is dropped', (tester) async {
    final old = Completer<String>();
    await pump(tester, () => old.future, reloadOn: 'a');
    await pump(tester, () async => 'new', reloadOn: 'b');
    await tester.pump();
    old.complete('old');
    await tester.pump();
    expect(find.text('new'), findsOneWidget);
  });
}
