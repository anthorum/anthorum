import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/document_sheet.dart';
import 'package:anthorum/widgets/ds/app_sheet.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show DocumentChapter, DocumentInboxLine, TypstProject;

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// More -> Document (DV.4) against its FigCraft frame, with a made-up
/// dissertation: three chapters in the main file, one loose, two Inbox
/// lines from daily pages.
void main() {
  const project = TypstProject(
    root: 'projects/thesis',
    main: 'thesis/main.typ',
    name: 'Dissertation',
    style: 'apa',
    deadline: '2027-06-30',
  );
  const dir = 'projects/thesis/thesis/chapters';
  const chapters = [
    DocumentChapter(
      path: '$dir/01-introduction.typ',
      title: 'Introduction',
      words: 2140,
      included: true,
    ),
    DocumentChapter(
      path: '$dir/02-literature.typ',
      title: 'Literature review',
      words: 5310,
      included: true,
    ),
    DocumentChapter(
      path: '$dir/03-method.typ',
      title: 'Method',
      words: 1875,
      included: true,
    ),
    DocumentChapter(
      path: '$dir/04-findings.typ',
      title: 'Findings',
      words: 412,
      included: false,
    ),
  ];
  const inbox = [
    DocumentInboxLine(
      path: 'daily/2026/12/2026-12-15.typ',
      line: 4,
      text: 'Ask the supervisor about the cover page',
    ),
    DocumentInboxLine(
      path: 'daily/2026/12/2026-12-14.typ',
      line: 7,
      text: 'Read Baddeley for the method chapter',
    ),
  ];

  for (final brightness in Brightness.values) {
    testWidgets('document_sheet ${brightness.name} frame', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late BuildContext page;
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: Builder(
            builder: (context) {
              page = context;
              return const Scaffold();
            },
          ),
        ),
      );
      DocumentChoice? picked;
      unawaited(
        showAppSheet<DocumentChoice>(
          page,
          builder: (_) => const DocumentSheet(
            project: project,
            chapters: chapters,
            inbox: inbox,
            daysLeft: 197,
          ),
        ).then((value) => picked = value),
      );
      await tester.pumpAndSettle();
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/document_sheet_${brightness.name}.json',
                    ).readAsStringSync(),
                  )
                  as Map)
              .cast<String, Object?>();
      final result = compareScreen(
        tester,
        frameDigest(spec),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
      await tester.ensureVisible(find.text('Method'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Method'));
      await tester.pumpAndSettle();
      expect((picked as OpenDocumentPage).path, '$dir/03-method.typ');
    });
  }

  testWidgets('empty Inbox names the tag to use', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: DocumentSheet(
              project: project,
              chapters: [],
              inbox: [],
              inboxTag: 'thesis',
            ),
          ),
        ),
      ),
    );
    expect(find.text('No chapters yet'), findsOneWidget);
    expect(
      find.text('Tag a line on a daily page #thesis to collect it here'),
      findsOneWidget,
    );
    expect(find.text('Due 2027-06-30 · 0 words'), findsOneWidget);
  });

  test('word and day labels', () {
    expect(DocumentSheet.words(1), '1 word');
    expect(DocumentSheet.words(12430), '12,430 words');
    expect(DocumentSheet.days(0), 'due today');
    expect(DocumentSheet.days(-3), '3 days late');
  });
}
