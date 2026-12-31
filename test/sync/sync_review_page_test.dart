import 'dart:async';

import 'package:anthorum/sync_review.dart';
import 'package:anthorum/widgets/settings/sync_review_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

SyncReviewItem _item(
  String path,
  SyncReviewAction action, {
  bool here = false,
  String? from,
}) => SyncReviewItem(path: path, action: action, here: here, from: from);

final _deletions = [
  _item('notes/new.typ', SyncReviewAction.add),
  _item('notes/soil.typ', SyncReviewAction.delete),
  _item('notes/seeds.typ', SyncReviewAction.delete),
  _item('notes/shed.typ', SyncReviewAction.delete, here: true),
  _item('notes/b.typ', SyncReviewAction.move, from: 'notes/a.typ'),
];

final _harmless = [_item('notes/new.typ', SyncReviewAction.change, here: true)];

/// Opens the page over a first one, so that its result can be read.
Future<List<Object?>> _open(
  WidgetTester tester, {
  required List<SyncReviewItem> items,
  required Future<bool> Function(SyncReviewAnswer) onAnswer,
  Size size = const Size(360, 800),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final results = <Object?>[];
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async => results.add(
              await Navigator.push<bool>(
                context,
                MaterialPageRoute(
                  builder: (_) => SyncReviewPage(
                    review: SyncReview(
                      remote: null,
                      at: DateTime.utc(2026),
                      items: items,
                    ),
                    remoteName: 'Nextcloud',
                    titleOf: (path) => path.split('/').last,
                    onAnswer: onAnswer,
                  ),
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return results;
}

void main() {
  testWidgets('says what would happen, deletions first', (tester) async {
    await _open(tester, items: _deletions, onAnswer: (_) async => true);

    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(
      top('2 files would be deleted on Nextcloud'),
      lessThan(top('1 file would be deleted on this device')),
    );
    expect(
      top('1 file would be deleted on this device'),
      lessThan(top('1 file would be added on Nextcloud')),
    );
    expect(find.text('1 file would be moved on Nextcloud'), findsOneWidget);
    expect(find.text('Nothing in this list has happened yet.'), findsOneWidget);
    expect(top('soil.typ'), lessThan(top('new.typ')));
    expect(find.text('Sync now'), findsNothing);
  });

  testWidgets('a moved file shows where it was', (tester) async {
    await _open(
      tester,
      items: [
        _item('notes/b.typ', SyncReviewAction.move, from: 'notes/a.typ'),
      ],
      onAnswer: (_) async => true,
    );
    expect(find.text('Moved · Nextcloud · was notes/a.typ'), findsOneWidget);
  });

  for (final (label, answer) in [
    ('Keep the 3 files', SyncReviewAnswer.keepDeleted),
    ('Delete 3 files', SyncReviewAnswer.sync),
  ]) {
    testWidgets('$label answers and closes with true', (tester) async {
      final answers = <SyncReviewAnswer>[];
      final results = await _open(
        tester,
        items: _deletions,
        onAnswer: (answer) async {
          answers.add(answer);
          return true;
        },
      );
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(answers, [answer]);
      expect(results, [true]);
    });
  }

  testWidgets('one deleted file is said as one', (tester) async {
    await _open(
      tester,
      items: [_item('notes/a.typ', SyncReviewAction.delete)],
      onAnswer: (_) async => true,
    );
    expect(find.text('Keep the 1 file'), findsOneWidget);
    expect(find.text('Delete 1 file'), findsOneWidget);
  });

  testWidgets('a changed list is said and closes with false', (tester) async {
    final results = await _open(
      tester,
      items: _harmless,
      onAnswer: (_) async => false,
    );
    await tester.tap(find.text('Sync now'));
    await tester.pumpAndSettle();
    expect(find.text('The list has changed. Look again.'), findsOneWidget);
    expect(results, [false]);
  });

  testWidgets('a second tap does nothing while it runs', (tester) async {
    final done = Completer<bool>();
    var calls = 0;
    final results = await _open(
      tester,
      items: _harmless,
      onAnswer: (_) {
        calls++;
        return done.future;
      },
    );
    await tester.tap(find.text('Sync now'));
    await tester.pump();
    await tester.tap(find.text('Sync now'));
    await tester.tap(find.text('Decide later'));
    await tester.pump();
    expect(calls, 1);
    expect(results, isEmpty);
    done.complete(true);
    await tester.pumpAndSettle();
    expect(results, [true]);
  });

  testWidgets('a failure is said and the page stays', (tester) async {
    final results = await _open(
      tester,
      items: _harmless,
      onAnswer: (_) async => throw StateError('disk'),
    );
    await tester.tap(find.text('Sync now'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not answer the sync'), findsOneWidget);
    expect(find.text('Check this sync'), findsOneWidget);
    expect(results, isEmpty);
  });

  testWidgets('Decide later closes without an answer', (tester) async {
    var calls = 0;
    final results = await _open(
      tester,
      items: _deletions,
      onAnswer: (_) async {
        calls++;
        return true;
      },
    );
    await tester.tap(find.text('Decide later'));
    await tester.pumpAndSettle();
    expect(calls, 0);
    expect(results, [null]);
  });

  for (final (name, size, scale) in [
    ('a small phone with large text', const Size(360, 800), 2.0),
    ('a wide window', const Size(1280, 800), 1.0),
    ('a wide window with large text', const Size(1280, 800), 2.0),
  ]) {
    testWidgets('fits $name', (tester) async {
      await _open(
        tester,
        items: _deletions,
        onAnswer: (_) async => true,
        size: size,
        textScale: scale,
      );
      expect(tester.takeException(), isNull);
      for (final label in [
        'Keep the 3 files',
        'Delete 3 files',
        'Decide later',
      ]) {
        expect(find.text(label).hitTestable(), findsOneWidget);
      }
    });
  }
}
