import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/loading.dart';
import 'package:anthorum/widgets/sync_dashboard.dart';

/// The Sync dashboard holds a *snapshot* of the controller rather than
/// listening to it, and `_run` refuses to act while that snapshot says a sync
/// is in flight. So a snapshot stuck on `syncing: true` silently disables every
/// action on the screen — including conflict resolution — and the only recovery
/// is force-quitting the app.
///
/// Seen on a real device: the spinner claimed "Syncing…" for nine minutes after
/// the sync service had stopped, while the banner simultaneously said sync was
/// paused pending conflict review. Resolving one conflict worked; the next tap
/// did nothing, with no message.
SyncDashboardData _data({
  required bool syncing,
  List<SyncConflict>? conflicts,
  String? error,
  String? stage,
  SyncResult? result,
  int waiting = 0,
}) => SyncDashboardData(
  stage: stage,
  result: result,
  waiting: waiting,
  storageName: 'TyLog',
  storageLocation: 'TyLog',
  cloud: const NextcloudConfig(
    serverUrl: 'https://example.invalid',
    username: 'u',
    password: 'p',
    remoteFolder: 'TyLogVault',
  ),
  syncing: syncing,
  vaultOpen: true,
  desktopManaged: false,
  storageHealthy: true,
  conflicts: conflicts ?? const [],
  error: error,
  events: const [],
);

SyncConflict _conflict(String path) => SyncConflict(
  id: 'c-$path',
  path: path,
  recordPath: '.anthorum/conflicts/c.json',
  createdAt: DateTime.utc(2026, 8, 7),
  localExists: true,
  remoteExists: true,
  localSnapshot: '.anthorum/conflicts/c.local',
  remoteSnapshot: '.anthorum/conflicts/c.remote',
);

void main() {
  testWidgets('a page that waits for a paired device is not up to date', (
    tester,
  ) async {
    const result = SyncResult(
      trigger: 'manual',
      uploaded: 0,
      downloaded: 0,
      skipped: 1,
      conflicts: 0,
      remoteCount: 1,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: SyncDashboardScreen(
          load: () async => _data(syncing: false, result: result, waiting: 1),
          onSync: () async {},
          onConfigure: () async => false,
          onResolve: (_) async {},
          onResolveAll: (_) async {},
          onCopyDiagnostics: () async {},
          onDevices: () async {},
        ),
      ),
    );
    await tester.pump();
    expect(find.text('1 page waits for a paired device'), findsOneWidget);
    expect(find.text('Up to date'), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        home: SyncIconButton(
          syncing: false,
          vaultOpen: true,
          storageHealthy: true,
          configured: true,
          desktopManaged: false,
          error: null,
          conflicts: 0,
          waiting: 1,
          result: result,
          onPressed: () {},
        ),
      ),
    );
    expect(find.byIcon(AppIcons.queued), findsOneWidget);
    expect(find.byTooltip('1 page waits for a paired device'), findsOneWidget);
  });

  testWidgets('the conflicts stay where they are while a sync runs', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var syncing = false;
    await tester.pumpWidget(
      MaterialApp(
        home: SyncDashboardScreen(
          load: () async => _data(
            syncing: syncing,
            stage: syncing ? 'Checking file 3 of 9 · notes/a long name' : null,
            conflicts: [_conflict('notes/A.typ')],
          ),
          onSync: () async {},
          onConfigure: () async => true,
          onResolve: (_) async {},
          onResolveAll: (_) async {},
          onCopyDiagnostics: () async {},
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    final row = find.text('notes/A.typ');
    final before = tester.getTopLeft(row);
    syncing = true;
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(find.textContaining('Checking file 3 of 9'), findsOneWidget);
    expect(tester.getTopLeft(row), before);
    syncing = false;
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(find.textContaining('Checking file 3 of 9'), findsNothing);
    expect(tester.getTopLeft(row), before);
  });

  testWidgets('a page that can no longer load says so', (tester) async {
    var broken = false;
    await tester.pumpWidget(
      MaterialApp(
        home: SyncDashboardScreen(
          load: () async =>
              broken ? throw StateError('gone') : _data(syncing: false),
          onSync: () async {},
          onConfigure: () async => true,
          onResolve: (_) async {},
          onResolveAll: (_) async {},
          onCopyDiagnostics: () async {},
        ),
      ),
    );
    Future<void> ticks(int count) async {
      for (var i = 0; i < count; i++) {
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
      }
    }

    final card = find.byKey(const Key('sync-stale-card'));
    await ticks(2);
    broken = true;
    await ticks(1);
    expect(card, findsNothing, reason: 'one failed reload is no news');
    await ticks(3);
    expect(card, findsOneWidget);
    broken = false;
    await ticks(2);
    expect(card, findsNothing);
  });

  testWidgets('after a failed choice the card leads to the conflict', (
    tester,
  ) async {
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: SyncDashboardScreen(
          load: () async => _data(
            syncing: false,
            error: 'Nextcloud is off',
            conflicts: [_conflict('notes/A.typ')],
          ),
          onSync: () async {},
          onConfigure: () async => true,
          onResolve: (conflict) async => opened.add(conflict.path),
          onResolveAll: (_) async {},
          onCopyDiagnostics: () async {},
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Retry'), findsNothing);
    await tester.tap(find.text('Review'));
    await tester.pump();
    expect(opened, ['notes/A.typ']);
  });

  testWidgets('a page deleted on a paired device names that device', (
    tester,
  ) async {
    final conflict = SyncConflict(
      id: 'c',
      path: 'notes/A.typ',
      recordPath: '.anthorum/conflicts/c.json',
      createdAt: DateTime.utc(2026, 8, 7),
      localExists: true,
      remoteExists: false,
      peerId: 'peer',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: SyncDashboardScreen(
          load: () async => _data(syncing: false, conflicts: [conflict]),
          remoteNameOf: (conflict) =>
              conflict.peerId == 'peer' ? 'Old tablet' : 'Nextcloud',
          onSync: () async {},
          onConfigure: () async => true,
          onResolve: (_) async {},
          onResolveAll: (_) async {},
          onCopyDiagnostics: () async {},
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    expect(
      find.text('Deleted on Old tablet; changed on this device'),
      findsOneWidget,
    );
  });

  // The reported symptom: resolve one conflict, then every later tap does
  // nothing until the app is force-quit. Cause is `_run`'s `running` flag, held
  // for the whole of `resolveConflict` — which awaits `refreshIndex(always:
  // true)`, which awaits any running scan plus a queued repeat. On a large
  // vault that is hours, so the user got exactly one resolve per scan cycle,
  // with the row still showing its chevron and no message.
  testWidgets('a second conflict resolves while the first is still working', (
    tester,
  ) async {
    var resolved = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SyncDashboardScreen(
          load: () async => _data(
            syncing: false,
            conflicts: [_conflict('notes/A.typ'), _conflict('notes/B.typ')],
          ),
          onSync: () async {},
          onConfigure: () async => true,
          onResolve: (_) async {
            resolved++;
            // Stands in for the inline full-vault rescan.
            await Future<void>.delayed(const Duration(seconds: 30));
          },
          onResolveAll: (_) async {},
          onCopyDiagnostics: () async {},
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    await tester.tap(find.text('notes/A.typ'));
    await tester.pump();
    // Deliberately not settling: the point is to tap while the first is in
    // flight, which is exactly what a user with a backlog does.
    await tester.tap(find.text('notes/B.typ'));
    await tester.pump();

    expect(resolved, 2, reason: 'one resolve must not block the next');

    await tester.pump(const Duration(seconds: 60));
    await tester.pumpAndSettle();
  });

  // A running sync must not block resolution either: resolving is one Depth:0
  // probe and one file write, and while conflicts exist a sync essentially
  // cannot start anyway (the poll returns early, and Sync now is disabled).
  testWidgets('a conflict resolves even while a sync is running', (
    tester,
  ) async {
    var resolved = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SyncDashboardScreen(
          load: () async =>
              _data(syncing: true, conflicts: [_conflict('notes/A.typ')]),
          onSync: () async {},
          onConfigure: () async => true,
          onResolve: (_) async => resolved++,
          onResolveAll: (_) async {},
          onCopyDiagnostics: () async {},
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    await tester.tap(find.text('notes/A.typ'));
    await tester.pump();

    expect(resolved, 1);
  });

  // A resolve is a network write plus an index refresh - seconds to minutes on
  // a busy vault - and the row used to be byte-identical to one nobody had
  // tapped for the whole of it. Twice during the A24 incident that made a
  // working resolve look like a dead button, and both times the conclusion
  // drawn from it was wrong.
  testWidgets('a resolve in flight says so on its own row', (tester) async {
    final finish = Completer<void>();
    await tester.pumpWidget(
      MaterialApp(
        home: SyncDashboardScreen(
          load: () async => _data(
            syncing: false,
            conflicts: [_conflict('notes/A.typ'), _conflict('notes/B.typ')],
          ),
          onSync: () async {},
          onConfigure: () async => true,
          onResolve: (_) async => finish.future,
          onResolveAll: (_) async {},
          onCopyDiagnostics: () async {},
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byType(LoadingIndicator), findsNothing);

    await tester.tap(find.text('notes/A.typ'));
    await tester.pump();

    expect(
      find.text('Resolving… uploading and cleaning up'),
      findsOneWidget,
      reason: 'the tapped row must say it is working',
    );
    // Only the tapped row: the other conflict is untouched.
    expect(find.text('Both copies changed'), findsOneWidget);

    finish.complete();
    await tester.pumpAndSettle();

    expect(find.text('Resolving… uploading and cleaning up'), findsNothing);
    expect(find.text('Both copies changed'), findsNWidgets(2));
  });

  testWidgets('conflict rows are keyed by id, not by position', (tester) async {
    // The rows rebuild twice a second from a fresh snapshot. Unkeyed, a list
    // that reorders between two reloads moves a different record under the
    // finger mid-tap.
    await tester.pumpWidget(
      MaterialApp(
        home: SyncDashboardScreen(
          load: () async => _data(
            syncing: false,
            conflicts: [_conflict('notes/A.typ'), _conflict('notes/B.typ')],
          ),
          onSync: () async {},
          onConfigure: () async => true,
          onResolve: (_) async {},
          onResolveAll: (_) async {},
          onCopyDiagnostics: () async {},
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(
      find.byKey(const ValueKey('conflict-c-notes/A.typ')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('conflict-c-notes/B.typ')),
      findsOneWidget,
    );
  });

  // Two independent mechanisms hid failures, and either alone was enough.
  testWidgets('an error is visible while a sync is running', (tester) async {
    // syncStatusKind ranked `syncing` above `error`, and the error only ever
    // reached the screen through the status card's subtitle - so during a sync
    // it was not merely deprioritised, it was never rendered.
    await tester.pumpWidget(
      MaterialApp(
        home: SyncDashboardScreen(
          load: () async => _data(
            syncing: true,
            error: 'Nextcloud changed while you were deciding',
          ),
          onSync: () async {},
          onConfigure: () async => true,
          onResolve: (_) async {},
          onResolveAll: (_) async {},
          onCopyDiagnostics: () async {},
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const Key('sync-error-card')), findsOneWidget);
    expect(
      find.text('Nextcloud changed while you were deciding'),
      findsOneWidget,
    );
  });

  testWidgets('an error is visible while conflicts are pending', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SyncDashboardScreen(
          load: () async => _data(
            syncing: false,
            conflicts: [_conflict('notes/A.typ')],
            error: 'Upload failed: connection reset',
          ),
          onSync: () async {},
          onConfigure: () async => true,
          onResolve: (_) async {},
          onResolveAll: (_) async {},
          onCopyDiagnostics: () async {},
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const Key('sync-error-card')), findsOneWidget);
    expect(find.text('Upload failed: connection reset'), findsOneWidget);
    // The conflict is still listed too; they are different facts.
    expect(find.text('notes/A.typ'), findsOneWidget);
  });

  testWidgets('resolve all asks which side, then applies one choice', (
    tester,
  ) async {
    SyncConflictResolution? applied;
    await tester.pumpWidget(
      MaterialApp(
        home: SyncDashboardScreen(
          load: () async => _data(
            syncing: false,
            conflicts: [
              _conflict('notes/A.typ'),
              _conflict('notes/B.typ'),
              _conflict('notes/C.typ'),
            ],
          ),
          onSync: () async {},
          onConfigure: () async => true,
          onResolve: (_) async {},
          onResolveAll: (choice) async => applied = choice,
          onCopyDiagnostics: () async {},
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    await tester.tap(find.text('Resolve all 3'));
    await tester.pumpAndSettle();

    // Nothing is preselected: a bulk choice can discard whatever the other
    // side added, which is the mistake the single dialog was fixed to stop
    // making. Asserting `applied` is null here would be asserting a variable
    // the test set itself — the sheet has only just opened. What matters is
    // that the sheet offers both sides and commits to neither.
    expect(find.text('Resolve 3 conflicts'), findsOneWidget);
    expect(find.text("Keep this device's version"), findsOneWidget);
    expect(find.text("Keep Nextcloud's version"), findsOneWidget);
    for (final tile in tester.widgetList<ListTile>(find.byType(ListTile))) {
      expect(tile.selected, isFalse, reason: 'no side may be preselected');
    }

    await tester.tap(find.text("Keep Nextcloud's version"));
    await tester.pump();

    expect(applied, SyncConflictResolution.keepRemote);
    await tester.pumpAndSettle();
  });

  testWidgets('resolve all lists its files and offers a review first', (
    tester,
  ) async {
    SyncConflictResolution? applied;
    await tester.pumpWidget(
      MaterialApp(
        home: SyncDashboardScreen(
          load: () async => _data(
            syncing: false,
            conflicts: [
              for (final name in 'ABCDEFG'.split(''))
                _conflict('notes/$name.typ'),
            ],
          ),
          onSync: () async {},
          onConfigure: () async => true,
          onResolve: (_) async {},
          onResolveAll: (choice) async => applied = choice,
          onCopyDiagnostics: () async {},
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('Resolve all 7'));
    await tester.pumpAndSettle();

    for (final name in 'ABCDE'.split('')) {
      expect(find.textContaining('$name · '), findsOneWidget);
    }
    expect(find.textContaining('F · '), findsNothing);
    expect(find.text('and 2 more'), findsOneWidget);
    expect(find.text('What was changed on Nextcloud is lost'), findsOneWidget);
    expect(
      find.text('What was changed on this device is lost'),
      findsOneWidget,
    );
    expect(
      tester.getTopLeft(find.text('Choose one by one')).dy,
      lessThan(tester.getTopLeft(find.text("Keep this device's version")).dy),
    );

    await tester.tap(find.text('Choose one by one'));
    await tester.pumpAndSettle();
    expect(find.text('Resolve 7 conflicts'), findsNothing);
    expect(applied, isNull);
  });

  testWidgets('a bulk resolve marks every row it covers', (tester) async {
    // A batch is N network writes. Without this the whole list sits unchanged
    // for all of them - the same "dead button" the single-row case had.
    final finish = Completer<void>();
    await tester.pumpWidget(
      MaterialApp(
        home: SyncDashboardScreen(
          load: () async => _data(
            syncing: false,
            conflicts: [_conflict('notes/A.typ'), _conflict('notes/B.typ')],
          ),
          onSync: () async {},
          onConfigure: () async => true,
          onResolve: (_) async {},
          onResolveAll: (_) async => finish.future,
          onCopyDiagnostics: () async {},
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    await tester.tap(find.text('Resolve all 2'));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Keep this device's version"));
    await tester.pump();

    expect(
      find.text('Resolving… uploading and cleaning up'),
      findsNWidgets(2),
      reason: 'every row in the batch must say it is working',
    );
    // And the button cannot start a second batch over the first.
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Resolve all 2'))
          .onPressed,
      isNull,
    );

    finish.complete();
    await tester.pumpAndSettle();
    expect(find.text('Resolving… uploading and cleaning up'), findsNothing);
  });

  testWidgets('resolve all is not offered for a single conflict', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SyncDashboardScreen(
          load: () async =>
              _data(syncing: false, conflicts: [_conflict('notes/A.typ')]),
          onSync: () async {},
          onConfigure: () async => true,
          onResolve: (_) async {},
          onResolveAll: (_) async {},
          onCopyDiagnostics: () async {},
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.textContaining('Resolve all'), findsNothing);
  });

  testWidgets('a slow load landing late does not overwrite a fresher one', (
    tester,
  ) async {
    // First load is slow and reports syncing; the second is fast and reports
    // idle. Without single-flight the slow one lands last and pins the screen.
    var loads = 0;
    var resolved = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SyncDashboardScreen(
          load: () async {
            loads++;
            if (loads == 1) {
              await Future<void>.delayed(const Duration(seconds: 3));
              return _data(
                syncing: true,
                conflicts: [_conflict('notes/A.typ')],
              );
            }
            return _data(syncing: false, conflicts: [_conflict('notes/A.typ')]);
          },
          onSync: () async {},
          onConfigure: () async => true,
          onResolve: (_) async => resolved++,
          onResolveAll: (_) async {},
          onCopyDiagnostics: () async {},
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.tap(find.text('notes/A.typ'));
    await tester.pumpAndSettle();

    expect(resolved, 1, reason: 'the stale in-flight load must not win');
  });

  testWidgets('share diagnostics says where the logs go', (tester) async {
    // Desktop persona round 2026-12-17: the button gave no hint what it
    // shares or where it goes.
    await tester.pumpWidget(
      MaterialApp(
        home: SyncDashboardScreen(
          load: () async => _data(syncing: false),
          onSync: () async {},
          onConfigure: () async => true,
          onResolve: (_) async {},
          onResolveAll: (_) async {},
          onCopyDiagnostics: () async {},
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.scrollUntilVisible(
      find.byKey(const Key('diagnostics-hint')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.textContaining('Nothing is sent until you pick where it goes'),
      findsOneWidget,
    );
  });

  testWidgets('only a wait for the first answer means no server', (
    tester,
  ) async {
    Future<void> pump({required bool waiting, bool syncing = true}) =>
        tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              appBar: AppBar(
                actions: [
                  SyncIconButton(
                    syncing: syncing,
                    waitingForServer: waiting,
                    vaultOpen: true,
                    storageHealthy: true,
                    configured: true,
                    desktopManaged: false,
                    error: null,
                    conflicts: 0,
                    result: null,
                    onPressed: () {},
                  ),
                ],
              ),
            ),
          ),
        );
    final silent = find.byIcon(AppIcons.warning);
    // A long upload, after the server has answered.
    await pump(waiting: false);
    await tester.pump(const Duration(minutes: 5));
    expect(silent, findsNothing);

    await pump(waiting: true);
    await tester.pump(const Duration(seconds: 29));
    expect(silent, findsNothing);
    await tester.pump(const Duration(seconds: 1));
    expect(silent, findsOneWidget);
    // It answers after all, and the next wait counts from its own start.
    await pump(waiting: false);
    expect(silent, findsNothing);
    await pump(waiting: true);
    await tester.pump(const Duration(seconds: 29));
    expect(silent, findsNothing);
    await pump(waiting: true, syncing: false);
    await tester.pump(const Duration(minutes: 1));
    expect(silent, findsNothing);
  });

  group('sync status label on wide windows', () {
    Future<void> pump(
      WidgetTester tester, {
      required bool configured,
      bool? saved,
      bool showLabel = true,
    }) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            actions: [
              SyncIconButton(
                syncing: false,
                vaultOpen: true,
                storageHealthy: true,
                configured: configured,
                desktopManaged: false,
                error: null,
                conflicts: 0,
                result: null,
                onPressed: () {},
                showLabel: showLabel,
                saved: saved,
              ),
            ],
          ),
        ),
      ),
    );

    testWidgets('a vault that syncs with nothing has no mark', (tester) async {
      for (final wide in [true, false]) {
        await pump(tester, configured: false, showLabel: wide);
        expect(find.byType(IconButton), findsNothing);
        expect(find.byType(TextButton), findsNothing);
        expect(find.byType(Icon), findsNothing);
      }
    });

    testWidgets('an open note still shows Saved or Saving', (tester) async {
      await pump(tester, configured: false, saved: true);
      expect(find.text('Saved'), findsOneWidget);
      await pump(tester, configured: false, saved: false);
      expect(find.text('Saving…'), findsOneWidget);
      expect(find.byType(Icon), findsNothing);
    });

    testWidgets('narrow windows keep the icon only', (tester) async {
      await pump(tester, configured: true, showLabel: false);
      expect(find.byKey(const Key('sync-status-label')), findsNothing);
      expect(find.byType(IconButton), findsOneWidget);
    });
  });
}
