// W63.8 (#48.10): the vaults sheet sits next to "Delete permanently", so each
// menu entry must reach exactly its own callback.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/vaults_sheet.dart';

const _active = VaultEntry(id: 'a', name: 'Active', path: '/v/a');
const _tree = VaultEntry(
  id: 't',
  name: 'Phone',
  path: '',
  storageKind: 'android-tree',
  treeUri: 'content://x/tree/primary%3ADownload%2FTyLog',
);

Future<List<String>> _pump(WidgetTester tester, {bool move = true}) async {
  final calls = <String>[];
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showModalBottomSheet<void>(
            context: context,
            builder: (_) => VaultsSheet(
              vaults: const [_active, _tree],
              activeVaultId: 'a',
              onAddVault: () => calls.add('add'),
              onSwitchVault: (e) => calls.add('switch ${e.id}'),
              onForgetVault: (e) => calls.add('forget ${e.id}'),
              onDeleteVault: (e) => calls.add('delete ${e.id}'),
              onMoveToAppStorage: move
                  ? (e) => calls.add('move ${e.id}')
                  : null,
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

Future<void> _menu(WidgetTester tester, int row, String item) async {
  await tester.tap(find.byTooltip('Vault actions').at(row));
  await tester.pumpAndSettle();
  await tester.tap(find.text(item));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('each menu entry calls only its own action', (tester) async {
    for (final (item, want) in [
      ('Disconnect (keep files)', 'forget t'),
      ('Delete permanently…', 'delete t'),
      ('Move to app storage', 'move t'),
    ]) {
      final calls = await _pump(tester);
      await _menu(tester, 1, item);
      expect(calls, [want], reason: item);
      expect(find.text('Vaults'), findsNothing, reason: 'sheet closes');
    }
  });

  testWidgets('active vault is not a switch target; others are', (
    tester,
  ) async {
    final calls = await _pump(tester);
    expect(find.text('Internal storage/Download/TyLog'), findsOneWidget);
    await tester.tap(find.text('Active'));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    await tester.tap(find.text('Phone'));
    await tester.pumpAndSettle();
    expect(calls, ['switch t']);
  });

  testWidgets('move is offered only for an android-tree vault with a handler', (
    tester,
  ) async {
    await _pump(tester);
    await tester.tap(find.byTooltip('Vault actions').at(0));
    await tester.pumpAndSettle();
    expect(find.text('Move to app storage'), findsNothing);
    await tester.tapAt(Offset.zero); // closes the menu
    await tester.pumpAndSettle();
    await tester.tapAt(Offset.zero); // closes the sheet
    await tester.pumpAndSettle();
    expect(find.byType(VaultsSheet), findsNothing);

    final calls = await _pump(tester, move: false);
    await tester.tap(find.byTooltip('Vault actions').at(0));
    await tester.pumpAndSettle();
    expect(find.text('Move to app storage'), findsNothing);
    expect(calls, isEmpty);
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
