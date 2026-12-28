import 'dart:async';
import 'dart:convert';
import 'dart:io';
// ignore_for_file: depend_on_referenced_packages

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/nextcloud_connect_dialog.dart';
import 'package:anthorum/widgets/start_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/main.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/settled_pages.dart';
import 'package:anthorum/sync_versions.dart';
import 'package:anthorum/vault_registry.dart';
import '../support/memory_vault.dart';
import '../support/notifications.dart';
import '../support/settle.dart';
import 'support/home.dart';

void main() {
  FlutterLocalNotificationsPlatform.instance = NoNotifications();

  testWidgets(
    'semantic refresh follows index changes, not typing or sync status',
    (tester) async {
      final (_, home) = await mountTaskTimers(tester);
      var refreshes = 0;
      void notify() => runZoned(
        () => home.workspace.notifyListeners(),
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) {
            if (duration == const Duration(milliseconds: 300)) refreshes++;
            return parent.createTimer(zone, duration, callback);
          },
        ),
      );
      home.workspace.edit('${home.workspace.source}typed');
      notify();
      home.workspace.syncing = true;
      notify();
      expect(refreshes, 0);
      home.workspace.indexRevision++;
      notify();
      expect(refreshes, 1);
      home.workspace.syncing = false;
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ]) {
    testWidgets('${state.name} saves rich text during blocked push-local', (
      tester,
    ) async {
      final (storage, home) = await mountTaskTimers(tester);
      late GatedProxyHttp http;
      await tester.runAsync(() async {
        http = GatedProxyHttp(blockMethod: 'PUT');
      });
      home.workspace.cloud = const NextcloudConfig(
        serverUrl: 'https://unused.invalid/Vault',
        username: 'alice',
        password: 'secret',
      );
      await _seedPushState(storage);
      await home.workspace.vault.saveNote(
        'notes/a.typ',
        await storage.readText('notes/a.typ'),
      );
      await tester.runAsync(
        () => HttpOverrides.runZoned(() async {
          final sync =
              home.workspace.syncNow(trigger: 'autosave') as Future<bool>;
          await http.started.future.timeout(const Duration(seconds: 2));
          try {
            expect(home.workspace.syncStage, 'push-first');
            final text = '${home.richController.text}pause-probe';
            home.richController.value = TextEditingValue(
              text: text,
              selection: TextSelection.collapsed(offset: text.length),
            );
            home.didChangeAppLifecycleState(state);
            await Future<void>.delayed(const Duration(milliseconds: 50));
            expect(http.completed, 0);
            expect(
              await storage.readText('notes/a.typ'),
              contains('pause-probe'),
            );
            expect(home.workspace.syncing, isTrue);
          } finally {
            http.release.complete();
            await sync;
          }
        }, createHttpClient: (_) => http),
      );
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('offline status does not claim a dirty buffer is saved', (
    tester,
  ) async {
    final (storage, home) = await mountTaskTimers(tester);
    late GatedProxyHttp http;
    await tester.runAsync(() async {
      http = GatedProxyHttp(blockMethod: 'PUT');
    });
    home.workspace.cloud = const NextcloudConfig(
      serverUrl: 'https://unused.invalid/Vault',
      username: 'alice',
      password: 'secret',
    );
    await _seedPushState(storage);
    await home.workspace.vault.saveNote(
      'notes/a.typ',
      await storage.readText('notes/a.typ'),
    );
    await tester.runAsync(
      () => HttpOverrides.runZoned(() async {
        final sync =
            home.workspace.syncNow(trigger: 'autosave') as Future<bool>;
        await http.started.future.timeout(const Duration(seconds: 2));
        home.workspace.edit('${home.workspace.source}unsaved');
        http.release.complete();
        await sync;
        expect(home.workspace.dirty, isTrue);
        expect(home.workspace.status, isNot(contains('changes saved')));
      }, createHttpClient: (_) => http),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('what sync settled by itself is said once, and Undo brings the '
      'other copy back', (tester) async {
    final (storage, home) = await mountTaskTimers(tester);
    const path = 'notes/plan.typ';
    late final SettledPage settled;
    await tester.runAsync(() async {
      await storage.writeText(path, 'open: 3');
      settled = SettledPage(
        path: path,
        at: DateTime.now().toUtc(),
        copyPath: await keepSyncVersion(storage, path, utf8.encode('open: 2')),
        keptSha256: sha256.convert(utf8.encode('open: 3')).toString(),
        keptHere: false,
      );
    });
    home.workspace.settledPages = [settled];
    home.workspace.notifyListeners();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('plan: took the copy from Nextcloud'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await settleUntil(
      tester,
      () => find.text('The other copy is back').evaluate().isNotEmpty,
    );
    expect(await storage.readText(path), contains('open: 2'));
    // The same news again says nothing.
    ScaffoldMessenger.of(
      tester.element(find.byType(Scaffold).first),
    ).clearSnackBars();
    await tester.pumpAndSettle();
    home.workspace.notifyListeners();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('took the copy'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  for (final method in ['MKCOL', 'PROPFIND', 'PUT']) {
    testWidgets('proxy $method failure does not wait for its error body', (
      tester,
    ) async {
      final (storage, home) = await mountTaskTimers(tester);
      late GatedProxyHttp http;
      await tester.runAsync(() async {
        http = GatedProxyHttp(blockMethod: method, stallFailureBody: true)
          ..release.complete();
      });
      const config = NextcloudConfig(
        serverUrl: 'https://unused.invalid/Vault',
        username: 'alice',
        password: 'secret',
      );
      if (method != 'PROPFIND') await _seedPushState(storage);
      for (var i = 0; i < 20; i++) {
        if (method != 'PROPFIND') {
          await home.workspace.vault.saveNote(
            'assets/$i.bin',
            method == 'PUT' && i == 0 ? '1' * (11 * 1024 * 1024) : 'pending',
          );
        }
      }
      await tester.runAsync(
        () => HttpOverrides.runZoned(() async {
          final sync = NextcloudSync(
            config,
          ).sync(home.workspace.vault, pushOnly: true);
          try {
            await expectLater(
              sync.timeout(const Duration(milliseconds: 200)),
              throwsA(isA<WebDavStatusException>()),
            );
            expect(http.completed, 1);
            expect(
              home.workspace.vault.pendingSyncWrites,
              hasLength(method == 'PROPFIND' ? 0 : 20),
            );
          } finally {
            unawaited(http.body.close());
            try {
              await sync;
            } catch (_) {}
          }
        }, createHttpClient: (_) => http),
      );
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final code in [502, 503, 504, ...List.generate(11, (i) => 520 + i)]) {
    for (final (large, method) in [
      (false, 'MKCOL'),
      (false, 'PUT'),
      (true, 'PUT'),
    ]) {
      testWidgets(
        'push-local $method $code aborts after one failure; large=$large',
        (tester) async {
          final (storage, home) = await mountTaskTimers(tester);
          late GatedProxyHttp http;
          await tester.runAsync(() async {
            http = GatedProxyHttp(status: code, blockMethod: method)
              ..release.complete();
          });
          const config = NextcloudConfig(
            serverUrl:
                'https://unused.invalid/remote.php/dav/files/alice/Vault',
            username: 'alice',
            password: 'secret',
          );
          await _seedPushState(storage, config: config);
          for (var i = 0; i < 20; i++) {
            final path = 'assets/$i.bin';
            await home.workspace.vault.saveNote(
              path,
              large && i == 0 ? '1' * (11 * 1024 * 1024) : '1',
            );
          }
          final pending = home.workspace.vault.pendingSyncWrites;
          await tester.runAsync(
            () => HttpOverrides.runZoned(() async {
              await expectLater(
                NextcloudSync(
                  config,
                ).sync(home.workspace.vault, pushOnly: true),
                throwsA(
                  isA<WebDavStatusException>().having(
                    (e) => e.statusCode,
                    'status',
                    code,
                  ),
                ),
              );
              expect(http.completed, 1);
              expect(home.workspace.vault.pendingSyncWrites, pending);
            }, createHttpClient: (_) => http),
          );
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }

  for (final code in [502, 503, 504, ...List.generate(11, (i) => 520 + i)]) {
    testWidgets('MKCOL $code fails once and backs off between runs', (
      tester,
    ) async {
      final (_, home) = await mountTaskTimers(tester);
      late GatedProxyHttp http;
      await tester.runAsync(() async {
        http = GatedProxyHttp(status: code)..release.complete();
      });
      home.workspace.cloud = const NextcloudConfig(
        serverUrl: 'https://unused.invalid/Vault',
        username: 'alice',
        password: 'secret',
      );
      final delays = NextcloudSync.busyRetryDelays;
      NextcloudSync.busyRetryDelays = const [Duration.zero];
      try {
        await tester.runAsync(
          () => HttpOverrides.runZoned(() async {
            expect(
              await home.workspace.syncNow(trigger: 'background'),
              isFalse,
            );
            expect(http.completed, 1);
            expect(
              await home.workspace.syncNow(trigger: 'background'),
              isFalse,
            );
            expect(http.completed, 1, reason: 'automatic runs back off');
          }, createHttpClient: (_) => http),
        );
      } finally {
        NextcloudSync.busyRetryDelays = delays;
      }
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('pause saves dirty text when sync is already running', (
    tester,
  ) async {
    final (storage, home) = await mountTaskTimers(tester);
    home.workspace.cloud = const NextcloudConfig(
      serverUrl: 'https://unused.invalid',
      username: 'alice',
      password: 'secret',
    );
    home.workspace.syncing = true;
    home.sourceController.text = '${home.workspace.source}Last keystrokes\n';
    home.workspace.edit(home.sourceController.text as String);
    home.didChangeAppLifecycleState(AppLifecycleState.paused);
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(
        await storage.readText('notes/a.typ'),
        contains('Last keystrokes'),
      );
    });
    home.workspace.syncing = false;
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('leaving Nextcloud on a first start shows the choices again', (
    tester,
  ) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(paths, (_) async => '/nonexistent');
    addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
    home.vaultRegistry = VaultRegistry(File('/nonexistent/vaults.json'), [
      const VaultEntry(id: 'first', name: 'My notes', path: '/nonexistent/v'),
    ], 'first');
    unawaited(home.connectStartForTesting(StartWay.nextcloud) as Future<void>);
    Future<void> dialog() => settleUntil(
      tester,
      () => find.byType(NextcloudConnectDialog).evaluate().isNotEmpty,
    );
    await dialog();
    await tester.pumpAndSettle();
    for (var round = 0; round < 2; round++) {
      expect(find.byType(NextcloudConnectDialog), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(StartPage), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('start-existing')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('start-nextcloud')));
      await dialog();
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('start-fresh')));
    await tester.pumpAndSettle();
    expect(find.byType(StartPage), findsNothing);
    expect(find.text('Journal'), findsWidgets);
  });

  testWidgets('sync status opens the full dashboard', (tester) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pumpAndSettle();

    final syncButton = find.byWidgetPredicate(
      (widget) =>
          widget is IconButton &&
          const {
            'Nextcloud Desktop',
            'Syncing…',
            'Sync failed',
            'Needs attention',
            'Vault not open',
            'Folder access unavailable',
            'Ready to sync',
            'Up to date',
            'Synced',
          }.contains(widget.tooltip),
    );
    expect(syncButton, findsOneWidget);
    await tester.tap(syncButton);
    await tester.pumpAndSettle();

    expect(find.text('Sync'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Technical details'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Technical details'), findsOneWidget);
    expect(find.textContaining('Sync('), findsNothing);
    expect(find.textContaining('↑'), findsNothing);
    expect(find.textContaining('↓'), findsNothing);
    expect(find.text('Share diagnostics'), findsOneWidget);
  });

  test('sync status blocks unopened and unhealthy vaults', () {
    final closed = syncStatusKind(
      vaultOpen: false,
      storageHealthy: false,
      cloudConfigured: true,
      desktopManaged: false,
      syncing: false,
      error: 'Open failed',
      conflicts: 0,
      result: null,
    );
    final unhealthy = syncStatusKind(
      vaultOpen: true,
      storageHealthy: false,
      cloudConfigured: true,
      desktopManaged: false,
      syncing: false,
      error: null,
      conflicts: 0,
      result: null,
    );

    expect(syncStatusTitle(closed), 'Vault not open');
    expect(syncStatusAction(closed), isNull);
    expect(syncStatusTitle(unhealthy), 'Folder access unavailable');
    expect(syncStatusAction(unhealthy), isNull);
    expect(vaultEntryLocation(null), isNull);
    expect(
      vaultEntryLocation(
        const VaultEntry(
          id: 'tree',
          name: 'Tygo',
          path: '',
          storageKind: 'android-tree',
          treeUri: 'content://provider/tree/primary%3ATygo',
        ),
      ),
      'content://provider/tree/primary%3ATygo',
    );
  });

  test('a fresh error outranks the spinner but not the setup sync', () {
    // syncNow clears syncError as it starts, so an error present during a sync
    // is one that happened just now - a resolve that failed, say. Ranking
    // `syncing` above it meant it was never rendered, which is
    // indistinguishable from a button that did nothing.
    expect(
      syncStatusKind(
        vaultOpen: true,
        storageHealthy: true,
        cloudConfigured: true,
        desktopManaged: false,
        syncing: true,
        error: 'Upload failed',
        conflicts: 0,
        result: null,
      ),
      SyncStatusKind.paused,
    );
    // And it outranks pending conflicts, which are a different fact.
    expect(
      syncStatusKind(
        vaultOpen: true,
        storageHealthy: true,
        cloudConfigured: true,
        desktopManaged: false,
        syncing: false,
        error: 'Upload failed',
        conflicts: 3,
        result: null,
      ),
      SyncStatusKind.paused,
    );
  });

  test('active initial sync wins over not-configured status', () {
    final kind = syncStatusKind(
      vaultOpen: true,
      storageHealthy: true,
      cloudConfigured: false,
      desktopManaged: false,
      syncing: true,
      error: null,
      conflicts: 0,
      result: null,
    );

    expect(kind, SyncStatusKind.syncing);
    expect(syncStatusTitle(kind), 'Syncing…');
  });

  test('a conflict shows during a sync and without any sync set up', () {
    for (final (cloud, syncing) in [(true, true), (false, false)]) {
      expect(
        syncStatusKind(
          vaultOpen: true,
          storageHealthy: true,
          cloudConfigured: cloud,
          desktopManaged: false,
          syncing: syncing,
          error: null,
          conflicts: 1,
          result: null,
        ),
        SyncStatusKind.conflicts,
      );
    }
  });

  test('rename-only sync is reported as a completed change', () {
    final kind = syncStatusKind(
      vaultOpen: true,
      storageHealthy: true,
      cloudConfigured: true,
      desktopManaged: false,
      syncing: false,
      error: null,
      conflicts: 0,
      result: const SyncResult(
        trigger: 'manual',
        uploaded: 0,
        downloaded: 0,
        skipped: 3,
        conflicts: 0,
        remoteCount: 3,
        renamed: 1,
      ),
    );

    expect(kind, SyncStatusKind.synced);
    expect(syncStatusTitle(kind), 'Synced');
  });

  test('sync status distinguishes configured+error from not-configured', () {
    // Regression test: Settings tile should not show 'Not configured'
    // when Nextcloud IS configured but sync is paused due to error.
    final withError = syncStatusKind(
      vaultOpen: true,
      storageHealthy: true,
      cloudConfigured: true,
      desktopManaged: false,
      syncing: false,
      error: 'Connection timeout',
      conflicts: 0,
      result: null,
    );

    expect(syncStatusTitle(withError), 'Sync failed');
    expect(syncStatusTitle(withError), isNot('Not configured'));

    // Same with conflicts: should not show 'Not configured'
    final withConflicts = syncStatusKind(
      vaultOpen: true,
      storageHealthy: true,
      cloudConfigured: true,
      desktopManaged: false,
      syncing: false,
      error: null,
      conflicts: 2,
      result: null,
    );

    expect(
      syncStatusTitle(withConflicts, conflicts: 2),
      '2 conflicts need review',
    );
    expect(
      syncStatusTitle(withConflicts, conflicts: 2),
      isNot('Not configured'),
    );
  });
}

Future<void> _seedPushState(
  MemoryVault storage, {
  NextcloudConfig config = const NextcloudConfig(
    serverUrl: 'https://unused.invalid/Vault',
    username: 'alice',
    password: 'secret',
  ),
}) => storage.writeText(
  '.anthorum/sync_state.json',
  jsonEncode({
    'schema': 2,
    'remoteKey': sha256
        .convert(utf8.encode('${config.rootUri}\nalice'))
        .toString(),
    'cursors': {
      'notes/a.typ': const SyncCursor(
        remoteEtag: 'old',
        localSha256: 'old',
      ).toJson(),
    },
  }),
);
