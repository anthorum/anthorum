import 'dart:io';

import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/database/note_persistence.dart';
import 'package:anthorum/page_versions.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_core/models.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/journal_vault.dart' show MemoryVaultStorage;
import '../support/settle.dart';

const _path = 'notes/garden.typ';
const _head =
    '#import "/_system/anthorum.typ" as anthorum\n\n'
    '#show: anthorum.note.with(id: "garden", title: "Garden")\n\n';
const _old = 'Tomatoes by the wall.\n\nHerbs at the door.\n';
const _now = 'Herbs at the door.\n\nSeeds in February.\n';

/// The whole way in the app: page menu, list, one version, bring back, Undo.
void main() {
  late AnthorumDatabase db;
  late MemoryVaultStorage storage;
  late dynamic home;

  setUp(() {
    final support = Directory.systemTemp.createTempSync('page-versions');
    addTearDown(() => support.deleteSync(recursive: true));
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => support.path);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  });

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    db = AnthorumDatabase(NativeDatabase.memory());
    storage = MemoryVaultStorage();
    final start = DateTime.now().subtract(const Duration(hours: 3));
    await tester.runAsync(() async {
      for (final (i, body) in [_old, _now].indexed) {
        await persistNoteSource(
          database: db,
          path: _path,
          source: '$_head$body',
          updatedAtMs: start.add(Duration(hours: i)).millisecondsSinceEpoch,
        );
      }
    });
    await storage.writeText(_path, '$_head$_now');
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(startup: () async {}, databaseOpener: () async => db),
      ),
    );
    await tester.pumpAndSettle();
    home = tester.state(find.byType(HomeScreen));
    home.workspace.entry = const VaultEntry(id: 'v', name: 'V', path: '/v');
    home.workspace.vault = Vault.withStorage(storage);
    home.workspace.index = const VaultIndex(
      notesByPath: {
        _path: NoteRef(
          id: 'garden',
          path: _path,
          title: 'Garden',
          outgoingLinks: [],
        ),
      },
      backlinksByTarget: {},
    );
    home.workspace.replaceNote(_path, '$_head$_now');
    home.primaryDestination = 2;
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Page actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Older versions'));
    await tester.pump();
    await settleUntil(
      tester,
      () => find.text('First version').evaluate().isNotEmpty,
      pump: const Duration(milliseconds: 50),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('First version'));
    await tester.pumpAndSettle();
  }

  Future<String> body(WidgetTester tester) async =>
      pageBody((await tester.runAsync(() => storage.readText(_path)))!);

  Future<void> until(WidgetTester tester, String text) async {
    await settleUntil(
      tester,
      () => find.textContaining(text).evaluate().isNotEmpty,
      pump: const Duration(milliseconds: 50),
    );
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(seconds: 10));
  }

  testWidgets('a version comes back, stays undoable, and nothing is lost', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('Bring back this version'));
    await tester.pump();
    await until(tester, 'Brought back');
    expect(await body(tester), _old);

    final versions = (await tester.runAsync(
      () => listPageVersions(
        database: db,
        storage: storage,
        path: _path,
        now: '$_head$_old',
      ),
    ))!;
    expect(versions.map((v) => v.body), [_old, _now, _old]);

    await tester.tap(find.text('Undo'));
    await settleUntil(
      tester,
      () => pageBody(home.workspace.source as String) == _now,
      pump: const Duration(milliseconds: 50),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(await body(tester), _now);
    await close(tester);
  });

  testWidgets('Undo in another vault changes nothing there', (tester) async {
    await open(tester);
    await tester.tap(find.text('Bring back this version'));
    await tester.pump();
    await until(tester, 'Brought back');
    final other = MemoryVaultStorage();
    final there = (await tester.runAsync(() => storage.readText(_path)))!;
    await tester.runAsync(() => other.writeText(_path, there));
    home.workspace.vault = Vault.withStorage(other);
    await tester.tap(find.text('Undo'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(seconds: 1));
    expect(await tester.runAsync(() => other.readText(_path)), there);
    home.workspace.vault = Vault.withStorage(storage);
    await close(tester);
  });

  testWidgets('ticked lines come back into the page as it is', (tester) async {
    await open(tester);
    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Bring back 1 line'));
    await tester.pump();
    await until(tester, 'Brought back');
    final text = await body(tester);
    expect(text, contains('Tomatoes by the wall.'));
    expect(text, contains('Seeds in February.'));
    await close(tester);
  });
}
