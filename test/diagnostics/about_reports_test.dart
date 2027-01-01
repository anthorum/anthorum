import 'package:anthorum/diagnostics/error_reports.dart';
import 'package:anthorum/widgets/settings/about_page.dart';
import 'package:anthorum/widgets/settings/settings_catalog.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Reports extends ErrorReports {
  _Reports() : super(link: 'https://example.org/s/abc');

  bool _on = false, _asked = false;

  @override
  bool get on => _on;

  @override
  String get code => _asked ? 'K7M-4QD' : '';

  @override
  Future<void> answer(bool agreed) async {
    _on = agreed;
    _asked |= agreed;
    notifyListeners();
  }
}

Future<void> _pump(WidgetTester tester, ErrorReports reports) async {
  final before = ErrorReports.instance;
  ErrorReports.instance = reports;
  addTearDown(() => ErrorReports.instance = before);
  await tester.pumpWidget(
    MaterialApp(
      theme: anthorumTheme(Brightness.light),
      home: AboutPage(
        settings: SettingsSheet(
          entries: settingsSearchEntries,
          vaultPath: '/vault',
          syncStatusSubtitle: 'Off',
          themeMode: ThemeMode.system,
          onThemeModeChanged: (_) {},
          onManageVaults: () {},
          onEnableReminders: () async {},
          onMigrateEntityTypes: () async {},
          onImportVault: () async {},
          onInstallModule: () async {},
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  const toggle = ValueKey('about-error-reports');
  const tile = ValueKey('about-tester-code');

  testWidgets('a build without an address shows nothing about reports', (
    tester,
  ) async {
    await _pump(tester, ErrorReports(link: ''));
    expect(find.byKey(toggle), findsNothing);
    expect(find.byKey(tile), findsNothing);
  });

  testWidgets('the switch turns reports on and off', (tester) async {
    final reports = _Reports();
    await _pump(tester, reports);
    expect(find.text('Off'), findsOneWidget);
    expect(find.byKey(tile), findsNothing);

    await tester.tap(find.byKey(toggle));
    await tester.pump();
    expect(reports.on, isTrue);
    expect(find.text('Nothing sent yet'), findsOneWidget);
    expect(find.byKey(tile), findsOneWidget);

    await tester.tap(find.byKey(toggle));
    await tester.pump();
    expect(reports.on, isFalse);
    expect(find.text('Off'), findsOneWidget);
    // What was sent can be deleted by the code, also later.
    expect(find.byKey(tile), findsOneWidget);
  });

  testWidgets('a tap copies the tester code', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final reports = _Reports();
    await reports.answer(true);
    await _pump(tester, reports);

    await tester.tap(find.byKey(tile));
    await tester.pump();
    expect(copied, 'K7M-4QD');
    expect(find.text('Code copied'), findsOneWidget);
  });
}
