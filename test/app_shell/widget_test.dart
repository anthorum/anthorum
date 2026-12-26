import 'dart:async';
import 'dart:convert';
import 'dart:io';

// ignore_for_file: depend_on_referenced_packages

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/nextcloud_connect_dialog.dart';
import 'package:anthorum/widgets/start_page.dart';
import 'package:anthorum/widgets/add_to_note_sheet.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/kind_registry.dart';
import 'package:anthorum/widgets/audio_note_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:anthorum_core/anthorum_core.dart' show boardColumnLabel;
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/article_jobs.dart';
import 'package:anthorum/controlled_editor.dart';
import 'package:anthorum_ui/graph.dart';
import 'package:anthorum/knowledge_screen.dart';
import 'package:anthorum/extensions.dart';
import 'package:anthorum/main.dart';
import 'package:anthorum/models.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/retrieval/cosine_search.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/saved_searches.dart';
import 'package:anthorum_core/search_index.dart';
import 'package:anthorum_core/scanner.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show Mount, MountSource, buildRepoMap;
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/widgets/work_surface.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum/favorites.dart';
import 'package:anthorum_ui/table/list_shell.dart' show ListAction;
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum/widgets/task_clock.dart';
import 'package:anthorum/widgets/virtual_plain_editor.dart';
import 'package:anthorum/widgets/idea_hub.dart';
import 'package:anthorum/widgets/task_row.dart';
import 'package:typst_flutter/typst_flutter.dart';

import '../support/main_places.dart';
import '../support/settle.dart';

class _StartupHttp extends HttpOverrides {
  int calls = 0;
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    calls++;
    throw StateError('test startup attempted HTTP');
  }
}

class _FakeNotificationsPlatform extends FlutterLocalNotificationsPlatform
    with MockPlatformInterfaceMixin {
  @override
  Future<void> cancelAll() async {}

  @override
  Future<void> zonedSchedule({
    required int id,
    String? title,
    String? body,
    required dynamic scheduledDate,
    String? payload,
    dynamic matchDateTimeComponents,
  }) async {}
}

Future<void> setViewMode(WidgetTester tester, String mode) async {
  await tester.tap(find.byTooltip('Read or edit'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(mode).last);
  await tester.pump();
}

Future<void> openSource(WidgetTester tester) => setViewMode(tester, 'Source');

Future<void> openMagicAction(WidgetTester tester, String label) async {
  // The dock slides open over 150ms after the editor gains focus; let it
  // finish before aiming at its buttons.
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('Add to page'));
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(
    find.text(label),
    100,
    scrollable: find.byType(Scrollable).last,
  );
  await tester.ensureVisible(find.text(label));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

Future<(_FailingStorage, dynamic)> _mountTaskTimers(
  WidgetTester tester, {
  List<ClockEntry> clocked = const [],
  _FailingStorage? existing,
  bool wide = false,
}) async {
  if (wide) {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }
  final storage = existing ?? _FailingStorage();
  final vault = Vault.withStorage(storage);
  await tester.runAsync(() => vault.ensureCreated());
  if (existing == null) {
    final day = DateTime.now().toIso8601String().split('T').first;
    for (final id in ['a', 'b', 'c']) {
      var source =
          '#import "/_system/tylog.typ" as tylog\n\n#tylog.task(id: "$id", text: "Task $id", due: "$day", '
          'recurrence: "RRULE:FREQ=WEEKLY;COUNT=1", completed: ("2026-10-01T09:00:00Z",), '
          'properties: (other: "Кириллица",))\n';
      if (id == 'a') source = setTaskClocked(source, id, clocked);
      await storage.writeText('notes/$id.typ', source);
    }
  }
  final index = await tester.runAsync(() => scanVaultStorage(storage));
  await tester.pumpWidget(
    const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
  );
  await tester.pumpAndSettle();
  final dynamic home = tester.state(find.byType(HomeScreen));
  home.workspace.vault = vault;
  home.workspace.index = index;
  final source = await storage.readText('notes/a.typ');
  home.workspace.replaceNote('notes/a.typ', source);
  home.sourceController.text = source;
  home.richController.loadSource(source);
  home.mode = 'library';
  home.primaryDestination = 2;
  home.workspace.notifyListeners();
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('kind-menu')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('library-kind-Tasks')));
  await tester.pumpAndSettle();
  return (storage, home);
}

/// From the Library to the page that is open behind it.
Future<void> _showOpenPage(WidgetTester tester, dynamic home) async {
  expect(find.byTooltip('Page actions'), findsNothing);
  home.mode = 'normal';
  home.workspace.notifyListeners();
  await tester.pumpAndSettle();
}

Future<void> _tapTaskTimer(
  WidgetTester tester,
  String id,
  String tooltip,
) async {
  await tester.pumpAndSettle();
  if (tooltip == 'Stop timer') {
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('task-clock-pill')),
        matching: find.byTooltip('Stop timer'),
      ),
    );
  } else {
    if (find.text('Task $id').evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        find.text('Task $id'),
        80,
        scrollable: find
            .descendant(
              of: find.byType(CustomScrollView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
    }
    final row = find.ancestor(
      of: find.text('Task $id').first,
      matching: find.byType(TaskRow),
    );
    await tester.ensureVisible(
      find.descendant(of: row, matching: find.byTooltip('Task status')),
    );
    await tester.pumpAndSettle();
    await tester.longPress(
      find.descendant(of: row, matching: find.byTooltip('Task status')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(boardColumnLabel('doing')));
  }
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('unclosed formatting offers Source and resumes after repair', (
    tester,
  ) async {
    const source = '= Day\n\n#emph[unfinished';
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
    );
    await _openEditorVault(tester);
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.replaceNote('notes/test.typ', source);
    home.sourceController.text = source;
    home.richController.loadSource(source);
    home.mode = 'normal';
    home.primaryDestination = 0;
    home.workspace.notifyListeners();
    await tester.pump();
    final text = home.richController.text as String;
    home.richController.value = TextEditingValue(
      text: '$text!',
      selection: TextSelection.collapsed(offset: text.length + 1),
    );
    await tester.pump();
    expect(find.text('This page has broken markup on line 3.'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Open Source'));
    await tester.pumpAndSettle();
    expect(home.mode, 'source');
    expect(home.sourceController.text, source);
    home.sourceController.text = '$source]';
    await setViewMode(tester, 'Edit');
    final repairedText = home.richController.text as String;
    home.richController.value = TextEditingValue(
      text: '$repairedText!',
      selection: TextSelection.collapsed(offset: repairedText.length + 1),
    );
    expect(home.sourceController.text, contains('!'));
  });
  testWidgets('unclosed table offers Source and editing resumes after repair', (
    tester,
  ) async {
    const source = '= Day\n\n#table(\n  columns: 2,\n  [one], [two]';
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
    );
    await _openEditorVault(tester);
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.replaceNote('notes/test.typ', source);
    home.sourceController.text = source;
    home.richController.loadSource(source);
    home.mode = 'normal';
    home.primaryDestination = 0;
    home.workspace.notifyListeners();
    await tester.pump();
    final text = home.richController.text as String;
    home.richController.value = TextEditingValue(
      text: '$text!',
      selection: TextSelection.collapsed(offset: text.length + 1),
    );
    await tester.pump();
    expect(find.text('This page has broken markup on line 3.'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Open Source'));
    await tester.pumpAndSettle();
    expect(home.mode, 'source');
    expect(home.sourceController.text, source);
    home.sourceController.text = '$source\n)';
    await setViewMode(tester, 'Edit');
    final repairedText = home.richController.text as String;
    home.richController.value = TextEditingValue(
      text: '$repairedText!',
      selection: TextSelection.collapsed(offset: repairedText.length + 1),
    );
    expect(home.sourceController.text, contains('!'));
  });
  testWidgets(
    'task string corruption offers Source and editing resumes after repair',
    (tester) async {
      const source =
          '= Day\n\n#tylog.task(\n  id: "1",\n'
          '  text: "Ask #tylog.ref-note("angela")[Angela] tomorrow",\n'
          '  status: "todo",\n)\n\nOther text';
      await tester.pumpWidget(
        const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
      );
      await _openEditorVault(tester);
      final dynamic home = tester.state(find.byType(HomeScreen));
      home.workspace.replaceNote('notes/test.typ', source);
      home.sourceController.text = source;
      home.richController.loadSource(source);
      home.mode = 'normal';
      home.primaryDestination = 0;
      home.workspace.notifyListeners();
      await tester.pump();
      final text = home.richController.text as String;
      home.richController.value = TextEditingValue(
        text: '$text!',
        selection: TextSelection.collapsed(offset: text.length + 1),
      );
      await tester.pump();
      expect(
        find.text('This page has broken markup on line 5.'),
        findsOneWidget,
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Open Source'));
      await tester.pumpAndSettle();
      expect(home.mode, 'source');
      expect(home.sourceController.text, source);
      final repaired = source.replaceFirst(
        '#tylog.ref-note("angela")[Angela]',
        'Angela',
      );
      home.sourceController.text = repaired;
      await setViewMode(tester, 'Edit');
      final repairedText = home.richController.text as String;
      home.richController.value = TextEditingValue(
        text: '$repairedText!',
        selection: TextSelection.collapsed(offset: repairedText.length + 1),
      );
      expect(home.sourceController.text, contains('Other text!'));
    },
  );
  testWidgets('unclosed task offers Source and editing resumes after repair', (
    tester,
  ) async {
    const source = '= Day\n\n#tylog.task(\n  id: "1",\n  text: "Call"';
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
    );
    await _openEditorVault(tester);
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.replaceNote('notes/test.typ', source);
    home.sourceController.text = source;
    home.richController.loadSource(source);
    home.mode = 'normal';
    home.primaryDestination = 0;
    home.workspace.notifyListeners();
    await tester.pump();
    final text = home.richController.text as String;
    home.richController.value = TextEditingValue(
      text: '$text!',
      selection: TextSelection.collapsed(offset: text.length + 1),
    );
    await tester.pump();
    expect(find.text('This page has broken markup on line 3.'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Open Source'));
    await tester.pumpAndSettle();
    expect(home.mode, 'source');
    expect(home.sourceController.text, source);
    home.sourceController.text = '$source\n)';
    await setViewMode(tester, 'Edit');
    final repairedText = home.richController.text as String;
    home.richController.value = TextEditingValue(
      text: '$repairedText!',
      selection: TextSelection.collapsed(offset: repairedText.length + 1),
    );
    expect(home.sourceController.text, contains('!'));
  });
  testWidgets('extension note is locked and shows its mount name', (
    tester,
  ) async {
    final root = await tester.runAsync(
      () => Directory.systemTemp.createTemp('extension-widget'),
    );
    addTearDown(() => root!.delete(recursive: true));
    final file = File('${root!.path}/reference.typ');
    await tester.runAsync(() => file.writeAsString('External text'));
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
    );
    await tester.pump();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = Vault.withStorage(LocalVaultStorage(root));
    home.workspace.mounts = [
      Mount(
        id: 'ref',
        name: 'Reference',
        source: MountSource(kind: 'folder', path: root.path),
        push: false,
      ),
    ];
    home.workspace.replaceNote('ext/ref/reference.typ', 'External text');
    home.sourceController.text = 'External text';
    home.richController.loadSource('External text');
    home.mode = 'normal';
    home.primaryDestination = 0;
    home.workspace.notifyListeners();
    await tester.pump();
    expect(find.text('extension · Reference'), findsOneWidget);
    final field = find.byKey(const Key('rich-journal-editor'));
    expect(tester.widget<TextField>(field).readOnly, isTrue);
    await tester.tap(field);
    await tester.enterText(field, 'Changed');
    await tester.pump(const Duration(milliseconds: 500));
    expect(home.workspace.dirty, isFalse);
    expect(await tester.runAsync(() => file.readAsString()), 'External text');
  });
  testWidgets('a clipped GitHub page offers its repo map', (tester) async {
    final root = await tester.runAsync(
      () => Directory.systemTemp.createTemp('repo-map-strip'),
    );
    addTearDown(() => root!.delete(recursive: true));
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
    );
    await tester.pump();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = Vault.withStorage(LocalVaultStorage(root!));
    // Repo maps belong to the Developer extension (CX.3).
    home.workspace.enabledExtensions.value = {'dev'};
    const source =
        '#show: tylog.note.with(id: "clip", title: "Demo PR", kind: "article", '
        'properties: ("url": "https://github.com/me/demo/pull/7",))\n\nText\n';
    const path = 'articles/Demo PR.typ';
    home.workspace.index = VaultIndex(
      notesByPath: {path: scanNote(path, source)},
      backlinksByTarget: const {},
    );
    home.workspace.replaceNote(path, source);
    home.sourceController.text = source;
    home.richController.loadSource(source);
    home.mode = 'normal';
    home.primaryDestination = 0;
    home.workspace.notifyListeners();
    await tester.pump();
    expect(find.text('Repo map · me/demo'), findsOneWidget);
    await tester.tap(find.byKey(const Key('note-repo-map')));
    // The saved map is read from disk before the page opens.
    await settleUntil(
      tester,
      () => find.text('Map this repository').evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(find.text('Map this repository'), findsOneWidget);
    expect(find.text('Demo PR'), findsWidgets);
  }, skip: repoMapParts.isEmpty);
  testWidgets('a note naming files of a mapped repo links to them', (
    tester,
  ) async {
    final root = await tester.runAsync(
      () => Directory.systemTemp.createTemp('repo-map-named'),
    );
    addTearDown(() => root!.delete(recursive: true));
    final map = buildRepoMap(
      {
        'packages/anthorum_core/lib/src/repo_map.dart': utf8.encode(
          'class RepoMap {}\n',
        ),
        'docs/mcp.md': utf8.encode('# MCP\n'),
      },
      repo: 'berlogabob/TypstSeq',
      commit: 'c1',
    );
    await tester.runAsync(() async {
      final file = File(
        '${root!.path}/_system/derived/repo-map@1/berlogabob__TypstSeq.json',
      );
      await file.create(recursive: true);
      await file.writeAsString(map.encode());
    });
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
    );
    await tester.pump();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = Vault.withStorage(LocalVaultStorage(root!));
    // Repo maps belong to the Developer extension (CX.3).
    home.workspace.enabledExtensions.value = {'dev'};
    const source =
        '#show: tylog.note.with(id: "plan", title: "Atlas plan", kind: "note")\n\n'
        'Read `lib/src/repo_map.dart:12` and docs/mcp.md first.\n';
    const path = 'notes/Atlas plan.typ';
    home.workspace.index = VaultIndex(
      notesByPath: {path: scanNote(path, source)},
      backlinksByTarget: const {},
    );
    home.workspace.replaceNote(path, source);
    home.sourceController.text = source;
    home.richController.loadSource(source);
    home.mode = 'normal';
    home.primaryDestination = 0;
    home.workspace.notifyListeners();
    await tester.pump();
    // The vault's path index loads off the first build.
    final strip = find.text('Names 2 files in berlogabob/TypstSeq');
    await settleUntil(tester, () => strip.evaluate().isNotEmpty);
    expect(find.text('Names 2 files in berlogabob/TypstSeq'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('note-named-files-berlogabob/TypstSeq')),
    );
    final section = find.text('Files this page names');
    await settleUntil(tester, () => section.evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    expect(section, findsOneWidget);
    expect(
      find.text('packages/anthorum_core/lib/src/repo_map.dart'),
      findsWidgets,
    );
  }, skip: repoMapParts.isEmpty);
  for (final (kind, label) in [
    ('audio', 'Audio'),
    ('screenshot', 'Screenshot'),
  ]) {
    testWidgets('Search labels $kind from its note header', (tester) async {
      final storage = _FailingStorage();
      const path = 'notes/Audio 20261101-143844.typ';
      final source =
          '#show: tylog.note.with(id: "song", '
          'title: "Luna Prado — delincuente", kind: "$kind")\n';
      await storage.writeText(path, source);
      final index = VaultIndex(
        notesByPath: {path: scanNote(path, source)},
        backlinksByTarget: const {},
      );
      final search = await PkmsSearchIndex.buildStorage(storage, index);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: _knowledgeScreen(
              search: (_, _, _) async => search.search('delincuente'),
            ),
          ),
        ),
      );
      await tester.pump();
      final row = find.ancestor(
        of: find.text('Luna Prado — delincuente'),
        matching: find.byType(ListTile),
      );
      expect(
        find.descendant(of: row, matching: find.text(label)),
        findsOneWidget,
      );
      expect(find.text('Entity'), findsNothing);
    });
  }

  for (final fromSearch in [true, false]) {
    testWidgets('audio opens its screen; fromSearch=$fromSearch', (
      tester,
    ) async {
      final storage = _AudioNavigationStorage();
      const path = 'notes/Audio 20261101-143844.typ';
      const title = 'Luna Prado — delincuente';
      const source =
          '#show: tylog.note.with(id: "song", title: "$title", kind: "audio")\n'
          '#tylog.attachment("/assets/song.m4a", kind: "audio")[Song]\n'
          '== Summary en\n- 00:00 Summary\n'
          '== Scenes en\n- 00:01 Scene\n'
          '== References en\n- 00:02 Reference\n'
          '== Transcript\n- 00:03 delincuente\n';
      const current = '#tylog.ref-note("song")[$title]\n';
      await storage.writeText(path, source);
      await storage.writeText('notes/current.typ', current);
      // Links must route by the loaded header even when the index is stale.
      final index = VaultIndex(
        notesByPath: {
          path: scanNote(
            path,
            fromSearch
                ? source
                : source.replaceFirst('kind: "audio"', 'kind: "note"'),
          ),
          'notes/current.typ': scanNote('notes/current.typ', current),
        },
        backlinksByTarget: const {},
      );
      await tester.pumpWidget(
        const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
      );
      await tester.pumpAndSettle();
      final dynamic home = tester.state(find.byType(HomeScreen));
      home.workspace.vault = Vault.withStorage(storage);
      home.workspace.index = index;
      home.workspace.linkResolver = LinkResolver(index.notes);
      home.workspace.searchIndex = await PkmsSearchIndex.buildStorage(
        storage,
        index,
      );
      home.workspace.searchReady = true;
      home.workspace.replaceNote('notes/current.typ', current);
      home.sourceController.text = current;
      home.richController.loadSource(current);
      home.mode = 'normal';
      home.primaryDestination = 0;
      home.workspace.notifyListeners();
      await tester.pumpAndSettle();
      if (fromSearch) {
        await tester.tap(mainPlace('Search'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(
            TextField,
            'Search pages, tasks, and attachments',
          ),
          'delincuente',
        );
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text(title).last);
      await tester.pumpAndSettle();
      expect(find.byType(AudioNoteScreen), findsOneWidget);
      expect(find.text('Comments'), findsOneWidget);
      expect(find.text('Text'), findsOneWidget);
      expect(find.text('Properties'), findsOneWidget);
      expect(find.byType(KnowledgeScreen), findsNothing);
      await tester.tap(find.text('Text'));
      await tester.pumpAndSettle();
      expect(find.byType(AudioNoteScreen), findsOneWidget);
      expect(home.workspace.note, 'notes/current.typ');
      Navigator.of(tester.element(find.byType(AudioNoteScreen))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(AudioNoteScreen), findsNothing);
      expect(find.byType(KnowledgeScreen), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('note chip long press opens Rename dialog', (tester) async {
    final storage = _FailingStorage();
    final vault = Vault.withStorage(storage);
    await tester.runAsync(() async {
      await vault.ensureCreated();
      await vault.page('проаерка', id: 'stable');
      await storage.writeText(
        'notes/ref.typ',
        '#import "/_system/tylog.typ" as tylog\n#tylog.ref-note("проаерка")[проаерка]',
      );
    });
    final index = await tester.runAsync(() => scanVaultStorage(storage));
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = vault;
    home.workspace.index = index;
    home.workspace.linkResolver = LinkResolver(index!.notes);
    home.workspace.replaceNote(
      'notes/ref.typ',
      await storage.readText('notes/ref.typ'),
    );
    home.mode = 'normal';
    home.primaryDestination = 0;
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    await tester.longPress(find.text('проаерка').last);
    await tester.pumpAndSettle();
    expect(find.text('Rename'), findsOneWidget);
    expect(find.text('Edit Typst'), findsOneWidget);
    expect(find.text('Remove'), findsOneWidget);
    expect(home.workspace.note, 'notes/ref.typ');
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    expect(find.text('Rename page'), findsOneWidget);
    final field = tester.widget<TextField>(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
    );
    expect(field.controller!.text, 'проаерка');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'semantic refresh follows index changes, not typing or sync status',
    (tester) async {
      final (_, home) = await _mountTaskTimers(tester);
      var refreshes = 0;
      void notify() => runZoned(
        () => home.workspace.notifyListeners(),
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) {
            if (duration == const Duration(milliseconds: 300)) refreshes++;
            return parent.createTimer(zone, duration, callback);
          },
        ),
      );
      home.workspace.edit('${home.workspace.source}typed');
      notify();
      home.workspace.syncing = true;
      notify();
      expect(refreshes, 0);
      home.workspace.indexRevision++;
      notify();
      expect(refreshes, 1);
      home.workspace.syncing = false;
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('test startup suppresses default database and updater work', (
    tester,
  ) async {
    final http = _StartupHttp();
    final previous = HttpOverrides.current;
    HttpOverrides.global = http;
    addTearDown(() => HttpOverrides.global = previous);
    final calls = <MethodCall>[];
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(paths, (call) async {
      calls.add(call);
      throw PlatformException(code: 'unexpected-startup-io');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    expect(await home.database, isNull);
    expect(calls, isEmpty);
    expect(http.calls, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    final asset = await tester.runAsync(
      () => rootBundle
          .loadString('pubspec.yaml')
          .timeout(const Duration(seconds: 2)),
    );
    expect(asset, contains('name: anthorum'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('transient workspace status leaves editor bounds unchanged', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = Vault.withStorage(_FailingStorage());
    home.workspace.index = VaultIndex(
      notesByPath: const {},
      backlinksByTarget: const {},
    );
    home.workspace.replaceNote('notes/test.typ', 'Plain text');
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    final editor = find.byType(AnthorumRichEditor);
    expect(editor, findsOneWidget);
    final before = tester.getRect(editor);
    home.workspace.syncing = true;
    home.workspace.syncStage = 'Uploading…';
    home.workspace.notifyListeners();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.getRect(editor), before);
    expect(find.text('Uploading…'), findsNothing);
    expect(find.byTooltip('Syncing…'), findsOneWidget);
    // A long upload is not an unreachable server.
    await tester.pump(const Duration(minutes: 5));
    expect(find.byTooltip('Still trying to connect…'), findsNothing);
    expect(find.byTooltip('Syncing…'), findsOneWidget);
    home.workspace.syncStage = 'probe-root';
    home.workspace.notifyListeners();
    await tester.pump();
    await tester.pump(const Duration(seconds: 30));
    expect(find.byTooltip('Still trying to connect…'), findsOneWidget);
    expect(find.byIcon(AppIcons.warning), findsOneWidget);
    home.workspace.syncing = false;
    home.workspace.syncStage = null;
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    expect(tester.getRect(editor), before);
    home.workspace.status = 'Index rebuilt';
    home.workspace.rebuildProgress = 1.0;
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('Index rebuilt'), findsOneWidget);
    expect(tester.getRect(editor), before);
  });

  FlutterLocalNotificationsPlatform.instance = _FakeNotificationsPlatform();
  testWidgets(
    'autosave failure floats above editor and Retry Save preserves text',
    (tester) async {
      final (storage, home) = await _mountTaskTimers(tester);
      home.mode = 'normal';
      home.workspace.notifyListeners();
      await tester.pumpAndSettle();
      final before = tester.getRect(find.byType(AnthorumRichEditor));
      storage.failWrites = true;
      home.sourceController.text = '${home.workspace.source}Unsaved prose';
      home.workspace.edit(home.sourceController.text as String);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(home.workspace.dirty, isTrue);
      expect(find.text('Retry Save'), findsOneWidget);
      expect(tester.getRect(find.byType(AnthorumRichEditor)), before);
      storage.failWrites = false;
      await tester.tap(find.text('Retry Save'));
      await tester.pumpAndSettle();
      expect(home.workspace.dirty, isFalse);
      expect(await storage.readText('notes/a.typ'), contains('Unsaved prose'));
      expect(find.text('Retry Save'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'start-up shows Opening your notes, not Open pages, until they are open',
    (tester) async {
      final opening = Completer<void>();
      await tester.pumpWidget(
        MaterialApp(home: HomeScreen(startup: () => opening.future)),
      );
      await tester.pump();
      expect(find.text('No pages are open'), findsNothing);
      expect(find.text('Opening your pages...'), findsOneWidget);
      // Library before the vault is found: loading, not an empty vault.
      await tester.tap(find.text('Library').last);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('No pages yet'), findsNothing);
      await tester.tap(find.text('Journal').last);
      await tester.pump(const Duration(milliseconds: 500));
      opening.complete();
      await tester.pumpAndSettle();
      expect(find.text('Opening your pages...'), findsNothing);
      expect(find.text('No pages are open'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('cancelled vault setup offers Open pages instead of an editor', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.close('Choose a vault folder to continue');
    await tester.pumpAndSettle();
    expect(find.byType(AnthorumRichEditor), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('No pages are open'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Open pages'))
          .onPressed,
      isNotNull,
    );
    home.workspace.vault = Vault.withStorage(_FailingStorage());
    home.workspace.index = const VaultIndex(
      notesByPath: {},
      backlinksByTarget: {},
    );
    home.workspace.replaceNote('notes/a.typ', 'Writable note');
    await tester.pumpAndSettle();
    expect(find.byType(AnthorumRichEditor), findsOneWidget);
    expect(find.text('Open pages'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('typing across long-note thresholds keeps editor and focus', (
    tester,
  ) async {
    final (_, home) = await _mountTaskTimers(tester);
    home.workspace.replaceNote('notes/short.typ', 'short');
    home.mode = 'normal';
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    final editor = tester.element(find.byType(AnthorumRichEditor));
    await tester.tap(find.byType(TextField).first);
    await tester.pumpAndSettle();
    final focus = FocusManager.instance.primaryFocus;
    home.richController.value = TextEditingValue(
      text: 'a' * (32 * 1024),
      selection: const TextSelection.collapsed(offset: 1),
    );
    await tester.pumpAndSettle();
    expect(find.byType(VirtualPlainEditor), findsNothing);
    expect(tester.element(find.byType(AnthorumRichEditor)), same(editor));
    expect(FocusManager.instance.primaryFocus, same(focus));
    home.workspace.replaceNote(
      'notes/long.typ',
      List.filled(200, 'paragraph').join('\n\n'),
    );
    await tester.pumpAndSettle();
    final plain = tester.element(find.byType(VirtualPlainEditor));
    home.richController.value = const TextEditingValue(
      text: 'short again',
      selection: TextSelection.collapsed(offset: 1),
    );
    await tester.pumpAndSettle();
    expect(tester.element(find.byType(VirtualPlainEditor)), same(plain));
    home.workspace.replaceNote('notes/other.typ', 'small');
    await tester.pumpAndSettle();
    expect(find.byType(VirtualPlainEditor), findsNothing);
    expect(find.byType(AnthorumRichEditor), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'More has no page actions; the open page and the Library have theirs',
    (tester) async {
      final (_, home) = await _mountTaskTimers(tester);
      await _showOpenPage(tester, home);
      await tester.tap(find.text('More').last);
      await tester.pumpAndSettle();
      List<String> tiles() => [
        for (final t in tester.widgetList<AppTile>(find.byType(AppTile)))
          t.title,
      ];
      // Review and Processing come with AI helpers; Problems is in
      // Settings > Maintenance (persona audit F-020).
      expect(tiles(), ['Graph', 'Your year', 'Vaults', 'Settings']);
      final divider = find.descendant(
        of: find.byType(AppSheet),
        matching: find.byType(Divider),
      );
      expect(divider, findsOneWidget);
      expect(
        tester.getTopLeft(divider).dy,
        inInclusiveRange(
          tester.getTopLeft(find.widgetWithText(AppTile, 'Graph')).dy,
          tester.getTopLeft(find.widgetWithText(AppTile, 'Vaults')).dy,
        ),
      );
      for (final label in [
        'New page',
        'New person or place',
        'New document',
        'Add to favorites',
        'Linked pages',
        'Context',
        'Share as PDF',
        'Delete page…',
        'Audio',
        'Maintenance',
        'Rebuild index',
        'Relink vault',
        'Semantic search',
        'Insert formatting',
        'Split',
        'Split editor',
      ]) {
        expect(
          find.descendant(
            of: find.byType(AppSheet),
            matching: find.text(label),
          ),
          findsNothing,
        );
      }
      Navigator.of(tester.element(find.byType(AppSheet))).pop();
      await tester.pumpAndSettle();

      // With extensions: their entries stand between Processing and Vaults.
      home.workspace.enabledExtensions.value = {
        'ai',
        'scan',
        'news',
        'family',
        'research',
        'flashcards',
      };
      await tester.pumpAndSettle();
      await tester.tap(find.text('More').last);
      await tester.pumpAndSettle();
      expect(tiles(), [
        'Graph',
        'Review',
        'Processing',
        'Digitisation',
        'News desk',
        'Channels',
        'Family tree',
        'Flashcards',
        'Your year',
        'Vaults',
        'Settings',
      ]);
      Navigator.of(tester.element(find.byType(AppSheet))).pop();
      await tester.pumpAndSettle();

      List<String> menu() => [
        for (final item in tester.widgetList<PopupMenuItem<ListAction>>(
          find.byType(PopupMenuItem<ListAction>),
        ))
          item.value!.label,
      ];
      // The page: a star in its app bar, the rest in the ⋮ next to it.
      expect(find.byTooltip('Add to favorites'), findsOneWidget);
      await tester.tap(find.byTooltip('Page actions'));
      await tester.pumpAndSettle();
      expect(menu(), ['Linked pages', 'Share as PDF', 'Delete page…']);
      await tester.tapAt(const Offset(200, 500));
      await tester.pumpAndSettle();

      // Making something new: the Library's button.
      await tester.tap(find.text('Library'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Page actions'), findsNothing);
      await tester.tap(find.byKey(const Key('kind-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('library-kind-Pages')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('library-new')));
      await tester.pumpAndSettle();

      expect(menu(), ['New page', 'New person or place', 'New document']);
      await tester.tap(find.text('New person or place'));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(AlertDialog, 'New person or place'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    },
    tags: 'extension',
  );

  testWidgets('the star in the app bar adds and removes a favorite', (
    tester,
  ) async {
    final (storage, home) = await _mountTaskTimers(tester);
    await _showOpenPage(tester, home);
    await tester.tap(find.byTooltip('Add to favorites'));
    await tester.pumpAndSettle();
    expect(find.text('Added to favorites'), findsOneWidget);
    expect(find.byIcon(Icons.star), findsOneWidget);
    expect(await FavoritesStore(storage).load(), hasLength(1));
    await tester.tap(find.byTooltip('Remove from favorites'));
    await tester.pumpAndSettle();
    expect(await FavoritesStore(storage).load(), isEmpty);
    expect(find.byTooltip('Add to favorites'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test('Delete page… is offered for regular pages only (AU.4)', () {
    expect(canDeletePage('notes/a.typ'), isTrue);
    expect(canDeletePage('projects/tylog/plan.typ'), isTrue);
    expect(canDeletePage('daily/2026/12/2026-12-10.typ'), isFalse);
    expect(canDeletePage('projects/thesis/t.typ'), isFalse);
    expect(canDeletePage('articles/a.typ'), isFalse);
    expect(canDeletePage('screenshots/s.typ'), isFalse);
    expect(canDeletePage('_system/theme.typ'), isFalse);
    expect(canDeletePage('notes/data.csv'), isFalse);
  });

  testWidgets('⋮ › Delete page… removes the open page after a confirm', (
    tester,
  ) async {
    final (storage, home) = await _mountTaskTimers(tester);
    await _showOpenPage(tester, home);
    await tester.tap(find.byTooltip('Page actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete page…'));
    await tester.pumpAndSettle();
    expect(find.text('Delete page?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await settleUntilAsync(
      tester,
      () async => !await storage.exists('notes/a.typ'),
    );
    await tester.pumpAndSettle();
    expect(await tester.runAsync(() => storage.exists('notes/a.typ')), isFalse);
    expect(await tester.runAsync(() => storage.exists('notes/b.typ')), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('New person or place writes the chosen kind icon to kinds.json', (
    tester,
  ) async {
    final previous = kindRegistry.value;
    addTearDown(() => kindRegistry.value = previous);
    kindRegistry.value = {};
    final (storage, home) = await _mountTaskTimers(tester);
    final created = home.createEntityForTesting();
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Name'),
      'Research lab',
    );
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('entity-kind')),
        matching: find.byType(TextField),
      ),
      'lab',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextField, 'Name'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('kind-icon-science')));
    await tester.tap(find.byKey(const ValueKey('kind-icon-science')));
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();
    await created;
    expect(jsonDecode(await storage.readText(kindsSyncPath)), {
      'lab': {'icon': 'science', 'label': 'lab'},
    });
    expect(iconForKind('lab'), Icons.science_outlined);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('no page actions when no note is open', (tester) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pumpAndSettle();
    expect(find.byTooltip('Page actions'), findsNothing);
    expect(find.byTooltip('Add to favorites'), findsNothing);
    await tester.tap(find.byType(NavigationDestination).last);
    await tester.pumpAndSettle();
    expect(
      tester.widgetList<AppTile>(find.byType(AppTile)).map((t) => t.title),
      ['Graph', 'Vaults', 'Settings'],
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('long plain editor has Undo Redo in app bar and restores prose', (
    tester,
  ) async {
    final (_, home) = await _mountTaskTimers(tester);
    final source = List.filled(200, 'paragraph').join('\n\n');
    home.workspace.replaceNote('notes/long.typ', source);
    home.mode = 'normal';
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(VirtualPlainEditor),
        matching: find.byType(IconButton),
      ),
      findsNothing,
    );
    final undo = find.descendant(
      of: find.byType(AppBar),
      matching: find.byTooltip('Undo'),
    );
    final redo = find.descendant(
      of: find.byType(AppBar),
      matching: find.byTooltip('Redo'),
    );
    expect(undo, findsOneWidget);
    expect(redo, findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'edited');
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pump();
    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect(home.richController.text, source);
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      'paragraph',
    );
    await tester.tap(redo);
    await tester.pumpAndSettle();
    expect(home.richController.text, startsWith('edited'));
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      'edited',
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('long plain editor saves pending typing before navigation', (
    tester,
  ) async {
    final (storage, home) = await _mountTaskTimers(tester);
    home.workspace.replaceNote(
      'notes/long.typ',
      List.filled(200, 'paragraph').join('\n\n'),
    );
    home.mode = 'normal';
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Last keystrokes');
    await tester.tap(find.text('Library').last);
    await tester.pumpAndSettle();
    expect(
      await storage.readText('notes/long.typ'),
      startsWith('Last keystrokes'),
    );
    expect(home.workspace.dirty, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Idea controls appear only on idea notes', (tester) async {
    final (_, home) = await _mountTaskTimers(tester);
    final notes = [
      for (final kind in ['note', 'person', 'project', 'idea'])
        NoteRef(
          id: kind,
          path: 'notes/$kind.typ',
          title: kind,
          kind: kind,
          outgoingLinks: const [],
        ),
    ];
    home.workspace.index = VaultIndex(
      notesByPath: {for (final note in notes) note.path: note},
      backlinksByTarget: const {},
    );
    home.mode = 'normal';
    for (final note in notes) {
      home.workspace.replaceNote(note.path, 'Prose');
      await tester.pumpAndSettle();
      expect(
        find.byType(IdeaProperties),
        note.kind == 'idea' ? findsOneWidget : findsNothing,
      );
      expect(find.byType(AnthorumRichEditor), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Tasks shows indexing during a gated refresh', (tester) async {
    final storage = _GatedScanStorage();
    await storage.writeText('notes/a.typ', 'Existing note');
    final (_, home) = await _mountTaskTimers(tester, existing: storage);
    home.workspace.index = null;
    final release = Completer<void>();
    storage.listGate = release.future;
    storage.gateNextList = true;
    final Future<void> refresh = home.workspace.refreshIndex(always: true);
    home.workspace.notifyListeners();
    await tester.pump();
    try {
      expect(home.workspace.rebuilding, isFalse);
      expect(find.text('Indexing…'), findsOneWidget);
      expect(find.text('No matching tasks'), findsNothing);
    } finally {
      release.complete();
      await tester.pumpAndSettle();
      await refresh;
      await tester.pumpWidget(const SizedBox());
    }
  });

  for (final (state, composingOnly) in [
    (null, false),
    (AppLifecycleState.inactive, false),
    (AppLifecycleState.hidden, false),
    (AppLifecycleState.paused, false),
    (AppLifecycleState.inactive, true),
    (AppLifecycleState.hidden, true),
    (AppLifecycleState.paused, true),
  ]) {
    testWidgets(
      '${state?.name ?? 'sync trigger'} saves rich text before gated WebDAV completes; composingOnly=$composingOnly',
      (tester) async {
        final (storage, home) = await _mountTaskTimers(tester);
        late _GatedProxyHttp http;
        await tester.runAsync(() async {
          http = _GatedProxyHttp();
        });
        final delays = NextcloudSync.busyRetryDelays;
        NextcloudSync.busyRetryDelays = const [Duration.zero];
        addTearDown(() => NextcloudSync.busyRetryDelays = delays);
        home.workspace.cloud = const NextcloudConfig(
          serverUrl: 'https://unused.invalid/Vault',
          username: 'alice',
          password: 'secret',
        );
        await tester.runAsync(
          () => HttpOverrides.runZoned(() async {
            final sync =
                home.workspace.syncNow(trigger: 'background') as Future<bool>;
            await Future.any([
              http.started.future,
              sync.then(
                (_) => throw StateError(
                  'Sync ended before request: ${home.workspace.status}',
                ),
              ),
            ]).timeout(
              const Duration(seconds: 2),
              onTimeout: () => throw StateError(
                'Before request: ${home.workspace.status} / ${home.workspace.syncStage}',
              ),
            );
            final first = '${home.richController.text}x';
            home.richController.value = TextEditingValue(
              text: first,
              selection: TextSelection.collapsed(offset: first.length),
              composing: composingOnly
                  ? TextRange(start: first.length - 1, end: first.length)
                  : TextRange.empty,
            );
            final text = '${first}y';
            home.richController.value = TextEditingValue(
              text: text,
              selection: TextSelection.collapsed(offset: text.length),
              composing: state == null
                  ? TextRange.empty
                  : TextRange(start: first.length - 1, end: text.length),
            );
            expect(home.dirty, isTrue);
            expect(home.workspace.dirty, !composingOnly);
            if (state == null) {
              await home.workspace.syncNow(trigger: 'background');
            } else {
              home.didChangeAppLifecycleState(state);
            }
            // Less than the autosave debounce; the lifecycle flush must land now.
            try {
              await Future<void>.delayed(const Duration(milliseconds: 50));
              expect(http.completed, 0);
              expect(await storage.readText('notes/a.typ'), contains('xy'));
            } finally {
              http.release.complete();
              await sync;
            }
          }, createHttpClient: (_) => http),
        );
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ]) {
    testWidgets('${state.name} saves rich text during blocked push-local', (
      tester,
    ) async {
      final (storage, home) = await _mountTaskTimers(tester);
      late _GatedProxyHttp http;
      await tester.runAsync(() async {
        http = _GatedProxyHttp(blockMethod: 'PUT');
      });
      home.workspace.cloud = const NextcloudConfig(
        serverUrl: 'https://unused.invalid/Vault',
        username: 'alice',
        password: 'secret',
      );
      await _seedPushState(storage);
      await home.workspace.vault.saveNote(
        'notes/a.typ',
        await storage.readText('notes/a.typ'),
      );
      await tester.runAsync(
        () => HttpOverrides.runZoned(() async {
          final sync =
              home.workspace.syncNow(trigger: 'autosave') as Future<bool>;
          await http.started.future.timeout(const Duration(seconds: 2));
          try {
            expect(home.workspace.syncStage, 'push-first');
            final text = '${home.richController.text}pause-probe';
            home.richController.value = TextEditingValue(
              text: text,
              selection: TextSelection.collapsed(offset: text.length),
            );
            home.didChangeAppLifecycleState(state);
            await Future<void>.delayed(const Duration(milliseconds: 50));
            expect(http.completed, 0);
            expect(
              await storage.readText('notes/a.typ'),
              contains('pause-probe'),
            );
            expect(home.workspace.syncing, isTrue);
          } finally {
            http.release.complete();
            await sync;
          }
        }, createHttpClient: (_) => http),
      );
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('offline status does not claim a dirty buffer is saved', (
    tester,
  ) async {
    final (storage, home) = await _mountTaskTimers(tester);
    late _GatedProxyHttp http;
    await tester.runAsync(() async {
      http = _GatedProxyHttp(blockMethod: 'PUT');
    });
    home.workspace.cloud = const NextcloudConfig(
      serverUrl: 'https://unused.invalid/Vault',
      username: 'alice',
      password: 'secret',
    );
    await _seedPushState(storage);
    await home.workspace.vault.saveNote(
      'notes/a.typ',
      await storage.readText('notes/a.typ'),
    );
    await tester.runAsync(
      () => HttpOverrides.runZoned(() async {
        final sync =
            home.workspace.syncNow(trigger: 'autosave') as Future<bool>;
        await http.started.future.timeout(const Duration(seconds: 2));
        home.workspace.edit('${home.workspace.source}unsaved');
        http.release.complete();
        await sync;
        expect(home.workspace.dirty, isTrue);
        expect(home.workspace.status, isNot(contains('changes saved')));
      }, createHttpClient: (_) => http),
    );
    await tester.pumpWidget(const SizedBox());
  });

  for (final method in ['MKCOL', 'PROPFIND', 'PUT']) {
    testWidgets('proxy $method failure does not wait for its error body', (
      tester,
    ) async {
      final (storage, home) = await _mountTaskTimers(tester);
      late _GatedProxyHttp http;
      await tester.runAsync(() async {
        http = _GatedProxyHttp(blockMethod: method, stallFailureBody: true)
          ..release.complete();
      });
      const config = NextcloudConfig(
        serverUrl: 'https://unused.invalid/Vault',
        username: 'alice',
        password: 'secret',
      );
      if (method != 'PROPFIND') await _seedPushState(storage);
      for (var i = 0; i < 20; i++) {
        if (method != 'PROPFIND') {
          await home.workspace.vault.saveNote(
            'assets/$i.bin',
            method == 'PUT' && i == 0 ? '1' * (11 * 1024 * 1024) : 'pending',
          );
        }
      }
      await tester.runAsync(
        () => HttpOverrides.runZoned(() async {
          final sync = NextcloudSync(
            config,
          ).sync(home.workspace.vault, pushOnly: true);
          try {
            await expectLater(
              sync.timeout(const Duration(milliseconds: 200)),
              throwsA(isA<WebDavStatusException>()),
            );
            expect(http.completed, 1);
            expect(
              home.workspace.vault.pendingSyncWrites,
              hasLength(method == 'PROPFIND' ? 0 : 20),
            );
          } finally {
            unawaited(http.body.close());
            try {
              await sync;
            } catch (_) {}
          }
        }, createHttpClient: (_) => http),
      );
      await tester.pumpWidget(const SizedBox());
    });
  }
  for (final code in [502, 503, 504, ...List.generate(11, (i) => 520 + i)]) {
    for (final (large, method) in [
      (false, 'MKCOL'),
      (false, 'PUT'),
      (true, 'PUT'),
    ]) {
      testWidgets(
        'push-local $method $code aborts after one failure; large=$large',
        (tester) async {
          final (storage, home) = await _mountTaskTimers(tester);
          late _GatedProxyHttp http;
          await tester.runAsync(() async {
            http = _GatedProxyHttp(status: code, blockMethod: method)
              ..release.complete();
          });
          const config = NextcloudConfig(
            serverUrl:
                'https://unused.invalid/remote.php/dav/files/alice/Vault',
            username: 'alice',
            password: 'secret',
          );
          await _seedPushState(storage, config: config);
          for (var i = 0; i < 20; i++) {
            final path = 'assets/$i.bin';
            await home.workspace.vault.saveNote(
              path,
              large && i == 0 ? '1' * (11 * 1024 * 1024) : '1',
            );
          }
          final pending = home.workspace.vault.pendingSyncWrites;
          await tester.runAsync(
            () => HttpOverrides.runZoned(() async {
              await expectLater(
                NextcloudSync(
                  config,
                ).sync(home.workspace.vault, pushOnly: true),
                throwsA(
                  isA<WebDavStatusException>().having(
                    (e) => e.statusCode,
                    'status',
                    code,
                  ),
                ),
              );
              expect(http.completed, 1);
              expect(home.workspace.vault.pendingSyncWrites, pending);
            }, createHttpClient: (_) => http),
          );
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }

  for (final code in [502, 503, 504, ...List.generate(11, (i) => 520 + i)]) {
    testWidgets('MKCOL $code fails once and backs off between runs', (
      tester,
    ) async {
      final (_, home) = await _mountTaskTimers(tester);
      late _GatedProxyHttp http;
      await tester.runAsync(() async {
        http = _GatedProxyHttp(status: code)..release.complete();
      });
      home.workspace.cloud = const NextcloudConfig(
        serverUrl: 'https://unused.invalid/Vault',
        username: 'alice',
        password: 'secret',
      );
      final delays = NextcloudSync.busyRetryDelays;
      NextcloudSync.busyRetryDelays = const [Duration.zero];
      try {
        await tester.runAsync(
          () => HttpOverrides.runZoned(() async {
            expect(
              await home.workspace.syncNow(trigger: 'background'),
              isFalse,
            );
            expect(http.completed, 1);
            expect(
              await home.workspace.syncNow(trigger: 'background'),
              isFalse,
            );
            expect(http.completed, 1, reason: 'automatic runs back off');
          }, createHttpClient: (_) => http),
        );
      } finally {
        NextcloudSync.busyRetryDelays = delays;
      }
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('pause saves dirty text when sync is already running', (
    tester,
  ) async {
    final (storage, home) = await _mountTaskTimers(tester);
    home.workspace.cloud = const NextcloudConfig(
      serverUrl: 'https://unused.invalid',
      username: 'alice',
      password: 'secret',
    );
    home.workspace.syncing = true;
    home.sourceController.text = '${home.workspace.source}Last keystrokes\n';
    home.workspace.edit(home.sourceController.text as String);
    home.didChangeAppLifecycleState(AppLifecycleState.paused);
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(
        await storage.readText('notes/a.typ'),
        contains('Last keystrokes'),
      );
    });
    home.workspace.syncing = false;
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'Typst help Task chip allocates unique IDs across unsaved insertions',
    (tester) async {
      final (_, home) = await _mountTaskTimers(tester);
      for (var i = 0; i < 2; i++) {
        await tester.pumpAndSettle();
        await tester.tap(find.text('More').last);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ListTile, 'Settings'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('About'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Insert formatting'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ActionChip, 'Task'));
        await tester.pumpAndSettle();
      }
      final calls = locateTypstCalls(
        home.sourceController.text as String,
        names: const {'tylog.task'},
      ).where((call) => taskField(call.source, 'text') == 'Task').toList();
      expect(calls.length, 2);
      final ids = calls.map((call) => taskField(call.source, 'id')).toSet();
      expect(ids.length, 2);
      expect(ids, isNot(contains('task-id')));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('formatting-only remote update survives rich typing', (
    tester,
  ) async {
    final (_, home) = await _mountTaskTimers(tester);
    home.workspace.replaceNote('notes/a.typ', 'hello');
    home.workspace.replaceNote('notes/a.typ', '*hello*');
    home.richController.value = const TextEditingValue(
      text: 'hello!',
      selection: TextSelection.collapsed(offset: 6),
    );
    final edited = AnthorumDocument.parse(
      home.richController.document.toSource() as String,
    );
    expect(edited.blocks.first.parts.first.style.bold, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('metadata-only external change updates the open task line', (
    tester,
  ) async {
    final (_, home) = await _mountTaskTimers(tester);
    home.mode = 'normal';
    home.primaryDestination = 0;
    final originalText = home.richController.text;
    final metadata = setTaskFields(
      home.workspace.source as String,
      'a',
      priority: 'high',
      scheduled: '2026-10-09',
    );
    home.workspace.replaceNote('notes/a.typ', metadata);
    await tester.pumpAndSettle();
    expect(home.richController.text, originalText);
    expect(find.byKey(const Key('task-chip-a-priority')), findsOneWidget);
    expect(find.byKey(const Key('task-chip-a-scheduled')), findsOneWidget);
    final updated = setTaskFields(
      metadata,
      'a',
      status: 'cancelled',
      priority: 'high',
      scheduled: '2026-10-09',
    );
    home.workspace.replaceNote('notes/a.typ', updated);
    await tester.pumpAndSettle();
    expect(home.richController.text, contains('☒ Task a'));
    expect(home.richController.document.toSource(), updated);
    expect(find.byKey(const Key('task-chip-a-priority')), findsOneWidget);
    expect(find.byKey(const Key('task-chip-a-scheduled')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'Doing in the editor stops a running task in another vault note',
    (tester) async {
      final (storage, home) = await _mountTaskTimers(tester);
      await storage.writeText(
        'notes/b.typ',
        applyTaskStatus(
          await storage.readText('notes/b.typ'),
          'b',
          'doing',
          DateTime.now().toUtc(),
        ),
      );
      home.workspace.index = await tester.runAsync(
        () => scanVaultStorage(storage),
      );
      home.workspace.notifyListeners();
      await tester.pumpAndSettle();
      unawaited(
        home.richController.setTaskStatus(
              home.richController.document.blocks.first.id,
              'doing',
            )
            as Future<void>,
      );
      await tester.pumpAndSettle();
      final a = home.richController.document.toSource() as String;
      final b = await storage.readText('notes/b.typ');
      expect(taskField(a, 'status'), 'doing');
      expect(taskClocked(a, 'a').single.isRunning, isTrue);
      expect(taskField(b, 'status'), 'todo');
      expect(taskClocked(b, 'b').single.isRunning, isFalse);
      expect(b, contains('other: "Кириллица"'));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'list checkbox uses repeat completion and stops the Doing clock',
    (tester) async {
      final (storage, home) = await _mountTaskTimers(
        tester,
        clocked: [ClockEntry(start: DateTime.now().toUtc().toIso8601String())],
      );
      final row = find
          .ancestor(of: find.text('Task a'), matching: find.byType(ListTile))
          .first;
      await tester.tap(
        find.descendant(of: row, matching: find.byTooltip('Task status')),
      );
      await tester.pumpAndSettle();
      final source = await storage.readText('notes/a.typ');
      expect(taskField(source, 'status'), 'todo');
      expect(taskClocked(source, 'a').single.isRunning, isFalse);
      expect(
        source,
        matches(RegExp(r'completed: \("2026-10-01T09:00:00Z",\s*"[^"]+",\)')),
      );
      expect(home.richController.document.toSource(), source);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'task clock start writes an open UTC session and shows the floating pill',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final (storage, home) = await _mountTaskTimers(tester);
      home.workspace.edit('${home.workspace.source}Unsaved Кириллица\n');
      await tester.pumpAndSettle();
      await _tapTaskTimer(tester, 'a', 'Start timer');
      final source = await storage.readText('notes/a.typ');
      final entry = taskClocked(source, 'a').single;
      expect(entry.isRunning, isTrue);
      expect(entry.start, matches(r'^\d{4}-\d{2}-\d{2}T.*Z$'));
      expect(source, contains('Unsaved Кириллица'));
      expect(
        source,
        contains(
          'recurrence: "RRULE:FREQ=WEEKLY;COUNT=1", completed: ("2026-10-01T09:00:00Z",)',
        ),
      );
      expect(source, contains('other: "Кириллица"'));
      expect(find.byKey(const ValueKey('task-clock-pill')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'task clock stop closes the session and the row shows its total',
    (tester) async {
      final (storage, _) = await _mountTaskTimers(
        tester,
        clocked: [
          ClockEntry(
            start: DateTime.now()
                .toUtc()
                .subtract(const Duration(minutes: 80))
                .toIso8601String(),
          ),
        ],
        wide: true,
      );
      await _tapTaskTimer(tester, 'a', 'Stop timer');
      final entry = taskClocked(
        await storage.readText('notes/a.typ'),
        'a',
      ).single;
      expect(entry.end, endsWith('Z'));
      expect(find.byKey(const ValueKey('task-clock-pill')), findsNothing);
      // A slow machine may need a second or more for the tap.
      expect(find.textContaining(RegExp(r'^1:20:\d\d$')), findsOneWidget);
      expect(
        taskField(await storage.readText('notes/a.typ'), 'status'),
        'todo',
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'task clock starting B closes only the newest legacy A at the same instant',
    (tester) async {
      final now = DateTime.now().toUtc();
      final recent = now.subtract(const Duration(minutes: 2)).toIso8601String();
      final old = now.subtract(const Duration(minutes: 10)).toIso8601String();
      final (storage, _) = await _mountTaskTimers(
        tester,
        clocked: [
          ClockEntry(start: recent),
          ClockEntry(start: old),
        ],
      );
      await _tapTaskTimer(tester, 'b', 'Start timer');
      final a = taskClocked(await storage.readText('notes/a.typ'), 'a');
      final b = taskClocked(await storage.readText('notes/b.typ'), 'b').single;
      expect(a.first.end, isNotNull);
      expect(
        taskField(await storage.readText('notes/a.typ'), 'status'),
        'todo',
      );
      expect(a.last, ClockEntry(start: old));
      expect(b.isRunning, isTrue);
      final pill = find.byKey(const ValueKey('task-clock-pill'));
      expect(
        find.descendant(of: pill, matching: find.text('Task b')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'task clock starting C closes the most recent task across the vault',
    (tester) async {
      final now = DateTime.now().toUtc();
      final (storage, home) = await _mountTaskTimers(
        tester,
        clocked: [
          ClockEntry(
            start: now.subtract(const Duration(minutes: 10)).toIso8601String(),
          ),
        ],
      );
      final a = await storage.readText('notes/a.typ');
      final b = startTaskClock(
        await storage.readText('notes/b.typ'),
        'b',
        now.subtract(const Duration(minutes: 2)).toIso8601String(),
      );
      await storage.writeText('notes/b.typ', b);
      home.workspace.index = await tester.runAsync(
        () => scanVaultStorage(storage),
      );
      home.workspace.notifyListeners();
      await tester.pumpAndSettle();
      await _tapTaskTimer(tester, 'c', 'Start timer');
      expect(await storage.readText('notes/a.typ'), isNot(a));
      final closed = taskClocked(
        await storage.readText('notes/b.typ'),
        'b',
      ).single;
      expect(
        taskClocked(
          await storage.readText('notes/c.typ'),
          'c',
        ).single.isRunning,
        isTrue,
      );
      expect(closed.end, isNotNull);
      final pill = find.byKey(const ValueKey('task-clock-pill'));
      expect(
        find.descendant(of: pill, matching: find.text('Task c')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'task clock switch in the same note preserves calls and refreshes both rows',
    (tester) async {
      final (storage, home) = await _mountTaskTimers(
        tester,
        clocked: [
          ClockEntry(
            start: DateTime.now()
                .toUtc()
                .subtract(const Duration(minutes: 2))
                .toIso8601String(),
          ),
        ],
      );
      final before =
          '${await storage.readText('notes/a.typ')}${await storage.readText('notes/b.typ')}';
      await storage.writeText('notes/a.typ', before);
      await storage.delete('notes/b.typ');
      home.workspace.replaceNote('notes/a.typ', before);
      home.sourceController.text = before;
      home.richController.loadSource(before);
      home.workspace.index = await tester.runAsync(
        () => scanVaultStorage(storage),
      );
      home.workspace.notifyListeners();
      await tester.pumpAndSettle();
      await _tapTaskTimer(tester, 'b', 'Start timer');
      final source = await storage.readText('notes/a.typ');
      final b = taskClocked(source, 'b').single;
      expect(
        source,
        applyTaskStatus(before, 'b', 'doing', DateTime.parse(b.start)),
      );
      expect(taskClocked(source, 'a').single.end, b.start);
      final rows = tester.widgetList<TaskRow>(find.byType(TaskRow));
      expect(
        rows.where((w) => w.task.id == 'a').single.task.runningClock,
        isNull,
      );
      expect(rows.where((w) => w.task.id == 'b').single.task.runningClock, b);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('task clock rebuild from persisted index restores the pill', (
    tester,
  ) async {
    final (storage, _) = await _mountTaskTimers(tester);
    await _tapTaskTimer(tester, 'a', 'Start timer');
    final entry = taskClocked(
      await storage.readText('notes/a.typ'),
      'a',
    ).single;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await _mountTaskTimers(tester, existing: storage);
    expect(find.byKey(const ValueKey('task-clock-pill')), findsOneWidget);
    expect(
      taskClocked(await storage.readText('notes/a.typ'), 'a').single,
      entry,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'task clock misfire stop removes the session and Undo restores it without losing edits',
    (tester) async {
      final (storage, home) = await _mountTaskTimers(tester);
      await _tapTaskTimer(tester, 'a', 'Start timer');
      await _tapTaskTimer(tester, 'a', 'Stop timer');
      expect(taskClocked(await storage.readText('notes/a.typ'), 'a'), isEmpty);
      expect(find.text('Short timer session removed'), findsOneWidget);
      home.workspace.edit('${home.workspace.source}Later edit\n');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      final source = await storage.readText('notes/a.typ');
      expect(taskClocked(source, 'a').single.isRunning, isFalse);
      expect(source, contains('Later edit'));
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final choice in ['Stop and keep', 'Discard']) {
    testWidgets('task clock runaway stop asks once: $choice', (tester) async {
      final (storage, _) = await _mountTaskTimers(
        tester,
        clocked: [
          ClockEntry(
            start: DateTime.now()
                .toUtc()
                .subtract(const Duration(hours: 25))
                .toIso8601String(),
          ),
        ],
      );
      await _tapTaskTimer(tester, 'a', 'Stop timer');
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.textContaining('This timer ran for 25h'), findsOneWidget);
      expect(
        taskClocked(
          await storage.readText('notes/a.typ'),
          'a',
        ).single.isRunning,
        isTrue,
      );
      await tester.tap(find.text(choice));
      await tester.pumpAndSettle();
      final entries = taskClocked(await storage.readText('notes/a.typ'), 'a');
      if (choice == 'Discard') {
        expect(entries, isEmpty);
      } else {
        expect(entries.single.isRunning, isFalse);
        expect(entries.single.isCountable, isFalse);
      }
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byKey(const ValueKey('task-clock-pill')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
    'task clock ticker only rebuilds its widget and pauses in the background',
    (tester) async {
      var parentBuilds = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              parentBuilds++;
              return Scaffold(
                body: TaskClock(
                  task: TaskRef(
                    id: 'a',
                    notePath: 'a.typ',
                    text: 'Task a',
                    clocked: [
                      ClockEntry(
                        start: DateTime.now().toUtc().toIso8601String(),
                      ),
                    ],
                  ),
                  onOpen: () {},
                ),
              );
            },
          ),
        ),
      );
      Text timeWidget() => tester
          .widgetList<Text>(
            find.descendant(
              of: find.byType(TaskClock),
              matching: find.byType(Text),
            ),
          )
          .last;
      final firstTime = timeWidget();
      final builds = parentBuilds;
      await tester.pump(const Duration(seconds: 2));
      expect(parentBuilds, builds);
      expect(identical(timeWidget(), firstTime), isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      final pausedTime = timeWidget();
      await tester.pump(const Duration(seconds: 5));
      expect(timeWidget(), same(pausedTime));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(identical(timeWidget(), pausedTime), isFalse);
      await tester.pumpWidget(const SizedBox());
    },
  );

  test(
    'task clock formats minutes and hours without adding running time to totals',
    () {
      expect(timerTime(const Duration(seconds: -1)), '00:00');
      expect(timerTime(const Duration(seconds: 3599)), '59:59');
      expect(timerTime(const Duration(seconds: 3601)), '1:00:01');
      expect(trackedTime(const Duration(seconds: 30)), '30s');
      expect(trackedTime(const Duration(minutes: 12)), '12m');
      expect(trackedTime(const Duration(minutes: 80)), '1h 20m');
    },
  );

  testWidgets('task clock pill title opens the source note', (tester) async {
    final (_, home) = await _mountTaskTimers(
      tester,
      clocked: [ClockEntry(start: DateTime.now().toUtc().toIso8601String())],
    );
    home.workspace.replaceNote(
      'notes/b.typ',
      '#tylog.task(id: "b", text: "Task b")',
    );
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    final pill = find.byKey(const ValueKey('task-clock-pill'));
    await tester.tap(find.descendant(of: pill, matching: find.text('Task a')));
    await tester.pumpAndSettle();
    expect(home.workspace.note, 'notes/a.typ');
    await tester.pumpWidget(const SizedBox());
  });

  test('humanDate formats the day and hides the current year', () {
    expect(
      humanDate(DateTime(2026, 7, 6), now: DateTime(2026, 7, 13)),
      'Mon, July 6',
    );
    expect(
      humanDate(DateTime(2025, 12, 31), now: DateTime(2026, 7, 13)),
      'Wed, December 31, 2025',
    );
  });

  testWidgets('cold Search keeps the workspace index absent', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = Vault.withStorage(_FailingStorage());
    home.workspace.index = null;
    await tester.tap(mainPlace('Search'));
    await tester.pumpAndSettle();
    expect(find.byType(KnowledgeScreen), findsOneWidget);
    expect(home.workspace.index, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('cold Search observes the index published while open', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = Vault.withStorage(_FailingStorage());
    home.workspace.index = null;
    await tester.tap(mainPlace('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'coldtag');
    await tester.pump(const Duration(milliseconds: 400));
    final live = VaultIndex(
      notesByPath: {
        'notes/live.typ': const NoteRef(
          id: 'live',
          path: 'notes/live.typ',
          title: 'Live',
          outgoingLinks: [],
          tags: ['coldtag'],
        ),
      },
      backlinksByTarget: {},
    );
    home.workspace.index = live;
    home.workspace.notifyListeners();
    await tester.pump();
    expect(
      tester.widget<KnowledgeScreen>(find.byType(KnowledgeScreen)).index,
      same(live),
    );
    expect(find.text('#coldtag'), findsOneWidget);
    final route = tester.widget<KnowledgeScreen>(find.byType(KnowledgeScreen));
    expect(route.resolveMissing!('notes/live.typ')!.title, 'Live');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Search semantic callbacks remain available before async init', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = Vault.withStorage(_FailingStorage());
    await tester.tap(mainPlace('Search'));
    await tester.pumpAndSettle();
    final route = tester.widget<KnowledgeScreen>(find.byType(KnowledgeScreen));
    expect(route.vectorSearch, isNotNull);
    expect(route.citedSearch, isNotNull);
    expect(await route.vectorSearch!('query'), isEmpty);
    expect(await route.citedSearch!('query'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('TyLog shell renders', (tester) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pump();
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.themeMode, ThemeMode.system);
    expect(app.theme!.colorScheme.surface, const Color(0xFFF8FAFC));
    expect(app.theme!.colorScheme.onSurfaceVariant, const Color(0xFF3F414A));
    expect(app.theme!.hintColor, const Color(0xFF5F616A));
    expect(app.darkTheme!.brightness, Brightness.dark);
    expect(
      app.darkTheme!.scaffoldBackgroundColor,
      app.darkTheme!.colorScheme.surface,
    );
    // AppBar leads with the note title (a human-readable date once a daily
    // note is open) instead of an app title. No vault opens in tests, so the
    // fallback title shows here.
    expect(find.text('TyLog'), findsNothing);
    expect(
      find.descendant(of: find.byType(AppBar), matching: find.text('Journal')),
      findsOneWidget,
    );
    expect(find.text('Save'), findsNothing);
    expect(find.byTooltip('Save'), findsNothing);
    expect(find.byTooltip('Graph'), findsNothing);
    // Search is a main place, so the top bar has no icon for it.
    expect(find.text('Search'), findsOneWidget);
    expect(mainPlace('Search'), findsOneWidget);
    expect(find.byKey(const Key('page-header-search')), findsNothing);
    expect(find.byTooltip('Read or edit'), findsOneWidget);
    expect(find.text('More'), findsOneWidget);
    expect(find.byType(Drawer), findsNothing);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byKey(const Key('quick-capture')), findsNothing);
    expect(find.byTooltip('Quick actions'), findsNothing);
    // While start-up is still opening the vault there is no editor and no
    // "Choose vault" (it flashed on every start, persona explorer 2026-12-16).
    expect(find.byKey(const Key('rich-journal-editor')), findsNothing);
    expect(find.text('Open pages'), findsNothing);
    expect(find.text('Opening your pages...'), findsOneWidget);
  });

  testWidgets('graph mode switches reuse cached graphs for the same revision', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    final dynamic home = tester.state(find.byType(HomeScreen));
    final controller = home.workspace;
    final index = VaultIndex(
      notesByPath: {
        'notes/a.typ': const NoteRef(
          id: 'a',
          path: 'notes/a.typ',
          title: 'A',
          outgoingLinks: [],
        ),
        'notes/b.typ': const NoteRef(
          id: 'b',
          path: 'notes/b.typ',
          title: 'B',
          outgoingLinks: [],
          tags: ['shared'],
        ),
      },
      backlinksByTarget: const {},
    );
    controller
      ..vault = Vault.withStorage(_FailingStorage())
      ..index = index
      ..note = 'notes/a.typ'
      ..indexRevision = 1;
    home.mode = 'graph';
    controller.notifyListeners();
    await tester.pump();

    final menu = tester.widget<PopupMenuButton<String>>(
      find.ancestor(
        of: find.byTooltip('Graph view'),
        matching: find.byType(PopupMenuButton<String>),
      ),
    );
    final first = tester.widget<GraphView>(find.byType(GraphView)).graph;
    menu.onSelected!('allFiles');
    await tester.pump();
    menu.onSelected!('local');
    await tester.pump();

    expect(
      identical(first, tester.widget<GraphView>(find.byType(GraphView)).graph),
      isTrue,
    );
  });

  testWidgets('settings menu shows real app data', (tester) async {
    final version = (await tester.runAsync(appVersion))!;
    // Tall enough that every settings section is built (the list is lazy).
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const AnthorumApp());
    await tester.pumpAndSettle();

    await tester.tap(find.byType(NavigationDestination).last);
    await tester.pumpAndSettle();
    // Settings is the last item in the More sheet, right after Vaults.
    final settings = find.widgetWithText(ListTile, 'Settings');
    await tester.ensureVisible(settings);
    await tester.tap(settings);
    await tester.pumpAndSettle();

    expect(find.text('Settings'), findsOneWidget);
    expect(
      tester
          .widgetList<ListTile>(find.byType(ListTile))
          .map((tile) => (tile.title as Text).data),
      // AI shows only with the AI helpers extension on (CX.3).
      ['General', 'Calendars', 'Sync', 'Extensions', 'Maintenance', 'About'],
    );

    await tester.tap(find.text('Sync'));
    await tester.pumpAndSettle();
    expect(find.text('Local folder'), findsOneWidget);
    expect(find.text('Sync'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Maintenance'));
    await tester.pumpAndSettle();
    for (final title in [
      'Problems',
      'Clean up imported pages',
      'Import vault',
    ]) {
      expect(find.text(title), findsOneWidget);
    }
    // A new vault has no tools for developers (FZ.6).
    for (final title in [
      'Latest health report',
      'Disk space',
      'Rebuild index',
      'Relink vault',
      'Update old kinds',
    ]) {
      expect(find.text(title), findsNothing);
    }
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('About'));
    await tester.pumpAndSettle();
    expect(find.text('App version'), findsOneWidget);
    await settleUntil(tester, () => find.text(version).evaluate().isNotEmpty);
    expect(find.text(version), findsOneWidget);
    // The settings home asks `gh` for a token under a 5 s timeout; end that
    // timer on the fake clock instead of hoping the process already answered.
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('journal rich editor shows one body and formats the selection', (
    tester,
  ) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pump();
    await _openEditorVault(tester);

    await openSource(tester);
    const raw = '= Heading\n\nVisible text\n\n#custom()[Secret]';
    await tester.enterText(find.byType(TextField), raw);

    await setViewMode(tester, 'Edit');
    final rich = find.byKey(const Key('rich-journal-editor'));
    expect(rich, findsOneWidget);
    expect(tester.widget<TextField>(rich).readOnly, isFalse);
    expect(tester.widget<TextField>(rich).focusNode!.hasFocus, isFalse);
    expect(find.text('Done'), findsNothing);
    expect(find.byTooltip('Bold'), findsNothing);
    expect(
      tester.widget<TextField>(rich).controller!.text,
      'Heading\n\nVisible text\n\n\uFFFC',
    );
    expect(find.text('Secret'), findsOneWidget);

    await tester.tap(rich);
    // Let the formatting dock finish sliding open before aiming at it.
    await tester.pumpAndSettle();
    expect(find.byTooltip('Bold'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('Bold'));
    final controller = tester.widget<TextField>(rich).controller!;
    final start = controller.text.indexOf('Visible text');
    controller.selection = TextSelection(
      baseOffset: start,
      extentOffset: start + 'Visible text'.length,
    );
    await tester.tap(find.byTooltip('Bold'));
    await tester.pump();
    expect(find.byKey(const Key('rich-journal-editor')), findsOneWidget);
    tester.widget<TextField>(rich).focusNode!.unfocus();
    await tester.pump();
    expect(tester.widget<TextField>(rich).focusNode!.hasFocus, isFalse);
    expect(find.byTooltip('Bold'), findsNothing);

    await openSource(tester);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '= Heading\n\n#strong[Visible text]\n\n#custom()[Secret]',
    );
    expect(find.byTooltip('Read or edit'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Split is in the view popup and its icon follows the mode', (
    tester,
  ) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pump();
    await _openEditorVault(tester);
    await tester.tap(find.byTooltip('Read or edit'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(PopupMenuItem<String>, 'Split'), findsOneWidget);
    await tester.tap(find.text('Split'));
    await tester.pumpAndSettle();
    final home = tester.state(find.byType(HomeScreen)) as dynamic;
    expect(home.mode, 'split');
    expect(
      find.descendant(
        of: find.byTooltip('Read or edit'),
        matching: find.byIcon(Icons.vertical_split),
      ),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('view chooser opens read preview source and editor modes', (
    tester,
  ) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pump();
    await _openEditorVault(tester);
    expect(find.byTooltip('Read or edit'), findsOneWidget);
    await tester.tap(find.byTooltip('Read or edit'));
    await tester.pumpAndSettle();
    expect(find.byType(PopupMenuItem<String>), findsNWidgets(5));
    for (final icon in [
      AppIcons.edit,
      Icons.chrome_reader_mode_outlined,
      Icons.preview_outlined,
      Icons.code,
      Icons.vertical_split,
    ]) {
      expect(
        find.descendant(
          of: find.byType(PopupMenuItem<String>),
          matching: find.byIcon(icon),
        ),
        findsOneWidget,
      );
    }
    expect(
      find.descendant(
        of: find.byType(PopupMenuItem<String>),
        matching: find.byIcon(Icons.check),
      ),
      findsOneWidget,
    );
    for (final item in tester.widgetList<PopupMenuItem<String>>(
      find.byType(PopupMenuItem<String>),
    )) {
      expect(item.height, greaterThanOrEqualTo(48));
    }
    await tester.tap(find.text('Read').last);
    await tester.pump();
    expect(find.byType(SelectionArea), findsWidgets);
    expect(find.byTooltip('Read or edit'), findsNothing);
    await tester.tap(find.byType(BackButton));
    await tester.pump();

    await setViewMode(tester, 'Preview');

    final viewer = tester.widget<TypstDocumentViewer>(
      find.byType(TypstDocumentViewer),
    );
    expect(
      double.parse(viewer.inputs!['tylog-page-width']!),
      closeTo(
        tester.getSize(find.byType(TypstDocumentViewer)).width /
            viewer.pixelsPerPt,
        0.1,
      ),
    );
    tester.view.physicalSize = const Size(1000, 600);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 401));
    final resized = tester.widget<TypstDocumentViewer>(
      find.byType(TypstDocumentViewer),
    );
    expect(
      double.parse(resized.inputs!['tylog-page-width']!),
      closeTo(
        tester.getSize(find.byType(TypstDocumentViewer)).width /
            resized.pixelsPerPt,
        0.1,
      ),
    );
    await setViewMode(tester, 'Source');

    expect(find.byType(TextField), findsOneWidget);
    await setViewMode(tester, 'Edit');

    expect(find.byKey(const Key('rich-journal-editor')), findsOneWidget);
  });

  testWidgets('reading mode reflows phone text and keeps only reader controls', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const AnthorumApp());
    await tester.pump();
    await _openEditorVault(tester);
    await openSource(tester);
    await tester.enterText(
      find.byType(TextField),
      List.generate(
        80,
        (index) =>
            'Paragraph $index has enough words to wrap naturally on a phone screen.',
      ).join('\n\n'),
    );
    await setViewMode(tester, 'Read');
    await tester.pump();

    expect(find.widgetWithText(AppBar, 'Read'), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.byTooltip('Read or edit'), findsNothing);
    expect(find.byType(BackButton), findsOneWidget);
    expect(find.byTooltip('Reading settings'), findsOneWidget);
    expect(find.text('Agenda'), findsNothing);
    expect(
      tester.getSize(find.byKey(const Key('reading-document'))).width,
      lessThanOrEqualTo(324),
    );
    expect(
      tester
          .widget<LinearProgressIndicator>(
            find.byKey(const Key('reading-progress')),
          )
          .value,
      closeTo(0, 0.01),
    );

    final scroll = tester
        .widget<SingleChildScrollView>(find.byKey(const Key('reading-scroll')))
        .controller!;
    scroll.jumpTo(scroll.position.maxScrollExtent / 2);
    await tester.pump();
    final oldFraction = scroll.offset / scroll.position.maxScrollExtent;
    final oldFontSize = MediaQuery.textScalerOf(
      tester.element(find.byKey(const Key('reading-document'))),
    ).scale(16);

    await tester.tap(find.byTooltip('Reading settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reading-font-larger')));
    await tester.pump();
    await tester.pump();

    expect(find.text('110%'), findsOneWidget);
    expect(
      MediaQuery.textScalerOf(
        tester.element(find.byKey(const Key('reading-document'))),
      ).scale(16),
      greaterThan(oldFontSize),
    );
    expect(
      scroll.offset / scroll.position.maxScrollExtent,
      closeTo(oldFraction, 0.02),
    );

    await tester.tap(find.byKey(const Key('reading-night-mode')));
    await tester.pump();
    expect(
      Theme.of(
        tester.element(find.byKey(const Key('reading-document'))),
      ).brightness,
      Brightness.dark,
    );

    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pump();
    expect(
      tester
          .widget<LinearProgressIndicator>(
            find.byKey(const Key('reading-progress')),
          )
          .value,
      1,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('reading mode handles system back and fullscreen restoration', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          calls.add(call);
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await tester.pumpWidget(const AnthorumApp());
    await tester.pump();
    await _openEditorVault(tester);
    await setViewMode(tester, 'Read');
    await tester.tap(find.byTooltip('Reading settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reading-fullscreen')));
    await tester.pump();
    expect(
      calls,
      contains(
        isMethodCall(
          'SystemChrome.setEnabledSystemUIMode',
          arguments: 'SystemUiMode.immersiveSticky',
        ),
      ),
    );

    // The first Back closes the still-open Reading settings menu (AU.14),
    // the second leaves the reader.
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byKey(const Key('reading-fullscreen')), findsNothing);
    expect(find.byKey(const Key('rich-journal-editor')), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byKey(const Key('rich-journal-editor')), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(
      calls,
      contains(
        isMethodCall(
          'SystemChrome.setEnabledSystemUIMode',
          arguments: 'SystemUiMode.edgeToEdge',
        ),
      ),
    );
  });

  testWidgets('graph remains available from overflow', (tester) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pump();

    expect(find.byTooltip('Graph'), findsNothing);
    await tester.tap(find.byType(NavigationDestination).last);
    await tester.pumpAndSettle();
    expect(find.text('Graph'), findsOneWidget);
    expect(find.text('Sync'), findsNothing);
  });

  testWidgets('Articles starts with Markdown batch import', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
    );
    await tester.pumpAndSettle();
    // Articles belong to the Research extension (CX.3).
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.enabledExtensions.value = {'research'};
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Library').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('kind-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('library-kind-Articles')));
    await tester.pumpAndSettle();

    expect(find.text('Save link'), findsOneWidget);
    expect(find.text('Import Markdown articles'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('library-more')));
    await tester.pumpAndSettle();
    expect(find.text('Import Markdown articles'), findsOneWidget);
  });

  testWidgets('leaving Nextcloud on a first start shows the choices again', (
    tester,
  ) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(paths, (_) async => '/nonexistent');
    addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
    home.vaultRegistry = VaultRegistry(File('/nonexistent/vaults.json'), [
      const VaultEntry(id: 'first', name: 'My notes', path: '/nonexistent/v'),
    ], 'first');
    unawaited(home.connectStartForTesting(StartWay.nextcloud) as Future<void>);
    Future<void> dialog() => settleUntil(
      tester,
      () => find.byType(NextcloudConnectDialog).evaluate().isNotEmpty,
    );
    await dialog();
    await tester.pumpAndSettle();
    for (var round = 0; round < 2; round++) {
      expect(find.byType(NextcloudConnectDialog), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(StartPage), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('start-existing')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('start-nextcloud')));
      await dialog();
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('start-fresh')));
    await tester.pumpAndSettle();
    expect(find.byType(StartPage), findsNothing);
    expect(find.text('Journal'), findsWidgets);
  });

  testWidgets('sync status opens the full dashboard', (tester) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pumpAndSettle();

    final syncButton = find.byWidgetPredicate(
      (widget) =>
          widget is IconButton &&
          const {
            'Nextcloud Desktop',
            'Only on this device. Set up sync',
            'Syncing…',
            'Sync failed',
            'Needs attention',
            'Vault not open',
            'Folder access unavailable',
            'Ready to sync',
            'Up to date',
            'Synced',
          }.contains(widget.tooltip),
    );
    expect(syncButton, findsOneWidget);
    await tester.tap(syncButton);
    await tester.pumpAndSettle();

    expect(find.text('Sync'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Technical details'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Technical details'), findsOneWidget);
    expect(find.textContaining('Sync('), findsNothing);
    expect(find.textContaining('↑'), findsNothing);
    expect(find.textContaining('↓'), findsNothing);
    expect(find.text('Share diagnostics'), findsOneWidget);
  });

  test('sync status blocks unopened and unhealthy vaults', () {
    final closed = syncStatusKind(
      vaultOpen: false,
      storageHealthy: false,
      cloudConfigured: true,
      desktopManaged: false,
      syncing: false,
      error: 'Open failed',
      conflicts: 0,
      result: null,
    );
    final unhealthy = syncStatusKind(
      vaultOpen: true,
      storageHealthy: false,
      cloudConfigured: true,
      desktopManaged: false,
      syncing: false,
      error: null,
      conflicts: 0,
      result: null,
    );

    expect(syncStatusTitle(closed), 'Vault not open');
    expect(syncStatusAction(closed), isNull);
    expect(syncStatusTitle(unhealthy), 'Folder access unavailable');
    expect(syncStatusAction(unhealthy), isNull);
    expect(vaultEntryLocation(null), isNull);
    expect(
      vaultEntryLocation(
        const VaultEntry(
          id: 'tree',
          name: 'Tygo',
          path: '',
          storageKind: 'android-tree',
          treeUri: 'content://provider/tree/primary%3ATygo',
        ),
      ),
      'content://provider/tree/primary%3ATygo',
    );
  });

  test('a fresh error outranks the spinner but not the setup sync', () {
    // syncNow clears syncError as it starts, so an error present during a sync
    // is one that happened just now - a resolve that failed, say. Ranking
    // `syncing` above it meant it was never rendered, which is
    // indistinguishable from a button that did nothing.
    expect(
      syncStatusKind(
        vaultOpen: true,
        storageHealthy: true,
        cloudConfigured: true,
        desktopManaged: false,
        syncing: true,
        error: 'Upload failed',
        conflicts: 0,
        result: null,
      ),
      SyncStatusKind.paused,
    );
    // And it outranks pending conflicts, which are a different fact.
    expect(
      syncStatusKind(
        vaultOpen: true,
        storageHealthy: true,
        cloudConfigured: true,
        desktopManaged: false,
        syncing: false,
        error: 'Upload failed',
        conflicts: 3,
        result: null,
      ),
      SyncStatusKind.paused,
    );
  });

  test('active initial sync wins over not-configured status', () {
    final kind = syncStatusKind(
      vaultOpen: true,
      storageHealthy: true,
      cloudConfigured: false,
      desktopManaged: false,
      syncing: true,
      error: null,
      conflicts: 0,
      result: null,
    );

    expect(kind, SyncStatusKind.syncing);
    expect(syncStatusTitle(kind), 'Syncing…');
  });

  test('a conflict shows during a sync and without any sync set up', () {
    for (final (cloud, syncing) in [(true, true), (false, false)]) {
      expect(
        syncStatusKind(
          vaultOpen: true,
          storageHealthy: true,
          cloudConfigured: cloud,
          desktopManaged: false,
          syncing: syncing,
          error: null,
          conflicts: 1,
          result: null,
        ),
        SyncStatusKind.conflicts,
      );
    }
  });

  test('rename-only sync is reported as a completed change', () {
    final kind = syncStatusKind(
      vaultOpen: true,
      storageHealthy: true,
      cloudConfigured: true,
      desktopManaged: false,
      syncing: false,
      error: null,
      conflicts: 0,
      result: const SyncResult(
        trigger: 'manual',
        uploaded: 0,
        downloaded: 0,
        skipped: 3,
        conflicts: 0,
        remoteCount: 3,
        renamed: 1,
      ),
    );

    expect(kind, SyncStatusKind.synced);
    expect(syncStatusTitle(kind), 'Synced');
  });

  test('sync status distinguishes configured+error from not-configured', () {
    // Regression test: Settings tile should not show 'Not configured'
    // when Nextcloud IS configured but sync is paused due to error.
    final withError = syncStatusKind(
      vaultOpen: true,
      storageHealthy: true,
      cloudConfigured: true,
      desktopManaged: false,
      syncing: false,
      error: 'Connection timeout',
      conflicts: 0,
      result: null,
    );

    expect(syncStatusTitle(withError), 'Sync failed');
    expect(syncStatusTitle(withError), isNot('Not configured'));

    // Same with conflicts: should not show 'Not configured'
    final withConflicts = syncStatusKind(
      vaultOpen: true,
      storageHealthy: true,
      cloudConfigured: true,
      desktopManaged: false,
      syncing: false,
      error: null,
      conflicts: 2,
      result: null,
    );

    expect(
      syncStatusTitle(withConflicts, conflicts: 2),
      '2 conflicts need review',
    );
    expect(
      syncStatusTitle(withConflicts, conflicts: 2),
      isNot('Not configured'),
    );
  });

  testWidgets('journal mode hides Typst system prelude', (tester) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pumpAndSettle();

    await tester.tap(find.text('Journal').last);
    await tester.pumpAndSettle();

    expect(find.textContaining('#import'), findsNothing);
    expect(find.textContaining('#show:'), findsNothing);
  });

  // Journal feed windowing (scroll-triggered lazy loading) is covered in
  // test/journal/journal_feed_test.dart, which needs a real (Live) test binding to
  // exercise actual vault I/O — see the comment at the top of that file.

  testWidgets('source keeps focus while typing consecutive characters', (
    tester,
  ) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pumpAndSettle();
    await _openEditorVault(tester);

    await openSource(tester);
    final editor = find.byType(TextField);
    await tester.tap(editor);
    await tester.pump();

    for (final value in const ['a', 'ab', 'abc']) {
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: value,
          selection: TextSelection.collapsed(offset: value.length),
        ),
      );
      await tester.pump();
      expect(tester.testTextInput.isVisible, isTrue);
      expect(tester.widget<TextField>(editor).focusNode!.hasFocus, isTrue);
    }

    expect(tester.widget<TextField>(editor).controller!.text, 'abc');
  });

  testWidgets('journal renders a trailing newline before the next character', (
    tester,
  ) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pumpAndSettle();
    await _openEditorVault(tester);
    final editor = find.byKey(const Key('rich-journal-editor'));
    await tester.tap(editor);
    await tester.pump();
    final controller = tester.widget<TextField>(editor).controller!;

    controller.value = const TextEditingValue(
      text: 'строка\n',
      selection: TextSelection.collapsed(offset: 7),
    );
    await tester.pump();
    expect(controller.text, 'строка\n');

    controller.value = const TextEditingValue(
      text: 'строка\n\n',
      selection: TextSelection.collapsed(offset: 8),
    );
    await tester.pump();
    expect(controller.text, 'строка\n\n');

    controller.value = const TextEditingValue(
      text: 'строка\n\nм',
      selection: TextSelection.collapsed(offset: 9),
      composing: TextRange(start: 8, end: 9),
    );
    await tester.pump();
    expect(controller.text, 'строка\n\nм');
  });

  testWidgets('editor changes are autosaved', (tester) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pumpAndSettle();
    await _openEditorVault(tester);

    await openSource(tester);

    await tester.enterText(find.byType(TextField), 'autosave text');
    await tester.pump();

    // Pending autosave shows as the dirty marker on the AppBar date title.
    expect(find.textContaining('•'), findsOneWidget);
  });

  testWidgets('typing during autosave keeps the newer editor text dirty', (
    tester,
  ) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pumpAndSettle();
    await _openEditorVault(tester);

    await openSource(tester);

    await tester.enterText(find.byType(TextField), 'first draft');
    await tester.pump(const Duration(milliseconds: 700));
    await tester.enterText(find.byType(TextField), 'newer draft');
    await tester.pump();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, 'newer draft');
    // Dirty marker moved to the AppBar date title.
    expect(find.textContaining('•'), findsOneWidget);
  });

  testWidgets('failed save keeps the current note during navigation', (
    tester,
  ) async {
    final storage = _FailingStorage();
    final vault = Vault.withStorage(storage);
    await storage.writeText('notes/a.typ', 'Note A');
    await storage.writeText('notes/b.typ', 'Note B');
    storage.failWrites = true;

    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pump();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final controller = home.workspace;
    await settleUntil(tester, () => controller.status != null);
    controller.vault = vault;
    controller.replaceNote('notes/a.typ', 'Note A');
    home.sourceController.text = 'unsaved edit A';
    controller.edit('unsaved edit A');
    home.mode = 'library';
    controller.notifyListeners();
    await tester.pump();

    final page = tester.widget<LibraryView>(find.byType(LibraryView));
    page.onOpenPath('notes/b.typ');
    await tester.pump();
    await settleUntil(tester, () => controller.status.contains('Save failed'));
    expect(controller.note, 'notes/a.typ');
    expect(controller.source, 'unsaved edit A');
    expect(controller.dirty, isTrue);
    expect(controller.status, contains('Save failed'));
    storage.failWrites = false;
    page.onOpenPath('notes/b.typ');
    await tester.pump();
    await settleUntil(tester, () => controller.note == 'notes/b.typ');
    expect(controller.note, 'notes/b.typ');
    expect(controller.source, 'Note B');
    expect(controller.dirty, isFalse);
  });

  testWidgets('latest note selection wins across a delayed vault read', (
    tester,
  ) async {
    final oldStorage = _DelayedStorage();
    final newStorage = _DelayedStorage();
    await oldStorage.writeText('notes/a.typ', 'Old note');
    await newStorage.writeText('notes/b.typ', 'New note');
    final oldVault = Vault.withStorage(oldStorage);
    final newVault = Vault.withStorage(newStorage);

    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final controller = home.workspace;
    controller.vault = oldVault;
    controller.replaceNote('notes/current.typ', 'Current note');
    home.mode = 'library';
    controller.notifyListeners();
    await tester.pump();

    final page = tester.widget<LibraryView>(find.byType(LibraryView));
    final releaseOldRead = Completer<void>();
    oldStorage.readGate = releaseOldRead.future;
    oldStorage.gatedPath = 'notes/a.typ';
    page.onOpenPath('notes/a.typ');
    await tester.pump();
    controller.vault = newVault;
    page.onOpenPath('notes/b.typ');
    await tester.pump();
    await settleUntil(tester, () => controller.note == 'notes/b.typ');
    expect(controller.note, 'notes/b.typ');
    expect(controller.source, 'New note');

    releaseOldRead.complete();
    await tester.pump();
    expect(controller.note, 'notes/b.typ');
    expect(controller.source, 'New note');
  });

  testWidgets('a delayed note read is ignored after disposal', (tester) async {
    final storage = _DelayedStorage();
    await storage.writeText('notes/a.typ', 'Old note');
    final vault = Vault.withStorage(storage);
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final controller = home.workspace;
    controller.vault = vault;
    home.mode = 'library';
    controller.notifyListeners();
    await tester.pump();
    final release = Completer<void>();
    storage.readGate = release.future;
    storage.gatedPath = 'notes/a.typ';
    final page = tester.widget<LibraryView>(find.byType(LibraryView));
    page.onOpenPath('notes/a.typ');
    await tester.pump();
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    release.complete();
    await tester.pump();
    expect(find.byType(SizedBox), findsOneWidget);
  });

  testWidgets('a delayed Today path cannot overwrite a later note selection', (
    tester,
  ) async {
    final storage = _DelayedStorage();
    await storage.writeText('notes/b.typ', 'New note');
    final vault = Vault.withStorage(storage);
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final controller = home.workspace;
    controller.vault = vault;
    controller.replaceNote('notes/current.typ', 'Current note');
    home.mode = 'library';
    controller.notifyListeners();
    await tester.pump();

    // Today now switches the shell at once, so the Library callback is
    // captured first: a stale in-flight open from that view must still lose.
    final page = tester.widget<LibraryView>(find.byType(LibraryView));
    final releaseTodayPath = Completer<void>();
    storage.existsGate = releaseTodayPath.future;
    storage.gateNextExists = true;
    await tester.tap(
      find.byWidgetPredicate(
        (widget) =>
            widget is NavigationDestination && widget.label == 'Journal',
      ),
    );
    await tester.pump();
    page.onOpenPath('notes/b.typ');
    await tester.pump();
    expect(controller.note, 'notes/b.typ');
    expect(controller.source, 'New note');

    releaseTodayPath.complete();
    await tester.pump();
    expect(controller.note, 'notes/b.typ');
    expect(controller.source, 'New note');
  });

  testWidgets('inserted images reach the preview compiler file map', (
    tester,
  ) async {
    final storage = _DelayedStorage();
    await storage.writeBytes('assets/pic.png', [1, 2, 3]);
    final vault = Vault.withStorage(storage);
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final controller = home.workspace;
    controller.vault = vault;
    controller.replaceNote('notes/current.typ', '');
    home.sourceController.text = '';
    await tester.pump();
    final editor = tester.widget<AnthorumRichEditor>(
      find.byType(AnthorumRichEditor),
    );
    editor.controller.loadSource('');
    editor.controller.applyMagic(
      const MagicRequest(
        action: MagicAction.attachment,
        value: '/assets/pic.png',
        kind: 'image',
      ),
    );
    await tester.pump();
    home.mode = 'preview';
    controller.notifyListeners();
    await tester.pump();
    var viewer = tester.widget<TypstDocumentViewer>(
      find.byType(TypstDocumentViewer),
    );
    expect(viewer.files!['assets/pic.png'], [1, 2, 3]);

    home.mode = 'source';
    controller.notifyListeners();
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'No image reference');
    await tester.pump();
    home.mode = 'preview';
    controller.notifyListeners();
    await tester.pump();
    viewer = tester.widget<TypstDocumentViewer>(
      find.byType(TypstDocumentViewer),
    );
    expect(viewer.files!.containsKey('assets/pic.png'), isFalse);
  });

  testWidgets('old note assets cannot repopulate a newer note preview', (
    tester,
  ) async {
    final storage = _DelayedStorage();
    await storage.writeText('notes/a.typ', '#image("/assets/old.png")');
    await storage.writeText('notes/b.typ', 'New note');
    await storage.writeBytes('assets/old.png', [4, 5, 6]);
    final vault = Vault.withStorage(storage);
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final controller = home.workspace;
    controller.vault = vault;
    controller.replaceNote('notes/current.typ', 'Current note');
    home.mode = 'library';
    controller.notifyListeners();
    await tester.pump();
    final releaseAsset = Completer<void>();
    storage.readGate = releaseAsset.future;
    storage.gatedPath = 'assets/old.png';
    final page = tester.widget<LibraryView>(find.byType(LibraryView));
    page.onOpenPath('notes/a.typ');
    await tester.pump();
    page.onOpenPath('notes/b.typ');
    await tester.pump();
    home.mode = 'preview';
    controller.notifyListeners();
    await tester.pump();
    var viewer = tester.widget<TypstDocumentViewer>(
      find.byType(TypstDocumentViewer),
    );
    expect(viewer.files!.containsKey('assets/old.png'), isFalse);
    releaseAsset.complete();
    await tester.pump();
    viewer = tester.widget<TypstDocumentViewer>(
      find.byType(TypstDocumentViewer),
    );
    expect(viewer.files!.containsKey('assets/old.png'), isFalse);
  });

  testWidgets('share PDF waits for the current asset load', (tester) async {
    final storage = _DelayedStorage();
    await storage.writeBytes('assets/pic.png', [1, 2, 3]);
    final vault = Vault.withStorage(storage);
    final releaseAsset = Completer<void>();
    storage.readGate = releaseAsset.future;
    storage.gatedPath = 'assets/pic.png';
    String? compiledSource;
    String? compiledPaper;
    Map<String, Uint8List>? compiledFiles;
    String? sharedName;
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          onCompilePdf:
              ({required source, required files, String paper = 'a4'}) async {
                compiledSource = source;
                compiledPaper = paper;
                compiledFiles = files;
                return Uint8List.fromList([1, 2, 3]);
              },
          onSharePdf: (name, _) async => sharedName = name,
        ),
      ),
    );
    await tester.pump();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.vaultRegistry = VaultRegistry(
      File('/unused/vaults.json'),
      [],
      '',
      pdfPaper: 'us-letter',
    );
    final controller = home.workspace;
    const source = '#image("/assets/pic.png")';
    controller.vault = vault;
    controller.replaceNote('notes/current.typ', source);
    home.sourceController.text = source;
    controller.notifyListeners();
    await tester.pump();
    storage.readGate = releaseAsset.future;
    storage.gatedPath = 'assets/pic.png';

    unawaited(home.sharePdfForTesting());
    await tester.pump();
    await tester.pump();
    expect(compiledSource, isNull);
    expect(sharedName, isNull);
    releaseAsset.complete();
    await tester.pump();
    await tester.pump();
    expect(compiledSource, source);
    expect(compiledPaper, 'us-letter');
    expect(compiledFiles!['assets/pic.png'], [1, 2, 3]);
    expect(sharedName, 'current');
  });

  testWidgets('share PDF reports a missing asset without sharing', (
    tester,
  ) async {
    var compileCalls = 0;
    var shareCalls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          onCompilePdf:
              ({required source, required files, String paper = 'a4'}) async {
                compileCalls++;
                // The compiler's own message; the native engine is not loaded
                // in widget tests, so the real one would report that instead.
                throw Exception(
                  'file not found (searched at /assets/missing.png)',
                );
              },
          onSharePdf: (_, _) async => shareCalls++,
        ),
      ),
    );
    await tester.pump();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final controller = home.workspace;
    const source = '#image("/assets/missing.png")';
    controller.vault = Vault.withStorage(_FailingStorage());
    controller.replaceNote('notes/missing.typ', source);
    home.sourceController.text = source;
    controller.notifyListeners();
    await tester.pump();
    unawaited(home.sharePdfForTesting());
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(compileCalls, 1);
    expect(shareCalls, 0);
    expect(find.text('Explain Typst error'), findsOneWidget);
  });

  testWidgets('a picture the vault lacks gets a stand-in for the compiler', (
    tester,
  ) async {
    final storage = _DelayedStorage();
    await storage.writeBytes('notes/here.png', [1, 2, 3]);
    await storage.createDirectory('assets/unreadable.png');
    Map<String, Uint8List>? compiledFiles;
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          onCompilePdf:
              ({required source, required files, String paper = 'a4'}) async {
                compiledFiles = files;
                return Uint8List.fromList([1, 2, 3]);
              },
          onSharePdf: (_, _) async {},
        ),
      ),
    );
    await tester.pump();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final controller = home.workspace;
    const source =
        '#image("/assets/gone.png")\n#image("gone.jpg")\n'
        '#image("here.png")\n#image("/assets/unreadable.png")';
    controller.vault = Vault.withStorage(storage);
    controller.replaceNote('notes/current.typ', source);
    home.sourceController.text = source;
    controller.notifyListeners();
    await tester.pump();

    Future<void> share() async {
      unawaited(home.sharePdfForTesting());
      for (var i = 0; i < 3; i++) {
        await tester.pump();
      }
    }

    await share();
    expect(compiledFiles!['assets/gone.png'], isNotEmpty);
    expect(compiledFiles!['gone.jpg'], isNotEmpty);
    expect(compiledFiles!.containsKey('here.png'), isFalse);
    expect(compiledFiles!.containsKey('assets/unreadable.png'), isFalse);

    // The picture arrives later: the page takes it in place of the stand-in.
    await storage.writeBytes('assets/gone.png', [7, 8, 9]);
    await share();
    expect(compiledFiles!['assets/gone.png'], [7, 8, 9]);
  });

  testWidgets(
    'share PDF says the Typst engine is missing, without Typst help',
    (tester) async {
      var compileCalls = 0;
      var shareCalls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            onCompilePdf:
                ({required source, required files, String paper = 'a4'}) async {
                  compileCalls++;
                  // persona roles 2026-12-16: the P30 build had no engine
                  throw ArgumentError(
                    "Failed to load dynamic library 'libtypst_flutter.so': "
                    'dlopen failed',
                  );
                },
            onSharePdf: (_, _) async => shareCalls++,
          ),
        ),
      );
      await tester.pump();
      final dynamic home = tester.state(find.byType(HomeScreen));
      final controller = home.workspace;
      const source = '#image("/assets/missing.png")';
      controller.vault = Vault.withStorage(_FailingStorage());
      controller.replaceNote('notes/missing.typ', source);
      home.sourceController.text = source;
      controller.notifyListeners();
      await tester.pump();
      unawaited(home.sharePdfForTesting());
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(compileCalls, 1);
      expect(shareCalls, 0);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Explain Typst error'), findsNothing);
      expect(find.textContaining('missing its Typst engine'), findsOneWidget);
    },
  );

  testWidgets('share PDF drops a stale export after note switch', (
    tester,
  ) async {
    final compileGate = Completer<void>();
    var shareCalls = 0;
    String? compiledSource;
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          onCompilePdf:
              ({required source, required files, String paper = 'a4'}) async {
                compiledSource = source;
                await compileGate.future;
                return Uint8List.fromList([4, 5, 6]);
              },
          onSharePdf: (_, _) async => shareCalls++,
        ),
      ),
    );
    await tester.pump();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final controller = home.workspace;
    const sourceA = 'A';
    const sourceB = 'B';
    controller.vault = Vault.withStorage(_FailingStorage());
    controller.replaceNote('notes/a.typ', sourceA);
    home.sourceController.text = sourceA;
    controller.notifyListeners();
    await tester.pump();
    unawaited(home.sharePdfForTesting());
    await tester.pump();
    expect(compiledSource, sourceA);
    controller.replaceNote('notes/b.typ', sourceB);
    home.sourceController.text = sourceB;
    controller.notifyListeners();
    compileGate.complete();
    await tester.pump();
    await tester.pump();
    expect(shareCalls, 0);
  });

  for (final cold in [false, true]) {
    testWidgets('Search opens during a gated rebuild; cold=$cold', (
      tester,
    ) async {
      final storage = _GatedScanStorage();
      final vault = Vault.withStorage(storage);
      await storage.writeText('notes/current.typ', '= Existing result');
      await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
      await tester.pumpAndSettle();
      final dynamic home = tester.state(find.byType(HomeScreen));
      final dynamic controller = home.workspace;
      controller.vault = vault;
      controller.replaceNote('notes/current.typ', '= Existing result');
      final partial = VaultIndex(
        notesByPath: {
          'notes/current.typ': scanNote(
            'notes/current.typ',
            '= Existing result',
          ),
        },
        backlinksByTarget: {},
      );
      controller.index = cold ? null : partial;
      controller.searchIndex = await PkmsSearchIndex.buildStorage(
        storage,
        partial,
      );
      controller.searchReady = true;
      final release = Completer<void>();
      storage.listGate = release.future;
      storage.gateNextList = true;
      final Future<void> rebuild = controller.rebuildIndex();
      await tester.pump();
      expect(controller.rebuilding, isTrue);
      await tester.tap(mainPlace('Search'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Search pages, tasks, and attachments'), findsOneWidget);
      // The result tile (titled by file name until the rebuild lands).
      expect(
        find.descendant(
          of: find.byType(KnowledgeScreen),
          matching: find.text('current'),
        ),
        findsOneWidget,
      );
      expect(controller.rebuilding, isTrue);
      release.complete();
      await tester.pumpAndSettle();
      await rebuild;
      if (cold) {
        expect(controller.status, 'Index rebuilt');
        expect(controller.validation, isNotNull);
        expect(controller.validation.summary(), contains('warnings=1'));
      }
      expect(
        controller.index.notesByPath.containsKey('notes/current.typ'),
        isTrue,
      );
    });
  }

  testWidgets('new page opens before a gated refresh and deduplicates taps', (
    tester,
  ) async {
    final storage = _GatedScanStorage();
    final vault = Vault.withStorage(storage);
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final controller = home.workspace;
    controller.vault = vault;
    controller.replaceNote('notes/current.typ', 'Current note');
    home.mode = 'library';
    controller.notifyListeners();
    await tester.pump();

    final releaseScan = Completer<void>();
    storage.listGate = releaseScan.future;
    storage.gateNextList = true;
    var page = tester.widget<LibraryView>(find.byType(LibraryView));
    page.onCreateNote('note');
    page.onCreateNote('note');
    await tester.pump();
    expect(find.text('New page'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'Created');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pump();
    expect(controller.note, 'notes/Created.typ');
    expect(controller.source, contains('Created'));
    expect(storage.listCalls, greaterThanOrEqualTo(1));
    releaseScan.complete();
    await tester.pumpAndSettle();
    expect(await storage.exists('notes/Created.typ'), isTrue);
    expect(find.text('New page'), findsNothing);
  });

  testWidgets('new page save failure preserves the original buffer', (
    tester,
  ) async {
    final storage = _FailingStorage();
    await storage.writeText('notes/current.typ', 'Current note');
    final vault = Vault.withStorage(storage);
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final controller = home.workspace;
    controller.vault = vault;
    controller.replaceNote('notes/current.typ', 'Current note');
    home.sourceController.text = 'Unsaved current edit';
    controller.edit('Unsaved current edit');
    home.mode = 'library';
    controller.notifyListeners();
    await tester.pump();
    storage.failWrites = true;
    final page = tester.widget<LibraryView>(find.byType(LibraryView));
    page.onCreateNote('note');
    await tester.pump();
    await tester.enterText(find.byType(TextField).last, 'Should not create');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pump();
    expect(controller.note, 'notes/current.typ');
    expect(controller.source, 'Unsaved current edit');
    expect(controller.dirty, isTrue);
    expect(await storage.exists('notes/Should not create.typ'), isFalse);
    expect(find.text('Retry Save'), findsOneWidget);
  });

  testWidgets('stale new page request cannot create after vault switch', (
    tester,
  ) async {
    final oldStorage = _FailingStorage();
    final newStorage = _FailingStorage();
    await newStorage.writeText('notes/b.typ', 'New vault note');
    final oldVault = Vault.withStorage(oldStorage);
    final newVault = Vault.withStorage(newStorage);
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final controller = home.workspace;
    controller.vault = oldVault;
    controller.replaceNote('notes/current.typ', 'Current note');
    home.mode = 'library';
    controller.notifyListeners();
    await tester.pump();
    final page = tester.widget<LibraryView>(find.byType(LibraryView));
    page.onCreateNote('note');
    await tester.pump();
    expect(find.text('New page'), findsOneWidget);
    controller.vault = newVault;
    page.onOpenPath('notes/b.typ');
    await tester.pump();
    final dialogField = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(dialogField, 'Stale page');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pump();
    expect(await oldStorage.exists('notes/Stale page.typ'), isFalse);
    expect(controller.note, 'notes/b.typ');
    expect(controller.source, 'New vault note');
  });

  testWidgets('new page creation error is visible and retryable', (
    tester,
  ) async {
    final storage = _FailingStorage();
    final vault = Vault.withStorage(storage);
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final controller = home.workspace;
    controller.vault = vault;
    controller.replaceNote('notes/current.typ', 'Current note');
    home.mode = 'library';
    controller.notifyListeners();
    await tester.pump();
    storage.failWrites = true;
    var page = tester.widget<LibraryView>(find.byType(LibraryView));
    page.onCreateNote('note');
    await tester.pump();
    await tester.enterText(find.byType(TextField).last, 'Retry me');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pump();
    expect(find.textContaining('Could not make the page'), findsOneWidget);
    storage.failWrites = false;
    page = tester.widget<LibraryView>(find.byType(LibraryView));
    page.onCreateNote('note');
    await tester.pump();
    await tester.enterText(find.byType(TextField).last, 'Created after retry');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pump();
    expect(controller.note, 'notes/Created after retry.typ');
    await tester.pump(const Duration(seconds: 1));
  });

  // The Library header (W55.M9) shows search and more only, so it has no capture button.
  // From the Journal itself: 'the Journal heading has the capture button' in
  // journal_place_test.dart.
  for (final destination in ['graph', 'normal', 'source', 'split']) {
    testWidgets('clock captures today from $destination', (tester) async {
      final storage = _FailingStorage();
      final vault = Vault.withStorage(storage);
      await tester.runAsync(() => vault.ensureCreated());
      await storage.writeText('notes/other.typ', 'Other note');
      await tester.pumpWidget(
        const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
      );
      await tester.pumpAndSettle();
      final dynamic home = tester.state(find.byType(HomeScreen));
      home.workspace.vault = vault;
      home.workspace.replaceNote('notes/other.typ', 'Other note');
      home.sourceController.text = 'Other note';
      home.richController.loadSource('Other note');
      home.mode = destination;
      home.primaryDestination = 2;
      home.workspace.notifyListeners();
      await tester.pump();
      expect(find.byTooltip('Add a line with the time'), findsOneWidget);
      await tester.tap(find.byTooltip('Add a line with the time'));
      await tester.pump();
      await tester.pump();
      expect(home.workspace.note, await vault.todayNote(DateTime.now()));
      expect(home.richController.text, matches(r'• \d{2}:\d{2} \n$'));
      // Caret ends the new item (before the trailing newline).
      expect(
        home.richController.selection.baseOffset,
        home.richController.text.length - 1,
      );
      expect(home.primaryDestination, 0);
      expect(home.mode, 'normal');
      final field = tester.widget<TextField>(
        find.byKey(const Key('rich-journal-editor')),
      );
      expect(field.focusNode!.hasFocus, isTrue);
      expect(await storage.readText('notes/other.typ'), 'Other note');
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('a line with a deadline in words offers Make task (N-003)', (
    tester,
  ) async {
    final storage = _FailingStorage();
    final vault = Vault.withStorage(storage);
    await tester.runAsync(() => vault.ensureCreated());
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = vault;
    home.workspace.notifyListeners();
    await tester.pump();
    await tester.tap(find.byTooltip('Add a line with the time'));
    await tester.pump();
    await tester.pump();
    final editor = find.byKey(const Key('rich-journal-editor'));
    final String text = home.richController.text;
    await tester.enterText(
      editor,
      '${text.substring(0, text.length - 1)}Essay on Bauhaus due tomorrow\n',
    );
    await tester.pump(const Duration(milliseconds: 1300));
    await tester.pump();
    expect(find.text('Make task'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500)); // snack slides in
    await tester.tap(find.text('Make task'));
    // The task ID comes from the vault (real I/O).
    await settleUntil(
      tester,
      () => '${home.richController.document.toSource()}'.contains(
        '#anthorum.task(',
      ),
    );
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    final day =
        '${tomorrow.year}-${tomorrow.month.toString().padLeft(2, '0')}-'
        '${tomorrow.day.toString().padLeft(2, '0')}';
    final String source = home.richController.document.toSource();
    expect(source, contains('#anthorum.task('));
    expect(source, contains('text: "Essay on Bauhaus"'));
    expect(source, contains('due: "$day"'));
    expect(source, isNot(contains('due tomorrow')));
    await tester.pumpWidget(const SizedBox());
  });

  for (final choice in ['Save as article', 'Add link to today']) {
    testWidgets('Android share sheet: $choice', (tester) async {
      const channel = MethodChannel('org.anthorum.app/share');
      var pending = true;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        expect(call.method, 'getPendingShare');
        if (!pending) return null;
        pending = false;
        return {'text': 'https://example.org/shared', 'title': 'Shared title'};
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      final storage = _FailingStorage();
      final vault = Vault.withStorage(storage);
      await tester.runAsync(() => vault.ensureCreated());
      await tester.pumpWidget(
        const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
      );
      await tester.pumpAndSettle();
      final dynamic home = tester.state(find.byType(HomeScreen));
      home.workspace.vault = vault;
      // Articles belong to the Research extension (CX.3).
      home.workspace.enabledExtensions.value = {'research'};
      home.workspace.index = VaultIndex(notesByPath: {}, backlinksByTarget: {});
      home.workspace.notifyListeners();
      await tester.pump();
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('shareAvailable'),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(find.text('Save as article'), findsOneWidget);
      expect(find.text('Add link to today'), findsOneWidget);
      await tester.tap(find.text(choice));
      await tester.pumpAndSettle();
      if (choice == 'Save as article') {
        final job = SharedArticle.parse('https://example.org/shared')!;
        final data = jsonDecode(await storage.readText(job.path));
        expect(data['status'], 'queued');
        expect(data['title'], 'Shared title');
        expect(vault.isPendingSyncWrite(job.path), isTrue);
        home.mode = 'library';
        home.workspace.notifyListeners();
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('kind-menu')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('library-kind-Articles')));
        await tester.pumpAndSettle();
        expect(find.text('Shared title'), findsOneWidget);
        expect(
          find.text('Queued · https://example.org/shared'),
          findsOneWidget,
        );
      } else {
        expect(home.workspace.note, await vault.todayNote(DateTime.now()));
        expect(
          home.richController.text,
          contains('https://example.org/shared'),
        );
        expect(
          home.richController.selection.baseOffset,
          home.richController.text.length,
        );
      }
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final keyboardOpen in [false, true]) {
    for (final headerless in [false, true]) {
      testWidgets(
        'timestamp reveals caret with keyboard ${keyboardOpen ? "open" : "closed"}, ${headerless ? "headerless" : "daily template"}',
        (tester) async {
          tester.view.physicalSize = const Size(400, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetViewInsets);
          final storage = _FailingStorage();
          final vault = Vault.withStorage(storage);
          final path = await vault.todayNote(DateTime.now());
          final template = await vault.readText(path);
          final source =
              '${headerless ? '' : template}\n\n${List.generate(80, (i) => 'Line $i').join('\n\n')}\n\n== Reading\n\n${List.generate(30, (i) => 'Book $i').join('\n\n')}';
          await storage.writeText(path, source);
          await tester.pumpWidget(
            const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
          );
          await tester.pumpAndSettle();
          final dynamic home = tester.state(find.byType(HomeScreen));
          home.workspace.vault = vault;
          home.workspace.replaceNote(path, source);
          home.sourceController.text = source;
          home.richController.loadSource(source);
          home.workspace.notifyListeners();
          await tester.pump(const Duration(milliseconds: 300));
          if (keyboardOpen) {
            await tester.tap(find.byKey(const Key('rich-journal-editor')));
            tester.view.viewInsets = const FakeViewPadding(bottom: 300);
            await tester.pump(const Duration(milliseconds: 300));
          }
          await tester.tap(find.byTooltip('Add a line with the time'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          await tester.pump(const Duration(milliseconds: 500));
          final editable = tester
              .state<EditableTextState>(find.byType(EditableText))
              .renderEditable;
          final caret = editable.getLocalRectForCaret(
            home.richController.selection.extent,
          );
          expect(
            home.richController.selection.baseOffset,
            home.richController.text.indexOf('•') + 8,
          );
          expect(caret.top, greaterThanOrEqualTo(0));
          expect(caret.bottom, lessThanOrEqualTo(editable.size.height));
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }

  testWidgets('timestamp capture retains the invisible daily template', (
    tester,
  ) async {
    final storage = _FailingStorage();
    final vault = Vault.withStorage(storage);
    final path = await vault.todayNote(DateTime.now());
    final template = await vault.readText(path);
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = vault;
    home.workspace.replaceNote(path, template);
    await tester.pump();
    await tester.tap(find.byTooltip('Add a line with the time'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final saved = await storage.readText(path);
    expect(saved, startsWith(template.trimRight()));
    // A real list item, never an escaped literal dash.
    expect(saved, matches(r'\n- \d{2}:\d{2} '));
    expect(saved, isNot(contains(r'\-')));
    expect(vault.isPendingSyncWrite(path), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('broken markup stays visible with an Open Source action', (
    tester,
  ) async {
    final storage = _FailingStorage();
    await storage.writeText('notes/a.typ', 'A');
    await storage.writeText('notes/broken.typ', '#emph[unfinished');
    final (_, home) = await _mountTaskTimers(tester, existing: storage);
    home.mode = 'normal';
    home.primaryDestination = 0;
    home.workspace.replaceNote('notes/broken.typ', '#emph[unfinished');
    home.sourceController.text = '#emph[unfinished';
    home.richController.loadSource('#emph[unfinished');
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('markup-error')), findsOneWidget);
    expect(find.text('This page has broken markup on line 1.'), findsOneWidget);
    await tester.tap(find.text('Open Source'));
    await tester.pumpAndSettle();
    expect(home.mode, 'source');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('day capture appends to the unsaved daily buffer', (
    tester,
  ) async {
    final storage = _FailingStorage();
    final vault = Vault.withStorage(storage);
    final path = await vault.todayNote(DateTime.now());
    final original = await vault.readText(path);
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final workspace = home.workspace;
    workspace.vault = vault;
    workspace.replaceNote(path, original);
    home.sourceController.text = original;
    home.richController.loadSource(original);
    workspace.notifyListeners();
    await tester.pump();
    final rich = find.byKey(const Key('rich-journal-editor'));
    await tester.enterText(rich, 'Unsaved daily text');
    await tester.tap(find.byTooltip('Add a line with the time'));
    await tester.pump();
    await tester.pump();
    expect(
      home.richController.text,
      matches(r'^Unsaved daily text\n\n• \d{2}:\d{2} \n$'),
    );
    expect(
      home.richController.selection.baseOffset,
      home.richController.text.length - 1,
    );
    expect(workspace.source, contains('Unsaved daily text'));
    await tester.pump(const Duration(seconds: 1));
    expect(await storage.readText(path), contains('Unsaved daily text'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'entity page adds and removes parent ids without changing the body',
    (tester) async {
      final storage = _FailingStorage();
      await tester.runAsync(() => Vault.withStorage(storage).ensureCreated());
      const body = '\n\n= Keep this\nBody with #emph[markup].\n';
      const source =
          '#import "/_system/tylog.typ" as tylog\n'
          '#show: tylog.note.with(id: "ada", title: "Ada", kind: "person", '
          'properties: (custom: (1, 2), part_of: ("lab",)))$body';
      await storage.writeText('notes/a.typ', source);
      await storage.writeText(
        'notes/lab.typ',
        '#show: tylog.note.with(id: "lab", title: "Lab", kind: "organization")',
      );
      await storage.writeText(
        'notes/uni.typ',
        '#show: tylog.note.with(id: "uni", title: "University", kind: "place")',
      );
      final (_, home) = await _mountTaskTimers(tester, existing: storage);
      home.mode = 'normal';
      home.primaryDestination = 0;
      home.workspace.notifyListeners();
      await tester.pumpAndSettle();
      expect(
        (home.workspace.index as VaultIndex).notes.map((note) => note.title),
        contains('University'),
      );
      await tester.tap(find.byTooltip('Add parent'));
      await tester.pumpAndSettle();
      expect(find.text('New person or place'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('University'),
        100,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.text('University').last);
      await tester.pumpAndSettle();
      final added = home.sourceController.text as String;
      expect(
        added,
        source.replaceFirst(
          'part_of: ("lab",)',
          '"part_of": ("[[lab|Lab]]", "[[uni|University]]",)',
        ),
      );
      await tester.longPress(find.text('Lab'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove from Part of'));
      await tester.pumpAndSettle();
      expect(
        home.sourceController.text,
        source.replaceFirst(
          'part_of: ("lab",)',
          '"part_of": ("[[uni|University]]",)',
        ),
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('entity editor occupies at least half a short window', (
    tester,
  ) async {
    final storage = _FailingStorage();
    await storage.writeText(
      'notes/a.typ',
      '#show: tylog.note.with(id: "ada", title: "Ada", kind: "person")\n\nBody',
    );
    final (_, home) = await _mountTaskTimers(tester, existing: storage);
    await tester.binding.setSurfaceSize(const Size(800, 632));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    home.mode = 'normal';
    home.primaryDestination = 0;
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    final editor = find.byKey(const Key('rich-journal-editor'));
    // W67.B-27 added a one-line "Mark public" hint (13 dp) under the header.
    expect(tester.getSize(editor).height, greaterThanOrEqualTo(300));
    final editorRect = tester.getRect(editor);
    await tester.tap(find.text('Contains · 0'));
    await tester.pumpAndSettle();
    expect(tester.getRect(editor), editorRect);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('entity page text keeps the screen; references open from Mentioned', (
    tester,
  ) async {
    final storage = _FailingStorage();
    await storage.writeText(
      'notes/a.typ',
      '#show: tylog.note.with(id: "ada", title: "Ada", kind: "person", aliases: ("A",), properties: (email: "a@x.pt", role: "prof",))\n\nBody',
    );
    for (var i = 0; i < 12; i++) {
      await storage.writeText(
        'notes/r$i.typ',
        '#import "/_system/tylog.typ" as tylog\n#show: tylog.note.with(id: "r$i", title: "Ref $i")\n\nmet #tylog.ref-note("ada")[Ada] today, a long line of text $i\n',
      );
    }
    final (_, home) = await _mountTaskTimers(tester, existing: storage);
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    home.mode = 'normal';
    home.primaryDestination = 0;
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    // Entity page (EP.1-EP.5): title and kind in the app bar, no fixed
    // references panel; the Mentioned chip opens them in a sheet, so the
    // page text keeps most of the screen.
    expect(find.byKey(const Key('entity-app-bar-title')), findsOneWidget);
    expect(find.textContaining('Linked references'), findsNothing);
    final editor = find.byKey(const Key('rich-journal-editor'));
    expect(tester.getSize(editor).height, greaterThanOrEqualTo(780 * 0.55));
    // The chip row scrolls sideways on one line.
    await tester.ensureVisible(find.byKey(const Key('mentioned-in-count')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('mentioned-in-count')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AppSheet),
        matching: find.textContaining('Linked references'),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Magic menu exposes the complete command set', (tester) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pumpAndSettle();
    await _openEditorVault(tester);

    await tester.tap(find.byKey(const Key('rich-journal-editor')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add to page'));
    await tester.pumpAndSettle();

    final menu = find.byType(AddToNoteSheet);
    expect(menu, findsOneWidget);
    expect(find.text('Add to page'), findsOneWidget);
    expect(find.text('Insert'), findsOneWidget);
    for (final label in const [
      'Insert',
      'Page link',
      'Mention',
      'Tag',
      'Date',
      'Time',
      'Citation',
      'Attachment',
      'Audio',
      'Equation',
      'Text style',
      'Bold',
      'Italic',
      'Underline',
      'Strikethrough',
      'Highlight',
      'Monospace',
      'Structure',
      'Task',
      'Part of…',
      'Heading',
      'Table',
      'Report',
    ]) {
      final item = find.descendant(of: menu, matching: find.text(label));
      await tester.scrollUntilVisible(
        item,
        100,
        scrollable: find
            .descendant(
              of: menu,
              // The tile grids inside do not scroll by themselves.
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(item, findsOneWidget);
      expect(item.hitTestable(), findsOneWidget);
    }
    expect(find.text('H1'), findsWidgets);
  });

  testWidgets('Magic Table validates size and leaves the editor writable', (
    tester,
  ) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pumpAndSettle();
    await _openEditorVault(tester);
    final editor = find.byKey(const Key('rich-journal-editor'));
    await tester.tap(editor);
    await tester.pump();

    await openMagicAction(tester, 'Table');
    expect(find.text('Table size'), findsOneWidget);
    final fields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(fields.at(0)).controller!.text, '2');
    expect(tester.widget<TextField>(fields.at(1)).controller!.text, '2');

    await tester.enterText(fields.at(0), '0');
    await tester.tap(find.widgetWithText(FilledButton, 'Insert'));
    await tester.pump();
    expect(find.text('Use 1–10'), findsOneWidget);

    await tester.enterText(fields.at(0), '3');
    await tester.enterText(fields.at(1), '4');
    await tester.tap(find.widgetWithText(FilledButton, 'Insert'));
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(editor);
    expect(field.controller!.text, contains('￼'));
    expect(field.focusNode!.hasFocus, isTrue);

    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: '${field.controller!.text}x',
        selection: TextSelection.collapsed(
          offset: field.controller!.text.length + 1,
        ),
      ),
    );
    await tester.pump();
    expect(field.controller!.text, endsWith('x'));
  });

  testWidgets('Magic Equation prompts and Cancel restores focus', (
    tester,
  ) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pumpAndSettle();
    await _openEditorVault(tester);
    final editor = find.byKey(const Key('rich-journal-editor'));
    await tester.tap(editor);
    await tester.pump();

    await openMagicAction(tester, 'Equation');
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(editor).focusNode!.hasFocus, isTrue);

    await openMagicAction(tester, 'Equation');
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'x + y',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(editor).controller!.text, contains('￼'));
    expect(tester.widget<TextField>(editor).focusNode!.hasFocus, isTrue);
  });

  testWidgets('source Magic Cancel restores source focus', (tester) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pumpAndSettle();
    await _openEditorVault(tester);
    await openSource(tester);
    await tester.pumpAndSettle();
    final editor = find.byType(TextField);
    await tester.tap(editor);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Add to page'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();

    expect(tester.widget<TextField>(editor).focusNode!.hasFocus, isTrue);
  });

  testWidgets('TyLog fits a phone-width screen', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const AnthorumApp());
    await tester.pump();

    expect(tester.takeException(), isNull);
  });

  testWidgets('knowledge screen exposes all PKMS work areas', (tester) async {
    await tester.pumpWidget(MaterialApp(home: _knowledgeScreen()));

    expect(find.text('Search pages, tasks, and attachments'), findsOneWidget);
    // Problems opens from More now; Search has no section menu.
    expect(find.byTooltip('Knowledge sections'), findsNothing);
    await tester.tap(find.byKey(const Key('kind-menu')));
    await tester.pumpAndSettle();
    for (final shelf in ['All', 'Pages', 'Articles', 'Screenshots', 'Tasks']) {
      expect(find.byKey(ValueKey('search-kind-$shelf')), findsOneWidget);
    }
  });

  testWidgets('knowledge search fits a phone-width screen', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(home: _knowledgeScreen()));

    // One kind menu, starting on All.
    expect(find.byKey(const Key('kind-menu')), findsOneWidget);
    expect(find.text('Search pages, tasks, and attachments'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('knowledge screen can open directly on Problems', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: _knowledgeScreen(initialView: KnowledgeView.problems)),
    );

    expect(find.text('No vault problems'), findsOneWidget);
    expect(find.text('Search pages, tasks, and attachments'), findsNothing);
  });

  testWidgets('a problem of the whole vault offers no page to open', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: _knowledgeScreen(
          initialView: KnowledgeView.problems,
          problems: const [
            PkmsProblem(
              code: 'typst-engine-unavailable',
              severity: PkmsSeverity.error,
              subject: '_system',
              message: 'Typst did not start.',
            ),
          ],
        ),
      ),
    );

    expect(find.textContaining('_system'), findsNothing);
    final row = find.widgetWithText(ListTile, 'Typst did not start.');
    expect(tester.widget<ListTile>(row).onTap, isNull);
  });

  testWidgets('knowledge problems show details and open the affected note', (
    tester,
  ) async {
    String? opened;
    const conflict = PkmsProblem(
      code: 'sync-conflict',
      severity: PkmsSeverity.error,
      subject: 'daily/2026/07/today.typ.remote-conflict-1',
      message: 'Both copies changed.',
      detail: 'Raw compiler output',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: _knowledgeScreen(
          initialView: KnowledgeView.problems,
          problems: const [conflict],
          onOpenNote: (path) => opened = path,
        ),
      ),
    );
    expect(find.text('Both copies changed.'), findsOneWidget);
    expect(find.text('Raw compiler output'), findsNothing);
    await tester.tap(find.text('Technical details'));
    await tester.pumpAndSettle();
    expect(find.text('Raw compiler output'), findsOneWidget);
    final icon = tester.widget<Icon>(find.byIcon(Icons.error_outline));
    expect(
      icon.color,
      Theme.of(tester.element(find.byType(KnowledgeScreen))).colorScheme.error,
    );

    await tester.tap(find.widgetWithText(ListTile, 'Both copies changed.'));
    await tester.pumpAndSettle();
    expect(opened, conflict.subject);
  });

  testWidgets('knowledge problems groups a large same-code flood', (
    tester,
  ) async {
    final flood = [
      for (var i = 0; i < 8; i++)
        PkmsProblem(
          code: 'metadata-fallback',
          severity: PkmsSeverity.warning,
          subject: 'notes/note-$i.typ',
          message: 'Typst metadata was unavailable; using legacy parsing.',
        ),
    ];
    const smallGroup = [
      PkmsProblem(
        code: 'metadata-query-failed',
        severity: PkmsSeverity.warning,
        subject: 'notes/broken-a.typ',
        message: "A page's formatting couldn't be read.",
        detail: 'Typst metadata query failed: boom',
      ),
      PkmsProblem(
        code: 'metadata-query-failed',
        severity: PkmsSeverity.warning,
        subject: 'notes/broken-b.typ',
        message: "A page's formatting couldn't be read.",
        detail: 'Typst metadata query failed: boom',
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: _knowledgeScreen(
          initialView: KnowledgeView.problems,
          problems: [...flood, ...smallGroup],
        ),
      ),
    );

    // Collapsed: one summary tile for the 8-strong flood; the 2-item group
    // still renders its rows directly, same as before grouping existed.
    expect(
      find.text('Typst metadata was unavailable; using legacy parsing.'),
      findsOneWidget,
    );
    expect(find.textContaining('8 pages · notes/note-0.typ'), findsOneWidget);
    expect(find.text('notes/broken-a.typ'), findsOneWidget);
    expect(find.text('notes/broken-b.typ'), findsOneWidget);
    expect(find.text('notes/note-0.typ'), findsNothing);

    await tester.tap(find.textContaining('8 pages · notes/note-0.typ'));
    await tester.pumpAndSettle();

    expect(find.text('notes/note-0.typ'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('notes/note-7.typ'),
      100,
      scrollable: find.byType(Scrollable),
    );
    expect(find.text('notes/note-7.typ'), findsOneWidget);
  });

  testWidgets('problems show a Fix button only for fixable codes', (
    tester,
  ) async {
    final fixed = <List<PkmsProblem>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: _knowledgeScreen(
          initialView: KnowledgeView.problems,
          problems: const [
            PkmsProblem(
              code: 'metadata-fallback',
              severity: PkmsSeverity.warning,
              subject: 'notes/legacy.typ',
              message: 'Typst metadata was unavailable; using legacy parsing.',
            ),
            PkmsProblem(
              code: 'unverified-note-metadata',
              severity: PkmsSeverity.info,
              subject: 'notes/fallback.typ',
              message: 'Typst metadata was read by the safe fallback scanner.',
            ),
          ],
          onFixProblems: (list) async {
            fixed.add(list);
            return const []; // pretend everything got resolved
          },
        ),
      ),
    );

    // Fixable code gets a Convert button; the info-only one does not.
    expect(find.widgetWithText(TextButton, 'Convert'), findsOneWidget);
    expect(find.byType(TextButton), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, 'Convert'));
    await tester.pumpAndSettle();

    expect(fixed, hasLength(1));
    expect(fixed.single.single.subject, 'notes/legacy.typ');
    // The list redrew from the callback's result (empty → "No vault problems").
    expect(find.text('No vault problems'), findsOneWidget);
  });

  testWidgets('an ambiguous link offers Pick for that one row (GF.6)', (
    tester,
  ) async {
    final fixed = <List<PkmsProblem>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: _knowledgeScreen(
          initialView: KnowledgeView.problems,
          problems: const [
            PkmsProblem(
              code: 'ambiguous-link',
              severity: PkmsSeverity.warning,
              subject: 'notes/day.typ',
              message: 'ambiguous link: Lab',
            ),
          ],
          onFixProblems: (list) async {
            fixed.add(list);
            return null;
          },
        ),
      ),
    );
    await tester.tap(find.widgetWithText(TextButton, 'Pick'));
    await tester.pumpAndSettle();
    expect(fixed.single.single.message, 'ambiguous link: Lab');
  });

  testWidgets(
    'KnowledgeScreen shows saved searches and invokes callback with status',
    (tester) async {
      final invokedQueries = <(String query, String? tag, String? status)>[];
      final searches = [
        SavedSearch(name: 'To-do', query: '', status: 'todo'),
        SavedSearch(name: 'Tagged', query: 'flutter', tag: 'dart'),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: _knowledgeScreen(
              savedSearches: searches,
              search: (query, tag, status) async {
                invokedQueries.add((query, tag, status));
                return const [];
              },
            ),
          ),
        ),
      );

      // Verify both saved search chips are rendered
      expect(find.text('To-do'), findsOneWidget);
      expect(find.text('Tagged'), findsOneWidget);

      // Tap the "To-do" preset
      await tester.tap(find.text('To-do'));
      await tester.pumpAndSettle();

      // Verify the search was invoked with the preset's status and empty query
      expect(invokedQueries.last, ('', null, 'todo'));

      // Tap the "Tagged" preset
      await tester.tap(find.text('Tagged'));
      await tester.pumpAndSettle();

      // Verify the search was invoked with the preset's query and tag
      expect(invokedQueries.last, ('flutter', 'dart', null));
    },
  );

  testWidgets('KnowledgeScreen refreshes when search becomes ready', (
    tester,
  ) async {
    final state = _SearchStateProbe();
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: _knowledgeScreen(
            searchState: state,
            searchReady: () => state.ready,
            searchRevision: () => state.revision,
            search: (_, _, _) async {
              calls++;
              return const [
                PkmsSearchResult(
                  id: 'ready',
                  path: 'notes/ready.typ',
                  title: 'Ready result',
                  kind: 'note',
                  tags: [],
                  score: 1,
                ),
              ];
            },
          ),
        ),
      ),
    );
    expect(find.text('Indexing search…'), findsOneWidget);
    expect(calls, 0);
    state.publish(ready: true, revision: 1);
    await tester.pump();
    await tester.pump();
    expect(find.text('Ready result'), findsOneWidget);
    expect(calls, 1);
  });

  testWidgets('KnowledgeScreen distinguishes an empty search result', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: _knowledgeScreen(search: (_, _, _) async => const []),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('No matches'), findsOneWidget);
    expect(find.text('Indexing search…'), findsNothing);
  });

  testWidgets('KnowledgeScreen opens a retrieved note', (tester) async {
    String? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: _knowledgeScreen(
            search: (_, _, _) async => const [
              PkmsSearchResult(
                id: 'paper',
                path: 'articles/paper.typ',
                title: 'Paper',
                kind: 'article',
                tags: ['research'],
                score: 1,
              ),
            ],
            onOpenNote: (path) => opened = path,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Paper'), findsOneWidget);
    await tester.tap(find.text('Paper'));
    await tester.pumpAndSettle();
    expect(opened, 'articles/paper.typ');
  });

  testWidgets('KnowledgeScreen applies optional hybrid result ordering', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: _knowledgeScreen(
            search: (_, _, _) async => const [
              PkmsSearchResult(
                id: 'a',
                path: 'notes/a.typ',
                title: 'A',
                kind: 'note',
                tags: [],
                score: 1,
              ),
              PkmsSearchResult(
                id: 'b',
                path: 'notes/b.typ',
                title: 'B',
                kind: 'note',
                tags: [],
                score: 1,
              ),
            ],
            initialQuery: 'hybrid',
            vectorSearch: (_) async => const [VectorHit(id: 'b', score: 0.9)],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final titles = tester
        .widgetList<Text>(find.byType(Text))
        .map((text) => text.data)
        .whereType<String>()
        .toList();
    expect(titles.indexOf('B'), lessThan(titles.indexOf('A')));
  });

  testWidgets('KnowledgeScreen drops delayed results from an older query', (
    tester,
  ) async {
    final oldResult = Completer<List<PkmsSearchResult>>();
    final newResult = Completer<List<PkmsSearchResult>>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: _knowledgeScreen(
            search: (query, _, _) {
              if (query == 'old') return oldResult.future;
              if (query == 'new') return newResult.future;
              return Future.value(const <PkmsSearchResult>[]);
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'old');
    await tester.pump(const Duration(milliseconds: 260));
    await tester.enterText(find.byType(TextField), 'new');
    await tester.pump(const Duration(milliseconds: 260));
    newResult.complete(const [
      PkmsSearchResult(
        id: 'new',
        path: 'notes/new.typ',
        title: 'New result',
        kind: 'note',
        tags: [],
        score: 1,
      ),
    ]);
    await tester.pump();
    oldResult.complete(const [
      PkmsSearchResult(
        id: 'old',
        path: 'notes/old.typ',
        title: 'Old result',
        kind: 'note',
        tags: [],
        score: 1,
      ),
    ]);
    await tester.pump();
    expect(find.text('New result'), findsOneWidget);
    expect(find.text('Old result'), findsNothing);
  });

  testWidgets('KnowledgeScreen resamples a replacement search state', (
    tester,
  ) async {
    final oldState = _SearchStateProbe();
    final newState = _SearchStateProbe()
      ..ready = true
      ..revision = 1;
    Widget screen(_SearchStateProbe state) => Scaffold(
      body: _knowledgeScreen(
        searchState: state,
        searchReady: () => state.ready,
        searchRevision: () => state.revision,
        search: (_, _, _) async => const [
          PkmsSearchResult(
            id: 'replacement',
            path: 'notes/replacement.typ',
            title: 'Replacement result',
            kind: 'note',
            tags: [],
            score: 1,
          ),
        ],
      ),
    );
    await tester.pumpWidget(MaterialApp(home: screen(oldState)));
    expect(find.text('Indexing search…'), findsOneWidget);
    await tester.pumpWidget(MaterialApp(home: screen(newState)));
    await tester.pump();
    expect(find.text('Replacement result'), findsOneWidget);
  });

  testWidgets('KnowledgeScreen removes search listener on dispose', (
    tester,
  ) async {
    final state = _SearchStateProbe()..ready = true;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: _knowledgeScreen(
            searchState: state,
            searchReady: () => state.ready,
            searchRevision: () => state.revision,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    state.publish(ready: true, revision: 1);
    await tester.pump();
    expect(find.byType(KnowledgeScreen), findsNothing);
  });

  testWidgets('saved searches stay current across saves, delete, and failure', (
    tester,
  ) async {
    var stored = <SavedSearch>[];
    var failSave = false;
    Future<void> save(SavedSearch search) async {
      if (failSave) throw StateError('write failed');
      stored = [...stored.where((item) => item.name != search.name), search];
    }

    Future<void> delete(SavedSearch search) async {
      stored = stored.where((item) => item.name != search.name).toList();
    }

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KnowledgeScreen(
            index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
            search: (_, _, _) async => const [],
            problems: const [],
            onOpenNote: (_) {},
            onSaveSearch: save,
            onDeleteSearch: delete,
          ),
        ),
      ),
    );

    Future<void> saveNamed(String name, String query) async {
      await tester.enterText(find.byType(TextField).first, query);
      await tester.pump();
      await tester.tap(find.byTooltip('Save search'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, name);
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
    }

    await saveNamed('First', 'one');
    await saveNamed('Second', 'two');
    expect(stored.map((item) => item.name), ['First', 'Second']);
    expect(find.text('First'), findsOneWidget);
    expect(find.text('Second'), findsOneWidget);

    await tester.longPress(find.text('Second'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(stored.map((item) => item.name), ['First']);
    expect(find.text('Second'), findsNothing);

    failSave = true;
    await saveNamed('Failed', 'three');
    expect(find.text('First'), findsOneWidget);
    expect(find.text('Failed'), findsNothing);
    expect(find.textContaining('Could not save the search'), findsOneWidget);
  });

  testWidgets('saved-search controls stay locked during a delayed write', (
    tester,
  ) async {
    final release = Completer<void>();
    var deletes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KnowledgeScreen(
            index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
            search: (_, _, _) async => const [],
            problems: const [],
            onOpenNote: (_) {},
            savedSearches: const [SavedSearch(name: 'First', query: 'one')],
            onSaveSearch: (_) => release.future,
            onDeleteSearch: (_) async => deletes++,
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField).first, 'two');
    await tester.pump();
    await tester.tap(find.byTooltip('Save search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Second');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pump();
    expect(find.byTooltip('Save search'), findsNothing);
    await tester.longPress(find.text('First'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pump();
    expect(deletes, 0);
    release.complete();
    await tester.pumpAndSettle();
    expect(find.byTooltip('Save search'), findsOneWidget);
  });

  testWidgets('saved search deletes from its chip without long-press', (
    tester,
  ) async {
    final deleted = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KnowledgeScreen(
            index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
            search: (_, _, _) async => const [],
            problems: const [],
            onOpenNote: (_) {},
            savedSearches: const [SavedSearch(name: 'First', query: 'one')],
            onSaveSearch: (_) async {},
            onDeleteSearch: (preset) async => deleted.add(preset.name),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Delete saved search'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(deleted, ['First']);
    expect(find.text('First'), findsNothing);
  });

  group('the open page follows a change from outside', () {
    const head = 'Head paragraph.\n\n';
    const tail = '\n\nTail paragraph.';
    for (final (name, before, after) in [
      ('table cell', '#table(columns: 1, [one])', '#table(columns: 1, [two])'),
      ('code block', '```\nx = 1\n```', '```\nx = 2\n```'),
      ('formula', r'$ a + b $', r'$ a + c $'),
      ('inline formula', r'Sum $x^2$ here', r'Sum $x^3$ here'),
      ('picture path', '#image("/assets/a.png")', '#image("/assets/b.png")'),
      (
        'picture width',
        '#image("/assets/a.png", width: 50%)',
        '#image("/assets/a.png", width: 80%)',
      ),
      (
        'picture caption',
        '#figure(image("/assets/a.png"), caption: [One])',
        '#figure(image("/assets/a.png"), caption: [Two])',
      ),
      ('whiteboard', '#link("board:one")[Plan]', '#link("board:two")[Plan]'),
      (
        'link',
        'See #link("https://example.org/a")[site] now',
        'See #link("https://example.org/b")[site] now',
      ),
      (
        'reference',
        'See #tylog.ref-note("alpha")[Name] now',
        'See #tylog.ref-note("beta")[Name] now',
      ),
      ('tag', 'Is #tylog.tag("a") now', 'Is #tylog.tag("b") now'),
      (
        'date',
        'On #tylog.date-ref("2026-01-02")[day] then',
        'On #tylog.date-ref("2026-01-03")[day] then',
      ),
      (
        'task',
        '#tylog.task(id: "t", text: "Buy")',
        '#tylog.task(id: "t", text: "Buy", due: "2026-01-02")',
      ),
      ('comment line', '// one', '// two'),
      ('raw call', '#lorem(3)', '#lorem(4)'),
      ('draft note', '#draft[one]', '#draft[two]'),
      (
        'divider',
        '#line(length: 100%, stroke: 1pt)',
        '#line(length: 100%, stroke: 2pt)',
      ),
      ('heading level', '= Title', '== Title'),
      ('list kind', '- item', '+ item'),
    ]) {
      testWidgets(name, (tester) async {
        final home = await _openPage(tester, '$head$before$tail');
        const caret = TextSelection.collapsed(offset: 4);
        home.richController.selection = caret;
        final wasVisible = home.richController.text as String;
        final outside = '$head$after$tail';

        home.workspace.source = outside;
        home.workspace.notifyListeners();
        await tester.pump();

        expect(home.richController.document.toSource(), outside);
        expect(home.sourceController.text, outside);
        if (home.richController.text == wasVisible) {
          expect(home.richController.selection, caret);
        }
        _typeAtEnd(home, ' Zq8');
        await tester.pump();
        expect(home.workspace.source, '$outside Zq8');
        await tester.pump(const Duration(seconds: 2));
      });
    }

    testWidgets('trailing empty lines alone leave the editor as it is', (
      tester,
    ) async {
      final home = await _openPage(tester, '- one\n- two');
      final shown = home.richController.document;
      home.workspace.source = '- one\n- two\n\n';
      home.workspace.notifyListeners();
      await tester.pump();
      expect(home.richController.document, same(shown));
    });

    testWidgets('the Source editor shows it', (tester) async {
      final home = await _openPage(
        tester,
        '$head#table(columns: 1, [one])$tail',
      );
      await openSource(tester);
      await tester.pumpAndSettle();
      final outside = '$head#table(columns: 1, [two])$tail';
      home.workspace.source = outside;
      home.workspace.notifyListeners();
      await tester.pumpAndSettle();
      expect(home.sourceController.text, outside);
      expect(find.textContaining('[two]'), findsWidgets);
      await tester.pump(const Duration(seconds: 2));
    });

    final blockField = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(EditableText),
    );
    Future<void> changeAndSave(
      WidgetTester tester,
      dynamic home,
      String outside,
    ) async {
      // The other program wrote the file; the app read it.
      final storage = home.workspace.vault.storage as VaultStorage;
      await storage.writeText(home.workspace.note as String, outside);
      home.workspace.source = outside;
      home.workspace.notifyListeners();
      await tester.pump();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(FilledButton),
        ),
      );
      await tester.pumpAndSettle();
    }

    for (final (name, table, outsideTable, merged) in [
      (
        'another cell changed',
        '#table(columns: 2, [one], [other])',
        '#table(columns: 2, [one], [changed])',
        '#table(columns: 2, [typed here], [changed])',
      ),
      (
        'a row added',
        '#table(columns: 2, [one], [other])',
        '#table(columns: 2, [one], [other], [new], [row])',
        '#table(columns: 2, [typed here], [other], [new], [row])',
      ),
    ]) {
      testWidgets('an open cell dialog with $name keeps both', (tester) async {
        final home = await _openPage(tester, '$head$table$tail');
        await _openCellDialog(tester, home);
        await tester.enterText(blockField, 'typed here');
        // A new paragraph above: the table is no longer the block it was.
        await changeAndSave(tester, home, 'New.\n\n$head$outsideTable$tail');
        expect(home.workspace.source, 'New.\n\n$head$merged$tail');
        expect(home.workspace.syncConflicts, isEmpty);
        await tester.pump(const Duration(seconds: 6));
      });
    }

    for (final (name, before, after, typed, saved, open) in [
      (
        'cell',
        '#table(columns: 1, [one])',
        '#table(columns: 1, [two])',
        'typed here',
        '#table(columns: 1, [typed here])',
        _openCellDialog,
      ),
      (
        'code',
        '```\nx = 1\n```',
        '```\nx = 2\n```',
        '```\nx = 3\n```',
        '```\nx = 3\n```',
        _openBlockDialog,
      ),
      (
        'formula',
        r'$ a + b $',
        r'$ a + c $',
        r'$ a + d $',
        r'$ a + d $',
        _openBlockDialog,
      ),
      (
        'draft note',
        '#draft[one]',
        '#draft[two]',
        'three',
        '#draft[three]',
        _openBlockDialog,
      ),
    ]) {
      testWidgets('an open $name dialog keeps a copy of the other text', (
        tester,
      ) async {
        final home = await _openPage(tester, '$head$before$tail');
        await open(tester, home);
        await tester.enterText(blockField, typed);
        final outside = '$head$after$tail';
        await changeAndSave(tester, home, outside);
        expect(home.workspace.source, '$head$saved$tail');
        final conflict = (home.workspace.syncConflicts as List).single;
        final storage = home.workspace.vault.storage as VaultStorage;
        expect(await storage.readText(conflict.remoteSnapshot), outside);
        expect(
          await storage.readText(conflict.localSnapshot),
          '$head$saved$tail',
        );
        expect(find.text('Sync conflict needs attention'), findsOneWidget);
        await tester.pump(const Duration(seconds: 6));
      });
    }

    for (final (name, before, after, typed, open, message) in [
      (
        'cell',
        '#table(columns: 1, [one])',
        'Table gone.',
        'typed here',
        _openCellDialog,
        'The table changed; your text is on the clipboard.',
      ),
      (
        'code',
        '```\nx = 1\n```',
        'Code gone.',
        '```\nx = 3\n```',
        _openBlockDialog,
        'The block changed; your text is on the clipboard.',
      ),
      (
        'draft note',
        '#draft[one]',
        'Note gone.',
        'three',
        _openBlockDialog,
        'The block changed; your text is on the clipboard.',
      ),
      (
        'one of two tables',
        '#table(columns: 1, [one])\n\n#table(columns: 1, [six])',
        '#table(columns: 1, [six])',
        'typed here',
        _openCellDialog,
        'The table changed; your text is on the clipboard.',
      ),
    ]) {
      testWidgets('an open $name dialog whose block is gone', (tester) async {
        final copied = <String>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              copied.add((call.arguments as Map)['text'] as String);
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );
        final home = await _openPage(tester, '$head$before$tail');
        if (name == 'one of two tables') {
          await tester.tap(find.byTooltip('Unlock to edit cells').first);
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('table-cell-0-0')).first);
          await tester.pumpAndSettle();
        } else {
          await open(tester, home);
        }
        await tester.enterText(blockField, typed);
        final outside = '$head$after$tail';
        await changeAndSave(tester, home, outside);
        expect(find.text(message), findsOneWidget);
        expect(copied, [typed]);
        expect(home.workspace.source, outside);
        expect(home.richController.document.toSource(), outside);
        await tester.pump(const Duration(seconds: 6));
      });
    }
  });
}

class _FailingStorage extends VaultStorage {
  final Map<String, Uint8List> _files = {};
  final Set<String> _directories = {''};

  bool failWrites = false;

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    if (failWrites && path.endsWith('.typ')) {
      throw const FileSystemException('injected write failure');
    }
    _files[path] = Uint8List.fromList(bytes);
  }

  @override
  Future<Uint8List> readBytes(String path) async => _files[path]!;

  @override
  Future<bool> exists(String path) async =>
      _files.containsKey(path) || _directories.contains(path);

  @override
  Future<void> createDirectory(String path) async => _directories.add(path);

  @override
  Future<void> delete(String path) async => _files.remove(path);

  @override
  Future<VaultStorageEntry?> stat(String path) async {
    final bytes = _files[path];
    if (bytes == null) return null;
    return VaultStorageEntry(
      path: path,
      isDirectory: false,
      size: bytes.length,
      modified: DateTime.utc(2026, 7, 14),
    );
  }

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
}

class _AudioNavigationStorage extends _FailingStorage {
  @override
  Future<Uint8List> readBytesNow(String path) => path.startsWith('assets/')
      ? Completer<Uint8List>().future
      : super.readBytesNow(path);
}

class _DelayedStorage extends _FailingStorage {
  Future<void>? readGate;
  String? gatedPath;
  Future<void>? existsGate;
  bool gateNextExists = false;

  @override
  Future<Uint8List> readBytes(String path) async {
    final gate = path == gatedPath ? readGate : null;
    if (gate != null) {
      readGate = null;
      await gate;
    }
    return super.readBytes(path);
  }

  @override
  Future<bool> exists(String path) async {
    final gate = gateNextExists ? existsGate : null;
    if (gate != null) {
      gateNextExists = false;
      await gate;
    }
    return super.exists(path);
  }
}

class _GatedScanStorage extends _FailingStorage {
  Future<void>? listGate;
  bool gateNextList = false;
  int listCalls = 0;

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async {
    listCalls++;
    final gate = gateNextList && recursive ? listGate : null;
    if (gate != null) {
      gateNextList = false;
      await gate;
    }
    return super.list(path: path, recursive: recursive);
  }
}

KnowledgeScreen _knowledgeScreen({
  KnowledgeView initialView = KnowledgeView.search,
  List<PkmsProblem> problems = const [],
  ValueChanged<String>? onOpenNote,
  Future<List<PkmsProblem>?> Function(List<PkmsProblem>)? onFixProblems,
  List<SavedSearch> savedSearches = const [],
  Listenable? searchState,
  bool Function()? searchReady,
  int Function()? searchRevision,
  String initialQuery = '',
  Future<List<VectorHit>> Function(String query)? vectorSearch,
  Future<List<PkmsSearchResult>> Function(
    String query,
    String? tag,
    String? status,
  )?
  search,
}) => KnowledgeScreen(
  initialView: initialView,
  initialQuery: initialQuery,
  index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
  search: search ?? (_, _, _) async => const [],
  problems: problems,
  onOpenNote: onOpenNote ?? (_) {},
  onFixProblems: onFixProblems,
  savedSearches: savedSearches,
  searchState: searchState,
  searchReady: searchReady,
  searchRevision: searchRevision,
  vectorSearch: vectorSearch,
);

class _SearchStateProbe extends ChangeNotifier {
  bool ready = false;
  int revision = 0;

  void publish({required bool ready, int? revision}) {
    this.ready = ready;
    if (revision != null) this.revision = revision;
    notifyListeners();
  }
}

Future<dynamic> _openPage(WidgetTester tester, String source) async {
  await tester.pumpWidget(
    const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
  );
  await _openEditorVault(tester);
  final dynamic home = tester.state(find.byType(HomeScreen));
  home.workspace.replaceNote('notes/test.typ', source);
  home.sourceController.text = source;
  home.richController.loadSource(source);
  home.mode = 'normal';
  home.primaryDestination = 0;
  home.workspace.notifyListeners();
  await tester.pumpAndSettle();
  return home;
}

void _typeAtEnd(dynamic home, String typed) {
  final next = '${home.richController.text}$typed';
  home.richController.value = TextEditingValue(
    text: next,
    selection: TextSelection.collapsed(offset: next.length),
  );
}

Future<void> _openCellDialog(WidgetTester tester, dynamic home) async {
  await tester.tap(find.byTooltip('Unlock to edit cells'));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('table-cell-0-0')));
  await tester.pumpAndSettle();
}

/// The dialog a tap on the page's special block or chip opens.
Future<void> _openBlockDialog(WidgetTester tester, dynamic home) async {
  final blocks = home.richController.document.blocks;
  String? id;
  for (final block in blocks) {
    if (block.isProtected) id ??= block.id as String;
    for (final part in block.parts) {
      if (part.isAtom) id ??= part.id as String;
    }
  }
  home.richController.onProtectedTap(id!);
  await tester.pumpAndSettle();
}

Future<void> _emptyStartup() async {}

Future<void> _openEditorVault(WidgetTester tester) async {
  final dynamic home = tester.state(find.byType(HomeScreen));
  home.workspace.vault = Vault.withStorage(_FailingStorage());
  home.workspace.index = const VaultIndex(
    notesByPath: {},
    backlinksByTarget: {},
  );
  home.workspace.replaceNote('notes/test.typ', '');
  await tester.pump();
}

class _GatedProxyHttp implements HttpClient {
  _GatedProxyHttp({
    this.status = 530,
    this.blockMethod,
    this.stallFailureBody = false,
  });
  final bool stallFailureBody;
  final body = StreamController<List<int>>();
  final String? blockMethod;
  final int status;
  final started = Completer<void>();
  final release = Completer<void>();
  int completed = 0;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _ProxyRequest(this, method);
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _ProxyHeaders implements HttpHeaders {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _ProxyRequest implements HttpClientRequest {
  _ProxyRequest(this.http, this.method);
  @override
  final String method;
  final _GatedProxyHttp http;
  @override
  final headers = _ProxyHeaders();
  @override
  Future<HttpClientResponse> close() async {
    if (http.blockMethod != null && method != http.blockMethod) {
      return _ProxyResponse(405);
    }
    if (!http.started.isCompleted) http.started.complete();
    await http.release.future;
    http.completed++;
    return _ProxyResponse(
      http.status,
      http.stallFailureBody ? http.body.stream : null,
    );
  }

  @override
  Future<void> addStream(Stream<List<int>> stream) => stream.drain<void>();
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _ProxyResponse extends Stream<List<int>> implements HttpClientResponse {
  _ProxyResponse(this.statusCode, [this.body]);
  final Stream<List<int>>? body;
  @override
  final int statusCode;
  @override
  final headers = _ProxyHeaders();
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => (body ?? const Stream<List<int>>.empty()).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Future<void> _seedPushState(
  _FailingStorage storage, {
  NextcloudConfig config = const NextcloudConfig(
    serverUrl: 'https://unused.invalid/Vault',
    username: 'alice',
    password: 'secret',
  ),
}) => storage.writeText(
  '.anthorum/sync_state.json',
  jsonEncode({
    'schema': 2,
    'remoteKey': sha256
        .convert(utf8.encode('${config.rootUri}\nalice'))
        .toString(),
    'cursors': {
      'notes/a.typ': const SyncCursor(
        remoteEtag: 'old',
        localSha256: 'old',
      ).toJson(),
    },
  }),
);
