import 'dart:convert';
import 'dart:io';

import 'package:anthorum/app_mobile/group_flow.dart';
import 'package:anthorum/group_spaces.dart';
import 'package:anthorum/vault_facts.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/group_sheet.dart';
import 'package:anthorum/widgets/vault_page.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        GroupMember,
        VaultIndex,
        joinMembers,
        markGroupLeft,
        readGroupMe,
        readGroupSpace,
        writeGroupMe;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/flow_host.dart';
import '../support/memory_vault.dart';
import '../support/temp_dir.dart';

class _Host implements GroupHost {
  _Host(this.context, this.workspace);

  @override
  final BuildContext context;
  @override
  final WorkspaceController workspace;
  @override
  bool get mounted => true;
  @override
  bool get dirty => false;
  @override
  void queueCloudSync() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// "Add a person" on a box of one's own: the same box gets the record.
void main() {
  testWidgets('asks once, and the box keeps its pages', (tester) async {
    final storage = MemoryVault();
    final page = utf8.encode('Our plan.');
    await storage.writeBytes('notes/plan.typ', page);
    final workspace = StillWorkspace(storage)
      ..index = const VaultIndex(notesByPath: {}, backlinksByTarget: {});
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (inside) {
              context = inside;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    final flow = GroupFlow(_Host(context, workspace));

    var answer = flow.addPerson();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await answer, isFalse);
    expect(await readGroupSpace(storage), isNull);

    answer = flow.addPerson();
    await tester.pumpAndSettle();
    expect(find.byType(AddPersonDialog), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Marco');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Add a person'));
    await tester.pumpAndSettle();
    expect(await answer, isTrue);

    final space = (await readGroupSpace(storage))!;
    expect(space.name, 'V');
    expect(space.ownerId, await readGroupMe(storage));
    expect(await storage.readBytes('notes/plan.typ'), page);

    // Already shared: no second question.
    expect(await flow.addPerson(), isTrue);
    expect(find.byType(AddPersonDialog), findsNothing);
  });

  testWidgets('says how many pages the person will get', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: AddPersonDialog(name: 'Trip', pages: 42)),
    );
    expect(find.textContaining('all its 42 pages'), findsOneWidget);
  });

  testWidgets('a person comes and goes, the box stays the same', (tester) async {
    late VaultRegistry registry;
    late VaultEntry entry;
    Future<VaultFacts> facts() async => VaultFacts(
      entry,
      group: (await groupSpaces(registry.entries))[entry.id],
      me: await readGroupMe(entry.storage),
    );
    late VaultFacts withAna, after;
    await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('add-person-');
      addTearDown(() => deleteTempDir(dir));
      registry = VaultRegistry(File('${dir.path}/vaults.json'), [], '');
      entry = await registry.createAppLocal('Trip', supportDirectory: dir);
      await entry.storage.writeText('notes/plan.typ', 'Our plan.');
      final path = entry.path;

      await shareOwnVault(entry.storage, name: entry.name, you: 'Marco');
      final owner = (await readGroupMe(entry.storage))!;
      await joinMembers(
        entry.storage,
        const GroupMember(id: 'ana', name: 'Ana', knowsRoles: true),
      );
      // joinMembers is the joining side; here this device stays the owner.
      await writeGroupMe(entry.storage, owner);
      expect(registry.entries.single.id, entry.id);
      expect(registry.entries.single.path, path);
      expect(await entry.storage.readText('notes/plan.typ'), 'Our plan.');
      withAna = await facts();
      await markGroupLeft(entry.storage, 'ana', now: DateTime.now());
      after = await facts();
    });

    Future<void> show(VaultFacts facts) => tester.pumpWidget(
      MaterialApp(
        home: VaultPage(
          facts: facts,
          isOpen: true,
          device: 'phone',
          status: 'Open',
          backupLine: '',
          actions: VaultPageActions(share: () {}),
        ),
      ),
    );
    await show(withAna);
    expect(find.text('Ana'), findsOneWidget);
    expect(find.textContaining('Can edit'), findsOneWidget);
    expect(withAna.line('phone'), 'This phone · with Ana');

    await show(after);
    expect(find.text('Only you'), findsOneWidget);
    expect(find.text('Add a person'), findsOneWidget);
    expect(find.text('Ana'), findsNothing);
    expect(after.line('phone'), 'Only on this phone');
  });
}
