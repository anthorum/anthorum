import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_core/anthorum_core.dart' show LocalVaultStorage;

import '../fixtures/typst_project.dart';
import 'temp_dir.dart';

Future<void> _emptyStartup() async {}

/// Mounts the app on a one-note fake vault (with the thesis fixture and a
/// bibliography), opens `notes/chapter.typ` and focuses the editor.
Future<dynamic> mountBlockFlow(WidgetTester tester) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final root = await tester.runAsync(
    () => Directory.systemTemp.createTemp('block-flow-'),
  );
  addTearDown(() => deleteTempDir(root!));
  final storage = LocalVaultStorage(root!);
  await tester.runAsync(() async {
    await storage.writeText(
      'notes/chapter.typ',
      '#import "/_system/tylog.typ" as tylog\n\n#show: tylog.note.with(\n'
          '  id: "chapter",\n  title: "chapter",\n  kind: "note",\n  tags: (),\n)\n\nBody text.\n',
    );
    await storage.writeText(
      '_system/settings/typst-projects.json',
      '[{"root":"projects/thesis","main":"thesis/main.typ"}]',
    );
    for (final entry in typstProjectFixture.entries) {
      await storage.writeText(
        'projects/thesis/thesis/${entry.key}',
        entry.value,
      );
    }
    await storage.writeText(
      'projects/thesis/thesis/references.bib',
      '@article{hitch2005,\n  title = {Working memory in children},\n'
          '  author = {Hitch, Graham},\n  year = {2005}\n}\n',
    );
  });
  await tester.pumpWidget(
    const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
  );
  await tester.pumpAndSettle();
  final dynamic home = tester.state(find.byType(HomeScreen));
  home.workspace.vault = Vault.withStorage(storage);
  home.workspace.index = await tester.runAsync(() => scanVaultStorage(storage));
  home.workspace.notifyListeners();
  await tester.pump();
  final Future<void> opening = home.openReferenceForTesting(
    '#tylog.ref-note("chapter")[chapter]',
  );
  var done = false;
  unawaited(opening.then((_) => done = true));
  for (var i = 0; i < 20 || (!done && i < 400); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(Duration(milliseconds: i < 20 ? 0 : 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  await opening;
  await tester.pump();
  await tester.pump();
  await tester.tap(find.byType(AnthorumRichEditor).first);
  await tester.pumpAndSettle();
  return home;
}

/// Add to page > Blocks, then taps the tile `id`.
Future<void> tapBlockTile(WidgetTester tester, String id) async {
  await tester.tap(find.byTooltip('Add to page'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('More for writing'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('Blocks'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Blocks'));
  await tester.pumpAndSettle();
  expect(find.byKey(Key('block-tile-$id')), findsOneWidget);
  await tester.tap(find.byKey(Key('block-tile-$id')));
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pumpAndSettle();
}
