// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:anthorum/widgets/agent_proposal_tile.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/enrich_review.dart';
import 'package:anthorum_ui/ds/loading.dart';
import 'package:anthorum_core/anthorum_core.dart';
import '../support/settle.dart';
import '../support/temp_dir.dart';

Future<void> _emptyStartup() async {}

class _Support extends Fake
    with MockPlatformInterfaceMixin
    implements PathProviderPlatform {
  _Support(this.dir);
  final String dir;
  @override
  Future<String?> getApplicationSupportPath() async => dir;
}

const _dayPath = 'daily/2026/10/2026-10-22.typ';
const _day =
    '#import "/_system/tylog.typ" as tylog\n\n'
    '#show: tylog.note.with(id: "2026-10-22", title: "2026-10-22", kind: "daily")\n\n'
    '= 2026-10-22\n\n'
    'Катя приехала, обсудили IADE.\n';

NoteRef _note(
  String id,
  String path,
  String title,
  String kind, {
  List<String> aliases = const [],
}) => NoteRef(
  id: id,
  path: path,
  title: title,
  kind: kind,
  aliases: aliases,
  outgoingLinks: const [],
);

Future<(dynamic, _MemoryStorage)> _mount(
  WidgetTester tester, {
  String dayPath = _dayPath,
  String shown = '',
  String? feedback,
  bool groupSpace = false,
  String? health,
  String? vaultId,
}) async {
  final storage = _MemoryStorage();
  if (groupSpace) {
    await storage.writeText(
      groupSpacePath,
      '{"schema": 1, "id": "class", "name": "Class", "members": []}',
    );
  }
  if (feedback != null) {
    await storage.writeText('$enrichFeedbackDir/dev1.jsonl', feedback);
  }
  // Fact decisions belong to Developer, suggestions to AI helpers (CX.3).
  await storage.writeText(
    '_system/settings/extensions.json',
    '{"enabled": {"dev": true, "ai": true, "research": true}, "inferred": 1}',
  );
  await storage.writeText('$enrichShownDir/dev1.jsonl', shown);
  if (health != null) {
    await storage.writeText('_system/health/2026-11-04.json', health);
  }
  await storage.writeText(dayPath, _day);
  await storage.writeText(
    'notes/kz.typ',
    '#import "/_system/tylog.typ" as tylog\n\n'
        '#show: tylog.note.with(id: "kz", title: "katiazhuravlinova", kind: "person")\n',
  );
  await storage.writeText(
    'notes/fixit.typ',
    '#import "/_system/tylog.typ" as tylog\n\n'
        '#show: tylog.note.with(id: "fx", title: "fixit")\n',
  );
  await storage.writeText(
    'notes/iade.typ',
    '#import "/_system/tylog.typ" as tylog\n\n'
        '#show: tylog.note.with(id: "iade", title: "IADE", kind: "organization")\n',
  );
  await storage.writeText(
    'notes/x.typ',
    '#import "/_system/tylog.typ" as tylog\n\n'
        '#show: tylog.note.with(id: "x", title: "x", tags: ("design",))\n',
  );
  await storage.writeText(
    enrichMentionsPath(dayPath),
    jsonEncode({
      'schema': 1,
      'note': dayPath,
      'content_sha': enrichContentSha(_day),
      'mentions': [
        {
          'surface': 'Катя',
          'type': 'person',
          'line': 7,
          'hints': ['Katia'],
        },
        {'surface': 'IADE', 'type': 'organization', 'line': 7},
        {'surface': 'Рома', 'type': 'person', 'line': 7},
      ],
      'keywords': ['design'],
      'markers': [
        {'line': 7, 'marker': 'fx'},
      ],
    }),
  );
  await tester.pumpWidget(
    const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
  );
  await _pump(tester);
  final dynamic home = tester.state(find.byType(HomeScreen));
  home.vaultRegistry = VaultRegistry(
    File('${Directory.systemTemp.path}/unused-vaults.json'),
    [],
    '',
    deviceId: 'dev1',
  );
  home.workspace.vault = Vault.withStorage(storage);
  if (vaultId != null) {
    home.workspace.entry = VaultEntry(id: vaultId, name: 'Test', path: '');
  }
  home.workspace.enabledExtensions.value = {'dev', 'ai', 'research'};
  home.workspace.index = VaultIndex(
    notesByPath: {
      dayPath: _note(
        dayPath.split('/').last.replaceFirst('.typ', ''),
        dayPath,
        '2026-10-22',
        'daily',
      ),
      'notes/kz.typ': _note(
        'kz',
        'notes/kz.typ',
        'katiazhuravlinova',
        'person',
      ),
      'notes/iade.typ': _note('iade', 'notes/iade.typ', 'IADE', 'organization'),
      'notes/fixit.typ': _note('fx', 'notes/fixit.typ', 'fixit', 'note'),
      'notes/x.typ': NoteRef(
        id: 'x',
        path: 'notes/x.typ',
        title: 'x',
        tags: const ['design'],
        outgoingLinks: const [],
      ),
    },
    backlinksByTarget: const {},
  );
  home.workspace.replaceNote(dayPath, _day);
  home.sourceController.text = _day;
  home.richController.loadSource(_day);
  home.workspace.notifyListeners();
  final count = find.descendant(
    of: find.byKey(const ValueKey('today-dock-incoming')),
    matching: find.text(health == null ? '1' : '2'),
  );
  await _pump(tester, () => count.evaluate().isNotEmpty);
  expect(find.byType(EnrichReview), findsNothing);
  expect(find.byKey(const ValueKey('enrich-day-chip')), findsNothing);
  expect(find.text('1 line to review'), findsNothing);
  expect(find.byKey(const ValueKey('review-lines')), findsNothing);
  expect(find.byKey(const ValueKey('format-fixes')), findsNothing);
  expect(count, findsOneWidget);
  await _openIncoming(tester);
  return (home, storage);
}

/// Plays the animations out, then waits for [until], the state that the next
/// lines need. Without [until] the wait is fixed: only for steps after which
/// nothing should change.
Future<void> _pump(WidgetTester tester, [bool Function()? until]) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
  if (until != null) {
    await settleUntil(tester, until, pump: const Duration(milliseconds: 100));
  }
}

/// The open Incoming sheet has its suggestions, or says why not.
bool _incomingLoaded() =>
    find.byKey(const ValueKey('enrich-sheet-scroll')).evaluate().isNotEmpty &&
    find.byType(LoadingIndicator).evaluate().isEmpty;

/// The day's mentions record is stamped with the text that is open now.
Future<void> _stamped(
  WidgetTester tester,
  _MemoryStorage storage,
  dynamic home,
) => settleUntilAsync(
  tester,
  () async =>
      (await readEnrichRecord(storage, _dayPath))?['content_sha'] ==
      enrichContentSha(home.workspace.source as String),
);

/// The Incoming sheet is one lazy list: build the row before asking for it.
/// The dock label also reads "Incoming"; the Incoming sheet's title is the one in a bottom sheet.
Finder _reviewTitle() => find.descendant(
  of: find.byType(BottomSheet),
  matching: find.text('Incoming'),
);

Future<void> _reveal(WidgetTester tester, Finder finder) async {
  // Expand to full height first: dragging the list would otherwise move the
  // sheet before it scrolls.
  final title = _reviewTitle();
  if (title.hitTestable().evaluate().isNotEmpty) {
    await tester.drag(title, const Offset(0, -800));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }
  await tester.scrollUntilVisible(
    finder,
    200,
    scrollable: find.descendant(
      of: find.byKey(const ValueKey('enrich-sheet-scroll')),
      matching: find.byType(Scrollable),
    ),
  );
  await tester.ensureVisible(finder);
}

/// Row tap -> menu (will-link rows) -> "Other page…" chooser.
Future<void> _openChooser(WidgetTester tester, String surface) async {
  await tester.tap(find.byKey(ValueKey('enrich-row-7-$surface')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  final other = find.byKey(const ValueKey('enrich-menu-other'));
  if (other.evaluate().isNotEmpty) {
    await tester.tap(other);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }
}

Future<void> _openIncoming(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('today-dock-incoming')));
  await tester.pumpAndSettle();
  final review = find.byKey(const ValueKey('review-lines'));
  final open = find.byKey(const ValueKey('incoming-open'));
  await settleUntil(
    tester,
    () => review.evaluate().isNotEmpty || open.evaluate().isNotEmpty,
  );
  await tester.tap(review.evaluate().isNotEmpty ? review : open);
  // The review may show a progress spinner, which never settles.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await _pump(tester, _incomingLoaded);
}

void main() {
  testWidgets('daily suggestions live in the dock and hide while typing', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await _mount(tester);
    Navigator.of(tester.element(find.byType(EnrichReview).first)).pop();
    await _pump(tester);
    expect(find.byKey(const ValueKey('enrich-day-chip')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('today-dock-incoming')));
    await tester.pumpAndSettle();
    expect(find.text('1 line to review'), findsOneWidget);
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();
    expect(find.byKey(const ValueKey('today-dock')), findsNothing);
    expect(find.byKey(const ValueKey('format-fixes')), findsNothing);
    expect(find.byKey(const ValueKey('review-lines')), findsNothing);
    expect(find.byKey(const ValueKey('enrich-day-chip')), findsNothing);
    expect(
      tester.getRect(find.byKey(const Key('rich-journal-editor'))).height,
      greaterThan(0),
    );
    tester.view.resetViewInsets();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await _openIncoming(tester);
    expect(find.byType(EnrichReview), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Incoming sheet has one scroll and drags to full height', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await _mount(tester);
    final sheet = find.byType(DraggableScrollableSheet);
    expect(sheet, findsOneWidget);
    expect(
      find.descendant(of: sheet, matching: find.byType(Scrollable)),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('enrich-sheet-handle')), findsOneWidget);
    final body = find.byKey(const ValueKey('enrich-sheet-scroll'));
    final before = tester.getTopLeft(body).dy;
    expect(before, closeTo(800 * .25, 1));
    await tester.drag(_reviewTitle(), const Offset(0, -600));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // Full height, below the status bar (useSafeArea).
    expect(tester.getTopLeft(body).dy, lessThan(before / 2));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('audio proposals are readable and actionable at 360 dp', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final (home, storage) = await _mount(tester);
    final oldIndex = home.workspace.index as VaultIndex;
    home.workspace.index = VaultIndex(
      notesByPath: {
        ...oldIndex.notesByPath,
        'notes/audio.typ': _note(
          'audio',
          'notes/audio.typ',
          'Recording',
          'audio',
        ),
      },
      backlinksByTarget: const {},
    );
    await storage.writeText(
      '_system/enrich/audio/a.json',
      jsonEncode({
        'note': 'notes/audio.typ',
        'items': [
          {
            'id': 'audio:phone',
            'text': 'Send the meeting notes to the whole team',
            'kind': 'task',
          },
        ],
      }),
    );
    Navigator.of(tester.element(find.byType(EnrichReview).first)).pop();
    await _pump(tester);
    await _openIncoming(tester);
    final proposal = find.text('Send the meeting notes to the whole team');
    await _reveal(tester, proposal);
    expect(tester.getSize(proposal).width, greaterThanOrEqualTo(250));
    final reject = find.byTooltip('Reject audio proposal');
    await _reveal(tester, reject);
    await tester.tap(reject);
    await _pump(
      tester,
      () =>
          proposal.evaluate().isEmpty &&
          storage
              .text('_system/decisions/dev1.jsonl')
              .contains('"action":"rejected"'),
    );
    expect(find.text('Send the meeting notes to the whole team'), findsNothing);
    expect(
      await storage.readText('_system/decisions/dev1.jsonl'),
      contains('"action":"rejected"'),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('other Incoming sections fit and stay actionable at 360 dp', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final (home, storage) = await _mount(tester);
    home.workspace.mounts = [
      Mount(
        id: 'forms',
        name: 'Forms',
        source: MountSource(kind: 'dataset'),
        push: false,
      ),
    ];
    await storage.writeText(
      'ext/forms/rows.jsonl',
      '{"source_photo_hash":"abc","review":true,"fields":{"name":{"value":"A very long imported value that must wrap on a phone screen"}}}\n',
    );
    await storage.writeText(
      '_system/health/2026-11-04.json',
      jsonEncode({
        'issues': [
          {'path': 'notes/kz.typ', 'code': 'missing-note-header'},
        ],
      }),
    );
    Navigator.of(tester.element(find.byType(EnrichReview).first)).pop();
    await _pump(tester);
    await _openIncoming(tester);

    for (final heading in ['OCR rows', 'Vault health']) {
      final finder = find.text(heading);
      await _reveal(tester, finder);
      expect(finder, findsOneWidget);
    }
    final row = find.textContaining('A very long imported value');
    await _reveal(tester, row);
    expect(row, findsOneWidget);
    final accept = find.byTooltip('Accept');
    await _reveal(tester, accept);
    expect(accept, findsOneWidget);
    await _reveal(
      tester,
      find.text('No Anthorum header, so the app cannot read this page'),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Incoming error state can retry after a health report is fixed', (
    tester,
  ) async {
    final (_, storage) = await _mount(tester);
    await storage.writeText('_system/health/2026-11-04.json', '{broken');
    Navigator.of(tester.element(find.byType(EnrichReview).first)).pop();
    await _pump(tester);
    await _openIncoming(tester);
    expect(find.text('Could not load suggestions'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    await storage.writeText(
      '_system/health/2026-11-04.json',
      jsonEncode({
        'issues': [
          {'path': 'notes/kz.typ', 'code': 'missing-note-header'},
        ],
      }),
    );
    await tester.tap(find.text('Try again'));
    // The day's mentions come with the health findings, in one answer.
    await _pump(tester, () => find.byType(EnrichReview).evaluate().isNotEmpty);
    await _reveal(
      tester,
      find.text('No Anthorum header, so the app cannot read this page'),
    );
    expect(find.text('Could not load suggestions'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Incoming explains when there are no suggestions', (
    tester,
  ) async {
    final (home, storage) = await _mount(tester);
    const quietDay =
        '#import "/_system/tylog.typ" as tylog\n'
        '#show: tylog.note.with(id: "2026-10-22", title: "2026-10-22", kind: "daily")\n\n'
        '= 2026-10-22\n\nA quiet day.\n';
    await storage.writeText(_dayPath, quietDay);
    home.workspace.replaceNote(_dayPath, quietDay);
    home.workspace.index = VaultIndex(
      notesByPath: home.workspace.index.notesByPath,
      backlinksByTarget: const {},
    );
    await storage.writeText(
      enrichMentionsPath(_dayPath),
      jsonEncode({
        'schema': 1,
        'note': _dayPath,
        'content_sha': enrichContentSha(_day),
        'mentions': [],
        'keywords': [],
        'markers': [],
      }),
    );
    Navigator.of(tester.element(find.byType(EnrichReview).first)).pop();
    await _pump(tester);
    await _openIncoming(tester);
    expect(find.text('No suggestions'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the day page offers its own formatting fixes', (tester) async {
    final (home, storage) = await _mount(
      tester,
      health: jsonEncode({
        'issues': [
          {
            'path': _dayPath,
            'code': 'markdown-inline',
            'line': 7,
            'original': 'Катя приехала, обсудили IADE.',
            'fix': 'Катя приехала, обсудили *IADE*.',
            'message':
                'Markdown link, bold, break or [[link]] shows as raw text',
          },
          {
            'path': 'daily/2026/10/2026-10-21.typ',
            'code': 'markdown-heading',
            'line': 1,
            'original': '## Other day',
            'fix': '== Other day',
            'message': 'A Markdown heading; Typst headings start with =',
          },
        ],
      }),
    );
    Navigator.of(tester.element(find.byType(EnrichReview).first)).pop();
    final chip = find.byKey(const ValueKey('today-dock-incoming'));
    Finder count(String n) => find.descendant(of: chip, matching: find.text(n));
    await _pump(tester, () => count('2').evaluate().isNotEmpty);
    expect(count('2'), findsOneWidget);
    await tester.tap(chip);
    await tester.pumpAndSettle();
    final fixes = find.byKey(const ValueKey('format-fixes'));
    final review = find.byKey(const ValueKey('review-lines'));
    final incoming = find.byKey(const ValueKey('incoming-open'));
    expect(tester.getTopLeft(fixes).dy, lessThan(tester.getTopLeft(review).dy));
    expect(
      tester.getTopLeft(review).dy,
      lessThan(tester.getTopLeft(incoming).dy),
    );
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    await _openIncoming(tester);
    // Skip line lives in the card's ⋮ menu (W68.12).
    await tester.tap(find.byKey(const ValueKey('enrich-more-7')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('enrich-skip-7')));
    await _pump(
      tester,
      () => find.byKey(const ValueKey('enrich-more-7')).evaluate().isEmpty,
    );
    Navigator.of(tester.element(find.byType(EnrichReview).first)).pop();
    await _pump(tester, () => count('1').evaluate().isNotEmpty);
    expect(count('1'), findsOneWidget);
    await tester.tap(chip);
    await tester.pumpAndSettle();
    final row = find.text('1 formatting fix');
    expect(row, findsOneWidget);
    await tester.tap(row);
    final fixed = find.text('Катя приехала, обсудили *IADE*.');
    await _pump(tester, () => fixed.evaluate().isNotEmpty);
    expect(fixed, findsOneWidget);
    await tester.tap(find.text('Fix all'));
    await _pump(
      tester,
      () =>
          storage.text(_dayPath).contains('Катя приехала, обсудили *IADE*.') &&
          find.text('Fix all').evaluate().isEmpty &&
          count('1').evaluate().isEmpty,
    );
    expect(
      await storage.readText(_dayPath),
      contains('Катя приехала, обсудили *IADE*.'),
    );
    if (chip.evaluate().isNotEmpty) {
      await tester.tap(chip);
      await tester.pumpAndSettle();
    }
    expect(find.text('1 formatting fix'), findsNothing);
    expect(home.workspace.note, _dayPath);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Incoming fixes a daily format finding after review', (
    tester,
  ) async {
    final (home, storage) = await _mount(tester);
    const path = 'daily/2026/10/2026-10-21.typ';
    const header =
        '#import "/_system/tylog.typ" as tylog\n\n'
        '#show: tylog.note.with(id: "2026-10-21", title: "2026-10-21", kind: "daily")\n\n';
    await storage.writeText(path, '$header## Plan\n- DONE call\n');
    await storage.writeText(
      '_system/health/2026-11-04.json',
      jsonEncode({
        'issues': [
          {
            'path': path,
            'code': 'markdown-heading',
            'line': 5,
            'original': '## Plan',
            'fix': '== Plan',
            'message': 'A Markdown heading; Typst headings start with =',
          },
          {
            'path': path,
            'code': 'markdown-task',
            'line': 6,
            'original': '- DONE call',
            'fix': '- #tylog.task(id: "x-l3", text: "call", status: "done")',
            'message':
                'A Logseq or Markdown task shows as text; make it a task',
          },
        ],
      }),
    );
    Navigator.of(tester.element(find.byType(EnrichReview).first)).pop();
    await _pump(tester);
    // Indexed, so that the task gets its repair card.
    home.workspace.index = await tester.runAsync(
      () => scanVaultStorage(storage),
    );
    await _openIncoming(tester);
    final fix = find.text('Fix 1 line');
    await _reveal(tester, fix);
    await tester.ensureVisible(fix);
    await tester.pump();
    await tester.tap(fix);
    await _pump(tester, () => find.text('== Plan').evaluate().isNotEmpty);
    expect(find.text('== Plan'), findsOneWidget);
    await tester.tap(find.text('Fix all'));
    await _pump(
      tester,
      () => storage.text(path).contains('== Plan') && fix.evaluate().isEmpty,
    );
    expect(
      await storage.readText(path),
      // The task is a repair card's question, not part of this button.
      '$header== Plan\n- DONE call\n',
    );
    final log = [
      for (final file in await storage.list(path: '_system/heal'))
        if (file.path.endsWith('.jsonl')) await storage.readText(file.path),
    ].join();
    expect(log, contains('"detector":"markdown-heading"'));
    expect(log, contains('"status":"accepted"'));
    expect(find.text('Fix 1 line'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  for (final sourceMode in [false, true]) {
    testWidgets(
      'Incoming opens a health finding ${sourceMode ? 'in source mode' : 'as a note'}',
      (tester) async {
        final (home, storage) = await _mount(tester);
        await storage.writeText(
          '_system/health/2026-11-04.json',
          jsonEncode({
            'issues': [
              {'path': 'notes/kz.typ', 'code': 'missing-note-header'},
            ],
          }),
        );
        Navigator.of(tester.element(find.byType(EnrichReview).first)).pop();
        await _pump(tester);
        await _openIncoming(tester);
        await _reveal(tester, find.text('Vault health'));
        expect(
          find.text('No Anthorum header, so the app cannot read this page'),
          findsOneWidget,
        );
        final action = find.text(sourceMode ? 'Edit source' : 'Open page');
        await _reveal(tester, action);
        await tester.tap(action);
        await _pump(
          tester,
          () =>
              home.workspace.note == 'notes/kz.typ' &&
              home.mode == (sourceMode ? 'source' : 'normal'),
        );
        expect(home.workspace.note, 'notes/kz.typ');
        expect(home.mode, sourceMode ? 'source' : 'normal');
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('an agent change waits in Incoming and is written on accept', (
    tester,
  ) async {
    final (home, storage) = await _mount(tester);
    const path = 'notes/iade.typ';
    final before = storage.text(path);
    for (final (title, words) in [
      ('IADE', 'Agent wrote this.'),
      ('Other title', 'And this.'),
    ]) {
      await saveAgentProposal(
        storage,
        tool: 'edit_note',
        client: 'codex',
        title: title,
        edits: [AgentEdit.between(path, before, '$before$words\n')],
      );
    }
    Navigator.of(tester.element(find.byType(EnrichReview).first)).pop();
    await _pump(tester);
    await _openIncoming(tester);
    await _reveal(tester, find.textContaining('Add · codex · Agent wrote'));
    expect(storage.text(path), before);
    Finder on(String words, String tooltip) => find.descendant(
      of: find.ancestor(
        of: find.textContaining('codex · $words'),
        matching: find.byType(AgentProposalTile),
      ),
      matching: find.byTooltip(tooltip),
    );
    await tester.tap(on('Agent wrote', 'Accept change'));
    await _pump(tester, () => storage.text(path).contains('Agent wrote this.'));
    await _pump(
      tester,
      () => find.textContaining('Agent wrote').evaluate().isEmpty,
    );
    await _reveal(tester, find.textContaining('codex · And this.'));
    await tester.tap(on('And this.', 'Reject change'));
    await _pump(
      tester,
      () => find.textContaining('And this.').evaluate().isEmpty,
    );
    expect(storage.text(path), isNot(contains('And this.')));
    expect(await waitingAgentProposals(storage), isEmpty);
    expect(home.workspace.source, _day);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the log names no page', (tester) async {
    final lines = <String>[];
    await runZoned(
      () => _mount(tester),
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) => lines.add(line),
      ),
    );
    final enrich = lines.where((line) => line.startsWith('ANTHORUM_ENRICH'));
    expect(enrich, isNotEmpty);
    expect(enrich.where((line) => line.contains('.typ')), isEmpty);
  });

  testWidgets('opening enrichment does not change the open note', (
    tester,
  ) async {
    final (home, storage) = await _mount(tester);
    expect(home.workspace.source, _day);
    expect(await storage.readText(_dayPath), _day);
    expect(home.workspace.source, isNot(contains('// tylog:auto-entities')));
    final data = (await readEnrichRecord(storage, _dayPath))!;
    expect(
      data['content_sha'],
      enrichContentSha(home.workspace.source as String),
    );
  });

  testWidgets('confident links and known tags apply after leaving the day', (
    tester,
  ) async {
    final (home, storage) = await _mount(tester);
    final day = home.workspace.source as String;
    home.workspace.replaceNote(
      'notes/iade.typ',
      await storage.readText('notes/iade.typ'),
    );
    await _pump(
      tester,
      () =>
          storage.text(_dayPath).contains('#tylog.ref-note("iade")[IADE]') &&
          storage.text(_dayPath).contains('tags: ("design",)') &&
          EnrichFeedback.parseLedger(
                storage.text('$enrichFeedbackDir/dev1.jsonl'),
              ).where((event) => event.proposedBy == 'auto').length >=
              2,
    );

    final saved = await storage.readText(_dayPath);
    expect(saved, contains('#tylog.ref-note("iade")[IADE]'));
    expect(saved, contains('tags: ("design",)'));
    final ledger = await storage.readText('$enrichFeedbackDir/dev1.jsonl');
    final events = EnrichFeedback.parseLedger(ledger);
    final autoEvents = events.where((event) => event.proposedBy == 'auto');
    expect(autoEvents, hasLength(2));
    expect(
      autoEvents.map((event) => (event.surface, event.entity, event.accepted)),
      containsAll([
        ('IADE', 'iade', true),
        ('design', enrichTagEntity('design'), true),
      ]),
    );
    expect(day, _day);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('nothing is linked by itself in a folder shared with others', (
    tester,
  ) async {
    final (home, storage) = await _mount(tester, groupSpace: true);
    home.workspace.replaceNote(
      'notes/iade.typ',
      await storage.readText('notes/iade.typ'),
    );
    // A fixed wait: the test above links and tags the day at this point.
    await _pump(tester);
    await _pump(tester);
    expect(await storage.readText(_dayPath), _day);
    expect(await storage.exists('$enrichFeedbackDir/dev1.jsonl'), isFalse);
    // The offers say whose text they came from.
    final shown = EnrichFeedback.parseLedger(
      await storage.readText('$enrichShownDir/dev1.jsonl'),
    );
    expect(shown, isNotEmpty);
    expect(shown.every((e) => e.origin == shareOrigin), isTrue);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('an offer left alone for a week is written down as ignored', (
    tester,
  ) async {
    EnrichFeedback row(String surface, String entity, String at, bool shown) =>
        EnrichFeedback(
          surface: surface,
          entity: entity,
          accepted: false,
          shown: shown,
          onScreen: shown,
          note: _dayPath,
          at: at,
        );
    final (_, storage) = await _mount(
      tester,
      shown: '${jsonEncode(row('Катя', 'kz', '2026-10-22T10:00:00Z', true))}\n',
      feedback:
          '${jsonEncode(row('Zed', 'x', '2026-10-24T10:00:00Z', false))}\n',
    );
    await _pump(
      tester,
      () => storage
          .text('$enrichFeedbackDir/dev1.jsonl')
          .contains('"decision":"ignored"'),
    );
    final signals = EnrichFeedback.parseLedger(
      await storage.readText('$enrichFeedbackDir/dev1.jsonl'),
    ).where((e) => e.signal != null);
    expect(signals.single.surface, 'Катя');
    // Still offered: silence is no reject.
    expect(find.byKey(const ValueKey('enrich-row-7-Катя')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('a waiting decision can be accepted or retracted (AMS.5)', (
    tester,
  ) async {
    final (_, storage) = await _mount(tester);
    for (final (id, statement) in [
      ('fact-a', 'Search lives inside Library'),
      ('fact-b', 'Short commands write words'),
    ]) {
      await storage.writeText(
        'notes/records/fact/$id.typ',
        '#import "/_system/tylog.typ" as tylog\n\n'
            '#show: tylog.note.with(\n  id: "$id",\n  title: "$statement",\n'
            '  kind: "fact",\n  properties: (statement: "$statement", agent: "user"),\n)\n',
      );
    }
    Navigator.of(tester.element(find.byType(EnrichReview).first)).pop();
    await _pump(tester);
    await _openIncoming(tester);
    expect(find.text('Search lives inside Library'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('Accept decision').first);
    await tester.tap(find.byTooltip('Accept decision').first);
    await _pump(
      tester,
      () =>
          find.text('Search lives inside Library').evaluate().isEmpty &&
          find.byTooltip('Retract decision').evaluate().isNotEmpty,
    );
    expect(find.text('Search lives inside Library'), findsNothing);
    await tester.ensureVisible(find.byTooltip('Retract decision'));
    await tester.tap(find.byTooltip('Retract decision'));
    await _pump(
      tester,
      () =>
          storage.text('_system/decisions/facts.jsonl').contains('retracted') &&
          find.byTooltip('Accept decision').evaluate().isEmpty,
    );
    final rows = parseFactDecisions(
      await storage.readText('_system/decisions/facts.jsonl'),
    );
    expect(rows.map((r) => (r.fact, r.decision)), [
      ('fact-a', 'accepted'),
      ('fact-b', 'retracted'),
    ]);
    expect(find.byTooltip('Accept decision'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('Incoming can request suggestions immediately', (tester) async {
    final (_, storage) = await _mount(tester);
    final action = find.byTooltip('Run suggestions now');
    await tester.ensureVisible(action);
    await tester.tap(action);
    await tester.pump();
    final request =
        jsonDecode(await storage.readText('_system/enrich/run-request.json'))
            as Map;
    expect(DateTime.tryParse(request['requested_at'] as String), isNotNull);
    expect(request['requested_at'], endsWith('Z'));
    expect(
      find.text('Suggestions will update in a few minutes'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('cluster proposals can be accepted and reclustering requested', (
    tester,
  ) async {
    final (_, storage) = await _mount(tester);
    await storage.writeText(
      '_system/clusters/proposals.json',
      jsonEncode({
        'schema': 1,
        'changes': [
          {
            'id': 'rename:ai->agents',
            'kind': 'rename',
            'from': ['ai'],
            'to': ['agents'],
          },
        ],
      }),
    );
    Navigator.of(tester.element(find.byType(EnrichReview).first)).pop();
    await _pump(tester);
    await _openIncoming(tester);
    expect(find.text('ai → agents'), findsOneWidget);
    await tester.tap(find.byTooltip('Accept topic change'));
    await _pump(
      tester,
      () =>
          storage
              .text('_system/decisions/dev1.jsonl')
              .contains('rename:ai->agents') &&
          find.text('ai → agents').evaluate().isEmpty,
    );
    final decision = Decision.parseLog(
      await storage.readText('_system/decisions/dev1.jsonl'),
    ).single;
    expect(decision.source, 'clusters');
    expect(decision.action, 'accepted');
    expect(decision.target, 'rename:ai->agents');
    expect(find.text('ai → agents'), findsNothing);
    await tester.tap(find.byTooltip('Regroup'));
    await _pump(
      tester,
      () => find.text('Topics regrouped').evaluate().isNotEmpty,
    );
    expect(await storage.exists('_system/clusters/snapshot.json'), isTrue);
    expect(find.text('Topics regrouped'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('stale enrichment is skipped after leaving the day', (
    tester,
  ) async {
    final (home, storage) = await _mount(tester);
    const edited = 'a newer edit that the worker did not read';
    await storage.writeText(_dayPath, '$edited\n');
    home.workspace.replaceNote(
      'notes/iade.typ',
      await storage.readText('notes/iade.typ'),
    );
    // A fixed wait: the note must stay as it is, so no state marks the end.
    await _pump(tester);

    expect(await storage.readText(_dayPath), '$edited\n');
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('enrichment stops when navigation changes during its read', (
    tester,
  ) async {
    final (home, storage) = await _mount(tester);
    home.workspace.replaceNote(
      'notes/iade.typ',
      await storage.readText('notes/iade.typ'),
    );
    home.workspace.replaceNote(
      'notes/kz.typ',
      await storage.readText('notes/kz.typ'),
    );
    // A fixed wait: the note must stay as it is, so no state marks the end.
    await _pump(tester);

    expect(await storage.readText(_dayPath), _day);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  // Exercise both desktop and phone behavior.
  final desktop = TargetPlatformVariant.only(TargetPlatform.macOS);
  final phone = TargetPlatformVariant.only(TargetPlatform.android);
  testWidgets('confident suggestions and review acceptance link inline', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final (home, storage) = await _mount(tester);

    // Opening a day leaves the source untouched.
    expect(home.workspace.source, _day);
    // Prefix-only nickname: asked, not linked. Unknown person: proposed.
    expect(find.byKey(const ValueKey('enrich-row-7-Катя')), findsOneWidget);
    expect(find.byKey(const ValueKey('enrich-row-7-Рома')), findsOneWidget);
    expect(find.byKey(const ValueKey('enrich-row-7-IADE')), findsOneWidget);

    expect(find.byKey(const ValueKey('enrich-tag-design')), findsOneWidget);
    await _openChooser(tester, 'Катя');
    await tester.tap(find.widgetWithText(ListTile, 'katiazhuravlinova'));
    await _pump(
      tester,
      () =>
          storage.text('$enrichFeedbackDir/dev1.jsonl').isNotEmpty &&
          storage.text('notes/kz.typ').contains('aliases: ("Катя",)') &&
          (home.workspace.source as String).contains(
            '#tylog.ref-note("kz")[Катя] приехала',
          ) &&
          find.byKey(const ValueKey('enrich-row-7-Катя')).evaluate().isEmpty,
    );
    await _stamped(tester, storage, home);
    final ledger = await storage.readText('$enrichFeedbackDir/dev1.jsonl');
    expect(jsonDecode(ledger.trim()), containsPair('decision', 'accept'));
    expect(jsonDecode(ledger.trim()), containsPair('linked', true));
    expect(jsonDecode(ledger.trim()), containsPair('origin', deviceOrigin));
    expect(storage.appended['$enrichFeedbackDir/dev1.jsonl'], [ledger]);
    expect(
      home.workspace.source,
      contains('#tylog.ref-note("kz")[Катя] приехала'),
    );
    // Now a link in the user's text: no row offers to unlink it.
    expect(find.byKey(const ValueKey('enrich-row-7-Катя')), findsNothing);
    expect(
      await storage.readText('notes/kz.typ'),
      contains('aliases: ("Катя",)'),
    );
    // The worker must not re-extract the note the user just linked.
    final mentions = (await readEnrichRecord(storage, _dayPath))!;
    expect(
      mentions['content_sha'],
      enrichContentSha(home.workspace.source as String),
    );
    await tester.pumpWidget(const SizedBox());
  }, variant: desktop);

  testWidgets('ignore records a durable decision without changing note text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final (home, storage) = await _mount(tester);
    final before = home.workspace.source as String;
    await _openChooser(tester, 'Катя');
    await tester.tap(find.text('Not a person/ignore'));
    await _pump(
      tester,
      () =>
          storage
              .text('$enrichFeedbackDir/dev1.jsonl')
              .contains('mention:ignore') &&
          find.byKey(const ValueKey('enrich-row-7-Катя')).evaluate().isEmpty,
    );
    final events = EnrichFeedback.parseLedger(
      await storage.readText('$enrichFeedbackDir/dev1.jsonl'),
    );
    expect(events.single.entity, 'mention:ignore');
    expect(events.single.accepted, isFalse);
    expect(
      stripAutoEntities(home.workspace.source as String).trim(),
      stripAutoEntities(before).trim(),
    );
    expect(find.byKey(const ValueKey('enrich-row-7-Катя')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  }, variant: phone);

  testWidgets('offers are shown once across refreshes and ledger reloads', (
    tester,
  ) async {
    final (_, storage) = await _mount(tester);
    Future<List<EnrichFeedback>> shown() async => EnrichFeedback.parseLedger(
      await storage.readText('$enrichShownDir/dev1.jsonl'),
    );
    final events = await shown();
    expect(
      events.map((e) => (e.surface, e.entity)),
      unorderedEquals([
        ('Катя', 'kz'),
        // A confident row is on screen and can be accepted too.
        ('IADE', 'iade'),
        ('Рома', ''),
        ('Катя приехала, обсудили IADE.', 'marker:fx'),
      ]),
    );
    expect(events.every((e) => e.note == _dayPath && e.shown), isTrue);
    expect(await storage.exists('$enrichFeedbackDir/dev1.jsonl'), isFalse);
    // A tap recomputes the view without re-logging the remaining offers.
    await _openChooser(tester, 'Катя');
    await tester.tap(find.widgetWithText(ListTile, 'katiazhuravlinova'));
    await _pump(
      tester,
      () =>
          storage
              .text('$enrichFeedbackDir/dev1.jsonl')
              .contains('"decision":"accept"') &&
          find.byKey(const ValueKey('enrich-row-7-Катя')).evaluate().isEmpty,
    );
    expect(await shown(), hasLength(4));
    final feedback = await storage.readText('$enrichFeedbackDir/dev1.jsonl');
    expect(jsonDecode(feedback.trim()), containsPair('decision', 'accept'));
    expect(feedback, isNot(contains('"decision":"shown"')));
    final ledger = events.map((e) => jsonEncode(e)).join('\n');
    await tester.pumpWidget(const SizedBox());
    await _mount(tester, shown: ledger);
    // A fixed wait: no offer must be logged again.
    await _pump(tester);
    // This is a fresh session whose note still contains all the offers.
    final dynamic fresh = tester.state(find.byType(HomeScreen));
    final freshLedger = await (fresh.workspace.vault as Vault).storage.readText(
      '$enrichShownDir/dev1.jsonl',
    );
    expect(EnrichFeedback.parseLedger(freshLedger), hasLength(4));
    await tester.pumpWidget(const SizedBox());
  }, variant: desktop);

  testWidgets('a confident suggestion can be linked inline', (tester) async {
    final (home, _) = await _mount(tester);
    expect(home.workspace.source, _day);
    await tester.tap(find.byKey(const ValueKey('enrich-row-7-IADE')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const ValueKey('enrich-menu-link')));
    await _pump(
      tester,
      () => (home.workspace.source as String).contains(
        '#tylog.ref-note("iade")[IADE]',
      ),
    );
    expect(home.workspace.source, contains('#tylog.ref-note("iade")[IADE]'));
    expect(home.workspace.source, isNot(contains(autoEntitiesMarker)));
    await tester.pumpWidget(const SizedBox());
  }, variant: desktop);

  testWidgets('removing a tag chip records the rejection', (tester) async {
    final (home, storage) = await _mount(tester);
    expect(home.workspace.source, _day);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('enrich-tag-design')),
        matching: find.byIcon(Icons.close),
      ),
    );
    await _pump(
      tester,
      () =>
          storage
              .text('$enrichFeedbackDir/dev1.jsonl')
              .contains('tag:design') &&
          find.byKey(const ValueKey('enrich-tag-design')).evaluate().isEmpty,
    );
    expect(home.workspace.source, isNot(contains('#tylog.tag("design")')));
    expect(home.workspace.source, isNot(contains('"design"')));
    final ledger = await storage.readText('$enrichFeedbackDir/dev1.jsonl');
    expect(jsonDecode(ledger.trim()), containsPair('entity', 'tag:design'));
    expect(find.byKey(const ValueKey('enrich-tag-design')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  }, variant: desktop);

  testWidgets('a phone leaves confident mentions for review', (tester) async {
    final (home, storage) = await _mount(tester);
    expect(home.workspace.source, _day);
    expect(find.byKey(const ValueKey('enrich-row-7-Катя')), findsOneWidget);
    await _openChooser(tester, 'Катя');
    await tester.tap(find.widgetWithText(ListTile, 'katiazhuravlinova'));
    await _pump(
      tester,
      () => (home.workspace.source as String).contains(
        '#tylog.ref-note("kz")[Катя]',
      ),
    );
    expect(home.workspace.source, contains('#tylog.ref-note("kz")[Катя]'));
    expect(home.workspace.source, isNot(contains(autoEntitiesMarker)));
    await tester.pumpWidget(const SizedBox());
  }, variant: phone);

  testWidgets('today remains unchanged and review still works', (tester) async {
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final today =
        'daily/${now.year}/${two(now.month)}/'
        '${now.year}-${two(now.month)}-${two(now.day)}.typ';
    final (home, _) = await _mount(tester, dayPath: today);
    expect(home.workspace.source, _day);
    expect(find.byKey(const ValueKey('enrich-row-7-Катя')), findsOneWidget);
    await _openChooser(tester, 'Катя');
    await tester.tap(find.widgetWithText(ListTile, 'katiazhuravlinova'));
    await _pump(
      tester,
      () => (home.workspace.source as String).contains(
        '#tylog.ref-note("kz")[Катя]',
      ),
    );
    expect(home.workspace.source, isNot(contains(autoEntitiesMarker)));
    await tester.pumpWidget(const SizedBox());
  }, variant: desktop);

  testWidgets('a fixit chip files the line under fixit and learns', (
    tester,
  ) async {
    final (home, storage) = await _mount(tester);
    final chip = find.byKey(const ValueKey('enrich-marker-fx-7'));
    expect(chip, findsOneWidget);
    await tester.tap(chip);
    await _pump(
      tester,
      () =>
          (home.workspace.source as String).contains(
            '#tylog.ref-note("fx")[fixit] Катя приехала',
          ) &&
          storage.text('$enrichFeedbackDir/dev1.jsonl').contains('marker:fx') &&
          chip.evaluate().isEmpty,
    );
    await _stamped(tester, storage, home);
    expect(
      home.workspace.source,
      contains('#tylog.ref-note("fx")[fixit] Катя приехала'),
    );
    final ledger = await storage.readText('$enrichFeedbackDir/dev1.jsonl');
    expect(jsonDecode(ledger.trim()), containsPair('entity', 'marker:fx'));
    expect(find.byKey(const ValueKey('enrich-marker-fx-7')), findsNothing);
    final mentions = (await readEnrichRecord(storage, _dayPath))!;
    expect(
      mentions['content_sha'],
      enrichContentSha(home.workspace.source as String),
    );
    await tester.pumpWidget(const SizedBox());
  }, variant: desktop);

  testWidgets('tapping the tag word offers removal too', (tester) async {
    final (home, storage) = await _mount(tester);
    await tester.tap(find.byKey(const ValueKey('enrich-tag-design')));
    await _pump(
      tester,
      () =>
          find.byKey(const ValueKey('enrich-tag-remove')).evaluate().isNotEmpty,
    );
    await tester.tap(find.byKey(const ValueKey('enrich-tag-remove')));
    await _pump(
      tester,
      () =>
          storage.text('$enrichFeedbackDir/dev1.jsonl').contains('tag:design'),
    );
    expect(home.workspace.source, isNot(contains('#tylog.tag("design")')));
    expect(
      await storage.readText('$enrichFeedbackDir/dev1.jsonl'),
      contains('tag:design'),
    );
    await tester.pumpWidget(const SizedBox());
  }, variant: desktop);

  testWidgets('a suggested tag can be added to the day', (tester) async {
    final (home, storage) = await _mount(tester);
    expect(home.workspace.source, isNot(contains('"design"')));
    await tester.tap(find.byKey(const ValueKey('enrich-tag-design')));
    await _pump(
      tester,
      () => find.byKey(const ValueKey('enrich-tag-add')).evaluate().isNotEmpty,
    );
    await tester.tap(find.byKey(const ValueKey('enrich-tag-add')));
    await _pump(
      tester,
      () =>
          (home.workspace.source as String).contains('"design"') &&
          storage
              .text('$enrichFeedbackDir/dev1.jsonl')
              .contains('"decision":"accept"'),
    );
    await _stamped(tester, storage, home);
    expect(home.workspace.source, contains('"design"'));
    // A tag is an answer, not new text: the mentions file is re-stamped so
    // the day's other suggestions are not treated as stale.
    final mentions = (await readEnrichRecord(storage, _dayPath))!;
    expect(
      mentions['content_sha'],
      enrichContentSha(await storage.readText(_dayPath)),
    );
    final ledger = await storage.readText('$enrichFeedbackDir/dev1.jsonl');
    final row = jsonDecode(ledger.trim().split('\n').last) as Map;
    expect(row['entity'], 'tag:design');
    expect(row['decision'], 'accept');
    await tester.pumpWidget(const SizedBox());
  }, variant: desktop);

  testWidgets('one decision at a time: a double tap records one accept', (
    tester,
  ) async {
    final (home, storage) = await _mount(tester);
    await _openChooser(tester, 'Катя');
    final candidate = find.widgetWithText(ListTile, 'katiazhuravlinova');
    await tester.tap(candidate);
    await tester.tap(candidate, warnIfMissed: false);
    await _pump(
      tester,
      () =>
          storage.text('$enrichFeedbackDir/dev1.jsonl').contains('"kz"') &&
          find.byKey(const ValueKey('enrich-row-7-Катя')).evaluate().isEmpty,
    );
    final ledger = await storage.readText('$enrichFeedbackDir/dev1.jsonl');
    expect(
      ledger.trim().split('\n').where((l) => l.contains('"kz"')),
      hasLength(1),
    );
    await tester.pumpWidget(const SizedBox());
  }, variant: desktop);

  testWidgets('skipping a line hides the daily count without feedback', (
    tester,
  ) async {
    final (_, storage) = await _mount(tester);
    // Skip line lives in the card's ⋮ menu (W68.12).
    await tester.tap(find.byKey(const ValueKey('enrich-more-7')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('enrich-skip-7')));
    await _pump(
      tester,
      () => find.byKey(const ValueKey('enrich-more-7')).evaluate().isEmpty,
    );
    expect(await storage.exists('$enrichFeedbackDir/dev1.jsonl'), isFalse);
    Navigator.of(tester.element(find.byType(EnrichReview).first)).pop();
    await _pump(
      tester,
      () =>
          find.byKey(const ValueKey('today-dock-incoming')).evaluate().isEmpty,
    );
    expect(find.byKey(const ValueKey('review-lines')), findsNothing);
    // The skipped line was the last count, so the dock is gone with it.
    expect(find.byKey(const ValueKey('today-dock-incoming')), findsNothing);
    expect(find.byKey(const ValueKey('enrich-row-7-Катя')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  }, variant: desktop);

  testWidgets('day chip opens Incoming filtered to that day', (tester) async {
    await _mount(tester);
    expect(_reviewTitle(), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(EnrichReview),
        matching: find.textContaining('Thu 22 Oct'),
      ),
      findsOneWidget,
    );
    expect(find.byType(EnrichReview), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  }, variant: desktop);

  testWidgets('Incoming pages through empty days before older suggestions', (
    tester,
  ) async {
    final (home, storage) = await _mount(tester);
    final notes = Map<String, NoteRef>.of(home.workspace.index.notesByPath);
    for (var n = 23; n <= 29; n++) {
      final date = '2026-10-$n';
      final path = 'daily/2026/10/$date.typ';
      notes[path] = _note(date, path, date, 'daily');
      await storage.writeText(path, _day);
      await storage.writeText(
        enrichMentionsPath(path),
        jsonEncode({
          'schema': 1,
          'note': path,
          'content_sha': enrichContentSha(_day),
          'mentions': [],
          'keywords': [],
          'markers': [],
        }),
      );
    }
    home.workspace.index = VaultIndex(
      notesByPath: notes,
      backlinksByTarget: const {},
    );
    Navigator.of(tester.element(find.byType(EnrichReview).first)).pop();
    await _pump(tester);
    await _openIncoming(tester);
    expect(find.byType(EnrichReview), findsNothing);
    expect(find.text('Show older'), findsOneWidget);
    await tester.tap(find.text('Show older'));
    await _pump(tester, () => find.byType(EnrichReview).evaluate().isNotEmpty);
    expect(find.byType(EnrichReview), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  }, variant: desktop);

  testWidgets(
    'Incoming groups all days newest first and acts on the selected day',
    (tester) async {
      final (home, storage) = await _mount(tester);
      const older = 'daily/2026/10/2026-10-21.typ';
      await tester.runAsync(() async {
        await storage.writeText(older, _day);
        final data = (await readEnrichRecord(storage, _dayPath))!;
        data['note'] = older;
        data['content_sha'] = enrichContentSha(_day);
        await storage.writeText(enrichMentionsPath(older), jsonEncode(data));
      });
      final oldIndex = home.workspace.index as VaultIndex;
      home.workspace.index = VaultIndex(
        notesByPath: {
          ...oldIndex.notesByPath,
          older: _note('2026-10-21', older, '2026-10-21', 'daily'),
        },
        backlinksByTarget: const {},
      );
      // The Suggestions count opens the full Incoming review.
      Navigator.of(tester.element(find.byType(EnrichReview).first)).pop();
      await _pump(tester);
      await _openIncoming(tester);
      await _reveal(tester, find.textContaining('Wed 21 Oct'));
      expect(find.textContaining('Wed 21 Oct'), findsOneWidget);
      Navigator.of(tester.element(find.byType(EnrichReview).first)).pop();
      await _pump(tester);
      await _openIncoming(tester);
      final newest = tester
          .getTopLeft(find.textContaining('Thu 22 Oct').last)
          .dy;
      // The list is lazy: the older day is either below or not built yet.
      final wed = find.textContaining('Wed 21 Oct');
      if (wed.evaluate().isNotEmpty) {
        expect(newest, lessThan(tester.getTopLeft(wed).dy));
      }
      await _reveal(tester, wed);
      final reviews = find.byKey(const ValueKey('enrich-row-7-Катя'));
      expect(reviews, findsNWidgets(2));
      await tester.ensureVisible(reviews.last);
      await tester.tap(reviews.last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const ValueKey('enrich-menu-other')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.widgetWithText(ListTile, 'katiazhuravlinova'));
      await _pump(
        tester,
        () =>
            storage.text(older).contains('#tylog.ref-note("kz")[Катя]') &&
            storage.text('$enrichFeedbackDir/dev1.jsonl').contains(older),
      );
      final olderSource = await tester.runAsync(() => storage.readText(older));
      expect(olderSource, contains('#tylog.ref-note("kz")[Катя]'));
      expect(home.workspace.source, _day);
      final ledger = await tester.runAsync(
        () => storage.readText('$enrichFeedbackDir/dev1.jsonl'),
      );
      expect(jsonDecode(ledger!.trim()), containsPair('note', older));
      await tester.pumpWidget(const SizedBox());
    },
    variant: desktop,
  );

  testWidgets('a title and tags heard in a recording have their own buttons', (
    tester,
  ) async {
    final (home, storage) = await _mount(tester);
    const path = 'notes/audio.typ';
    await tester.runAsync(() async {
      await storage.writeText(path, '= Recording\n');
      await storage.writeText(
        '_system/enrich/audio/a.json',
        jsonEncode({
          'note': path,
          'items': [
            {'id': 'audio:a', 'text': 'Talk with Ana', 'kind': 'alias'},
            {'id': 'audio:b', 'text': 'garden', 'kind': 'tags'},
          ],
        }),
      );
    });
    final oldIndex = home.workspace.index as VaultIndex;
    home.workspace.index = VaultIndex(
      notesByPath: {
        ...oldIndex.notesByPath,
        path: _note('audio-id', path, 'Recording', 'audio'),
      },
      backlinksByTarget: const {},
    );
    Navigator.of(tester.element(find.byType(EnrichReview).first)).pop();
    await _pump(tester);
    await _openIncoming(tester);
    for (final label in ['Set title', 'Add tags']) {
      await _reveal(tester, find.text(label));
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('Add task'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('audio proposal is accepted into its note and recorded', (
    tester,
  ) async {
    final (home, storage) = await _mount(tester);
    const path = 'notes/audio.typ';
    const source =
        '#import "/_system/tylog.typ" as tylog\n#show: tylog.note.with(id: "audio-id", title: "Recording", kind: "audio")\n\n= Recording\n\nFrom: #tylog.ref-note("2026-10-22")[Today]\nFrom: #tylog.ref-note("kz")[Katia]\n';
    await tester.runAsync(() async {
      await storage.writeText(path, source);
      await storage.writeText(
        '_system/enrich/audio/a.json',
        jsonEncode({
          'note': path,
          'items': [
            {
              'id': 'audio:abc',
              'text': 'Send notes',
              'date': '2026-11-06',
              'kind': 'agenda',
            },
            {'id': 'audio:def', 'text': 'Call back', 'kind': 'task'},
          ],
        }),
      );
    });
    final oldIndex = home.workspace.index as VaultIndex;
    home.workspace.index = VaultIndex(
      notesByPath: {
        ...oldIndex.notesByPath,
        path: _note('audio-id', path, 'Recording', 'audio'),
      },
      backlinksByTarget: const {},
    );
    Navigator.of(tester.element(find.byType(EnrichReview).first)).pop();
    await _pump(tester);
    await _openIncoming(tester);
    await _reveal(tester, find.text('Add to agenda'));
    await tester.tap(find.text('Add to agenda'));
    await _pump(
      tester,
      () =>
          storage.text(path).contains('Send notes') &&
          storage
              .text('_system/decisions/dev1.jsonl')
              .contains('"action":"accepted"') &&
          find.text('Add to agenda').evaluate().isEmpty,
    );
    final saved = await tester.runAsync(() => storage.readText(path));
    expect(saved, startsWith(source));
    expect(saved, contains('text: "Send notes"'));
    expect(saved, contains('due: "2026-11-06"'));
    expect(saved, contains('assignees: ("kz",)'));
    await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('audio_proposal_');
      addTearDown(() => deleteTempDir(dir));
      await Directory('${dir.path}/_system').create();
      await File('typst/tylog/lib.typ').copy('${dir.path}/_system/tylog.typ');
      await File('${dir.path}/audio.typ').writeAsString(saved!);
      final result = await Process.run('typst', [
        'compile',
        '--root',
        dir.path,
        '${dir.path}/audio.typ',
        '${dir.path}/audio.pdf',
      ]);
      expect(result.exitCode, 0, reason: result.stderr.toString());
    });
    final reject = find.byTooltip('Reject audio proposal');
    await _reveal(tester, reject);
    await tester.tap(reject);
    await _pump(
      tester,
      () =>
          storage
              .text('_system/decisions/dev1.jsonl')
              .contains('"action":"rejected"') &&
          reject.evaluate().isEmpty,
    );
    final ledger = await tester.runAsync(
      () => storage.readText('_system/decisions/dev1.jsonl'),
    );
    expect(ledger, contains('"action":"accepted"'));
    expect(ledger, contains('"action":"rejected"'));
    expect(
      await tester.runAsync(() => storage.readText(path)),
      isNot(contains('Call back')),
    );
    await tester.pumpWidget(const SizedBox());
  }, variant: desktop);

  testWidgets('a timed screenshot item becomes an event file in Calendar', (
    tester,
  ) async {
    final (home, storage) = await _mount(tester);
    const path = 'screenshots/2026/11/shot-x.typ';
    const source =
        '#import "/_system/tylog.typ" as tylog\n#show: tylog.note.with(id: "shot-x", title: "Invite", kind: "screenshot")\n\n== Text\n\nJantar 12 Nov 20:30\n';
    await tester.runAsync(() async {
      await storage.writeText(path, source);
      await storage.writeText(
        '_system/enrich/actions/shot-x.json',
        jsonEncode({
          'schema': 1,
          'note': path,
          'items': [
            {
              'id': 'shot:shot-x:0',
              'title': 'Jantar',
              'text': 'Jantar 20:30 · Tomar',
              'kind': 'agenda',
              'date': '2026-11-12',
              'time': '20:30',
              'place': 'Tomar',
            },
          ],
        }),
      );
    });
    final oldIndex = home.workspace.index as VaultIndex;
    home.workspace.index = VaultIndex(
      notesByPath: {
        ...oldIndex.notesByPath,
        path: _note('shot-x', path, 'Invite', 'screenshot'),
      },
      backlinksByTarget: const {},
    );
    Navigator.of(tester.element(find.byType(EnrichReview).first)).pop();
    await _pump(tester);
    await _openIncoming(tester);
    await _reveal(tester, find.text('Jantar 20:30 · Tomar'));
    expect(find.text('Jantar 20:30 · Tomar'), findsOneWidget);
    await _reveal(tester, find.text('Add to agenda'));
    await tester.tap(find.text('Add to agenda'));
    await _pump(
      tester,
      () =>
          storage.text('events/2026/11/shot-shot-x-0.typ').isNotEmpty &&
          storage
              .text('_system/decisions/dev1.jsonl')
              .contains('"source":"screenshot"'),
    );
    final event = await tester.runAsync(
      () => storage.readText('events/2026/11/shot-shot-x-0.typ'),
    );
    expect(event, contains('kind: "event"'));
    expect(event, contains('title: "Jantar"'));
    expect(event, contains('date: "2026-11-12"'));
    expect(event, contains('2026-11-12T20:30'));
    expect(event, contains('Tomar'));
    expect(
      await tester.runAsync(() => storage.readText(path)),
      source,
      reason: 'the screenshot note is not edited',
    );
    final ledger = await tester.runAsync(
      () => storage.readText('_system/decisions/dev1.jsonl'),
    );
    expect(ledger, contains('"source":"screenshot"'));
    await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('shot_event_');
      addTearDown(() => deleteTempDir(dir));
      await Directory('${dir.path}/_system').create();
      await File('typst/tylog/lib.typ').copy('${dir.path}/_system/tylog.typ');
      await File('${dir.path}/event.typ').writeAsString(event!);
      final result = await Process.run('typst', [
        'compile',
        '--root',
        dir.path,
        '${dir.path}/event.typ',
        '${dir.path}/event.pdf',
      ]);
      expect(result.exitCode, 0, reason: result.stderr.toString());
    });
    await tester.pumpWidget(const SizedBox());
  }, variant: desktop);

  testWidgets('an event ahead of its screenshot goes to the calendar by itself', (
    tester,
  ) async {
    final (home, storage) = await _mount(tester);
    // The day note [_mount] leaves open.
    const today = '2026-10-22';
    const soon = '2026-10-25';
    const path = 'screenshots/2026/11/shot-y.typ';
    const source =
        '#import "/_system/tylog.typ" as tylog\n#show: tylog.note.with(id: "shot-y", title: "Invite", kind: "screenshot", date: "$today")\n\n== Text\n\nJantar $soon 20:30\n';
    Map<String, Object?> item(int n, String title, String date) => {
      'id': 'shot:shot-y:$n',
      'title': title,
      'text': title,
      'kind': 'agenda',
      'date': date,
      'time': '20:30',
      'place': 'Tomar',
    };
    await tester.runAsync(() async {
      await storage.writeText(path, source);
      await storage.writeText(
        '_system/enrich/actions/shot-y.json',
        jsonEncode({
          'schema': 1,
          'note': path,
          'items': [
            item(0, 'Jantar', soon),
            item(1, 'JANTAR!', soon),
            item(2, 'Old post', '2024-05-01'),
          ],
        }),
      );
    });
    Navigator.of(tester.element(find.byType(EnrichReview).first)).pop();
    final oldIndex = home.workspace.index as VaultIndex;
    home.workspace.index = VaultIndex(
      notesByPath: {
        ...oldIndex.notesByPath,
        path: NoteRef(
          id: 'shot-y',
          path: path,
          title: 'Invite',
          kind: 'screenshot',
          date: today,
          outgoingLinks: const [],
          properties: const {'captured_at': '2026-10-22T09:07:00'},
        ),
      },
      backlinksByTarget: const {},
    );
    home.workspace.notifyListeners();
    const event = 'events/2026/10/shot-shot-y-0.typ';
    for (var i = 0; i < 50; i++) {
      await _pump(tester);
      if (await tester.runAsync(() => storage.exists(event)) ?? false) break;
    }
    await _pump(tester);
    final saved = await tester.runAsync(() => storage.readText(event));
    expect(saved, contains('title: "Jantar"'));
    expect(saved, contains('"found_on": "$today"'));
    expect(find.byType(SnackBar), findsNothing);
    expect(
      await tester.runAsync(
        () => storage.exists(event.replaceFirst('-0.typ', '-1.typ')),
      ),
      isFalse,
      reason: 'the same event twice is one entry',
    );
    final ledger = await tester.runAsync(
      () => storage.readText('_system/decisions/dev1.jsonl'),
    );
    expect(ledger, contains('"item":"shot:shot-y:0"'));
    expect(ledger, contains('"item":"shot:shot-y:1"'));
    expect(ledger, isNot(contains('shot:shot-y:2')));

    final index = home.workspace.index as VaultIndex;
    home.workspace.index = VaultIndex(
      notesByPath: {...index.notesByPath, event: scanNote(event, saved!)},
      backlinksByTarget: const {},
    );
    home.workspace.notifyListeners();
    await _pump(tester);
    Future<void> settle(bool Function(bool exists) done) async {
      for (var i = 0; i < 50; i++) {
        await _pump(tester);
        final exists = await tester.runAsync(() => storage.exists(event));
        if (done(exists ?? false)) return;
      }
    }

    await tester.tap(find.byKey(const ValueKey('today-dock-incoming')));
    await tester.pumpAndSettle();
    await tester.longPress(find.byKey(const ValueKey(event)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove from calendar'));
    await settle((exists) => !exists);
    expect(await tester.runAsync(() => storage.exists(event)), isFalse);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo'));
    await settle((exists) => exists);
    expect(await tester.runAsync(() => storage.readText(event)), saved);
    await _pump(tester);
    await tester.pumpWidget(const SizedBox());
  }, variant: desktop);

  testWidgets('a Fill info draft is added to its page from Incoming', (
    tester,
  ) async {
    final (home, storage) = await _mount(tester);
    const path = 'notes/castle.typ';
    const source =
        '#import "/_system/tylog.typ" as tylog\n#show: tylog.note.with(id: "castle", title: "Castle", kind: "place")\n\n= Castle\n';
    await tester.runAsync(() async {
      await storage.writeText(path, source);
      await storage.writeText(
        '_system/enrich/fill/castle.json',
        jsonEncode({
          'note': path,
          'title': 'Castle',
          'generated_at': 't1',
          'properties': {'type': 'castle'},
          'sections': {'Кратко': 'Замок на холме.'},
          'sources': ['https://pt.wikipedia.org/wiki/X'],
        }),
      );
    });
    final oldIndex = home.workspace.index as VaultIndex;
    home.workspace.index = VaultIndex(
      notesByPath: {
        ...oldIndex.notesByPath,
        path: _note('castle', path, 'Castle', 'place'),
      },
      backlinksByTarget: const {},
    );
    Navigator.of(tester.element(find.byType(EnrichReview).first)).pop();
    await _pump(tester);
    await _openIncoming(tester);
    await _reveal(tester, find.text('Info for Castle'));
    expect(find.text('Info for Castle'), findsOneWidget);
    await _reveal(tester, find.text('Add to page'));
    await tester.tap(find.text('Add to page'));
    await _pump(
      tester,
      () =>
          storage.text(path).contains('Кратко') &&
          storage
              .text('_system/decisions/dev1.jsonl')
              .contains('"source":"fill"') &&
          find.text('Info for Castle').evaluate().isEmpty,
    );
    final saved = await tester.runAsync(() => storage.readText(path));
    expect(saved, contains('"type": "castle"'));
    expect(saved, contains('== Кратко\n\nЗамок на холме.'));
    expect(
      await tester.runAsync(
        () => storage.readText('_system/decisions/dev1.jsonl'),
      ),
      contains('"source":"fill"'),
    );
    expect(find.text('Info for Castle'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  }, variant: desktop);

  testWidgets('an answer the vault cannot take is kept and written later', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final support = Directory.systemTemp.createTempSync('answers');
    addTearDown(() => deleteTempDir(support));
    final platform = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Support(support.path);
    addTearDown(() => PathProviderPlatform.instance = platform);
    const ledger = '$enrichFeedbackDir/dev1.jsonl';
    final (home, storage) = await _mount(tester, vaultId: 'v1');
    storage.readOnly = enrichFeedbackDir;
    await _openChooser(tester, 'Катя');
    await tester.tap(find.widgetWithText(ListTile, 'katiazhuravlinova'));
    await _pump(
      tester,
      () => find.textContaining('not saved in the vault').evaluate().isNotEmpty,
    );
    expect(
      home.workspace.source,
      contains('#tylog.ref-note("kz")[Катя] приехала'),
    );
    expect(find.textContaining('not saved in the vault'), findsOneWidget);
    expect(storage.text(ledger), isEmpty);
    final index = home.workspace.index as VaultIndex;
    final registry = home.vaultRegistry as VaultRegistry;
    await tester.pumpWidget(const SizedBox());
    await _pump(tester);

    // A new start, with a vault that takes the file again.
    storage.readOnly = null;
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
    );
    await _pump(tester);
    final dynamic next = tester.state(find.byType(HomeScreen));
    next.vaultRegistry = registry;
    next.workspace.vault = Vault.withStorage(storage);
    next.workspace.entry = const VaultEntry(id: 'v1', name: 'Test', path: '');
    next.workspace.index = index;
    next.workspace.notifyListeners();
    await _pump(tester, () => storage.text(ledger).isNotEmpty);
    final row = jsonDecode(storage.text(ledger).trim()) as Map;
    expect(row, containsPair('decision', 'accept'));
    expect(row, containsPair('linked', true));
    expect(support.listSync(recursive: true).whereType<File>(), isEmpty);
    await tester.pumpWidget(const SizedBox());
  }, variant: desktop);

  testWidgets('a page filled without its decision says the page changed', (
    tester,
  ) async {
    final (home, storage) = await _mount(tester);
    const path = 'notes/castle.typ';
    await tester.runAsync(() async {
      await storage.writeText(
        path,
        '#import "/_system/tylog.typ" as tylog\n#show: tylog.note.with(id: "castle", title: "Castle", kind: "place")\n\n= Castle\n',
      );
      await storage.writeText(
        '_system/enrich/fill/castle.json',
        jsonEncode({
          'note': path,
          'title': 'Castle',
          'generated_at': 't1',
          'sections': {'Кратко': 'Замок на холме.'},
        }),
      );
    });
    final oldIndex = home.workspace.index as VaultIndex;
    home.workspace.index = VaultIndex(
      notesByPath: {
        ...oldIndex.notesByPath,
        path: _note('castle', path, 'Castle', 'place'),
      },
      backlinksByTarget: const {},
    );
    Navigator.of(tester.element(find.byType(EnrichReview).first)).pop();
    await _pump(tester);
    await _openIncoming(tester);
    storage.readOnly = '_system/decisions';
    await _reveal(tester, find.text('Add to page'));
    await tester.tap(find.text('Add to page'));
    final changed = find.textContaining('The page was changed');
    await _pump(tester, () => storage.text(path).contains('Кратко'));
    await _pump(tester);
    // The sentence is at the top of the sheet, above the cards.
    await tester.scrollUntilVisible(
      changed,
      -200,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('enrich-sheet-scroll')),
        matching: find.byType(Scrollable),
      ),
    );
    expect(changed, findsOneWidget);
    expect(find.textContaining('Nothing was saved'), findsNothing);

    // The card is still there; a second tap adds nothing twice.
    storage.readOnly = null;
    await _reveal(tester, find.text('Add to page'));
    await tester.tap(find.text('Add to page'));
    await _pump(
      tester,
      () => storage.text('_system/decisions/dev1.jsonl').isNotEmpty,
    );
    expect('Замок на холме.'.allMatches(storage.text(path)), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  }, variant: desktop);

  testWidgets('an ignored suggestion the vault cannot take says it waits', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final (_, storage) = await _mount(tester);
    storage.readOnly = enrichFeedbackDir;
    await _openChooser(tester, 'Катя');
    await tester.tap(find.text('Not a person/ignore'));
    final waits = find.textContaining('not saved in the vault');
    await _pump(tester, () => waits.evaluate().isNotEmpty);
    expect(waits, findsOneWidget);
    expect(storage.text('$enrichFeedbackDir/dev1.jsonl'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  }, variant: desktop);

  testWidgets('an agent change without its decision says the page changed', (
    tester,
  ) async {
    final (_, storage) = await _mount(tester);
    const path = 'notes/iade.typ';
    final before = storage.text(path);
    await saveAgentProposal(
      storage,
      tool: 'edit_note',
      client: 'codex',
      title: 'IADE',
      edits: [AgentEdit.between(path, before, '${before}Agent wrote this.\n')],
    );
    Navigator.of(tester.element(find.byType(EnrichReview).first)).pop();
    await _pump(tester);
    await _openIncoming(tester);
    storage.readOnly = '_system/decisions';
    await _reveal(tester, find.textContaining('codex · Agent wrote'));
    await tester.tap(find.byTooltip('Accept change'));
    await _pump(tester, () => storage.text(path).contains('Agent wrote this.'));
    await _pump(tester);
    final changed = find.textContaining('The page was changed');
    await tester.scrollUntilVisible(
      changed,
      -200,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('enrich-sheet-scroll')),
        matching: find.byType(Scrollable),
      ),
    );
    expect(changed, findsOneWidget);
    expect(find.textContaining('Nothing was saved'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  }, variant: desktop);

  testWidgets('a note edited since extraction is left alone', (tester) async {
    final (home, storage) = await _mount(tester);
    expect(home.workspace.source, isNot(contains(autoEntitiesMarker)));
    const edited = '$_day\nnew line\n';
    await storage.writeText(_dayPath, edited);
    home.workspace.replaceNote(_dayPath, edited);
    home.workspace.notifyListeners();
    // A fixed wait: the note must stay as it is, so no state marks the end.
    await _pump(tester);
    expect(home.workspace.source, edited);
    await tester.pumpWidget(const SizedBox());
  }, variant: desktop);
}

class _MemoryStorage extends VaultStorage {
  final Map<String, Uint8List> _files = {};
  final appended = <String, List<String>>{};

  /// Appends below this folder fail while it is set.
  String? readOnly;

  /// What is in [path] now, empty when there is no file; for a wait.
  String text(String path) => utf8.decode(_files[path] ?? const <int>[]);

  @override
  Future<void> appendBytes(String path, List<int> bytes) async {
    if (readOnly case final folder? when path.startsWith(folder)) {
      throw FileSystemException('read-only', path);
    }
    appended.putIfAbsent(path, () => []).add(utf8.decode(bytes));
    await super.appendBytes(path, bytes);
  }

  final Set<String> _directories = {''};

  @override
  Future<void> createDirectory(String path) async {
    if (path.isEmpty) return;
    final parts = path.split('/');
    for (var i = 1; i <= parts.length; i++) {
      _directories.add(parts.take(i).join('/'));
    }
  }

  @override
  Future<void> delete(String path) async {
    _files.removeWhere((key, _) => key == path || key.startsWith('$path/'));
  }

  @override
  Future<bool> exists(String path) async =>
      _files.containsKey(path) || _directories.contains(path);

  @override
  Future<String> hash(String path) async =>
      sha256.convert(_files[path]!).toString();

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async {
    final prefix = path.isEmpty ? '' : '$path/';
    bool included(String candidate) =>
        candidate.startsWith(prefix) &&
        candidate != path &&
        (recursive || !candidate.substring(prefix.length).contains('/'));
    return [
      for (final directory in _directories)
        if (included(directory))
          VaultStorageEntry(path: directory, isDirectory: true),
      for (final entry in _files.entries)
        if (included(entry.key))
          VaultStorageEntry(
            path: entry.key,
            isDirectory: false,
            size: entry.value.length,
            modified: DateTime.utc(2026, 7, 14),
          ),
    ];
  }

  @override
  Future<Uint8List> readBytes(String path) async => _files[path]!;

  @override
  Future<VaultStorageEntry?> stat(String path) async {
    final bytes = _files[path];
    if (bytes != null) {
      return VaultStorageEntry(
        path: path,
        isDirectory: false,
        size: bytes.length,
        modified: DateTime.utc(2026, 7, 14),
      );
    }
    return _directories.contains(path)
        ? VaultStorageEntry(path: path, isDirectory: true)
        : null;
  }

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    final slash = path.lastIndexOf('/');
    if (slash > 0) await createDirectory(path.substring(0, slash));
    _files[path] = Uint8List.fromList(bytes);
  }
}
