import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/widgets/settings/ai_page.dart';
import 'package:anthorum/widgets/settings/extensions_page.dart';
import 'package:anthorum/online_access.dart';
import 'package:anthorum/widgets/settings/online_access_page.dart';
import 'package:anthorum/widgets/settings/settings_catalog.dart';

import '../support/online_door.dart';

SettingsSheet settings({OnlineAccess? onlineAccess}) => SettingsSheet(
  entries: settingsSearchEntries,
  onlineAccess: onlineAccess,
  vaultPath: '/vault',
  syncStatusSubtitle: 'Offline',
  themeMode: ThemeMode.system,
  onThemeModeChanged: (_) {},
  onManageVaults: () {},
  onEnableReminders: () async {},
  onMigrateEntityTypes: () async {},
  onImportVault: () async {},
  onInstallModule: () async {},
  screenshotsMode: 'off',
  screenshotsTime: '03:00',
  onConfigureScreenshots: (_, _) async {},
  onProcessScreenshots: () async {},
  readScreenshotsStatus: () async => 'Ready',
);

Future<void> pumpSettings(
  WidgetTester tester, {
  Size size = const Size(400, 800),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(home: settings()));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('OpenLabTwin search opens its Extensions switch (EXT.3)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home: settings()));
    await tester.enterText(
      find.byKey(const ValueKey('settings-search')),
      'OpenLabTwin',
    );
    await tester.pump();
    expect(find.text('Extensions › OpenLabTwin'), findsOneWidget);
    await tester.tap(find.widgetWithText(ListTile, 'OpenLabTwin'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(ExtensionsPage), findsOneWidget);
    // OpenLabTwin's own page: its switch, and its sign-in section only once
    // it is on.
    expect(find.byKey(const ValueKey('extensions-olt-switch')), findsOneWidget);
    expect(find.byType(ExpansionTile), findsNothing);
  });

  testWidgets('News desk settings live on the News desk page', (tester) async {
    await pumpSettings(tester);
    await tester.enterText(
      find.byKey(const ValueKey('settings-search')),
      'publish',
    );
    await tester.pump();
    expect(find.text('Extensions › News desk'), findsOneWidget);
  });

  testWidgets("searching OCR opens Screenshots", (tester) async {
    await pumpSettings(tester);

    await tester.enterText(
      find.byKey(const ValueKey('settings-search')),
      'OCR',
    );
    await tester.pump();
    expect(find.text('Screenshots'), findsOneWidget);
    expect(find.text('AI › Screenshots'), findsOneWidget);
    // A top-level match shows its summary, not its own name again.
    expect(find.text('Servers, audio, articles, screenshots'), findsOneWidget);

    await tester.tap(find.text('Screenshots'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Screenshots'), findsOneWidget);
  });

  testWidgets('searching ChatGPT finds Online access, only where it works', (
    tester,
  ) async {
    Future<void> search(OnlineAccess? online) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        MaterialApp(home: settings(onlineAccess: online)),
      );
      await tester.enterText(
        find.byKey(const ValueKey('settings-search')),
        'chatgpt',
      );
      await tester.pump();
    }

    await search(null);
    expect(find.text('AI › Online access'), findsNothing);
    await search(FakeDoor().access());
    await tester.tap(find.text('AI › Online access'));
    await tester.pumpAndSettle();
    expect(find.byType(OnlineAccessPage), findsOneWidget);
  });

  testWidgets('wide Settings shows the home and selected page side by side', (
    tester,
  ) async {
    await pumpSettings(tester, size: const Size(1200, 800));

    expect(find.byKey(const ValueKey('settings-search')), findsOneWidget);
    await tester.tap(find.text('AI').first);
    await tester.pumpAndSettle();
    expect(find.byType(AiPage), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-search')), findsOneWidget);
  });

  testWidgets('narrow Settings still pushes a group page', (tester) async {
    await pumpSettings(tester);

    await tester.tap(find.text('AI'));
    await tester.pumpAndSettle();
    expect(find.byType(AiPage), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-search')), findsNothing);
  });
}
