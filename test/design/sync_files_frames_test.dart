import 'dart:convert';
import 'dart:io';

import 'package:anthorum/settled_pages.dart';
import 'package:anthorum/p2p/sync_history.dart';
import 'package:anthorum/sync_review.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum/widgets/settings/sync_changes_page.dart';
import 'package:anthorum/widgets/settings/sync_overview_page.dart';
import 'package:anthorum/widgets/settings/sync_review_page.dart';
import 'package:anthorum/widgets/settings/sync_versions_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/temp_dir.dart';
import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// The file lists behind the Devices dashboard against their FigCraft frames:
/// Activity, Waiting, Skipped files, Older versions with its sheet and the list
/// a big sync asks about.
void _check(WidgetTester tester, String frame, Brightness brightness) {
  final spec =
      (jsonDecode(
                File(
                  'design/figcraft/specs/${frame}_${brightness.name}.json',
                ).readAsStringSync(),
              )
              as Map)
          .cast<String, Object?>();
  final result = compareScreen(
    tester,
    frameDigest(spec),
    brightness: brightness,
  );
  expect(result.ok, isTrue, reason: result.toString());
}

Future<void> _pump(
  WidgetTester tester,
  Brightness brightness,
  Widget page,
) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(theme: anthorumTheme(brightness), home: page),
  );
}

/// Real file work ends only outside the test's clock.
Future<void> _pumpUntil(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pumpAndSettle();
}

const _devices = {'mac': 'MacBook Air', 'pixel': 'Pixel 8'};
const _vaults = {'journal': 'Journal', 'family': 'Family tree'};

SyncChangeEntry _entry(
  DateTime at,
  String path,
  SyncChangeKind kind, {
  required bool incoming,
  String? remote,
  String vaultId = 'journal',
  String? title,
}) => SyncChangeEntry(
  vaultId: vaultId,
  title: title,
  change: SyncChange(
    at: at.toUtc(),
    path: path,
    kind: kind,
    incoming: incoming,
    remote: remote,
  ),
);

final _changes = [
  _entry(
    DateTime(2025, 12, 20, 9, 14),
    'notes/garden.typ',
    SyncChangeKind.changed,
    incoming: true,
    remote: 'mac',
    title: 'Garden plan',
  ),
  _entry(
    DateTime(2025, 12, 20, 9, 10),
    'notes/reading.typ',
    SyncChangeKind.changed,
    incoming: false,
    remote: 'pixel',
    title: 'Reading list',
  ),
  _entry(
    DateTime(2025, 12, 20, 9, 2),
    'assets/map.png',
    SyncChangeKind.deleted,
    incoming: true,
    remote: 'mac',
  ),
  _entry(
    DateTime(2025, 12, 19, 18, 30),
    'notes/recipes.typ',
    SyncChangeKind.renamed,
    incoming: true,
    vaultId: 'family',
    title: 'Recipes',
  ),
];

const _titles = {
  'notes/garden.typ': 'Garden plan',
  'notes/reading.typ': 'Reading list',
  'notes/recipes.typ': 'Recipes',
  'notes/seeds.typ': 'Seeds',
};

SyncReviewPage _review(List<(String, SyncReviewAction, bool)> items) =>
    SyncReviewPage(
      review: SyncReview(
        remote: null,
        at: DateTime.utc(2025, 12, 20),
        items: [
          for (final (path, action, here) in items)
            SyncReviewItem(
              path: path,
              action: action,
              here: here,
              from: action == SyncReviewAction.move ? 'notes/beans.typ' : null,
            ),
        ],
      ),
      remoteName: 'Nextcloud',
      titleOf: (path) => _titles[path] ?? path.split('/').last,
      onAnswer: (_) async => true,
    );

const _reviews = {
  'sync_review_page': [
    ('notes/garden.typ', SyncReviewAction.delete, false),
    ('notes/reading.typ', SyncReviewAction.delete, false),
    ('assets/map.png', SyncReviewAction.delete, true),
    ('notes/recipes.typ', SyncReviewAction.change, true),
  ],
  'sync_review_changes': [
    ('notes/recipes.typ', SyncReviewAction.change, true),
    ('notes/reading.typ', SyncReviewAction.add, false),
    ('notes/seeds.typ', SyncReviewAction.move, false),
  ],
};

Future<Vault> _versionsVault() async {
  final root = await Directory.systemTemp.createTemp('sync-versions-frame-');
  addTearDown(() => deleteTempDir(root));
  final vault = Vault(root);
  await vault.ensureCreated();
  for (final (at, path, text) in [
    (
      DateTime(2025, 12, 20, 9, 14),
      'notes/garden.typ',
      '= Garden plan\n\nTomatoes by the wall.',
    ),
    (
      DateTime(2025, 12, 19, 18, 30),
      'notes/garden.typ',
      '= Garden plan\n\nTomatoes in the shade.',
    ),
    (DateTime(2025, 12, 18, 12), 'assets/map.png', 'x' * 60),
  ]) {
    await vault.storage.writeText(
      '.anthorum/undo/sync-${at.microsecondsSinceEpoch}/$path',
      text,
    );
  }
  final settled = DateTime(2025, 12, 20, 9, 14);
  await addSettledPage(
    vault.storage,
    SettledPage(
      path: 'notes/garden.typ',
      at: settled.toUtc(),
      copyPath:
          '.anthorum/undo/sync-${settled.microsecondsSinceEpoch}/notes/garden.typ',
      keptSha256: '',
      keptHere: false,
      peerId: 'pixel',
    ),
  );
  return vault;
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('sync_changes_page ${brightness.name} frame', (tester) async {
      await _pump(
        tester,
        brightness,
        SyncChangesPage(
          load: () async => _changes,
          deviceNames: _devices,
          vaultNames: _vaults,
          onOpen: (_) async => null,
        ),
      );
      await tester.pumpAndSettle();
      _check(tester, 'sync_changes_page', brightness);
    });

    for (final MapEntry(key: frame, value: items) in _reviews.entries) {
      testWidgets('$frame ${brightness.name} frame', (tester) async {
        await _pump(tester, brightness, _review(items));
        await tester.pumpAndSettle();
        _check(tester, frame, brightness);
      });
    }

    testWidgets('sync_waiting_page${brightness.name} frame', (tester) async {
      await _pump(
        tester,
        brightness,
        const SyncWaitingPage(
          files: [
            SyncWaitingFile(
              vaultId: 'journal',
              nodeId: 'pixel',
              path: 'notes/garden.typ',
            ),
            SyncWaitingFile(
              vaultId: 'journal',
              nodeId: 'pixel',
              path: 'daily/2026/12/2026-12-20.typ',
            ),
          ],
          deviceNames: _devices,
          vaultNames: _vaults,
        ),
      );
      await tester.pumpAndSettle();
      _check(tester, 'sync_waiting_page', brightness);
    });

    testWidgets('sync_skipped_page ${brightness.name} frame', (tester) async {
      await _pump(
        tester,
        brightness,
        const SyncSkippedPage(
          paths: ['notes/What: a plan?.typ', 'assets/a|b.png'],
        ),
      );
      await tester.pumpAndSettle();
      _check(tester, 'sync_skipped_page', brightness);
    });

    testWidgets('sync_versions_page ${brightness.name} frame', (tester) async {
      final vault = (await tester.runAsync(_versionsVault))!;
      await _pump(
        tester,
        brightness,
        SyncVersionsPage(vault: vault, deviceNames: _devices),
      );
      await _pumpUntil(tester, find.text('map.png'));
      _check(tester, 'sync_versions_page', brightness);

      await tester.tap(find.text('garden.typ').first);
      await _pumpUntil(tester, find.text('Restore'));
      _check(tester, 'sync_version_sheet', brightness);
      expect(find.text('Restore'), findsOneWidget);
    });
  }
}
