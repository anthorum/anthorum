import 'dart:async';

import 'package:anthorum/widgets/ds/ds.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late BuildContext context;

  Future<void> pump(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (c) {
            context = c;
            return const Text('page');
          },
        ),
      ),
    ),
  );

  testWidgets('Back does not close it; the end of the work does', (
    tester,
  ) async {
    await pump(tester);
    final work = Completer<int>();
    late WorkProgress shown;
    final result = withProgress(context, 'Importing vault', (progress) {
      shown = progress;
      return work.future;
    });
    await tester.pump(const Duration(milliseconds: 300));
    shown.say('3 of 6 pages', done: 0.5);
    await tester.pump();
    expect(find.text('3 of 6 pages'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      0.5,
    );

    await tester.binding.handlePopRoute();
    await tester.tapAt(const Offset(5, 5));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Importing vault'), findsOneWidget);
    expect(find.text('page'), findsOneWidget);

    work.complete(7);
    expect(await result, 7);
    await tester.pumpAndSettle();
    expect(find.text('Importing vault'), findsNothing);
    expect(find.text('page'), findsOneWidget);
  });

  testWidgets('a failure closes it and reaches the caller', (tester) async {
    await pump(tester);
    final done = guarded(
      context,
      'import the vault',
      () => withProgress(context, 'Importing vault', (_) async {
        throw StateError('x');
      }),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(await done, isFalse);
    await tester.pumpAndSettle();
    expect(find.text('Importing vault'), findsNothing);
    expect(find.text('Could not import the vault.'), findsOneWidget);
  });

  testWidgets('it closes itself only, not a page opened over it', (
    tester,
  ) async {
    await pump(tester);
    final work = Completer<void>();
    final result = withProgress(context, 'Importing vault', (_) => work.future);
    await tester.pump(const Duration(milliseconds: 300));
    unawaited(
      showDialog<void>(
        context: context,
        builder: (_) => const AlertDialog(title: Text('A question')),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    work.complete();
    await result;
    await tester.pumpAndSettle();
    expect(find.text('Importing vault'), findsNothing);
    expect(find.text('A question'), findsOneWidget);
  });
}
