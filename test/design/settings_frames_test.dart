import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/battery_mode.dart';
import 'package:anthorum/calendar_link.dart';
import 'package:anthorum/diagnostics/error_reports.dart';
import 'package:anthorum/nextcloud_sync.dart' show NextcloudConfig;
import 'package:anthorum/online_access.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        HealEdit,
        HealRecord,
        LocalVaultStorage,
        NoteRef,
        ShareSpaceRecord,
        VaultIndex,
        VaultStorage,
        appendHealRecords,
        claimHealer,
        readHealer;
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_facts.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum/widgets/settings/about_page.dart';
import 'package:anthorum/widgets/settings/ai_page.dart';
import 'package:anthorum/widgets/settings/calendars_page.dart';
import 'package:anthorum/widgets/settings/commands_page.dart';
import 'package:anthorum/widgets/settings/general_page.dart';
import 'package:anthorum/widgets/incoming/duplicate_cards.dart';
import 'package:anthorum/widgets/incoming/incoming_screen.dart';
import 'package:anthorum/widgets/settings/maintenance_page.dart';
import 'package:anthorum/widgets/settings/online_access_page.dart';
import 'package:anthorum/widgets/settings/repairs_page.dart';
import 'package:anthorum/widgets/settings/sync_storage_page.dart';
import 'package:anthorum/widgets/settings/settings_catalog.dart';
import 'package:anthorum/widgets/vaults_sheet.dart';

import '../support/online_door.dart';
import '../support/settle.dart';
import '../support/temp_dir.dart';
import 'support/frame_digest.dart';
import 'support/frame_spec.dart';
import 'support/screen_compare.dart';

/// A test version that may send, with one report already gone.
class _Reports extends ErrorReports {
  _Reports() : super(link: 'https://example.org/s/abc');

  @override
  bool get on => true;

  @override
  String get code => 'K7M-4QD';

  @override
  DateTime? get lastSent => DateTime(2026, 12, 12, 9, 30);
}

/// A vault without any setting saved.
class _NoFiles extends Fake implements VaultStorage {
  @override
  Object get syncIdentity => this;

  @override
  Future<bool> existsNow(String path) async => false;
}

SettingsSheet _settings({
  WorkspaceController? workspace,
  VoidCallback? onManageVaults,
  VoidCallback? onShareAiSetup,
  VoidCallback? onSemanticSearch,
  BatteryMode? batteryMode,
  VaultStorage? storage,
  OnlineAccess? onlineAccess,
}) => SettingsSheet(
  onlineAccess: onlineAccess,
  entries: settingsSearchEntries,
  // The AI rows are live, as in the app; the frames open none of them.
  audioPolicyRead: () => throw UnimplementedError(),
  readScreenshotsStatus: () => throw UnimplementedError(),
  workspace: workspace,
  storage: storage,
  onShareAiSetup: onShareAiSetup,
  onSemanticSearch: onSemanticSearch,
  batteryMode: batteryMode,
  onExportCalendar: () async {},
  calendarSettings: () => const {
    'feeds': [
      {
        'id': 'lectures',
        'name': 'Lectures',
        'kind': 'iade-timetable',
        'url': 'https://example.org/all.json',
      },
      {
        'id': 'family',
        'name': 'Family',
        'kind': 'ics',
        'url': 'https://calendar.example.org/family.ics',
      },
    ],
    'cache': {
      'lectures': {'fetched': '2026-12-12T08:00:00'},
      'family': {'error': '404 Not Found'},
    },
  },
  vaultPath:
      'content://com.android.externalstorage.documents/tree/primary%3ADocuments%2FJournal',
  syncStatusSubtitle: 'Nextcloud · synced 2 min ago',
  onDevices: () {},
  folderLock: true,
  themeMode: ThemeMode.system,
  onThemeModeChanged: (_) {},
  onManageVaults: onManageVaults ?? () {},
  onEnableReminders: () async {},
  onMigrateEntityTypes: () async {},
  onImportVault: () async {},
  onInstallModule: () async {},
  onTypstHelp: () {},
  onHelp: () {},
  onCheckForUpdates: () {},
  onAutoUpdateChanged: (_) {},
);

const _vaults = [
  VaultEntry(
    id: 'journal',
    name: 'Journal',
    path: '/storage/emulated/0/Documents/Journal',
    storageKind: 'android-tree',
    treeUri:
        'content://com.android.externalstorage.documents/tree/primary%3ADocuments%2FJournal',
  ),
  VaultEntry(
    id: 'thesis',
    name: 'Thesis',
    path: '/data/user/0/org.anthorum.app/files/vaults/thesis',
    storageKind: 'app-local',
  ),
  VaultEntry(
    id: 'family',
    name: 'Family tree',
    path: '/data/user/0/org.anthorum.app/files/vaults/family',
    storageKind: 'app-local',
  ),
];

/// A workspace whose calendar has a secret link.
WorkspaceController _linkedCalendar() {
  final workspace = WorkspaceController(
    taskScheduler: TaskScheduler(),
    reconcileTasks: (_) async {},
  );
  addTearDown(workspace.dispose);
  return workspace
    ..cloud = const NextcloudConfig(
      serverUrl: 'https://cloud.example.org',
      username: 'ana',
      password: 'example',
    )
    ..calendarLink = const CalendarLink(
      shareId: '7',
      url: 'https://cloud.example.org/s/example/download',
      path: 'Anthorum calendar/calendar-example.ics',
      account: 'ana https://cloud.example.org',
    );
}

/// A vault repaired by a computer, with one check stopped by three rejections.
Future<WorkspaceController> _repairs() async {
  final root = await Directory.systemTemp.createTemp('repairs-frame');
  addTearDown(() => deleteTempDir(root));
  final storage = LocalVaultStorage(root);
  await claimHealer(
    storage,
    host: 'mac-1',
    name: "Ana's MacBook",
    // The line warns after two days, so the claim is of today.
    now: DateTime.now(),
  );
  await storage.writeText(
    '_system/heal/last-run.json',
    jsonEncode({
      'at': '2026-12-24T08:30:00',
      'found': 3,
      'applied': 2,
      'undone': 0,
      'refused': null,
      'completed_at': DateTime.now().toIso8601String(),
    }),
  );
  HealRecord row(int n, String detector, String status) => HealRecord.proposed(
    detector: detector,
    tier: 2,
    at: DateTime.utc(2026, 12, 20, 0, n).toIso8601String(),
    device: 'mac-1',
    subject: 'daily/$n.typ',
    edits: [HealEdit(path: 'daily/$n.typ', start: 1, before: 'a', after: 'b')],
  ).copyWith(status: status);
  await appendHealRecords(storage, 'mac-1', [
    for (var n = 1; n <= 3; n++) row(n, 'markdown-table', 'rejected'),
    row(4, 'case-only', 'applied'),
    row(5, 'case-only', 'applied'),
    row(6, 'same-name', 'accepted'),
    row(7, 'same-name', 'rejected'),
  ]);
  final workspace = WorkspaceController(
    taskScheduler: TaskScheduler(),
    reconcileTasks: (_) async {},
  );
  addTearDown(workspace.dispose);
  return workspace
    ..vault = Vault.withStorage(storage)
    ..deviceId = 'phone-1'
    ..deviceName = "Ana's phone";
}

Future<void> _pump(
  WidgetTester tester,
  Brightness brightness,
  Widget home, {
  double height = 800,
}) async {
  tester.view.physicalSize = Size(360, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(theme: anthorumTheme(brightness), home: home),
  );
  await tester.pumpAndSettle();
}

void _expectFrame(
  WidgetTester tester,
  String frame,
  Brightness brightness, {
  bool Function(FrameText)? skip,
  Set<String> unordered = const {},
}) {
  var digest = frameDigest(frameSpec(frame, brightness));
  if (skip != null) {
    digest = FrameDigest(
      texts: digest.texts.where((t) => !skip(t)).toList(),
      overlayTexts: digest.overlayTexts.where((t) => !skip(t)).toList(),
      icons: digest.icons,
      repeats: digest.repeats,
    );
  }
  final result = compareScreen(
    tester,
    digest,
    brightness: brightness,
    knownDrift: knownDrift(frame),
    unordered: unordered,
  );
  expect(result.ok, isTrue, reason: result.toString());
}

void main() {
  testWidgets('Repairs: take the job, turn a check on, turn repairs off', (
    tester,
  ) async {
    final workspace = (await tester.runAsync(_repairs))!;
    final storage = workspace.vault!.storage;
    bool shown(Finder finder) => finder.evaluate().isNotEmpty;
    final claim = find.byKey(const Key('repairs-claim'));
    final turnOn = find.text('Turn on');

    await _pump(
      tester,
      Brightness.light,
      RepairsPage(workspace: workspace, phone: true, host: 'phone-1'),
    );
    await settleUntil(tester, () => shown(claim));
    await tester.tap(claim);
    await settleUntil(
      tester,
      () => shown(find.text("Ana's phone (this phone)")) && shown(turnOn),
    );
    expect(find.text("Ana's phone (this phone)"), findsOneWidget);
    expect(claim, findsNothing);
    expect(await tester.runAsync(() => readHealer(storage)), 'phone-1');

    await tester.tap(find.text('Turn on'));
    await settleUntil(
      tester,
      () => !shown(turnOn) && shown(find.text('3 rejected')),
    );
    expect(find.text('Turn on'), findsNothing);
    expect(find.text('3 rejected'), findsOneWidget);

    await tester.tap(find.byKey(const Key('repairs-auto')));
    await settleUntil(tester, () => !shown(find.text('Repairs run on')));
    expect(find.text('Repairs run on'), findsNothing);
    expect(await tester.runAsync(() => readHealer(storage)), isNull);
  });

  testWidgets("another account's calendar link can be forgotten", (
    tester,
  ) async {
    final workspace = _linkedCalendar();
    workspace.cloud = const NextcloudConfig(
      serverUrl: 'https://cloud.example.org',
      username: 'ben',
      password: 'example',
    );
    await _pump(
      tester,
      Brightness.light,
      CalendarsPage(settings: _settings(workspace: workspace)),
    );
    final link = find.widgetWithText(
      SwitchListTile,
      'Secret link for Google and Outlook',
    );
    await tester.tap(link);
    await tester.pumpAndSettle();
    expect(find.text('Forget this link?'), findsOneWidget);
    expect(find.textContaining('goes on working'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(workspace.calendarLink, isNotNull);
  });

  for (final brightness in Brightness.values) {
    testWidgets('settings_home ${brightness.name} frame', (tester) async {
      await _pump(tester, brightness, _settings());
      _expectFrame(tester, 'settings_home', brightness);
    });

    testWidgets('settings_general ${brightness.name} frame', (tester) async {
      // The frame shows the phone's Battery mode row as well.
      final battery = BatteryMode(readPower: () async => null);
      addTearDown(battery.dispose);
      await _pump(
        tester,
        brightness,
        GeneralPage(settings: _settings(batteryMode: battery)),
      );
      // The page size and battery menus sit beside their titles and notes.
      _expectFrame(
        tester,
        'settings_general',
        brightness,
        unordered: {'A4', 'Automatic'},
      );
    });

    testWidgets('settings_sync_storage ${brightness.name} frame', (
      tester,
    ) async {
      await _pump(tester, brightness, SyncStoragePage(settings: _settings()));
      _expectFrame(tester, 'settings_sync_storage', brightness);
    });

    testWidgets('settings_ai ${brightness.name} frame', (tester) async {
      await _pump(
        tester,
        brightness,
        AiPage(
          settings: _settings(
            onShareAiSetup: () {},
            onSemanticSearch: () {},
            storage: _NoFiles(),
            onlineAccess: FakeDoor().access(),
          ),
        ),
        height: 980,
      );
      _expectFrame(tester, 'settings_ai', brightness);
    });

    testWidgets('settings_online_access ${brightness.name} frames', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('online-frame-');
      addTearDown(() => deleteTempDir(dir));
      final door = FakeDoor();
      final online = door.access()
        ..follow(onlineRegistry(File('${dir.path}/vaults.json')));
      await _pump(
        tester,
        brightness,
        OnlineAccessPage(online: online),
        height: 980,
      );
      _expectFrame(tester, 'settings_online_access', brightness);

      await tester.tap(find.byType(Switch));
      await settleUntil(tester, () => door.runs.length == 2);
      door.last.say({'state': 'open', 'url': 'https://mac.example.org/mcp'});
      await settleUntil(tester, () => online.state == OnlineState.open);
      await tester.pumpAndSettle();
      _expectFrame(tester, 'settings_online_access_open', brightness);
    });

    testWidgets('settings_calendars ${brightness.name} frame', (tester) async {
      await _pump(
        tester,
        brightness,
        CalendarsPage(settings: _settings(workspace: _linkedCalendar())),
      );
      _expectFrame(tester, 'settings_calendars', brightness);
    });

    testWidgets('settings_calendars_removed ${brightness.name} frame', (
      tester,
    ) async {
      await _pump(
        tester,
        brightness,
        CalendarsPage(settings: _settings(workspace: _linkedCalendar())),
      );
      await tester.tap(find.byTooltip('Remove calendar').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      _expectFrame(tester, 'settings_calendars_removed', brightness);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(find.text('Family'), findsOneWidget);
    });

    testWidgets('duplicates ${brightness.name} frame', (tester) async {
      NoteRef page(String id, int day) => NoteRef(
        id: id,
        path: 'notes/$id.typ',
        title: 'Example',
        outgoingLinks: const [],
        modifiedMillis: DateTime(2026, 5, day).millisecondsSinceEpoch,
      );
      final workspace = WorkspaceController(
        taskScheduler: TaskScheduler(),
        reconcileTasks: (_) async {},
      );
      addTearDown(workspace.dispose);
      workspace.index = VaultIndex(
        notesByPath: {'notes/a.typ': page('a', 3), 'notes/b.typ': page('b', 2)},
        backlinksByTarget: const {
          'notes/a.typ': ['daily/a.typ', 'daily/b.typ'],
        },
      );
      final groups = DuplicateGroups(workspace);
      final waiting = ValueNotifier(1);
      addTearDown(groups.dispose);
      addTearDown(waiting.dispose);
      await _pump(
        tester,
        brightness,
        IncomingScreen(
          waiting: waiting,
          actions: (_, _) => const [],
          part: (_, _) => DuplicateCards(duplicates: groups),
        ),
      );
      await tester.pumpAndSettle();
      _expectFrame(tester, 'duplicates', brightness);
      expect(find.text('Keep'), findsOneWidget);
      expect(find.text('Merged, then removed'), findsOneWidget);
    });

    testWidgets('settings_maintenance ${brightness.name} frame', (
      tester,
    ) async {
      await _pump(tester, brightness, MaintenancePage(settings: _settings()));
      _expectFrame(tester, 'settings_maintenance', brightness);
    });

    testWidgets('settings_repairs ${brightness.name} frame', (tester) async {
      final workspace = await tester.runAsync(_repairs);
      await _pump(
        tester,
        brightness,
        RepairsPage(workspace: workspace!, phone: true, host: 'phone-1'),
      );
      await settleUntil(
        tester,
        () =>
            find.text('Repairs run on').evaluate().isNotEmpty &&
            find.text('3 rejected').evaluate().isNotEmpty,
      );
      _expectFrame(tester, 'settings_repairs', brightness);
    });

    testWidgets('settings_about ${brightness.name} frame', (tester) async {
      // The version is read from pubspec.yaml through the asset bundle, which
      // needs real time; a copy cached by an earlier test never completes here.
      rootBundle.evict('pubspec.yaml');
      final before = ErrorReports.instance;
      ErrorReports.instance = _Reports();
      addTearDown(() => ErrorReports.instance = before);
      await _pump(tester, brightness, AboutPage(settings: _settings()));
      for (var i = 0; i < 20 && find.text('...').evaluate().isNotEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      // The frame's version changes with every release: check its form only.
      final version = RegExp(r'^\d+\.\d+\.\d+\+\d+$');
      _expectFrame(
        tester,
        'settings_about',
        brightness,
        skip: (t) => version.hasMatch(t.text),
      );
      expect(find.textContaining(version), findsOneWidget);
    });

    testWidgets('settings_commands ${brightness.name} frame', (tester) async {
      await _pump(tester, brightness, const CommandsPage());
      _expectFrame(tester, 'settings_commands', brightness);
    });

    testWidgets('vaults_sheet ${brightness.name} frame', (tester) async {
      late BuildContext pageContext;
      await _pump(
        tester,
        brightness,
        Builder(
          builder: (context) {
            pageContext = context;
            return SyncStoragePage(
              settings: _settings(
                onManageVaults: () => showAppSheet<void>(
                  pageContext,
                  builder: (_) => VaultsSheet(
                    vaults: [
                      for (final entry in _vaults)
                        VaultFacts(
                          entry,
                          share: entry.id == 'family'
                              ? const ShareSpaceRecord(
                                  id: 'family',
                                  name: 'Family',
                                  owner: 'Ana',
                                  ownerId: 'ana',
                                  version: 3,
                                  builtAt: '2026-01-01',
                                  files: {},
                                )
                              : null,
                        ),
                    ],
                    activeVaultId: 'journal',
                    onAddVault: () {},
                    onVault: (_) {},
                    onAbout: (_) {},
                    onOpenSharedFile: () {},
                    onScan: () {},
                    onOpenSample: () {},
                    onDashboard: () {},
                  ),
                ),
              ),
            );
          },
        ),
      );
      await tester.tap(find.text('Boxes'));
      await tester.pumpAndSettle();
      _expectFrame(tester, 'vaults_sheet', brightness);
    });
  }
}
