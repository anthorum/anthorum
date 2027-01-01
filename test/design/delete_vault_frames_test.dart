// frames: delete_vault_dialog, delete_vault_blocked, recently_deleted
import 'dart:convert';
import 'dart:io';

import 'package:anthorum/p2p/peer_entry.dart';
import 'package:anthorum/thing_delete.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_bin.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/delete_vault_dialog.dart';
import 'package:anthorum/widgets/recently_deleted_page.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum/widgets/settings/settings_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/settle.dart';
import '../support/temp_dir.dart';
import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

const _name = 'Trip together Lisbon Madrid December';

Map<String, Object?> _spec(String frame, Brightness brightness) =>
    (jsonDecode(
              File(
                'design/figcraft/specs/${frame}_${brightness.name}.json',
              ).readAsStringSync(),
            )
            as Map)
        .cast<String, Object?>();

Future<void> _app(
  WidgetTester tester,
  Brightness brightness,
  Widget home,
) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(theme: anthorumTheme(brightness), home: home),
  );
}

/// A vault of eight pages with a second phone.
VaultEntry _trip(Directory root, String name) {
  final folder = Directory('${root.path}/vaults/trip')
    ..createSync(recursive: true);
  for (var i = 0; i < 8; i++) {
    File('${folder.path}/notes/Page $i.typ')
      ..createSync(recursive: true)
      ..writeAsStringSync('page');
  }
  return VaultEntry(
    id: 'trip',
    name: name,
    path: folder.path,
    storageKind: 'app-local',
    peers: [
      PeerEntry(nodeId: 'n', name: 'Phone', pairedAt: DateTime.utc(2026)),
    ],
  );
}

Directory _root() {
  final root = Directory.systemTemp.createTempSync('delete-frame');
  addTearDown(() => deleteTempDir(root));
  return root;
}

void main() {
  Future<Future<bool>> ask(
    WidgetTester tester,
    Brightness brightness,
    String name,
  ) async {
    final entry = _trip(_root(), name);
    await _app(tester, brightness, const Scaffold());
    final answer = askDeleteVault(tester.element(find.byType(Scaffold)), entry);
    await settleUntil(
      tester,
      () => find.byType(AlertDialog).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    return answer;
  }

  bool enabled(WidgetTester tester) =>
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Delete'))
          .onPressed !=
      null;

  testWidgets('a long name is deleted by typing delete', (tester) async {
    final answer = await ask(tester, Brightness.light, _name);
    expect(find.text('Delete “$_name”?'), findsOneWidget);
    expect(find.textContaining('Type delete to confirm.'), findsOneWidget);
    expect(find.textContaining('leave this phone'), findsOneWidget);
    expect(find.textContaining('keeps its copy'), findsOneWidget);
    expect(enabled(tester), isFalse);
    for (final wrong in [_name, 'delet']) {
      await tester.enterText(find.byType(TextField), wrong);
      await tester.pump();
      expect(enabled(tester), isFalse);
    }
    await tester.enterText(find.byType(TextField), ' Delete ');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(await answer, isTrue);
  });

  testWidgets('Keep it deletes nothing', (tester) async {
    final answer = await ask(tester, Brightness.light, _name);
    await tester.tap(find.text('Keep it'));
    await tester.pumpAndSettle();
    expect(await answer, isFalse);
  });

  for (final brightness in Brightness.values) {
    testWidgets('delete_vault_blocked ${brightness.name} frame: a vault that '
        'holds another says why and what to do', (tester) async {
      final root = _root();
      final trip = _trip(root, 'Trip together');
      final inner = Directory('${trip.path}/recipes')..createSync();
      final registry = VaultRegistry(File('${root.path}/vaults.json'), [
        trip,
        VaultEntry(id: 'inner', name: 'Recipes', path: inner.path),
      ], 'trip');
      await _app(tester, brightness, const Scaffold());
      final answer = askDeleteVault(
        tester.element(find.byType(Scaffold)),
        trip,
        registry: registry,
      );
      await settleUntil(
        tester,
        () => find.byType(AlertDialog).evaluate().isNotEmpty,
      );
      expect(
        find.text('“Trip together” can\'t be deleted yet'),
        findsOneWidget,
      );
      expect(find.textContaining('Delete “Recipes” first'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      await tester.pumpAndSettle();
      final result = compareScreen(
        tester,
        frameDigest(_spec('delete_vault_blocked', brightness)),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(await answer, isFalse);
    });
  }

  testWidgets('a deleted trip is in Recently deleted and comes back', (
    tester,
  ) async {
    final root = _root();
    final vault = Vault(Directory('${root.path}/mine')..createSync());
    await tester.runAsync(() async {
      await vault.storage.writeText('notes/trip.typ', 'Lisbon');
      await deleteThingFiles(
        vault,
        const ThingPlan(
          NoteRef(
            id: 'trip',
            title: 'Lisbon in May',
            path: 'notes/trip.typ',
            outgoingLinks: [],
          ),
          ['notes/trip.typ'],
          [],
          0,
        ),
        device: 'phone',
        deletePage: (path, _) async {
          await vault.deleteNote(path);
          return true;
        },
      );
    });
    var back = 0;
    await _app(
      tester,
      Brightness.light,
      RecentlyDeletedPage(
        registry: VaultRegistry(File('${root.path}/vaults.json'), [], ''),
        open: vault,
        onThingBack: (_) async => back++,
      ),
    );
    await settleUntil(
      tester,
      () => find.text('Lisbon in May').evaluate().isNotEmpty,
    );
    // No wider than a list on a wide window, Put back near its words.
    expect(
      tester.widget<SettingsPage>(find.byType(SettingsPage)).asList,
      isTrue,
    );
    expect(find.text('Removed for good in 30 days'), findsOneWidget);
    // Two quick taps put it back once.
    await tester.tap(find.text('Put back'));
    await tester.tap(find.text('Put back'));
    await settleUntil(
      tester,
      () => find.text('Nothing deleted lately').evaluate().isNotEmpty,
    );
    expect(back, 1);
    expect(find.textContaining('Could not'), findsNothing);
    expect(
      File('${root.path}/mine/notes/trip.typ').readAsStringSync(),
      'Lisbon',
    );
  });

  for (final brightness in Brightness.values) {
    testWidgets('delete_vault_dialog ${brightness.name} frame', (tester) async {
      await ask(tester, brightness, 'Trip together');
      final result = compareScreen(
        tester,
        frameDigest(_spec('delete_vault_dialog', brightness)),
        brightness: brightness,
        unordered: const {'Keep it'},
      );
      expect(result.ok, isTrue, reason: result.toString());
    });

    testWidgets('recently_deleted ${brightness.name} frame', (tester) async {
      final root = _root();
      final entry = _trip(root, 'Trip together');
      var now = DateTime.utc(2026, 12, 1);
      final bin = VaultBin(File('${root.path}/deleted.json'), clock: () => now);
      // Real files: made outside the test's clock, as its saves wait there.
      final registry = (await tester.runAsync(() async {
        final registry = VaultRegistry(File('${root.path}/vaults.json'), [
          entry,
        ], 'trip');
        await bin.remove(registry, entry);
        return registry;
      }))!;
      now = now.add(const Duration(days: 2));
      await _app(
        tester,
        brightness,
        RecentlyDeletedPage(registry: registry, bin: bin, now: now),
      );
      await settleUntil(
        tester,
        () => find.text('Put back').evaluate().isNotEmpty,
      );
      final result = compareScreen(
        tester,
        frameDigest(_spec('recently_deleted', brightness)),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
      await tester.tap(find.text('Put back'));
      await settleUntil(
        tester,
        () => find.text('Nothing deleted lately').evaluate().isNotEmpty,
      );
      expect(File('${entry.path}/notes/Page 0.typ').existsSync(), isTrue);
    });
  }
}
