import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/app_icons.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/models.dart';
import 'package:anthorum/widgets/date_format.dart';
import 'package:anthorum/widgets/work_surface.dart';

void main() {
  test('compact dates use locale names and include only past/future years', () {
    final day = DateTime(2026, 10, 5);
    expect(compactHumanDate(day, now: day, locale: 'en'), 'Mon 5 Oct');
    expect(
      compactHumanDate(day, now: DateTime(2027), locale: 'en'),
      // Another year drops the weekday: the app-bar slot is ~85 dp and
      // 'Mon 5 Oct 2026' was scaled down to an unreadable size.
      '5 Oct 2026',
    );
    expect(compactHumanDate(day, now: day, locale: 'de'), 'Mo. 5 Okt.');
    expect(compactHumanDate(day, now: day, locale: 'unsupported'), 'Mon 5 Oct');
  });

  testWidgets(
    'date title fits alongside day navigation and app actions at 1.3',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 780));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      for (final year in [DateTime.now().year, DateTime.now().year - 1]) {
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.3)),
              child: child!,
            ),
            home: Scaffold(
              appBar: AppBar(
                title: Row(
                  children: [
                    IconButton(
                      onPressed: () {},
                      icon: const Icon(Icons.chevron_left),
                    ),
                    Flexible(
                      child: CompactDateTitle(
                        day: DateTime(year, 10, 5),
                        dirty: true,
                      ),
                    ),
                    IconButton(
                      onPressed: () {},
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
                actions: [
                  for (var i = 0; i < 3; i++)
                    IconButton(
                      onPressed: () {},
                      icon: const Icon(AppIcons.overflow),
                    ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final title = find.descendant(
          of: find.byType(CompactDateTitle),
          matching: find.byType(Text),
        );
        expect(
          tester.widget<Text>(title).overflow,
          isNot(TextOverflow.ellipsis),
        );
        expect(
          tester.widget<FittedBox>(find.byType(FittedBox).first).fit,
          BoxFit.scaleDown,
        );
      }
    },
  );

  testWidgets(
    'screenshots grid keeps readable titles and one filter row at 360dp / 1.3',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 780));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final notes = [
        const NoteRef(
          id: 'one',
          path: 'screenshots/one.typ',
          title: 'Screenshot_20261005.png',
          kind: 'screenshot',
          outgoingLinks: [],
          screenshotDescription: 'Useful Flutter layout. More details here.',
          properties: {
            'captured_at': '2026-10-05T09:07:00',
            'source_app': 'Browser',
          },
        ),
        const NoteRef(
          id: 'two',
          path: 'screenshots/two.typ',
          title: 'capture.JPG',
          kind: 'screenshot',
          outgoingLinks: [],
          properties: {
            'captured_at': '2026-10-05T10:08:00',
            'source_app': 'Browser',
          },
        ),
        const NoteRef(
          id: 'three',
          path: 'screenshots/three.typ',
          title: 'My chosen title',
          kind: 'screenshot',
          outgoingLinks: [],
          properties: {'source_app': 'Browser'},
        ),
      ];
      final opened = <String>[];
      final deleted = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: Scaffold(
            body: WorkSurface(
              child: LibraryView(
                initialTab: 2,
                index: VaultIndex(
                  notesByPath: {for (final note in notes) note.path: note},
                  backlinksByTarget: const {},
                ),
                calendar: const [],
                dayMarks: (daily: <String>{}, refs: <String>{}),
                progressByPath: const {},
                onOpenPath: opened.add,
                onOpenDay: (_) {},
                onSetTaskStatus: (_, _) async {},
                onSetReadStatus: (_, _) async {},
                onSetRelevance: (_, _) async {},
                onCreateNote: (_) {},
                onCreateEntity: () {},
                onImportMarkdownArticles: () async {},
                onReadPath: opened.add,
                onDeleteArticle: (note) async => deleted.add(note.path),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(Card), findsWidgets);
      expect(find.text('Screenshot_20261005.png'), findsNothing);
      expect(find.text('Useful Flutter layout.'), findsOneWidget);
      expect(find.text('Screenshot'), findsNothing);
      expect(find.text('10:08 · Browser'), findsOneWidget);
      final title = find.text('Useful Flutter layout.');
      expect(tester.getSize(title).width, greaterThan(120));
      final text = tester.widget<Text>(title);
      expect(text.maxLines, 2);
      expect(text.overflow, TextOverflow.ellipsis);
      final paragraph = tester.renderObject<RenderParagraph>(title);
      final boxes = paragraph.getBoxesForSelection(
        const TextSelection(baseOffset: 0, extentOffset: 6),
      );
      expect(
        boxes.map((box) => box.top).toSet().length,
        1,
        reason: 'Useful must fit on one line',
      );
      final filters = find.byKey(const Key('list-chips'));
      final chipFinder = find.descendant(
        of: filters,
        matching: find.byType(ChoiceChip),
      );
      final tops = chipFinder
          .evaluate()
          .map((e) => tester.getTopLeft(find.byWidget(e.widget)).dy)
          .toSet();
      expect(tops.length, 1);
      await tester.drag(filters, const Offset(-1000, 0));
      await tester.pumpAndSettle();
      // A relevance nothing has empties the list; removing it brings it back.
      await tester.tap(find.byKey(const Key('list-display')));
      await tester.pumpAndSettle();
      for (final step in ['Add filter', 'Relevance', 'is any of', 'High']) {
        final target = find.text(step).last;
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('Done').last);
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byType(BottomSheet))).pop();
      await tester.pumpAndSettle();
      expect(find.text('Nothing matches'), findsOneWidget);
      await tester.ensureVisible(find.byTooltip('Remove').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Remove').first);
      await tester.pumpAndSettle();
      await tester.tap(title);
      expect(opened, [notes.first.path]);
      await tester.longPress(title);
      await tester.pumpAndSettle();
      expect(find.text('Delete screenshot…'), findsOneWidget);
      await tester.ensureVisible(find.text('Delete screenshot…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete screenshot…'));
      await tester.pumpAndSettle();
      expect(deleted, [notes.first.path]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('another year\'s day title stays readable in a narrow app bar', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 64,
            height: 56,
            child: DefaultTextStyle(
              style: const TextStyle(fontSize: 22, height: 1.2),
              child: CompactDateTitle(day: DateTime(2023, 3, 29)),
            ),
          ),
        ),
      ),
    );
    final text = find.byType(Text);
    final scale = tester.getRect(text).height / tester.getSize(text).height;
    // The test font draws square glyphs (1 em each), so this reads low; one
    // line was 0.26 here (unreadable on the P30), two lines 0.48.
    expect(scale, greaterThan(0.45));
  });

  test('timestamps read as today/other day with minutes', () {
    final now = DateTime(2026, 10, 21, 12);
    expect(
      shortStamp('2026-10-21T03:01:34.160019+01:00', now: now),
      'today ${DateTime.parse('2026-10-21T03:01:34.160019+01:00').toLocal().toString().substring(11, 16)}',
    );
    expect(shortStamp('2026-10-08T09:05:00', now: now), '8 Oct 09:05');
    expect(shortStamp('not a date', now: now), 'not a date');
  });
}
