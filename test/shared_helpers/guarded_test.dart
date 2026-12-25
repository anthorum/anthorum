import 'dart:async';
import 'dart:io';

import 'package:anthorum/diagnostics/app_log.dart';
import 'package:anthorum/widgets/ds/ds.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Log extends AppLog {
  _Log() : super(File('unused'));
  final rows = <(String, Object)>[];

  @override
  Future<void> record(String source, Object error, StackTrace? stack) async =>
      rows.add((source, error));
}

void main() {
  late BuildContext context;
  late _Log log;

  setUp(() => AppLog.instance = log = _Log());
  tearDown(() => AppLog.instance = null);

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

  testWidgets('success says nothing', (tester) async {
    await pump(tester);
    expect(await guarded(context, 'save the note', () => true), isTrue);
    expect(await guarded(context, 'save the note', () async => null), isTrue);
    await tester.pump();
    expect(find.byType(SnackBar), findsNothing);
    expect(log.rows, isEmpty);
  });

  testWidgets('a failure is said in words, logged, and has the raw text '
      'behind Details', (tester) async {
    await pump(tester);
    final done = await guarded(
      context,
      'save the note',
      () => throw StateError('_debugLocked'),
    );
    expect(done, isFalse);
    await tester.pumpAndSettle();
    expect(find.text('Could not save the note.'), findsOneWidget);
    expect(find.textContaining('_debugLocked'), findsNothing);
    expect(log.rows.single.$1, 'save the note');

    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();
    expect(find.textContaining('_debugLocked'), findsOneWidget);
  });

  testWidgets('false from a writer counts as failed', (tester) async {
    await pump(tester);
    expect(await guarded(context, 'add the task', () async => false), isFalse);
    await tester.pump();
    expect(find.text('Could not add the task.'), findsOneWidget);
  });

  testWidgets('Try again runs again', (tester) async {
    await pump(tester);
    var again = 0;
    await guarded(
      context,
      'save the note',
      () => throw const SocketException('x'),
      retry: () => again++,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Try again'));
    expect(again, 1);
  });

  testWidgets('a failure after the page closed is still said', (tester) async {
    await pump(tester);
    late BuildContext second;
    final work = Completer<void>();
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: Builder(
              builder: (c) {
                second = c;
                return const Text('second');
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final done = guarded(second, 'save the note', () => work.future);
    Navigator.of(second).pop();
    await tester.pumpAndSettle();
    work.completeError(StateError('late'));
    expect(await done, isFalse);
    await tester.pumpAndSettle();
    expect(find.text('Could not save the note.'), findsOneWidget);
    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();
    expect(find.textContaining('late'), findsOneWidget);
  });
}
