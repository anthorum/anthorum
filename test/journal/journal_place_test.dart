// The Journal: the first main place, with today's live page on top and the
// older days under it, and everything that still leads there by its old number
// or name (design review, finding 5).
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/knowledge_screen.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum/month_calendar.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum/widgets/journal_feed.dart';
import 'package:anthorum/widgets/primary_nav.dart';
import 'package:anthorum/widgets/virtual_plain_editor.dart';
import 'package:anthorum/widgets/compact_date_title.dart';

import '../support/journal_vault.dart';
import '../support/main_places.dart';

final _editor = find.byKey(const Key('rich-journal-editor'));

Finder _title(DateTime day) =>
    find.byKey(ValueKey('journal-day-${isoDay(day)}'));
Finder _arrow(DateTime day) =>
    find.byKey(ValueKey('journal-arrow-${isoDay(day)}'));

/// The Journal over [older] days, each "Entry N", and today's text.
Future<(dynamic, MemoryVaultStorage)> _journal(
  WidgetTester tester, {
  Size size = const Size(360, 800),
  int older = 30,
  String? today,
}) => openJournal(
  tester,
  size: size,
  days: {
    0: ?today,
    for (var i = 1; i <= older; i++) i: 'Entry $i\n\nMore of day $i\n',
  },
);

ScrollPosition _scroll(WidgetTester tester) => Scrollable.of(
  tester.element(find.byType(JournalFeed, skipOffstage: false)),
).position;

void main() {
  group('old place numbers', () {
    for (final (old, place, name) in [
      (0, kJournalPlace, 'Today'),
      (1, kJournalPlace, 'Journal'),
      (2, kLibraryPlace, 'Library'),
      (3, kSearchPlace, 'Search'),
      (4, kMorePlace, 'More'),
      (-1, kJournalPlace, 'an unknown number'),
      (9, kJournalPlace, 'a later number'),
    ]) {
      test('$old ($name) leads to $place', () => expect(placeOf(old), place));
    }
  });

  testWidgets('today is first: heading, live editor, hint, then older days', (
    tester,
  ) async {
    final (home, _) = await _journal(tester);
    expect(home.workspace.note, dayPath(daysAgo(0)));
    expect(
      find.text('Today · ${compactHumanDate(daysAgo(0))}'),
      findsOneWidget,
    );
    expect(find.widgetWithText(AppBar, 'Journal'), findsOneWidget);
    expect(find.text('Write something…'), findsOneWidget);
    expect(_editor, findsOneWidget);
    for (final tip in ['Choose journal date', 'Read or edit']) {
      expect(
        find.descendant(of: find.byType(AppBar), matching: find.byTooltip(tip)),
        findsOneWidget,
      );
    }
    expect(find.text('Entry 1'), findsOneWidget);
    double top(int i) => tester.getTopLeft(_title(daysAgo(i))).dy;
    expect(tester.getBottomLeft(_editor).dy, lessThanOrEqualTo(top(1)));
    expect(top(1), lessThan(top(2)));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the Journal heading has the capture button', (tester) async {
    final (home, _) = await _journal(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(JournalHeading),
        matching: find.byTooltip('Add a line with the time'),
      ),
    );
    await tester.pumpAndSettle();
    expect(home.richController.text, matches(r'• \d{2}:\d{2} \n$'));
    expect(tester.widget<TextField>(_editor).focusNode!.hasFocus, isTrue);
    expect(find.byType(JournalFeed), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the month behind the date shows all seven days on a phone', (
    tester,
  ) async {
    await _journal(tester, older: 1);
    await tester.tap(find.byTooltip('Choose journal date'));
    await tester.pumpAndSettle();
    final sideways = tester
        .stateList<ScrollableState>(
          find.descendant(
            of: find.byType(MonthCalendar),
            matching: find.byType(Scrollable),
          ),
        )
        .singleWhere((s) => s.position.axis == Axis.horizontal);
    expect(sideways.position.maxScrollExtent, 0);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(MonthCalendar), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an arrow opens a day in place, its title opens the page', (
    tester,
  ) async {
    final (home, _) = await _journal(tester);
    expect(find.byType(AnthorumReadView), findsNothing);
    await tester.tap(_arrow(daysAgo(2)));
    await tester.pumpAndSettle();
    expect(find.byType(AnthorumReadView), findsOneWidget);
    expect(home.workspace.note, dayPath(daysAgo(0)));

    await tester.tap(find.text(compactHumanDate(daysAgo(1))));
    await tester.pumpAndSettle();
    expect(home.workspace.note, dayPath(daysAgo(1)));
    expect(find.byType(JournalFeed), findsNothing);
    expect(find.byType(CompactDateTitle), findsOneWidget);

    // Back: the Journal as it was left, today on top.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(home.workspace.note, dayPath(daysAgo(0)));
    expect(find.byType(JournalFeed), findsOneWidget);
    expect(find.byType(AnthorumReadView), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  // Nor does the count of questions read each day of a big vault.
  testWidgets('older days load as the Journal scrolls', (tester) async {
    final (_, storage) = await _journal(tester, older: 1100);
    final before = storage.dailyReads.length;
    expect(before, lessThan(40));
    for (var i = 0; i < 6; i++) {
      await tester.drag(
        find.ancestor(
          of: find.byType(JournalFeed),
          matching: find.byType(CustomScrollView),
        ),
        const Offset(0, -500),
      );
      await tester.pumpAndSettle();
    }
    expect(storage.dailyReads.length, greaterThan(before));
    expect(storage.dailyReads.length, lessThan(200));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('typing keeps the page and the focus while older days load', (
    tester,
  ) async {
    final (home, storage) = await _journal(
      tester,
      today: [for (var i = 0; i < 6; i++) 'Line $i'].join('\n\n'),
    );
    await tester.tap(_editor);
    await tester.pumpAndSettle();
    _scroll(tester).jumpTo(60);
    await tester.pumpAndSettle();
    expect(_scroll(tester).pixels, 60);

    // The index lands while typing, and the reads behind it take their time.
    final gate = Completer<void>();
    storage.readGate = gate.future;
    storage.dailyReads.clear();
    final VaultIndex index = home.workspace.index;
    home.workspace.index = VaultIndex(
      notesByPath: {
        for (final note in index.notes)
          note.path: note.copyWith(contentHash: 'new'),
      },
      backlinksByTarget: const {},
    );
    home.workspace.notifyListeners();
    await tester.pump();
    expect(storage.dailyReads, isNotEmpty);
    // A letter typed in the middle, where the page is not scrolled to.
    final field = tester.widget<TextField>(_editor);
    final typed = field.controller!.text.replaceFirst('Line 4', 'Line 4x');
    final caret = typed.indexOf('Line 4x') + 7;
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: typed,
        selection: TextSelection.collapsed(offset: caret),
      ),
    );
    await tester.pump();
    gate.complete();
    await tester.pumpAndSettle();
    expect(_scroll(tester).pixels, 60);
    expect(field.focusNode!.hasFocus, isTrue);
    expect(home.richController.text, contains('Line 4x'));
    expect(home.richController.selection.baseOffset, caret);
    await tester.pumpWidget(const SizedBox());
  });

  for (final place in ['Library', 'Search']) {
    testWidgets('text typed on the Journal is saved on the way to $place', (
      tester,
    ) async {
      final (_, storage) = await _journal(tester);
      await tester.enterText(_editor, 'Kept words');
      await tester.pump();
      await tester.tap(mainPlace(place));
      await tester.pumpAndSettle();
      expect(
        await storage.readText(dayPath(daysAgo(0))),
        contains('Kept words'),
      );
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
    'a path from a notification opens its page, back is the Journal',
    (tester) async {
      final (home, _) = await _journal(tester);
      // The same opener the task scheduler gets for a tapped notification.
      tester
          .widget<JournalFeed>(find.byType(JournalFeed))
          .onOpenPath('notes/plan.typ');
      await tester.pumpAndSettle();
      expect(home.workspace.note, 'notes/plan.typ');
      expect(find.byType(JournalFeed), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(JournalFeed), findsOneWidget);
      expect(home.workspace.note, dayPath(daysAgo(0)));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('back from a linked page is the page with the link', (
    tester,
  ) async {
    final (home, storage) = await _journal(tester);
    await storage.writeText('notes/next.typ', '= Next\n');
    tester
        .widget<JournalFeed>(find.byType(JournalFeed))
        .onOpenPath('notes/plan.typ');
    await tester.pumpAndSettle();
    unawaited(
      home.openReferenceForTesting('#tylog.ref-note("next")[Next]')
          as Future<void>,
    );
    await tester.pumpAndSettle();
    expect(home.workspace.note, 'notes/next.typ');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(home.workspace.note, 'notes/plan.typ');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(JournalFeed), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a tapped tag shows the pages with it', (tester) async {
    final (home, _) = await _journal(tester);
    unawaited(
      home.openReferenceForTesting('#tylog.tag("garden")') as Future<void>,
    );
    await tester.pumpAndSettle();
    expect(find.text('#garden'), findsWidgets);
    expect(find.text('Edit Typst block'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a link to today on the Journal stays on the Journal', (
    tester,
  ) async {
    final (home, _) = await _journal(tester);
    tester
        .widget<JournalFeed>(find.byType(JournalFeed))
        .onOpenPath(dayPath(daysAgo(0)));
    await tester.pumpAndSettle();
    expect(home.workspace.note, dayPath(daysAgo(0)));
    expect(home.primaryDestination, kJournalPlace);
    expect(find.byType(JournalFeed), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final (name, share, tap) in [
    ('the Record launcher shortcut', {'action': 'record'}, null),
    ('a shared text added to today', {'text': 'Shared words'}, 'Add to today'),
  ]) {
    testWidgets('$name lands on the Journal', (tester) async {
      const channel = MethodChannel('org.anthorum.app/share');
      final messenger = tester.binding.defaultBinaryMessenger;
      final (home, _) = await _journal(tester);
      await tester.tap(mainPlace('Library'));
      await tester.pumpAndSettle();
      expect(home.primaryDestination, kLibraryPlace);
      var pending = true;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (!pending) return null;
        pending = false;
        return share;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      unawaited(
        messenger.handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('shareAvailable'),
          ),
          (_) {},
        ),
      );
      Future<void> settle() async {
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      await settle();
      if (tap != null) {
        await tester.tap(find.text(tap));
        await settle();
        expect(home.richController.text, contains('Shared words'));
      }
      expect(home.primaryDestination, kJournalPlace);
      expect(home.workspace.note, dayPath(daysAgo(0)));
      expect(find.byType(JournalFeed, skipOffstage: false), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
    'Command K or Ctrl K opens Search from the Journal',
    (tester) async {
      final (home, _) = await _journal(tester);
      final key = defaultTargetPlatform == TargetPlatform.macOS
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(key);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(key);
      await tester.pumpAndSettle();
      expect(home.primaryDestination, kSearchPlace);
      expect(find.byType(KnowledgeScreen), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.android,
    }),
  );

  for (final (name, today) in [
    ('a short', 'Short page'),
    (
      'a long',
      [for (var i = 0; i < 4000; i++) 'Plain line number $i'].join('\n'),
    ),
  ]) {
    testWidgets('on a wide window $name today keeps the reading width', (
      tester,
    ) async {
      await _journal(tester, size: const Size(1440, 900), today: today);
      final editor = name == 'a long'
          ? find.byType(VirtualPlainEditor)
          : _editor;
      expect(editor, findsOneWidget);
      expect(tester.getSize(editor).width, lessThanOrEqualTo(820));
      final heading = tester.getRect(find.byType(JournalHeading));
      expect(heading.width, lessThanOrEqualTo(820));
      if (name == 'a short') {
        final row = tester.getRect(_title(daysAgo(1)));
        expect(row.width, lessThanOrEqualTo(820));
        expect(row.left, heading.left);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
