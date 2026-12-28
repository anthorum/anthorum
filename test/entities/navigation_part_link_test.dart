import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/pdf/pdf_reader_screen.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_core/anthorum_core.dart' show LocalVaultStorage;
import 'package:typst_flutter/typst_flutter.dart' show TypstDocumentViewer;

import '../fixtures/typst_project.dart';

import '../support/settle.dart';
import '../support/temp_dir.dart';

Future<void> _emptyStartup() async {}

String _page(String id, String kind, String body) =>
    '#import "/_system/tylog.typ" as tylog\n\n#show: tylog.note.with(\n'
    '  id: "$id",\n  title: "$id",\n  kind: "$kind",\n  tags: (),\n)\n\n$body\n';

final _padding = List.generate(120, (i) => 'Line $i of filler.').join('\n\n');

Future<dynamic> _mount(WidgetTester tester) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final root = await tester.runAsync(
    () => Directory.systemTemp.createTemp('part-link-'),
  );
  addTearDown(() => deleteTempDir(root!));
  final storage = LocalVaultStorage(root!);
  await tester.runAsync(() async {
    await storage.writeText(
      'notes/chapter.typ',
      _page(
        'chapter',
        'note',
        'As @baddeley2000 found.\n\n$_padding\n\n= Memory models\n\nBody.',
      ),
    );
    // Build PDF belongs to the Research extension (CX.3).
    await storage.writeText(
      '_system/settings/extensions.json',
      '{"enabled": {"research": true}, "inferred": 1}',
    );
    await storage.writeText(
      '_system/settings/typst-projects.json',
      '[{"root":"projects/thesis","main":"thesis/main.typ"}]',
    );
    for (final entry in typstProjectFixture.entries) {
      await storage.writeText(
        'projects/thesis/thesis/${entry.key}',
        entry.value,
      );
    }
    await storage.writeText(
      'projects/thesis/thesis/references.bib',
      '@article{hitch2005,\n  title = {Working memory in children},\n'
          '  author = {Hitch, Graham},\n  year = {2005}\n}\n',
    );
    await storage.writeText(
      'notes/baddeley.typ',
      _page(
        '20261128-120000-baddeley2000',
        'paper',
        '= My thoughts',
      ).replaceFirst(
        '  tags: (),',
        '  tags: (),\n  properties: ("citekey": "baddeley2000"),',
      ),
    );
    await storage.writeText(
      'notes/paper.typ',
      _page(
        'paper',
        'paper',
        '$_padding\n\n= Marked passages\n\n'
            '#tylog.passage(id: "paper-p4-a3f", page: 4, quote: "the episodic buffer", prefix: "", suffix: "", comment: none)',
      ),
    );
    await storage.writeText(
      'screenshots/shot.typ',
      _page(
        'shot',
        'screenshot',
        '#image("/assets/screenshots/shot.webp")\n\n== Text\n\nSEED LIST',
      ),
    );
  });
  await tester.pumpWidget(
    const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
  );
  await tester.pumpAndSettle();
  final dynamic home = tester.state(find.byType(HomeScreen));
  home.workspace.vault = Vault.withStorage(storage);
  home.workspace.enabledExtensions.value = {'research'};
  home.workspace.index = await tester.runAsync(() => scanVaultStorage(storage));
  home.workspace.notifyListeners();
  await tester.pump();
  return home;
}

double _scrolled(WidgetTester tester) => tester
    .stateList<ScrollableState>(find.byType(Scrollable))
    .map((state) => state.position.pixels)
    .fold(0, (a, b) => a > b ? a : b);

Future<void> _open(WidgetTester tester, dynamic home, String source) async {
  final Future<void> opening = home.openReferenceForTesting(source);
  var done = false;
  unawaited(opening.then((_) => done = true));
  // Real file IO only advances inside runAsync; a fixed count of zero-length
  // turns hung the full suite for 10 min on a busy Mac (2026-11-29).
  for (var i = 0; i < 20 || (!done && i < 400); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(Duration(milliseconds: i < 20 ? 0 : 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  await opening;
  await tester.pump();
  await tester.pump();
}

void main() {
  testWidgets('a line of a full-screen screenshot copies and says so', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (_) async => null,
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final home = await _mount(tester);
    await _open(tester, home, '#tylog.ref-note("shot")[A picture]');
    home.mode = 'read';
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('screenshot-back')), findsOneWidget);
    await tester.dragFrom(const Offset(200, 700), const Offset(0, -500));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('SEED LIST').first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    expect(find.text('Copied'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a heading link opens the page scrolled to that heading', (
    tester,
  ) async {
    final home = await _mount(tester);
    await _open(
      tester,
      home,
      '#tylog.ref-note("chapter", heading: "Memory models")[2.3]',
    );
    expect(home.workspace.note, 'notes/chapter.typ');
    expect(home.richController.selectedPlainText, 'Memory models');
    expect(_scrolled(tester), greaterThan(500));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a passage link opens the paper page scrolled to the passage', (
    tester,
  ) async {
    final home = await _mount(tester);
    await _open(
      tester,
      home,
      '#tylog.ref-note("paper", label: "paper-p4-a3f")[Paper, p. 4]',
    );
    expect(home.workspace.note, 'notes/paper.typ');
    expect(home.richController.searchReveal, isNotNull);
    expect(_scrolled(tester), greaterThan(500));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a link to a deleted passage opens the page and says so', (
    tester,
  ) async {
    final home = await _mount(tester);
    await _open(
      tester,
      home,
      '#tylog.ref-note("paper", label: "paper-p9-gone")[Paper, p. 9]',
    );
    expect(home.workspace.note, 'notes/paper.typ');
    expect(find.text('Passage not found'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Page link to a paper can point at one of its passages', (
    tester,
  ) async {
    final home = await _mount(tester);
    await _open(tester, home, '#tylog.ref-note("chapter")[chapter]');
    await tester.tap(find.byType(AnthorumRichEditor).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add to page'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Link to a page'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('paper').last);
    await settleUntil(
      tester,
      () => find.text('p. 4: “the episodic buffer”').evaluate().isNotEmpty,
      pump: const Duration(milliseconds: 50),
    );
    await tester.pumpAndSettle();
    expect(find.text('Whole page'), findsOneWidget);
    await tester.tap(find.text('p. 4: “the episodic buffer”'));
    await tester.pumpAndSettle();
    expect(
      home.sourceController.text,
      contains('#tylog.ref-note("paper", label: "paper-p4-a3f")[paper, p. 4]'),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('@key and #cite(<key>) open the paper page with that citekey', (
    tester,
  ) async {
    final home = await _mount(tester);
    await _open(tester, home, '@baddeley2000');
    expect(home.workspace.note, 'notes/baddeley.typ');
    await _open(tester, home, '#tylog.ref-note("chapter")[c]');
    await _open(tester, home, '#cite(<baddeley2000>, supplement: [p. 3])');
    expect(home.workspace.note, 'notes/baddeley.typ');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a citation without a paper page offers to create one', (
    tester,
  ) async {
    final home = await _mount(tester);
    var done = false;
    unawaited(
      (home.openReferenceForTesting('@hitch2005') as Future<void>).then(
        (_) => done = true,
      ),
    );
    await settleUntil(
      tester,
      () => find.text('No page for hitch2005').evaluate().isNotEmpty,
      pump: const Duration(milliseconds: 50),
    );
    await tester.pumpAndSettle();
    expect(find.text('No page for hitch2005'), findsOneWidget);
    await tester.tap(find.text('Create'));
    await settleUntil(
      tester,
      () => done,
      pump: const Duration(milliseconds: 50),
    );
    expect(done, isTrue);
    final path = home.workspace.note as String;
    final source = await tester.runAsync(
      () => home.workspace.vault.storage.readText(path) as Future<String>,
    );
    expect(source, contains('kind: "paper"'));
    expect(source, contains('"citekey": "hitch2005"'));
    expect(source, contains('= Marked passages'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a paper page shows the notes that cite it', (tester) async {
    final home = await _mount(tester);
    await _open(tester, home, '@baddeley2000');
    expect(home.workspace.note, 'notes/baddeley.typ');
    await settleUntil(
      tester,
      () => find.textContaining('Thoughts elsewhere').evaluate().isNotEmpty,
      pump: const Duration(milliseconds: 50),
    );
    // The panel starts collapsed; open it to see who cites the paper.
    expect(find.text('Cited in (1)'), findsNothing);
    await tester.tap(find.textContaining('Thoughts elsewhere'));
    // The backlinks come from the index worker (real IO): wait for them
    // instead of a fixed number of frames.
    await settleUntil(
      tester,
      () => find.text('Cited in (1)').evaluate().isNotEmpty,
      pump: const Duration(milliseconds: 50),
    );
    expect(find.text('Cited in (1)'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the citation picker lists the thesis bibliography', (
    tester,
  ) async {
    final home = await _mount(tester);
    await _open(tester, home, '#tylog.ref-note("chapter")[chapter]');
    await tester.tap(find.byType(AnthorumRichEditor).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add to page'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('More for writing'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Source'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Source'));
    await settleUntil(
      tester,
      () => find.text('Working memory in children').evaluate().isNotEmpty,
      pump: const Duration(milliseconds: 50),
    );
    await tester.pumpAndSettle();
    expect(find.text('Working memory in children'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test('preview cites every bibliography file it is given', () {
    expect(withBibliography('no citations', ['/a.bib']), 'no citations');
    expect(withBibliography('see @k', []), 'see @k');
    expect(
      withBibliography('see @k', ['/projects/thesis/thesis/references.bib']),
      'see @k\n#bibliography("/projects/thesis/thesis/references.bib")\n',
    );
    expect(
      withBibliography('see #cite(<k>)', ['/a.yml', '/b.bib']),
      'see #cite(<k>)\n#bibliography(("/a.yml", "/b.bib"))\n',
    );
  });

  testWidgets('a chapter previews through the project main file', (
    tester,
  ) async {
    final home = await _mount(tester);
    await _open(
      tester,
      home,
      '#tylog.ref-note("projects/thesis/thesis/chapters/01-intro")[x]',
    );
    home.mode = 'preview';
    home.workspace.notifyListeners();
    TypstDocumentViewer viewer() =>
        tester.widget<TypstDocumentViewer>(find.byType(TypstDocumentViewer));
    await tester.pump();
    // The project files load with real IO after the chapter opens.
    await settleUntil(
      tester,
      () => viewer().source.contains('#include'),
      pump: const Duration(milliseconds: 50),
    );
    expect(home.sourceController.text, contains('= Introduction'));
    expect(viewer().source, contains('#include "chapters/01-intro.typ"'));
    expect(viewer().source, isNot(contains('02-method')));
    expect(
      utf8.decode(viewer().files!['template.typ']!),
      contains('#let draft('),
    );
    expect(
      utf8.decode(viewer().files!['chapters/01-intro.typ']!),
      home.sourceController.text,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'the page menu offers the Document, then Build PDF, only in a project',
    (tester) async {
      final home = await _mount(tester);
      Future<void> settle() async {
        for (var i = 0; i < 40; i++) {
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      await _open(tester, home, '#tylog.ref-note("chapter")[chapter]');
      // No Document must appear here, so there is no state to wait for.
      await settle();
      await tester.tap(find.byTooltip('Page actions'));
      await tester.pumpAndSettle();
      expect(find.text('Send this page as PDF'), findsOneWidget);
      expect(find.text('Document'), findsNothing);
      Navigator.of(tester.element(find.text('Send this page as PDF'))).pop();
      await tester.pumpAndSettle();

      await _open(
        tester,
        home,
        '#tylog.ref-note("projects/thesis/thesis/chapters/01-intro")[x]',
      );
      await settle();
      // The project loads with real IO after the chapter opens; until it has,
      // the menu has no Document.
      for (var i = 0; ; i++) {
        await tester.tap(find.byTooltip('Page actions'));
        await tester.pumpAndSettle();
        if (find.text('Document').evaluate().isNotEmpty || i == 100) break;
        Navigator.of(tester.element(find.text('Send this page as PDF'))).pop();
        await tester.pumpAndSettle();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
      }
      await tester.tap(find.text('Document'));
      // The sheet reads the project's files and daily pages with real IO.
      await settleUntil(
        tester,
        () => find.text('Chapters').evaluate().isNotEmpty,
        pump: const Duration(milliseconds: 50),
      );
      expect(find.text('Chapters'), findsOneWidget);
      expect(find.text('Inbox'), findsOneWidget);
      // The sheet is still sliding in: let it land before tapping inside it.
      await tester.pumpAndSettle();
      await tester.tap(find.text('Build PDF'));
      await settleUntil(
        tester,
        () => find.text('Final').evaluate().isNotEmpty,
        pump: const Duration(milliseconds: 50),
      );
      await tester.pumpAndSettle();
      expect(find.text('Draft'), findsOneWidget);
      expect(find.text('Final'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('a draft note shows as a chip; tapping it edits the text', (
    tester,
  ) async {
    final home = await _mount(tester);
    await _open(
      tester,
      home,
      '#tylog.ref-note("projects/thesis/thesis/chapters/01-intro")[x]',
    );
    final chip = find.descendant(
      of: find.byType(AnthorumRichEditor),
      matching: find.byIcon(Icons.edit_note),
    );
    expect(chip, findsOneWidget);
    await tester.tap(chip);
    await tester.pumpAndSettle();
    final field = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(field).controller!.text, '#lorem(900)');
    await tester.enterText(field, 'ask about [Hitch]');
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(home.sourceController.text, contains('#draft[ask about [Hitch]]'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Add to page → Draft note inserts it and imports draft', (
    tester,
  ) async {
    final home = await _mount(tester);
    await _open(
      tester,
      home,
      '#tylog.ref-note("projects/thesis/thesis/chapters/02-method")[x]',
    );
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.byType(AnthorumRichEditor).first);
    await tester.pumpAndSettle();
    // The project loads with real IO after the chapter opens; until it has,
    // the menu has no Draft note (W56.T9, same cause as W55.T119).
    for (var i = 0; ; i++) {
      await tester.tap(find.byTooltip('Add to page'));
      await tester.pumpAndSettle();
      if (find.text('More for writing').evaluate().isNotEmpty) {
        await tester.tap(find.text('More for writing'));
        await tester.pumpAndSettle();
      }
      if (find.text('Draft note').evaluate().isNotEmpty || i == 100) break;
      // The open list covers the page, so a tap beside the sheet can miss.
      Navigator.of(tester.element(find.text('More for writing'))).pop();
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
    }
    await tester.ensureVisible(find.text('Draft note'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Draft note'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'check the sample');
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    final source = home.sourceController.text as String;
    expect(source, contains('#draft[check the sample]'));
    expect(source, startsWith('#import "../template.typ": draft\n'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a PDF without a paper page can be just read', (tester) async {
    final home = await _mount(tester);
    await tester.runAsync(
      () => (home.workspace.vault as Vault).storage.writeText(
        'outputs/x.pdf',
        '%PDF-1.4\n',
      ),
    );
    final Future<void> opening = home.openReferenceForTesting(
      '#tylog.attachment("/outputs/x.pdf", kind: "file")[x]',
    );
    await settleUntil(
      tester,
      () => find.text('Just read').evaluate().isNotEmpty,
      pump: const Duration(milliseconds: 50),
    );
    expect(find.text('Make a page for this PDF?'), findsOneWidget);
    await tester.tap(find.text('Just read'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(PdfReaderScreen), findsOneWidget);
    expect(
      find.text('Read only: highlights save on a page for this PDF.'),
      findsOneWidget,
    );
    Navigator.of(tester.element(find.byType(PdfReaderScreen))).pop();
    await tester.pumpAndSettle();
    await opening;
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('[[Page#part in a note offers that page\'s sections', (
    tester,
  ) async {
    final home = await _mount(tester);
    await _open(tester, home, '#tylog.ref-note("paper")[x]');
    final editor = find.byKey(const Key('rich-journal-editor'));
    await tester.tap(editor);
    await tester.pump();
    await tester.enterText(editor, '[[chapter#mem');
    final row = find.byKey(
      const Key('autocomplete-mention-chapter#Memory models'),
    );
    await settleUntil(
      tester,
      () => row.evaluate().isNotEmpty,
      pump: const Duration(milliseconds: 50),
    );
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(
      home.sourceController.text,
      contains(
        '#tylog.ref-note("chapter", heading: "Memory models")'
        '[chapter › Memory models]',
      ),
    );
    await tester.pumpWidget(const SizedBox());
  });
}
