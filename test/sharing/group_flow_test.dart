import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/app_mobile/group_flow.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum/group_spaces.dart' show groupMeOrAsk, groupMemberNamed;
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/vault_page.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        GroupMember,
        GroupSpace,
        GroupRole,
        VaultIndex,
        buildGroupBundle,
        peekGroupBundle,
        setGroupRole,
        createGroupSpace,
        endGroupSpace,
        groupConflictsPath,
        readGroupSpace,
        writeGroupMe;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/flow_host.dart';
import '../support/main_places.dart';
import '../support/memory_vault.dart';
import '../support/settle.dart';
import '../support/temp_dir.dart';

/// Shares in a group space, in the whole app: settling a copy that both kept.
class _Memory extends VaultStorage {
  final files = <String, Uint8List>{};
  var full = false;

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    if (full) throw FileSystemException('no room', path);
    files[path] = Uint8List.fromList(bytes);
  }

  @override
  Future<Uint8List> readBytes(String path) async => files[path]!;
  @override
  Future<bool> exists(String path) async =>
      files.containsKey(path) || files.keys.any((f) => f.startsWith('$path/'));
  @override
  Future<void> createDirectory(String path) async {}
  @override
  Future<void> delete(String path) async => files.remove(path);
  @override
  Future<VaultStorageEntry?> stat(String path) async => files[path] == null
      ? null
      : VaultStorageEntry(
          path: path,
          isDirectory: false,
          size: files[path]!.length,
          modified: DateTime.utc(2026),
        );
  @override
  Future<String> hash(String path) async => '${Object.hashAll(files[path]!)}';
  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async => [
    for (final file in files.keys)
      if (path.isEmpty || file.startsWith('$path/'))
        if (recursive ||
            !file.substring(path.isEmpty ? 0 : path.length + 1).contains('/'))
          VaultStorageEntry(
            path: file,
            isDirectory: false,
            size: files[file]!.length,
            modified: DateTime.utc(2026),
          ),
  ];
}

class _GroupHost implements GroupHost {
  _GroupHost(this.context, this.workspace, this.vaultRegistry);

  @override
  final BuildContext context;
  @override
  final WorkspaceController workspace;
  @override
  final VaultRegistry vaultRegistry;
  @override
  bool get dirty => false;
  @override
  bool get mounted => context.mounted;
  @override
  Future<List<String>> tellPeers(DateTime at, [String? vaultId]) async => [];

  /// The boxes that were deleted, and those taken off the list.
  final removed = <String>[], forgotten = <String>[];

  @override
  Future<void> removeVault(
    VaultEntry entry, {
    Future<void> Function()? onBack,
    bool quiet = false,
  }) async => removed.add(entry.id);
  @override
  Future<void> forgetVault(VaultEntry entry, {bool asked = false}) async {
    // The dialog was the question: no second one.
    if (asked) forgotten.add(entry.id);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const mine = 'notes/plan.typ', theirs = 'notes/plan (from Oskar).typ';

  testWidgets('a device that does not know who you are asks once', (
    tester,
  ) async {
    final storage = _Memory();
    await createGroupSpace(
      storage,
      const GroupSpace(
        id: 'reading',
        name: 'Reading group',
        members: [GroupMember(id: 'oskar', name: 'Oskar')],
      ),
    );
    final space = (await readGroupSpace(storage))!;
    expect(
      await groupMeOrAsk(storage, space, askWho: (_, _) async => null),
      isNull,
    );
    expect(
      await groupMeOrAsk(
        storage,
        space,
        askWho: (_, people) async => groupMemberNamed('Ines', people),
      ),
      'ines',
    );
    expect(
      await groupMeOrAsk(storage, space, askWho: (_, _) async => fail('known')),
      'ines',
    );
    expect((await readGroupSpace(storage))!.members.map((m) => m.id), [
      'oskar',
      'ines',
    ]);
  });

  testWidgets('a box from a server asks who you are and then lets you write', (
    tester,
  ) async {
    final storage = MemoryVault();
    final workspace = StillWorkspace(storage);
    addTearDown(workspace.dispose);
    await createGroupSpace(
      storage,
      const GroupSpace(
        id: 'trip',
        name: 'Trip',
        rolesAt: 1,
        members: [
          GroupMember(
            id: 'teo',
            name: 'Teo',
            role: GroupRole.owner,
            knowsRoles: true,
          ),
          GroupMember(
            id: 'ana',
            name: 'Ana',
            role: GroupRole.read,
            knowsRoles: true,
          ),
        ],
      ),
    );
    final host = await flowHost(tester, workspace);
    final flow = GroupFlow(
      _GroupHost(host.context, workspace, host.vaultRegistry),
    );
    final looking = flow.lookGroupEnded();
    await tester.pumpAndSettle();
    expect(workspace.groupReadOnly, isTrue);
    await tester.tap(find.text('Teo'));
    await tester.pumpAndSettle();
    await looking;
    expect(workspace.groupReadOnly, isFalse);

    // Left without an answer, it does not ask again and again.
    await storage.delete('_system/group/me.json');
    await flow.lookGroupEnded();
    await tester.pumpAndSettle();
    expect(find.text('Teo'), findsNothing);
    expect(workspace.groupReadOnly, isTrue);
  });

  testWidgets('failed end still shows a later ended notice', (tester) async {
    final storage = _Memory();
    const space = GroupSpace(
      id: 'reading',
      name: 'Reading group',
      members: [GroupMember(id: 'ines', name: 'Ines', role: GroupRole.owner)],
    );
    await createGroupSpace(storage, space);
    await writeGroupMe(storage, 'ines');
    await tester.pumpWidget(
      MaterialApp(home: HomeScreen(startup: () async {})),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final base = Directory.systemTemp.createTempSync('group_end');
    addTearDown(() => deleteTempDir(base));
    final entry = VaultEntry(
      id: 'reading',
      name: 'Reading group',
      path: base.path,
    );
    final registry = VaultRegistry(File('${base.path}/vaults.json'), [
      entry,
    ], entry.id);
    home.workspace.entry = entry;
    home.workspace.vault = Vault.withStorage(storage);
    final flow = GroupFlow(
      _GroupHost(
        tester.element(find.byType(HomeScreen)),
        home.workspace,
        registry,
      ),
    );

    storage.full = true;
    final ending = flow.end(space, 'ines');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete for everyone'));
    await tester.pumpAndSettle();
    await ending;
    storage.full = false;
    await endGroupSpace(storage, now: DateTime.now());
    final notice = flow.lookGroupEnded();
    await tester.pumpAndSettle();
    expect(find.text('“Reading group” has ended'), findsOneWidget);
    await tester.tap(find.text('Keep it'));
    await tester.pumpAndSettle();
    await notice;
  });

  for (final kind in ['android-tree', 'app-local']) {
    testWidgets('leaving a box in a $kind folder keeps its files', (
      tester,
    ) async {
      final inFolder = kind == 'android-tree';
      final storage = _Memory();
      const space = GroupSpace(
        id: 'reading',
        name: 'Reading group',
        members: [
          GroupMember(id: 'oskar', name: 'Oskar'),
          GroupMember(id: 'ines', name: 'Ines'),
        ],
      );
      await createGroupSpace(storage, space);
      await writeGroupMe(storage, 'ines');
      final workspace = StillWorkspace(MemoryVault())
        ..vault = Vault.withStorage(storage)
        ..entry = VaultEntry(
          id: 'reading',
          name: 'Reading group',
          path: 'content://tree/reading',
          storageKind: kind,
        );
      addTearDown(workspace.dispose);
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      final host = _GroupHost(
        tester.element(find.byType(Scaffold)),
        workspace,
        VaultRegistry(File('unused.json'), [workspace.entry!], 'reading'),
      );
      final flow = GroupFlow(host);
      void says() {
        expect(
          find.textContaining('stay in their folder'),
          inFolder ? findsOneWidget : findsNothing,
        );
      }

      final ending = flow.end(space, 'ines');
      await tester.pumpAndSettle();
      says();
      expect(
        find.textContaining('Recently deleted'),
        inFolder ? findsNothing : findsOneWidget,
      );
      await tester.tap(find.text('Leave'));
      await tester.pumpAndSettle();
      await ending;
      expect(host.forgotten, inFolder ? ['reading'] : isEmpty);
      expect(host.removed, inFolder ? isEmpty : ['reading']);

      // Opened again after that: the same when it is removed then.
      final notice = GroupFlow(host).lookGroupEnded();
      await tester.pumpAndSettle();
      expect(find.text('You left “Reading group”'), findsOneWidget);
      says();
      expect(find.text('Join again'), findsOneWidget);
      await tester.tap(find.text('Remove from this device'));
      await tester.pumpAndSettle();
      await notice;
      expect(host.forgotten, hasLength(inFolder ? 2 : 0));
      expect(host.removed, hasLength(inFolder ? 0 : 2));

      // Keep it leaves everything, also that this person left.
      final kept = GroupFlow(host).lookGroupEnded();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Keep it'));
      await tester.pumpAndSettle();
      await kept;
      expect((await readGroupSpace(storage))!.member('ines')!.left, isTrue);
      expect([...host.forgotten, ...host.removed], hasLength(2));
    });
  }

  testWidgets('a file of changes tells who may edit and that it ended', (
    tester,
  ) async {
    const space = GroupSpace(
      id: 'reading',
      name: 'Reading group',
      rolesAt: 1,
      members: [
        GroupMember(
          id: 'oskar',
          name: 'Oskar',
          role: GroupRole.owner,
          knowsRoles: true,
        ),
        GroupMember(id: 'ines', name: 'Ines', knowsRoles: true),
      ],
    );
    final base = Directory.systemTemp.createTempSync('group_file');
    addTearDown(() => deleteTempDir(base));
    final storage = LocalVaultStorage(base);
    final changes = (await tester.runAsync(() async {
      final theirs = _Memory();
      await createGroupSpace(theirs, space);
      await createGroupSpace(storage, space);
      await writeGroupMe(storage, 'ines');
      await writeGroupMe(theirs, 'oskar');
      await setGroupRole(theirs, 'ines', GroupRole.read, now: DateTime.now());
      await endGroupSpace(theirs, now: DateTime.now());
      return buildGroupBundle(theirs, memberId: 'oskar', now: DateTime.now());
    }))!;
    await tester.pumpWidget(
      MaterialApp(home: HomeScreen(startup: () async {})),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final entry = VaultEntry(
      id: 'reading',
      name: 'Reading group',
      path: base.path,
      storageKind: 'app-local',
    );
    final registry = VaultRegistry(File('unused.json'), [entry], entry.id);
    home.workspace.entry = entry;
    home.workspace.vault = Vault.withStorage(storage);
    final flow = GroupFlow(
      _GroupHost(
        tester.element(find.byType(Scaffold).first),
        home.workspace,
        registry,
      ),
    );
    expect(home.workspace.groupReadOnly, isFalse);
    expect(
      await tester.runAsync(
        () => flow.openGroupBytes(
          registry,
          changes.zip,
          peekGroupBundle(changes.zip)!,
        ),
      ),
      isTrue,
    );
    final ended = find.text('“Reading group” has ended');
    for (var i = 0; i < 200 && ended.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(ended, findsOneWidget);
    expect(home.workspace.groupReadOnly, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a kept copy is settled, and a failure is told', (tester) async {
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final storage = _Memory();
    await createGroupSpace(
      storage,
      const GroupSpace(
        id: 'reading',
        name: 'Reading group',
        members: [
          GroupMember(id: 'ines', name: 'Ines'),
          GroupMember(id: 'oskar', name: 'Oskar'),
        ],
      ),
    );
    await writeGroupMe(storage, 'ines');
    await storage.writeText(mine, 'mine');
    await storage.writeText(theirs, 'theirs');
    await storage.writeText(
      groupConflictsPath,
      '{"$theirs": {"of": "$mine", "from": "oskar"}}',
    );

    await tester.pumpWidget(
      MaterialApp(home: HomeScreen(startup: () async {})),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final base = Directory.systemTemp.createTempSync('group_flow');
    addTearDown(() => deleteTempDir(base));
    final entry = VaultEntry(
      id: 'reading',
      name: 'Reading group',
      path: '${base.path}/reading',
    );
    home.vaultRegistry = VaultRegistry(
      File('${base.path}/vaults.json'),
      [entry],
      entry.id,
      autoUpdate: false,
      keepSyncingAsked: true,
    );
    home.workspace.entry = entry;
    home.workspace.vault = Vault.withStorage(storage);
    home.workspace.index = const VaultIndex(
      notesByPath: {},
      backlinksByTarget: {},
    );
    home.workspace.notifyListeners();
    await tester.pump();

    Future<void> until(Finder finder) async {
      await settleUntil(
        tester,
        () => finder.evaluate().isNotEmpty,
        pump: const Duration(milliseconds: 100),
      );
      await tester.pumpAndSettle();
    }

    await tester.tap(mainPlace('Library'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reading group').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('About this box'));
    await until(find.byType(VaultPage));

    Future<void> takeTheirs() async {
      await until(find.text('plan.typ'));
      await tester.tap(find.text('plan.typ'));
      await until(find.text('Take theirs'));
      await tester.tap(find.text('Take theirs'));
      await tester.pumpAndSettle();
    }

    storage.full = true;
    await takeTheirs();
    await until(find.textContaining('Could not settle the copy'));
    expect(find.textContaining('Could not settle the copy'), findsOneWidget);
    expect(await storage.readText(mine), 'mine');
    expect(await storage.exists(theirs), isTrue);

    storage.full = false;
    await takeTheirs();
    await settleUntil(
      tester,
      () => !storage.files.containsKey(theirs),
      pump: const Duration(milliseconds: 100),
    );
    expect(await storage.readText(mine), 'theirs');
    expect(await storage.exists(theirs), isFalse);
    // Settings asks the gh tool for a token and gives it five seconds.
    await tester.pump(const Duration(seconds: 6));
  });
}
