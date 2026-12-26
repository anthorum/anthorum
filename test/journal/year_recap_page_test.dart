import 'dart:async';
import 'dart:typed_data';

import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum/widgets/year_recap_page.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/year_recap.dart';

YearRecap _recap({
  Map<DateTime, int> days = const {},
  int tasksDone = 0,
  int longPages = 0,
}) => YearRecap(
  year: 2026,
  wordsByDay: days,
  words: days.values.fold(0, (sum, n) => sum + n),
  notes: days.length,
  tasksDone: tasksDone,
  people: 0,
  articles: 0,
  pictures: 0,
  recordings: 0,
  longPages: longPages,
);

void main() {
  Future<void> pump(
    WidgetTester tester,
    YearCounter count, {
    PictureSharer? share,
  }) async {
    tester.view.physicalSize = const Size(360, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(Brightness.light),
        home: YearRecapPage(
          year: 2026,
          today: DateTime(2026, 12, 24),
          count: count,
          share: share ?? (_, _, _) async => true,
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('says how far the count is, then shows it', (tester) async {
    final done = Completer<void>();
    late void Function(int, int) progress;
    await pump(tester, (onProgress) async {
      progress = onProgress;
      await done.future;
      return demoYear();
    });
    progress(16, 402);
    await tester.pump();
    expect(find.text('Counting your year: 16 of 402 pages'), findsOneWidget);
    done.complete();
    await tester.pumpAndSettle();
    expect(find.text('words written'), findsNWidgets(2));
  });

  testWidgets('shares only on a tap, as a picture of 1080 x 1350', (
    tester,
  ) async {
    final shared = <(Uint8List, String)>[];
    Rect? from;
    await pump(
      tester,
      (_) async => demoYear(),
      share: (png, name, origin) async {
        from = origin;
        shared.add((png, name));
        return true;
      },
    );
    await tester.pumpAndSettle();
    expect(shared, isEmpty);
    final button = tester.getRect(find.byType(FilledButton));
    await tester.runAsync(() async {
      await tester.tap(find.text('Share this picture'));
      while (shared.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pumpAndSettle();
    final (png, name) = shared.single;
    expect(name, 'my-2026-in-anthorum.png');
    expect(from, button, reason: 'an iPad points the share sheet at it');
    final image = await tester.runAsync(() => decodeImageFromList(png));
    expect((image!.width, image.height), (1080, 1350));
  });

  testWidgets('a few days are a start', (tester) async {
    await pump(
      tester,
      (_) async => (
        recap: _recap(days: {DateTime.utc(2026, 12, 24): 1}, longPages: 1),
        usage: const UsageCount(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('My start in 2026'), findsOneWidget);
    expect(find.text('Longest run: 1 day in a row'), findsOneWidget);
    expect(find.text('scrolled'), findsNothing);
    expect(
      find.textContaining('1 page with more than 10,000 words is left out'),
      findsOneWidget,
    );
  });

  testWidgets('ticked tasks without a written word still make a recap', (
    tester,
  ) async {
    await pump(
      tester,
      (_) async => (recap: _recap(tasksDone: 1), usage: const UsageCount()),
    );
    await tester.pumpAndSettle();
    expect(find.text('task done'), findsNWidgets(2));
    expect(find.text('words written'), findsNothing);
  });

  testWidgets('an empty year says so', (tester) async {
    await pump(
      tester,
      (_) async => (recap: _recap(), usage: const UsageCount()),
    );
    await tester.pumpAndSettle();
    expect(find.text('Nothing from 2026 yet'), findsOneWidget);
    expect(find.text('Share this picture'), findsNothing);
  });

  testWidgets('a failed count can be tried again', (tester) async {
    var tries = 0;
    await pump(tester, (_) async {
      if (tries++ == 0) throw StateError('no index');
      return demoYear();
    });
    await tester.pumpAndSettle();
    expect(find.text('Could not count your year'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('words written'), findsNWidgets(2));
  });

  testWidgets('large text does not break the cards', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pump(tester, (_) async => demoYear());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
