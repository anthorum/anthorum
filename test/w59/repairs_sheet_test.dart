// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/enrich_review.dart';
import 'package:anthorum/widgets/loading.dart';
import 'package:anthorum_core/anthorum_core.dart';
// ignore: unused_import
import '../support/settle.dart';

Future<void> _emptyStartup() async {}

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
  String? health,
}) async {
  final storage = _MemoryStorage();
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
/// lines need. Without [until] the wait is fixed: only for closing a sheet.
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
  // The lazy list's extent grows as rows build (taller heal cards, W67.D-11),
  // so one ensureVisible can stop short of the buttons.
  for (var i = 0; i < 20 && finder.hitTestable().evaluate().isEmpty; i++) {
    await tester.drag(
      find.byKey(const ValueKey('enrich-sheet-scroll')),
      const Offset(0, -200),
    );
    await tester.pump();
  }
}

Future<void> _openIncoming(WidgetTester tester) async {
  final dock = find.byKey(const ValueKey('today-dock-incoming'));
  await settleUntil(tester, () => dock.evaluate().isNotEmpty);
  await tester.tap(dock);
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

const _postHeader =
    '#import "/_system/tylog.typ" as tylog\n\n'
    '#show: tylog.note.with(id: "post", title: "post")\n\n';
const _broken = 'see #tylog.ref-note("abc-2")[the post] end';
const _fixed = 'see the post end';

Future<(dynamic, _MemoryStorage)> _repairFixture(
  WidgetTester tester, {
  String body = _broken,
  bool degraded = false,
  HealRecord? recent,
  bool viaMore = false,
}) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final (home, storage) = await _mount(tester);
  Navigator.of(tester.element(find.byType(EnrichReview).first)).pop();
  await _pump(tester);
  home.workspace.deviceId = 'dev1';
  await storage.writeText(
    'notes/abc.typ',
    '#import "/_system/tylog.typ" as tylog\n\n'
        '#show: tylog.note.with(id: "abc", title: "abc")\n',
  );
  await storage.writeText('notes/post.typ', '$_postHeader$body');
  if (recent != null) {
    await appendHealRecords(storage, 'dev1', [recent]);
  }
  if (degraded) {
    for (var i = 0; i < 101; i++) {
      await storage.writeText('notes/degraded$i.typ', 'no metadata $i');
    }
  }
  home.workspace.index = await tester.runAsync(() => scanVaultStorage(storage));
  if (degraded) {
    final index = home.workspace.index as VaultIndex;
    home.workspace.index = VaultIndex(
      notesByPath: index.notesByPath,
      backlinksByTarget: index.backlinksByTarget,
      problems: List.generate(
        101,
        (i) => PkmsProblem(
          code: 'metadata-fallback',
          severity: PkmsSeverity.warning,
          subject: 'notes/degraded$i.typ',
          message: 'fallback',
        ),
      ),
    );
  }
  if (viaMore) {
    // More lists Review with AI helpers on; Today's Incoming always links it.
    home.workspace.enabledExtensions.value = {'ai'};
    await tester.pumpAndSettle();
    await tester.tap(find.text('More').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await _pump(tester, _incomingLoaded);
  } else {
    await _openIncoming(tester);
  }
  return (home, storage);
}

// A mutation refreshes the index, which reconciles reminders through the plugin.
class _NoNotifications extends FlutterLocalNotificationsPlatform
    with MockPlatformInterfaceMixin {
  @override
  Future<void> cancelAll() async {}
}

void main() {
  FlutterLocalNotificationsPlatform.instance = _NoNotifications();
  // FR device pass 2026-12-03: Today links the sheet only on days with
  // incoming items, so More > Review is the way in on a quiet day.
  testWidgets('More > Review opens the sheet with Repairs', (tester) async {
    await _repairFixture(tester, viaMore: true);
    final scroll = find.descendant(
      of: find.byKey(const ValueKey('enrich-sheet-scroll')),
      matching: find.byType(Scrollable),
    );
    for (var i = 0; i < 20 && find.text('Repairs').evaluate().isEmpty; i++) {
      await tester.drag(scroll, const Offset(0, -300));
      await tester.pump();
    }
    expect(find.text('Repairs'), findsOneWidget);
  });

  testWidgets('Incoming shows a reachable dead link repair', (tester) async {
    final (home, _) = await _repairFixture(tester);
    final cards = await home.workspace.loadHealCards();
    expect(
      cards.cards.where((card) => card.record.detector == 'drop-link'),
      hasLength(1),
    );
    final scroll = find.descendant(
      of: find.byKey(const ValueKey('enrich-sheet-scroll')),
      matching: find.byType(Scrollable),
    );
    for (var i = 0; i < 20 && find.text('Repairs').evaluate().isEmpty; i++) {
      await tester.drag(scroll, const Offset(0, -300));
      await tester.pump();
    }
    expect(find.text('Repairs'), findsOneWidget);
    await _reveal(tester, find.text('Repairs'));
    expect(find.text('Repairs'), findsOneWidget);
    await _reveal(tester, find.text('Dead link'));
    expect(find.text('Dead link'), findsOneWidget);
    final repair = find.ancestor(
      of: find.text('Dead link'),
      matching: find.byKey(
        Key(
          'heal-card-${cards.cards.firstWhere((card) => card.record.detector == 'drop-link').record.id}',
        ),
      ),
    );
    expect(
      find.descendant(of: repair, matching: find.text("Unlink 'abc-2'")),
      findsOneWidget,
    );
  });

  for (final action in ['accept', 'decline', 'later']) {
    testWidgets('$action removes a repair and records the decision', (
      tester,
    ) async {
      final (home, storage) = await _repairFixture(tester);
      final cards = await home.workspace.loadHealCards();
      final id = cards.cards.single.record.id as String;
      final button = find.byKey(Key('heal-$action-$id'));
      await _reveal(tester, button);
      await tester.tap(button);
      final status = switch (action) {
        'accept' => 'accepted',
        'decline' => 'rejected',
        _ => 'ignored',
      };
      final post = '$_postHeader${action == 'accept' ? _fixed : _broken}';
      await _pump(
        tester,
        () =>
            storage.healStatus == status &&
            storage.text('notes/post.typ') == post &&
            find.byKey(Key('heal-card-$id')).evaluate().isEmpty,
      );
      final records = parseHealLog(
        await storage.readText('_system/heal/dev1.jsonl'),
      );
      expect(records.last.status, status);
      expect(await storage.readText('notes/post.typ'), post);
      expect(find.byKey(Key('heal-card-$id')), findsNothing);
      final remaining = await home.workspace.loadHealCards();
      expect(remaining.cards.where((card) => card.record.id == id), isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a tap during a save says so, and closing the sheet is safe', (
    tester,
  ) async {
    final (home, storage) = await _repairFixture(tester);
    final cards = await home.workspace.loadHealCards();
    final id = cards.cards.single.record.id as String;
    final later = find.byKey(Key('heal-later-$id'));
    await _reveal(tester, later);
    final gate = Completer<void>();
    storage.gate = gate.future;
    await tester.tap(later);
    await tester.pump();
    await tester.tap(later);
    await tester.pump();
    await tester.drag(
      find.byKey(const ValueKey('enrich-sheet-scroll')),
      const Offset(0, 3000),
    );
    await tester.pump();
    expect(
      find.text('Your last answer was still being saved. Tap again.'),
      findsOneWidget,
    );
    Navigator.of(
      tester.element(find.byKey(const ValueKey('enrich-sheet-scroll'))),
    ).pop();
    await _pump(tester);
    gate.complete();
    await _pump(tester, () => storage.healStatus == 'ignored');
    expect(tester.takeException(), isNull);
    // The second tap wrote nothing.
    expect(storage.appended['_system/heal/dev1.jsonl'], hasLength(1));
  });

  testWidgets('recent auto-fix can be undone', (tester) async {
    final record = HealRecord(
      id: 'recent-fix',
      detector: 'drop-link',
      tier: 1,
      status: 'applied',
      at: DateTime.now().toUtc().toIso8601String(),
      device: 'dev1',
      subject: 'notes/post.typ',
      edits: [
        HealEdit(
          path: 'notes/post.typ',
          start: _postHeader.length,
          before: _broken,
          after: _fixed,
        ),
      ],
    );
    final (_, storage) = await _repairFixture(
      tester,
      body: _fixed,
      recent: record,
    );
    await _reveal(tester, find.text('Recently auto-fixed'));
    expect(find.text('Recently auto-fixed'), findsOneWidget);
    final undo = find.byKey(Key('heal-undo-${record.id}'));
    await _reveal(tester, undo);
    await tester.tap(undo);
    await _pump(
      tester,
      () =>
          storage.healStatus == 'reverted' &&
          storage.text('notes/post.typ') == '$_postHeader$_broken' &&
          find.byKey(Key('heal-undo-${record.id}')).evaluate().isEmpty,
    );
    expect(await storage.readText('notes/post.typ'), '$_postHeader$_broken');
    expect(
      parseHealLog(
        await storage.readText('_system/heal/dev1.jsonl'),
      ).last.status,
      'reverted',
    );
    expect(find.byKey(Key('heal-undo-${record.id}')), findsNothing);
  });

  testWidgets('empty Incoming has no Repairs section', (tester) async {
    final (home, storage) = await _repairFixture(tester, body: _fixed);
    Navigator.of(tester.element(find.byType(EnrichReview).first)).pop();
    const quietDay =
        '#import "/_system/tylog.typ" as tylog\n'
        '#show: tylog.note.with(id: "2026-10-22", title: "2026-10-22", kind: "daily")\n\n'
        '= 2026-10-22\n\nA quiet day.\n';
    await storage.writeText(_dayPath, quietDay);
    home.workspace.replaceNote(_dayPath, quietDay);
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
    home.workspace.index = await tester.runAsync(
      () => scanVaultStorage(storage),
    );
    await _pump(tester);
    await _openIncoming(tester);
    expect(find.text('No suggestions'), findsOneWidget);
    expect(find.text('Repairs'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('degraded index hides Repairs without an error', (tester) async {
    final (home, _) = await _repairFixture(tester, degraded: true);
    final result = await home.workspace.loadHealCards();
    expect(result.refused, isNotNull);
    final scroll = find.descendant(
      of: find.byKey(const ValueKey('enrich-sheet-scroll')),
      matching: find.byType(Scrollable),
    );
    for (var i = 0; i < 20; i++) {
      expect(find.text('Repairs'), findsNothing);
      expect(find.text('Could not load suggestions'), findsNothing);
      await tester.drag(scroll, const Offset(0, -300));
      await tester.pump();
    }
    expect(tester.takeException(), isNull);
  });
}

class _MemoryStorage extends VaultStorage {
  final Map<String, Uint8List> _files = {};
  final appended = <String, List<String>>{};

  /// What is in [path] now, empty when there is no file; for a wait.
  String text(String path) => utf8.decode(_files[path] ?? const <int>[]);
  String? get healStatus =>
      parseHealLog(text('_system/heal/dev1.jsonl')).lastOrNull?.status;

  /// Writes to the repair log and the suggestion request wait for this.
  Future<void>? gate;

  @override
  Future<void> appendBytes(String path, List<int> bytes) async {
    if (path.startsWith('_system/heal/')) await gate;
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
