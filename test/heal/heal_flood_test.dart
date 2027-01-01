// WT.3: repair questions of one kind do not flood, and one answer ends them.
import 'dart:io';

import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/heal_cards.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart';
// The repair run of the command line; the app's library does not export it.
import 'package:anthorum_core/src/heal_report.dart' show healReport;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/temp_dir.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('52 pages of one kind: one card, "never" ends them for good', () async {
    final root = await Directory.systemTemp.createTemp('heal-flood-');
    final storage = LocalVaultStorage(root);
    final vault = Vault.withStorage(storage);
    await vault.ensureCreated();
    await storage.createDirectory('notes');
    Future<void> page(String id, String body) => storage.writeText(
      'notes/$id.typ',
      replaceNoteHeader(body, NoteMetadataDraft(id: id, title: id)),
    );
    await page('abc', 'Page');
    for (var i = 0; i < 52; i++) {
      await page('p$i', 'see #tylog.ref-note("abc-2")[the post] end');
    }
    final controller = WorkspaceController(
      taskScheduler: TaskScheduler(),
      reconcileTasks: (_) async {},
    )..vault = vault;
    addTearDown(() async {
      controller.dispose();
      await deleteTempDir(root);
    });
    controller.deviceId = 'devA';
    controller.index = await scanVaultStorage(storage);

    final cards = (await controller.loadHealCards()).cards;
    expect(cards, hasLength(52));
    expect(healGroups(cards), hasLength(1));

    await controller.neverAskHeal('drop-link');
    expect((await controller.loadHealCards()).cards, isEmpty);
    // The next run of another device reads the same answer from the box.
    await VaultMaintenance(storage, publishDonor: false).buildIndex();
    final report = await healReport(root, checkPages: false);
    expect(report['refused'], isNull);
    expect(report['cards'], 0);

    await resumeHealCheck(
      storage,
      'drop-link',
      device: 'devA',
      now: DateTime.now().add(const Duration(seconds: 1)),
    );
    expect((await controller.loadHealCards()).cards, hasLength(52));
  });

  testWidgets('a card offers "Never ask this here" for its kind', (
    tester,
  ) async {
    final record = HealRecord.proposed(
      detector: 'same-name',
      tier: 2,
      at: '2026-11-29T12:00:00Z',
      device: 'test',
      subject: 'notes/a.typ',
      edits: const [
        HealEdit(path: 'notes/a.typ', start: 0, before: 'a', after: 'b'),
      ],
    );
    final never = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: HealCardsPanel(
              cards: [HealCard(record, 'a', 'b')],
              onAccept: (_) async {},
              onDecline: (_) async {},
              onLater: (_) async {},
              onNever: (detector) async => never.add(detector),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(Key('heal-kind-${record.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Never ask this here'));
    await tester.pumpAndSettle();
    expect(never, ['same-name']);
  });
}
