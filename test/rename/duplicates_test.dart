import 'package:material_ui/material_ui.dart';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/widgets/settings/maintenance_page.dart';
import 'package:anthorum/widgets/settings/settings_catalog.dart';
import 'package:anthorum/vault.dart' show Vault;
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum_core/anthorum_core.dart';

NoteRef note(
  String path,
  String title, {
  String kind = 'note',
  List<String> aliases = const [],
}) => NoteRef(
  id: path,
  path: path,
  title: title,
  kind: kind,
  aliases: aliases,
  outgoingLinks: const [],
);

void main() {
  final notes = [
    note('notes/AndreSalino.typ', 'AndreSalino', kind: 'person'),
    note('notes/André Salino.typ', 'André Salino'),
    note(
      'notes/iade1.typ',
      'IADE',
      kind: 'organization',
      aliases: ['Institute'],
    ),
    note('notes/iade2.typ', 'Iade', aliases: ['Institute']),
    note('notes/iade3.typ', 'University', aliases: ['IADE']),
    note('daily/ignored.typ', 'IADE', kind: 'daily'),
    note('notes/blank.typ', '!!!'),
  ];
  final index = VaultIndex(
    notesByPath: {for (final n in notes) n.path: n},
    backlinksByTarget: const {
      'notes/AndreSalino.typ': ['daily/a.typ', 'daily/b.typ'],
    },
  );

  test(
    'finds title and alias matches without duplicate rows or empty keys',
    () {
      final groups = findDuplicates(
        index,
      ).map((g) => g.map((n) => n.path).toSet()).toList();
      expect(groups, hasLength(3));
      expect(
        groups,
        contains(equals({'notes/AndreSalino.typ', 'notes/André Salino.typ'})),
      );
      expect(
        groups,
        contains(
          equals({'notes/iade1.typ', 'notes/iade2.typ', 'notes/iade3.typ'}),
        ),
      );
      expect(groups, contains(equals({'notes/iade1.typ', 'notes/iade2.typ'})));
    },
  );

  testWidgets('Maintenance shows duplicate pages and backlink counts', (
    tester,
  ) async {
    final workspace =
        WorkspaceController(
            taskScheduler: TaskScheduler(),
            reconcileTasks: (_) async {},
          )
          ..index = VaultIndex(
            notesByPath: {for (final n in notes.take(2)) n.path: n},
            backlinksByTarget: index.backlinksByTarget,
          );
    addTearDown(workspace.dispose);
    final settings = _settings(workspace);
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(home: MaintenancePage(settings: settings)),
    );
    await tester.tap(find.text('Duplicates'));
    await tester.pumpAndSettle();
    expect(find.text('AndreSalino'), findsOneWidget);
    expect(find.textContaining('2 pages link here'), findsOneWidget);
    expect(find.textContaining('notes/AndreSalino.typ'), findsOneWidget);
    expect(find.textContaining('notes/André Salino.typ'), findsOneWidget);
    expect(find.text('Merge 2 pages'), findsOneWidget);
    expect(find.text('Keep'), findsOneWidget);
    expect(find.text('Merged, then removed'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shared alias and long titles fit phone and desktop', (
    tester,
  ) async {
    const title = 'The history of the old harbour and its lighthouse';
    final a = note('notes/a.typ', 'Pier', aliases: ['Bay']);
    final b = note('notes/b.typ', title, aliases: ['Bay']);
    final workspace =
        WorkspaceController(
            taskScheduler: TaskScheduler(),
            reconcileTasks: (_) async {},
          )
          ..index = VaultIndex(
            notesByPath: {a.path: a, b.path: b},
            backlinksByTarget: const {},
          );
    addTearDown(workspace.dispose);
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(home: MaintenancePage(settings: _settings(workspace))),
    );
    await _tap(tester, 'Duplicates');
    expect(find.text('Bay · 2 pages'), findsOneWidget);
    expect(find.text(title), findsOneWidget);
    final status = find.text('Merged, then removed');
    expect(tester.getRect(status).right, lessThanOrEqualTo(360));
    await _tap(tester, title);
    expect(_selected(tester), b.path);
    tester.view.physicalSize = const Size(1440, 900);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(Card)).width, lessThanOrEqualTo(640));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Cancel leaves all three pages intact', (tester) async {
    final workspace = await _open(tester, count: 3);
    final storage = workspace.storage;
    final before = Map.of(storage.files);
    await _tap(tester, 'Merge 3 pages');
    expect(find.text('Merge into “Harbour”?'), findsOneWidget);
    expect(find.textContaining('Keep: notes/a.typ'), findsOneWidget);
    expect(
      find.textContaining(
        'Remove:\nHarbour! · notes/b.typ\nHARBOUR · notes/c.typ',
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining(
        'Files to change:\nnotes/a.typ\nnotes/b.typ\nnotes/c.typ\n'
        'notes/from-b.typ\nnotes/from-c.typ',
      ),
      findsOneWidget,
    );
    await _tap(tester, 'Cancel');
    expect(storage.files, equals(before));
  });

  testWidgets('most links wins over age and keeps both bodies', (tester) async {
    final workspace = await _open(tester);
    final storage = workspace.storage;
    final before = Map.of(storage.files);
    expect(find.text('Harbour · 2 pages'), findsOneWidget);
    expect(find.textContaining('1 page links here'), findsOneWidget);
    expect(_selected(tester), 'notes/a.typ');
    await _tap(tester, 'Merge 2 pages');
    expect(find.text('Merge into “Harbour”?'), findsOneWidget);
    expect(find.textContaining('Keep: notes/a.typ'), findsOneWidget);
    expect(
      find.textContaining('Remove:\nHarbour! · notes/b.typ'),
      findsOneWidget,
    );
    expect(
      find.textContaining(
        'Files to change:\nnotes/a.typ\nnotes/b.typ\nnotes/from-b.typ',
      ),
      findsOneWidget,
    );
    await _tap(tester, 'Cancel');
    expect(storage.files, equals(before));
    await _tap(tester, 'Merge 2 pages');
    await _tap(tester, 'Merge');
    await _expectBodies(storage, 'a', 2);
    expect(await storage.readText('notes/from-b.typ'), contains('"id-a"'));
  });

  testWidgets('newest wins a tie, changing the radio changes the kept page', (
    tester,
  ) async {
    final workspace = await _open(tester, tie: true);
    expect(_selected(tester), 'notes/b.typ');
    await _tap(tester, 'Harbour');
    expect(_selected(tester), 'notes/a.typ');
    await _tap(tester, 'Merge 2 pages');
    expect(find.text('Merge into “Harbour”?'), findsOneWidget);
    await _tap(tester, 'Merge');
    await _expectBodies(workspace.storage, 'a', 2);
  });

  testWidgets('all three bodies reach the chosen page', (tester) async {
    final workspace = await _open(tester, count: 3);
    await _tap(tester, 'HARBOUR');
    expect(_selected(tester), 'notes/c.typ');
    await _tap(tester, 'Merge 3 pages');
    expect(find.text('Merge into “HARBOUR”?'), findsOneWidget);
    await _tap(tester, 'Merge');
    await _expectBodies(workspace.storage, 'c', 3);
  });

  testWidgets('second failure names the completed and remaining pages', (
    tester,
  ) async {
    final workspace = await _open(tester, count: 3);
    final storage = workspace.storage;
    final untouched = await storage.readText('notes/c.typ');
    workspace.failAt = 'notes/c.typ';
    await _tap(tester, 'Merge 3 pages');
    await _tap(tester, 'Merge');
    expect(workspace.attempts, ['notes/b.typ', 'notes/c.typ']);
    expect(
      find.textContaining('Merged: Harbour! · notes/b.typ'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Could not merge HARBOUR · notes/c.typ'),
      findsOneWidget,
    );
    await _expectBodies(storage, 'a', 2);
    expect(await storage.readText('notes/c.typ'), untouched);
    expect(await storage.readText('notes/a.typ'), isNot(contains('Body c.')));
  });

  testWidgets('Not duplicates survives reopening the vault', (tester) async {
    final workspace = await _open(tester);
    await _tap(tester, 'Not duplicates');
    expect(find.text('No duplicates found'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await _open(tester, existing: workspace.storage);
    expect(find.text('No duplicates found'), findsOneWidget);
    expect(find.text('Merge 2 pages'), findsNothing);
    expect(await workspace.storage.exists('notes/a.typ'), isTrue);
    expect(await workspace.storage.exists('notes/b.typ'), isTrue);
  });

  testWidgets(
    'latest health report opens as a readable page from Maintenance at 360 dp',
    (tester) async {
      final storage = _TestStorage();
      final opened = <String>[];
      await storage.writeText('_system/health/not-a-date.json', '{}');
      await storage.writeText(
        '_system/health/2026-11-04.json',
        '{"date":"2026-11-04","scanned":12,"issues":['
            '{"path":"notes/a.typ","code":"typst-compile-error","line":3,"message":"unknown variable"},'
            '{"path":"notes/b.typ","code":"missing-note-header"},'
            '{"path":"notes/c.typ","code":"missing-note-header"}]}',
      );
      await storage.writeText(
        '_system/health/2026-11-03.json',
        '{"issues":[]}',
      );
      final settings = SettingsSheet(
        entries: settingsSearchEntries,
        storage: storage,
        onOpenPath: opened.add,
        workspace: WorkspaceController(
          taskScheduler: TaskScheduler(),
          reconcileTasks: (_) async {},
        ),
        vaultPath: '/vault',
        syncStatusSubtitle: '',
        onNextcloud: () {},
        vaultCount: 1,
        themeMode: ThemeMode.system,
        onThemeModeChanged: (_) {},
        onManageVaults: () {},
        onEnableReminders: () async {},
        onMigrateEntityTypes: () async {},
        onStripImportNoise: () async {},
        onImportVault: () async {},
        onInstallModule: () async {},
      );
      // The report is a tool for developers.
      settings.workspace!.enabledExtensions.value = {'dev'};
      addTearDown(settings.workspace!.dispose);
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(home: MaintenancePage(settings: settings)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Latest health report'), findsOneWidget);
      expect(find.text('2026-11-04'), findsOneWidget);
      await tester.ensureVisible(find.text('Latest health report'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Latest health report'));
      await tester.pumpAndSettle();
      // AU.2: the raw JSON is not opened in the editor.
      expect(opened, isEmpty);
      expect(find.text('3 findings'), findsOneWidget);
      expect(find.text('12 pages scanned'), findsOneWidget);
      expect(find.text(problemTitle('missing-note-header')), findsOneWidget);
      await tester.tap(find.text(problemTitle('typst-compile-error')));
      await tester.pumpAndSettle();
      expect(find.text('line 3: unknown variable'), findsOneWidget);
      await tester.tap(find.text('notes/a.typ'));
      expect(opened, ['notes/a.typ']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Duplicates stays reachable while the index is unavailable', (
    tester,
  ) async {
    final workspace = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..status = 'Index refresh failed: test';
    addTearDown(workspace.dispose);
    final settings = SettingsSheet(
      entries: settingsSearchEntries,
      workspace: workspace,
      vaultPath: '/vault',
      syncStatusSubtitle: '',
      onNextcloud: () {},
      vaultCount: 1,
      themeMode: ThemeMode.system,
      onThemeModeChanged: (_) {},
      onManageVaults: () {},
      onEnableReminders: () async {},
      onMigrateEntityTypes: () async {},
      onStripImportNoise: () async {},
      onImportVault: () async {},
      onInstallModule: () async {},
    );
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(home: MaintenancePage(settings: settings)),
    );

    await tester.tap(find.text('Duplicates'));
    await tester.pumpAndSettle();

    expect(find.text('Index could not be loaded'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

SettingsSheet _settings(WorkspaceController workspace) => SettingsSheet(
  entries: settingsSearchEntries,
  workspace: workspace,
  vaultPath: '/vault',
  syncStatusSubtitle: '',
  onNextcloud: () {},
  vaultCount: 1,
  themeMode: ThemeMode.system,
  onThemeModeChanged: (_) {},
  onManageVaults: () {},
  onEnableReminders: () async {},
  onMigrateEntityTypes: () async {},
  onStripImportNoise: () async {},
  onImportVault: () async {},
  onInstallModule: () async {},
);

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

String? _selected(WidgetTester tester) {
  final group = find.byType(RadioGroup<String>);
  return tester.widget<RadioGroup<String>>(group).groupValue;
}

Future<void> _expectBodies(_TestStorage storage, String keep, int count) async {
  final text = await storage.readText('notes/$keep.typ');
  for (final id in _titles.keys.take(count)) {
    expect(text, contains('Body $id.\nSecond line $id.'));
    expect(await storage.exists('notes/$id.typ'), id == keep);
  }
}

const _titles = {'a': 'Harbour', 'b': 'Harbour!', 'c': 'HARBOUR'};

Future<_MergeWorkspace> _open(
  WidgetTester tester, {
  int count = 2,
  bool tie = false,
  _TestStorage? existing,
}) async {
  final storage = existing ?? _TestStorage();
  if (existing == null) {
    for (final id in _titles.keys.take(count)) {
      await storage.writeText(
        'notes/$id.typ',
        replaceNoteHeader(
          'Body $id.\nSecond line $id.\n',
          NoteMetadataDraft(id: 'id-$id', title: _titles[id]!),
        ),
      );
      if (id == 'a') continue;
      await storage.writeText(
        'notes/from-$id.typ',
        replaceNoteHeader(
          'See #tylog.ref-note("id-$id")[Page].\n',
          NoteMetadataDraft(id: 'from-$id', title: 'Source $id'),
        ),
      );
    }
  }
  final workspace = _MergeWorkspace(storage, tie);
  addTearDown(workspace.dispose);
  await workspace.refreshIndex();
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(home: MaintenancePage(settings: _settings(workspace))),
  );
  await _tap(tester, 'Duplicates');
  return workspace;
}

// Keep the real preview, mutation and deletion paths. Supply deterministic
// index timestamps without launching the background index worker.
class _MergeWorkspace extends WorkspaceController {
  _MergeWorkspace(this.storage, this.tie)
    : super(taskScheduler: TaskScheduler(), reconcileTasks: (_) async {}) {
    vault = Vault.withStorage(storage);
  }

  final _TestStorage storage;
  final bool tie;
  final attempts = <String>[];
  String? failAt;

  @override
  Future<void> refreshIndex({
    bool updateStatus = true,
    bool always = false,
  }) async {
    final notes = <String, NoteRef>{};
    for (final path in storage.files.keys.toList()) {
      if (!path.startsWith('notes/') || !path.endsWith('.typ')) continue;
      final page = scanNote(path, await storage.readText(path));
      final modified = path == 'notes/b.typ' ? 2 : 1;
      notes[path] = page.copyWith(modifiedMillis: modified);
    }
    index = VaultIndex(
      notesByPath: notes,
      backlinksByTarget: {
        'notes/a.typ': ['daily/one.typ', if (!tie) 'daily/two.typ'],
        'notes/b.typ': ['notes/from-b.typ'],
        'notes/c.typ': ['notes/from-c.typ'],
      },
    );
    notifyListeners();
  }

  @override
  Future<void> mergeDuplicate(DuplicateMergePreview preview) async {
    attempts.add(preview.loser);
    if (preview.loser == failAt) throw StateError('The page changed.');
    await super.mergeDuplicate(preview);
  }
}

class _TestStorage extends VaultStorage {
  final files = <String, List<int>>{};

  @override
  Future<bool> exists(String path) async =>
      files.keys.any((file) => file == path || file.startsWith('$path/'));

  @override
  Future<void> createDirectory(String path) async {}

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async => [
    for (final file in files.keys.where((file) => file.startsWith('$path/')))
      VaultStorageEntry(path: file, isDirectory: false),
  ];

  @override
  Future<VaultStorageEntry?> stat(String path) async => files.containsKey(path)
      ? VaultStorageEntry(
          path: path,
          isDirectory: false,
          size: files[path]!.length,
        )
      : null;

  @override
  Future<Uint8List> readBytes(String path) async =>
      Uint8List.fromList(files[path]!);

  @override
  Future<String> hash(String path) async => path;

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    files[path] = bytes;
  }

  @override
  Future<void> delete(String path) async {
    files.remove(path);
  }
}
