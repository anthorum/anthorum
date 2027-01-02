// W63.8 (#48.10): each row of the vaults sheet reaches only its own vault, and
// each row of a vault's page only its own action: one of them deletes.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/vault_facts.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/vault_page.dart';
import 'package:anthorum/widgets/vaults_sheet.dart';

const _active = VaultEntry(id: 'a', name: 'Active', path: '/v/a');
const _tree = VaultEntry(
  id: 't',
  name: 'Phone',
  path: '',
  storageKind: 'android-tree',
  treeUri: 'content://x/tree/primary%3ADownload%2FTyLog',
);

Future<List<String>> _pump(WidgetTester tester) async {
  final calls = <String>[];
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showModalBottomSheet<void>(
            context: context,
            builder: (_) => VaultsSheet(
              vaults: const [VaultFacts(_active), VaultFacts(_tree)],
              activeVaultId: 'a',
              onAddVault: () => calls.add('add'),
              onVault: (e) => calls.add('vault ${e.id}'),
              onAbout: (e) => calls.add('about ${e.id}'),
              onScan: () => calls.add('scan'),
            ),
          ),
          child: const Text('open'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return calls;
}

void main() {
  testWidgets('each row opens only its own vault, the open one too', (
    tester,
  ) async {
    for (final (name, want) in [('Active', 'vault a'), ('Phone', 'vault t')]) {
      final calls = await _pump(tester);
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
      expect(calls, [want], reason: name);
      expect(find.text('Boxes'), findsNothing, reason: 'sheet closes');
    }
  });

  testWidgets('a box has its page behind a button, and one row makes a box', (
    tester,
  ) async {
    for (final (press, want) in [
      (find.byTooltip('About Phone'), 'about t'),
      (find.text('New box'), 'add'),
      (find.text('Scan a code'), 'scan'),
    ]) {
      final calls = await _pump(tester);
      expect(find.textContaining(RegExp('^New .*box')), findsOneWidget);
      await tester.tap(press);
      await tester.pumpAndSettle();
      expect(calls, [want]);
    }
  });

  testWidgets('each removing row of a page calls only its own action', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final calls = <String>[];
    Future<void> page(VaultPageActions actions) => tester.pumpWidget(
      MaterialApp(
        home: VaultPage(
          facts: const VaultFacts(_tree),
          isOpen: false,
          device: 'phone',
          status: '',
          backupLine: '',
          actions: actions,
        ),
      ),
    );
    await page(
      VaultPageActions(
        open: () => calls.add('open'),
        disconnect: () => calls.add('forget'),
        remove: () => calls.add('delete'),
        moveToAppStorage: () => calls.add('move'),
      ),
    );
    for (final (item, want) in [
      ('Take off this list', 'forget'),
      ('Delete…', 'delete'),
      ('Move to app storage', 'move'),
      ('Open', 'open'),
    ]) {
      calls.clear();
      await tester.tap(find.text(item));
      expect(calls, [want], reason: item);
    }

    await page(const VaultPageActions());
    expect(find.text('Move to app storage'), findsNothing);
    expect(find.text('Take off this list'), findsNothing);
    expect(find.text('Delete…'), findsNothing);
  });

  test('friendlyVaultPath', () {
    expect(
      friendlyVaultPath('content://x/tree/primary%3ADownload%2FTyLog'),
      'Internal storage/Download/TyLog',
    );
    expect(
      friendlyVaultPath(
        'content://x/tree/raw%3A%2Fstorage%2Femulated%2F0%2FDownload%2FV',
      ),
      'Internal storage/Download/V',
    );
    expect(
      friendlyVaultPath('content://x/tree/1A2B-3C4D%3ANotes'),
      'SD card/Notes',
    );
    expect(friendlyVaultPath('/Users/me/vault'), '/Users/me/vault');
  });
}
