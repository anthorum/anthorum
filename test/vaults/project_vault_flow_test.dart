// A project's page: "Move to its own vault" and "Put back", on real folders.

import 'dart:io';

import 'package:anthorum/app_mobile/project_vault_flow.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/app_mobile/note_text.dart' show canDeletePage;
import 'package:anthorum/thing_delete.dart' show canDeleteThing;
import 'package:anthorum/things.dart';
import 'package:anthorum/project_vaults.dart' show makeProjectVault;
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_bin.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show GroupMember, GroupSpace, createGroupSpace, markGroupLeft, writeGroupMe;
import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/project_vault.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/scan_inspector.dart';
import '../support/temp_dir.dart';

String _page(String id, String title, {String more = '', String body = ''}) =>
    '#import "/_system/anthorum.typ" as anthorum\n\n'
    '#show: anthorum.note.with(id: "$id", title: "$title"$more)\n\n'
    '= $title\n\n$body\n';

const _shed = 'notes/shed.typ', _roof = 'notes/roof.typ';

/// The home screen as this flow sees it.
class _Host implements ProjectVaultHost {
  _Host(this.context, this.workspace, this.vaultRegistry);

  @override
  final BuildContext context;
  @override
  final WorkspaceController workspace;
  @override
  final VaultRegistry vaultRegistry;

  final switched = <String>[], removed = <String>[], opened = <String>[];

  /// The other device sends this file until its vault is left.
  File? arriving;
  var left = <String>[], syncs = 0;

  @override
  Future<void> leaveClosedVault(String id) async {
    left.add(id);
    arriving?.writeAsStringSync(_page('late', 'Late idea'));
  }

  @override
  Future<void> syncClosedP2p() async => syncs++;
  var mayLeave = true, removes = true;

  @override
  bool get mounted => context.mounted;
  @override
  bool get dirty => false;
  @override
  Future<bool> save({bool syncAfter = true}) async => true;
  @override
  Future<void> openPath(String path) async => opened.add(path);
  @override
  Future<void> switchVault(VaultEntry entry) async => switched.add(entry.name);
  @override
  Future<bool> leavePages(Set<String> pages) async => mayLeave;
  @override
  Future<int> giveVault(String vaultId, List<String> nodeIds) async => 0;
  @override
  Future<bool> removeVault(
    VaultEntry entry, {
    Future<void> Function()? onBack,
    bool quiet = false,
  }) async {
    if (removes) removed.add(entry.name);
    return removes;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory folder;
  late WorkspaceController workspace;
  late VaultRegistry registry;
  late _Host host;
  late ProjectVaultFlow flow;

  File inMain(String path) => File('${folder.path}/Main/$path');
  NoteRef page(String path) => workspace.index!.notesByPath[path]!;

  /// Lets the disk and the screen take turns until [done].
  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 500; i++) {
      if (done()) return;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    fail('it did not happen');
  }

  Future<void> start(WidgetTester tester) async {
    late BuildContext inside;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              inside = context;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    await tester.runAsync(() async {
      folder = await Directory.systemTemp.createTemp('project_flow_');
      final main = Vault(Directory('${folder.path}/Main'));
      await main.ensureCreated();
      await main.storage.writeText(
        _shed,
        _page('shed', 'Garden shed', more: ', kind: "project"'),
      );
      await main.storage.writeText(
        _roof,
        _page(
          'roof',
          'Roof ideas',
          more: ', properties: ("part_of": ("[[shed|Garden shed]]",))',
        ),
      );
      await main.storage.writeText('notes/tea.typ', _page('tea', 'Tea'));
      registry = VaultRegistry(
        File('${folder.path}/vaults.json'),
        [],
        '',
        deviceId: 'dev1',
      );
      final entry = await registry.add('${folder.path}/Main');
      registry.activeId = entry.id;
      workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        inspector: ScanInspector(),
        reconcileTasks: (_) async {},
        databaseForVault: (_) async => null,
        useForegroundService: false,
      );
      host = _Host(inside, workspace, registry);
      flow = ProjectVaultFlow(host);
      workspace.projectVaultFolder = flow.folderOf;
      await workspace.openVault(entry, storage: main.storage);
      await workspace.refreshIndex(always: true);
    });
    addTearDown(() async {
      await tester.runAsync(() async {
        workspace.dispose();
        await deleteTempDir(folder);
      });
    });
  }

  /// Starts [work] on the real clock; the answer says whether it has ended.
  Future<bool Function()> begin(
    WidgetTester tester,
    Future<void> Function() work,
  ) async {
    var ended = false;
    await tester.runAsync(() async {
      work().whenComplete(() => ended = true).ignore();
    });
    return () => ended;
  }

  Future<void> move(WidgetTester tester, {bool keep = false}) async {
    final done = await begin(tester, () => flow.moveOut(page(_shed)));
    final go = find.byKey(const Key('project-vault-go'));
    await until(tester, () => go.evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    if (keep) {
      final box = find.byKey(const Key('project-vault-keep'));
      await tester.ensureVisible(box);
      await tester.tap(box);
      await tester.pumpAndSettle();
    }
    await tester.ensureVisible(go);
    await tester.pumpAndSettle();
    await tester.tap(go);
    await until(tester, done);
    await tester.runAsync(() => workspace.refreshIndex(always: true));
    await tester.pump();
  }

  Future<void> putBack(WidgetTester tester) async {
    ScaffoldMessenger.of(host.context).removeCurrentSnackBar();
    final done = await begin(tester, () => flow.putBack(page(_shed)));
    await until(
      tester,
      () => find.text('Put Garden shed back?').evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Put back'));
    await until(tester, done);
    await tester.pump();
  }

  testWidgets('a project moves out, is found from here, and comes back', (
    tester,
  ) async {
    await start(tester);
    final before = inMain(_roof).readAsStringSync();
    await move(tester);

    expect(find.textContaining('is in the box Garden shed now'), findsOne);
    expect(inMain(_roof).existsSync(), isFalse);
    expect(
      File('${folder.path}/Garden shed/$_roof').readAsStringSync(),
      before,
    );
    expect(registry.entries.map((e) => e.name), ['Main', 'Garden shed']);

    final stub = page(_shed), id = ownVaultOf(stub)!;
    final notes = workspace.index!.notesByPath;
    expect(notes['ext/$id/$_roof']?.title, 'Roof ideas');
    final things = Things(notes.values);
    expect(things.holds(stub), 'Project · in its own box');
    // Deleting this page would leave the vault with no way back.
    expect(canDeleteThing(stub), isFalse);
    expect(canDeletePage(stub), isFalse);
    expect(canDeletePage(notes['ext/$id/$_roof']!), isFalse);
    // No place for a new page here: its pages are in its own vault.
    expect(things.groups, isEmpty);

    workspace.replaceNote(_shed, inMain(_shed).readAsStringSync());
    expect(workspace.ownVault?.here, isTrue);
    expect(workspace.ownVault?.own, isTrue);
    expect(workspace.noteIsExtension, isTrue);
    await tester.runAsync(() => flow.openOwn(id));
    expect(host.switched, ['Garden shed']);

    // Written in its own vault, it comes back too.
    File(
      '${folder.path}/Garden shed/$_roof',
    ).writeAsStringSync('$before\nSlate.\n');
    await putBack(tester);
    expect(find.textContaining('stays in Recently deleted'), findsOne);
    expect(inMain(_roof).readAsStringSync(), '$before\nSlate.\n');
    expect(host.removed, ['Garden shed']);
    await tester.runAsync(() => workspace.refreshIndex(always: true));
    expect(ownVaultOf(page(_shed)), isNull);
    expect(canDeletePage(page(_shed)), isTrue);
    expect(workspace.mounts, isEmpty);
    await tester.pumpAndSettle();
  });

  testWidgets('a page that is still arriving comes back too', (tester) async {
    await start(tester);
    await move(tester);
    host.arriving = File('${folder.path}/Garden shed/notes/late.typ');
    await putBack(tester);
    expect(host.left, [registry.entries.last.id]);
    expect(inMain('notes/late.typ').existsSync(), isTrue);
    expect(host.syncs, 0);
    await tester.pumpAndSettle();
  });

  testWidgets('a copy leaves the pages here', (tester) async {
    await start(tester);
    await move(tester, keep: true);
    expect(find.textContaining('is copied to the box'), findsOne);
    expect(inMain(_roof).existsSync(), isTrue);
    expect(File('${folder.path}/Garden shed/$_roof').existsSync(), isTrue);
    expect(ownVaultOf(page(_shed)), isNull);
    await tester.pumpAndSettle();
  });

  testWidgets('a page that could not be saved stops the move', (tester) async {
    await start(tester);
    host.mayLeave = false;
    await move(tester);
    expect(find.text('Could not save the open page.'), findsOne);
    expect(registry.entries, hasLength(1));
    expect(inMain(_roof).existsSync(), isTrue);
    await tester.pumpAndSettle();
  });

  testWidgets('a new box keeps off the place of a deleted one', (tester) async {
    await start(tester);
    await tester.runAsync(() async {
      final first = await makeProjectVault(registry, registry.active, 'Shed');
      await VaultBin.of(registry).remove(registry, first);
      expect(Directory(first.path).existsSync(), isFalse);
      final second = await makeProjectVault(registry, registry.active, 'Shed');
      expect(second.path, '${first.path} 2');
    });
  });

  testWidgets('without its vault on this device nothing is put back', (
    tester,
  ) async {
    await start(tester);
    await move(tester);
    registry.entries.removeWhere((entry) => entry.name == 'Garden shed');
    await tester.runAsync(() => workspace.reloadMounts());
    workspace.replaceNote(_shed, inMain(_shed).readAsStringSync());
    expect(workspace.ownVault?.here, isFalse);
    ScaffoldMessenger.of(host.context).removeCurrentSnackBar();
    final done = await begin(tester, () => flow.putBack(page(_shed)));
    await until(tester, done);
    await tester.pump();
    expect(find.textContaining('is not on this device'), findsOne);
    expect(host.removed, isEmpty);
    await tester.pumpAndSettle();
  });

  testWidgets('a vault that could not be deleted is not called deleted', (
    tester,
  ) async {
    await start(tester);
    await move(tester);
    host.removes = false;
    await putBack(tester);
    expect(find.textContaining('could not be deleted'), findsOne);
    expect(find.textContaining('Recently deleted'), findsNothing);
    await tester.pumpAndSettle();
  });

  testWidgets('a vault that others are in says how the project comes back', (
    tester,
  ) async {
    await start(tester);
    await move(tester);
    await tester.runAsync(
      () => createGroupSpace(
        registry.entries.firstWhere((e) => e.name == 'Garden shed').storage,
        const GroupSpace(
          id: 'g1',
          name: 'Garden shed',
          members: [
            GroupMember(id: 'ann', name: 'Ann'),
            GroupMember(id: 'ben', name: 'Ben'),
          ],
        ),
      ),
    );
    ScaffoldMessenger.of(host.context).removeCurrentSnackBar();
    final done = await begin(tester, () => flow.putBack(page(_shed)));
    await until(tester, done);
    await tester.pump();
    // Leaving it moves the copy here, too.
    expect(find.textContaining('back from Recently deleted'), findsOne);
    expect(host.removed, isEmpty);
    await tester.pumpAndSettle();
  });

  testWidgets('a vault that is not all here yet says so', (tester) async {
    await start(tester);
    await move(tester);
    Directory('${folder.path}/Garden shed/notes').deleteSync(recursive: true);
    await putBack(tester);
    expect(find.textContaining('Let the box sync first'), findsOne);
    expect(host.syncs, 1);
    expect(ownVaultOf(page(_shed)), isNotNull);
    expect(host.removed, isEmpty);
    await tester.pumpAndSettle();
  });

  testWidgets('a project does not leave a vault of several people', (
    tester,
  ) async {
    await start(tester);
    expect(workspace.groupShared, isFalse);
    await tester.runAsync(() async {
      await createGroupSpace(
        registry.active.storage,
        const GroupSpace(
          id: 'g1',
          name: 'Main',
          members: [
            GroupMember(id: 'ann', name: 'Ann'),
            GroupMember(id: 'ben', name: 'Ben'),
          ],
        ),
      );
      await workspace.reloadGroupRole();
    });
    expect(workspace.groupShared, isTrue);
    final done = await begin(tester, () => flow.moveOut(page(_shed)));
    await until(tester, done);
    await tester.pump();
    expect(find.textContaining('cannot move out of a shared box'), findsOne);
    expect(registry.entries, hasLength(1));
    expect(inMain(_roof).existsSync(), isTrue);

    // Ann leaves and keeps the vault: it is her own now.
    await tester.runAsync(() async {
      await writeGroupMe(registry.active.storage, 'ann');
      await markGroupLeft(registry.active.storage, 'ann', now: DateTime.now());
    });
    ScaffoldMessenger.of(host.context).removeCurrentSnackBar();
    await move(tester);
    expect(inMain(_roof).existsSync(), isFalse);
    final own = registry.entries.last.storage;
    Future<void> share() => createGroupSpace(
      own,
      const GroupSpace(
        id: 'g2',
        name: 'Garden shed',
        members: [
          GroupMember(id: 'ann', name: 'Ann'),
          GroupMember(id: 'ben', name: 'Ben'),
        ],
      ),
    );
    await tester.runAsync(() async {
      await share();
      await writeGroupMe(own, 'ann');
      await markGroupLeft(own, 'ann', now: DateTime.now());
    });
    await putBack(tester);
    expect(inMain(_roof).existsSync(), isTrue);
    await tester.pumpAndSettle();
  });
}
