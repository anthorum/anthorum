import 'dart:io';

import 'package:anthorum/app_mobile/add_to_box_flow.dart';
import 'package:anthorum/box_facts.dart';
import 'package:anthorum/group_spaces.dart';
import 'package:anthorum/p2p/sync_overview.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/person_sheet.dart';
import 'package:anthorum/widgets/settings/sync_overview_page.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        GroupMember,
        GroupRole,
        joinMembers,
        readGroupMe,
        readGroupSpace,
        writeGroupMe;
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/flow_host.dart';
import '../support/memory_vault.dart';
import '../support/settle.dart';
import '../support/temp_dir.dart';

/// The home screen as a person's sheet sees it. It cannot switch boxes.
class _Host implements AddToBoxHost {
  _Host(this.workspace, this.vaultRegistry);

  @override
  late BuildContext context;
  @override
  final WorkspaceController workspace;
  @override
  final VaultRegistry vaultRegistry;

  final actions = SyncActions(setTags: (_, _) async {});

  Future<SyncOverview> load() async => SyncOverview.build(
    vaultRegistry.entries,
    activeId: vaultRegistry.activeId,
    waiting: const {},
    facts: {
      for (final box in await boxFacts(vaultRegistry.entries))
        box.entry.id: box,
    },
  );

  @override
  bool get mounted => true;
  @override
  bool get dirty => false;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('a person of a box that is not open goes to reads and to '
      'comments, and only the owner changes that', (tester) async {
    tester.view.physicalSize = const Size(360, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late Directory dir;
    late VaultRegistry registry;
    late VaultEntry journal, family;
    late String owner;
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('person-sheet-');
      Future<VaultEntry> box(String id, String name) async {
        final path = '${dir.path}/$id';
        await Directory(path).create();
        return VaultEntry(id: id, name: name, path: path);
      }

      journal = await box('journal', 'Journal');
      family = await box('family', 'Family tree');
      await shareOwnVault(family.storage, name: family.name, you: 'Ana');
      owner = (await readGroupMe(family.storage))!;
      await joinMembers(
        family.storage,
        const GroupMember(id: 'marco', name: 'Marco', knowsRoles: true),
      );
      await writeGroupMe(family.storage, owner);
      registry = VaultRegistry(
        File('${dir.path}/vaults.json'),
        [journal, family],
        journal.id,
        deviceId: 'this-device',
      );
    });
    addTearDown(() => tester.runAsync(() => deleteTempDir(dir)));
    final host = _Host(
      StillWorkspace(MemoryVault())..entry = journal,
      registry,
    );
    final flow = AddToBoxFlow(host);
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(Brightness.light),
        home: Builder(
          builder: (context) {
            host.context = context;
            return SyncOverviewPage(
              boxes: true,
              load: host.load,
              actions: host.actions,
              onPerson: (id, person) => flow.showPerson(
                registry.entries.firstWhere((e) => e.id == id),
                person,
              ),
            );
          },
        ),
      ),
    );

    // Lets the real file reads finish until [finder] is on the screen.
    Future<void> see(Finder finder) async {
      await settleUntil(
        tester,
        () => finder.evaluate().isNotEmpty,
        pump: const Duration(milliseconds: 100),
      );
      await tester.pump(const Duration(milliseconds: 500));
    }

    Future<void> tap(Finder finder) async {
      await see(finder);
      await tester.tap(finder);
      await tester.pump();
    }

    Finder right(String words) => find.descendant(
      of: find.byType(PersonSheet),
      matching: find.widgetWithText(AppTile, words),
    );
    Future<bool> reads() async => (await tester.runAsync(
      () async => (await readGroupSpace(family.storage))!.readsOnly('marco'),
    ))!;

    await tap(find.text('Marco'));
    await tap(right('Reads only'));
    await see(find.textContaining('reads · '));
    expect(await reads(), isTrue);
    expect(registry.activeId, journal.id);

    await tap(find.text('Marco'));
    await tap(right('Can comment'));
    await see(find.textContaining('can comment · '));
    final marked = await tester.runAsync(() => readGroupSpace(family.storage));
    expect(marked!.commentsOnly('marco'), isTrue);

    // The same box on the device of someone who is not its owner.
    await tester.runAsync(() => writeGroupMe(family.storage, 'marco'));
    await tap(find.text('Marco'));
    await see(find.text('Only the owner of this box can change this'));
    expect(tester.widget<AppTile>(right('Can edit')).enabled, isFalse);
    await tester.tap(right('Can edit'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(PersonSheet), findsOneWidget);
    expect(await reads(), isTrue);
    final space = await tester.runAsync(() => readGroupSpace(family.storage));
    expect(space!.member('marco')!.role, GroupRole.read);
  });
}
