import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/battery_mode.dart';
import 'package:anthorum/calendar_link.dart';
import 'package:anthorum/nextcloud_sync.dart' show NextcloudConfig;
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show NoteRef, VaultIndex, VaultStorage;
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/ds/app_sheet.dart';
import 'package:anthorum/widgets/settings/about_page.dart';
import 'package:anthorum/widgets/settings/ai_page.dart';
import 'package:anthorum/widgets/settings/calendars_page.dart';
import 'package:anthorum/widgets/settings/commands_page.dart';
import 'package:anthorum/widgets/settings/general_page.dart';
import 'package:anthorum/widgets/settings/maintenance_page.dart';
import 'package:anthorum/widgets/settings/sync_storage_page.dart';
import 'package:anthorum/widgets/settings_sheet.dart';
import 'package:anthorum/widgets/vaults_sheet.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// Settings pages and the Vaults sheet against their FigCraft frames
/// (made-up vaults and calendars).
Map<String, Object?> _spec(String frame, Brightness brightness) =>
    (jsonDecode(
              File(
                'design/figcraft/specs/${frame}_${brightness.name}.json',
              ).readAsStringSync(),
            )
            as Map)
        .cast<String, Object?>();

Set<String> _drift(String frame) =>
    ((((jsonDecode(File('design/screens.json').readAsStringSync())
                            as Map)['frames']
                        as Map)[frame]
                    as Map)['knownDrift']
                as List? ??
            const [])
        .cast<String>()
        .toSet();

/// A vault without any setting saved.
class _NoFiles extends Fake implements VaultStorage {
  @override
  Future<bool> existsNow(String path) async => false;
}

SettingsSheet _settings({
  WorkspaceController? workspace,
  VoidCallback? onManageVaults,
  VoidCallback? onShareAiSetup,
  BatteryMode? batteryMode,
  VaultStorage? storage,
}) => SettingsSheet(
  workspace: workspace,
  storage: storage,
  onShareAiSetup: onShareAiSetup,
  batteryMode: batteryMode,
  onExportCalendar: () async {},
  calendarSettings: const {
    'feeds': [
      {'id': 'lectures', 'name': 'Lectures', 'kind': 'iade-timetable'},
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
  cloud: null,
  syncing: false,
  syncStatusSubtitle: 'Nextcloud · synced 2 min ago',
  onNextcloud: () {},
  onDevices: () {},
  onShares: () {},
  folderLock: true,
  vaultCount: 2,
  themeMode: ThemeMode.system,
  onThemeModeChanged: (_) {},
  onManageVaults: onManageVaults ?? () {},
  onEnableReminders: () async {},
  onMigrateEntityTypes: () async {},
  onStripImportNoise: () async {},
  onImportVault: () async {},
  onInstallModule: () async {},
  onTypstHelp: () {},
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

Future<void> _pump(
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
  await tester.pumpAndSettle();
}

void _expectFrame(
  WidgetTester tester,
  String frame,
  Brightness brightness, {
  bool Function(FrameText)? skip,
  Set<String> unordered = const {},
}) {
  var digest = frameDigest(_spec(frame, brightness));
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
    knownDrift: _drift(frame),
    unordered: unordered,
  );
  expect(result.ok, isTrue, reason: result.toString());
}

void main() {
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
          settings: _settings(onShareAiSetup: () {}, storage: _NoFiles()),
        ),
      );
      _expectFrame(tester, 'settings_ai', brightness);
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
      await _pump(
        tester,
        brightness,
        MaintenancePage(settings: _settings(workspace: workspace)),
      );
      await tester.tap(find.text('Duplicates'));
      await tester.pumpAndSettle();
      // A pushed route is in the overlay list in compareScreen.
      final frame = frameDigest(_spec('duplicates', brightness));
      final result = compareScreen(
        tester,
        FrameDigest(
          texts: const [],
          overlayTexts: frame.texts,
          icons: frame.icons,
          repeats: frame.repeats,
        ),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
      expect(find.text('Keep'), findsOneWidget);
      expect(find.text('Merged, then removed'), findsOneWidget);
    });

    testWidgets('settings_maintenance ${brightness.name} frame', (
      tester,
    ) async {
      await _pump(tester, brightness, MaintenancePage(settings: _settings()));
      _expectFrame(tester, 'settings_maintenance', brightness);
    });

    testWidgets('settings_about ${brightness.name} frame', (tester) async {
      // The version is read from pubspec.yaml through the asset bundle, which
      // needs real time; a copy cached by an earlier test never completes here.
      rootBundle.evict('pubspec.yaml');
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
                    vaults: _vaults,
                    activeVaultId: 'journal',
                    onAddVault: () {},
                    onSwitchVault: (_) {},
                    onForgetVault: (_) {},
                    onDeleteVault: (_) {},
                    onOpenSharedFile: () {},
                    onNewGroupSpace: () {},
                    onOpenSample: () {},
                    sharedSubtitles: const {
                      'family': 'Shared by Ana · read-only · version 3',
                    },
                  ),
                ),
              ),
            );
          },
        ),
      );
      await tester.tap(find.text('Vaults'));
      await tester.pumpAndSettle();
      _expectFrame(tester, 'vaults_sheet', brightness);
    });
  }
}
