import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_openlabtwin/anthorum_openlabtwin.dart';
import 'package:anthorum_ui/extension.dart';
import 'package:anthorum/github/github_auth.dart';
import 'package:anthorum_ui/table/display_sheet.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum/widgets/kind_icon_picker.dart';
import 'package:anthorum/widgets/nextcloud_connect_dialog.dart';
import 'package:anthorum/widgets/settings/calendars_page.dart';
import 'package:anthorum/widgets/settings/github_sign_in.dart';
import 'package:anthorum/widgets/settings/settings_page.dart';
import 'package:anthorum/widgets/settings/sync_storage_page.dart';
import 'package:anthorum/widgets/settings/settings_catalog.dart';
import 'package:anthorum/widgets/update_available_dialog.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// Settings dialogs against their FigCraft frames, each opened from the page
/// that opens it in the app (made-up calendars and accounts).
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

SettingsSheet _settings({VoidCallback? onNextcloud}) => SettingsSheet(
  entries: settingsSearchEntries,
  calendarSettings: const {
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
        'hours': 6,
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
  onNextcloud: onNextcloud ?? () {},
  onDevices: () {},
  onShares: () {},
  vaultCount: 2,
  themeMode: ThemeMode.system,
  onThemeModeChanged: (_) {},
  onManageVaults: () {},
  onEnableReminders: () async {},
  onMigrateEntityTypes: () async {},
  onStripImportNoise: () async {},
  onImportVault: () async {},
  onInstallModule: () async {},
);

/// Hands out a device code and never finishes, so the code dialog stays up.
class _PendingAuth extends GitHubAuth {
  @override
  Future<String?> token() async => null;
  @override
  Future<DeviceCodeResponse> requestDeviceCode() async =>
      const DeviceCodeResponse(
        deviceCode: 'device',
        userCode: 'WDJB-MJHT',
        verificationUri: 'https://github.com/login/device',
        expiresIn: 900,
        interval: 5,
      );
  @override
  Future<String> pollForToken(
    DeviceCodeResponse code, {
    bool Function()? isCancelled,
  }) => Completer<String>().future;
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
  String cancel = 'Cancel',
}) {
  final result = compareScreen(
    tester,
    frameDigest(_spec(frame, brightness)),
    brightness: brightness,
    knownDrift: _drift(frame),
    // Cancel sits left of the dialog's main action on the same row.
    unordered: {cancel},
  );
  expect(result.ok, isTrue, reason: result.toString());
}

void main() {
  testWidgets('calendar help wraps and leaves space before refresh', (
    tester,
  ) async {
    await _pump(tester, Brightness.light, CalendarsPage(settings: _settings()));
    await tester.tap(find.text('Add calendar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Google Calendar'));
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(find.byType(TextField).at(1));
    expect(field.decoration!.helperMaxLines, greaterThan(1));
    expect(
      tester.getTopLeft(find.byType(TextField).at(2)).dy -
          tester.getBottomLeft(find.text(field.decoration!.helperText!)).dy,
      greaterThanOrEqualTo(kSpace8),
    );
  });

  testWidgets('kind icon choices have minimum tap targets', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 240,
              child: KindIconPicker(selected: null, onSelected: (_) {}),
            ),
          ),
        ),
      ),
    );
    final button = find.byKey(
      ValueKey('kind-icon-${kindIconPalette.keys.first}'),
    );
    expect(tester.getSize(button).width, greaterThanOrEqualTo(kMinTapTarget));
    expect(tester.getSize(button).height, greaterThanOrEqualTo(kMinTapTarget));
  });

  for (final brightness in Brightness.values) {
    testWidgets('calendar_editor ${brightness.name} frame', (tester) async {
      await _pump(tester, brightness, CalendarsPage(settings: _settings()));
      await tester.tap(find.text('Family'));
      await tester.pumpAndSettle();
      _expectFrame(tester, 'calendar_editor', brightness);
    });

    testWidgets('iade_calendar_dialog ${brightness.name} frame', (
      tester,
    ) async {
      activeExtensions = const [OpenLabTwinExtension()];
      addTearDown(() => activeExtensions = const []);
      await _pump(tester, brightness, CalendarsPage(settings: _settings()));
      await tester.tap(find.text('Add calendar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('IADE'));
      await tester.pumpAndSettle();
      _expectFrame(tester, 'iade_calendar_dialog', brightness);
    });

    testWidgets('view_name_dialog ${brightness.name} frame', (tester) async {
      await _pump(
        tester,
        brightness,
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => askViewName(context, initial: 'Reading list'),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      _expectFrame(tester, 'view_name_dialog', brightness);
    });

    testWidgets('update_available_dialog ${brightness.name} frame', (
      tester,
    ) async {
      await _pump(
        tester,
        brightness,
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showDialog<bool>(
                  context: context,
                  builder: (_) => const UpdateAvailableDialog(
                    version: '0.39.0',
                    notes: 'Android checks GitHub for new versions itself.',
                    action: 'Install',
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      _expectFrame(
        tester,
        'update_available_dialog',
        brightness,
        cancel: 'Later',
      );
    });

    testWidgets('nextcloud_connect ${brightness.name} frame', (tester) async {
      late BuildContext pageContext;
      await _pump(
        tester,
        brightness,
        Builder(
          builder: (context) {
            pageContext = context;
            return SyncStoragePage(
              settings: _settings(
                onNextcloud: () => showDialog<void>(
                  context: pageContext,
                  builder: (_) => const NextcloudConnectDialog(),
                ),
              ),
            );
          },
        ),
      );
      await tester.tap(find.text('This vault'));
      await tester.pumpAndSettle();
      _expectFrame(tester, 'nextcloud_connect', brightness);
    });

    testWidgets('github_sign_in_code ${brightness.name} frame', (tester) async {
      await _pump(
        tester,
        brightness,
        SettingsPage(
          title: 'Extensions',
          children: [
            GitHubSignIn(
              auth: _PendingAuth(),
              resolveToken: () async => null,
              openUrl: (_) async => true,
            ),
          ],
        ),
      );
      await tester.tap(find.text('Sign in with GitHub'));
      await tester.pumpAndSettle();
      _expectFrame(tester, 'github_sign_in_code', brightness);
    });
  }
}
