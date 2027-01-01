import 'dart:io';

import 'package:anthorum/app_mobile/add_to_box_flow.dart';
import 'package:anthorum/box_facts.dart';
import 'package:anthorum/group_spaces.dart';
import 'package:anthorum/p2p/peer_entry.dart';
import 'package:anthorum/p2p/sync_overview.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/add_to_box_page.dart';
import 'package:anthorum/widgets/settings/sync_overview_page.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        GroupMember,
        groupDeviceId,
        joinMembers,
        readGroupMe,
        readGroupSpace,
        writeGroupMe;
import 'package:anthorum_ui/ds/constants.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/flow_host.dart';
import '../support/memory_vault.dart';
import '../support/settle.dart';
import '../support/temp_dir.dart';

/// The home screen as the Add page sees it. It cannot switch boxes: a flow
/// that tries to fails the test.
class _Host implements AddToBoxHost {
  _Host(this.workspace, this.vaultRegistry);

  @override
  late BuildContext context;
  @override
  final WorkspaceController workspace;
  @override
  final VaultRegistry vaultRegistry;

  /// What was offered: a box and the devices.
  final given = <String>[];

  late final actions = SyncActions(
    setTags: (_, _) async {},
    giveVault: (vault, nodes) async {
      given.add('$vault: ${nodes.join(', ')}');
      return nodes.length;
    },
  );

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
  ({SyncActions actions, Future<SyncOverview> Function() load}) syncPages(
    VaultRegistry registry,
  ) => (actions: actions, load: load);
  @override
  bool get mounted => true;
  @override
  bool get dirty => false;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('a box that is not open goes to a known device and a known '
      'person, and the open box stays', (tester) async {
    tester.view.physicalSize = const Size(360, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late Directory dir;
    late VaultRegistry registry;
    late VaultEntry journal, thesis;
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('add-to-box-');
      Future<VaultEntry> box(String id, String name, [String? peer]) async {
        final path = '${dir.path}/$id';
        await Directory(path).create();
        return VaultEntry(
          id: id,
          name: name,
          path: path,
          peers: [
            if (peer != null)
              PeerEntry(
                nodeId: peer,
                name: peer == 'tablet' ? 'Old tablet' : "Marco's phone",
                pairedAt: DateTime.utc(2026),
              ),
          ],
        );
      }

      journal = await box('journal', 'Journal', 'tablet');
      final family = await box('family', 'Family tree', 'marco');
      thesis = await box('thesis', 'Thesis');
      await shareOwnVault(family.storage, name: family.name, you: 'Ana');
      final me = (await readGroupMe(family.storage))!;
      await joinMembers(
        family.storage,
        GroupMember(
          id: 'marco',
          name: 'Marco',
          devices: {groupDeviceId('marco'): "Marco's phone"},
        ),
      );
      await writeGroupMe(family.storage, me);
      // Another Marco, in another box: a second person, not the first one's
      // second device.
      final course = await box('course', 'Course');
      await shareOwnVault(course.storage, name: course.name, you: 'Ana');
      await joinMembers(
        course.storage,
        GroupMember(
          id: 'marco-2',
          name: 'Marco',
          devices: {groupDeviceId('other'): 'Other phone'},
        ),
      );
      await writeGroupMe(course.storage, me);
      registry = VaultRegistry(
        File('${dir.path}/vaults.json'),
        [journal, family, thesis, course],
        journal.id,
        deviceId: 'this-device',
      );
    });
    addTearDown(() => tester.runAsync(() => deleteTempDir(dir)));
    final workspace = StillWorkspace(MemoryVault())..entry = journal;
    final open = workspace.vault;
    final host = _Host(workspace, registry);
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
              onAdd: (id) =>
                  flow.show(registry.entries.firstWhere((e) => e.id == id)),
            );
          },
        ),
      ),
    );

    Future<void> tap(Finder finder) async {
      await settleUntil(
        tester,
        () => finder.evaluate().isNotEmpty,
        pump: const Duration(milliseconds: 100),
      );
      // The page or sheet is still on its way in.
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(finder);
      await tester.pump();
    }

    Finder onPage(String text) => find.descendant(
      of: find.byType(AddToBoxPage),
      matching: find.text(text),
    );

    await tap(
      find.descendant(
        of: find.widgetWithText(BoxCard, 'Thesis'),
        matching: find.text('Add a device or a person'),
      ),
    );
    await tap(onPage('Old tablet'));
    await settleUntil(tester, () => host.given.isNotEmpty);

    await settleUntil(
      tester,
      () => onPage('Marco').evaluate().isNotEmpty,
      pump: const Duration(milliseconds: 100),
    );
    expect(onPage('Marco'), findsNWidgets(2));
    await tap(onPage('Marco').first);
    await settleUntil(
      tester,
      () => find.byType(TextField).evaluate().isNotEmpty,
      pump: const Duration(milliseconds: 100),
    );
    await tester.enterText(find.byType(TextField), 'Ana');
    await tester.pump();
    await tap(find.widgetWithText(FilledButton, 'Add a person'));
    await settleUntil(
      tester,
      () => host.given.length == 2,
      pump: const Duration(milliseconds: 100),
    );

    expect(host.given, ['thesis: tablet', 'thesis: marco']);
    await tester.runAsync(() async {
      final space = (await readGroupSpace(thesis.storage))!;
      expect(space.members.map((m) => m.name), ['Ana', 'Marco']);
      expect(await readGroupMe(thesis.storage), space.ownerId);
    });

    // Give it a box, on the device's card, leads to the same page.
    await tester.pageBack();
    await tap(find.text('Devices · 2'));
    await tap(
      find.descendant(
        of: find.widgetWithText(DeviceCard, 'Old tablet'),
        matching: find.text('Give it a box'),
      ),
    );
    await tap(
      find.descendant(
        of: find.byType(GiveVaultSheet),
        matching: find.text('Thesis'),
      ),
    );
    await settleUntil(
      tester,
      () => find.byType(AddToBoxPage).evaluate().isNotEmpty,
      pump: const Duration(milliseconds: 100),
    );
    expect(find.byType(AddToBoxPage), findsOneWidget);

    expect(registry.activeId, 'journal');
    expect(workspace.entry, same(journal));
    expect(workspace.vault, same(open));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });
}
