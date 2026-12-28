import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/ai/ai_settings.dart';
import 'package:anthorum/widgets/settings/ai_page.dart';
import 'package:anthorum/widgets/settings/settings_catalog.dart';
import 'package:anthorum_core/anthorum_core.dart';

class _MemoryStorage extends Fake implements VaultStorage {
  @override
  Object get syncIdentity => this;

  final files = <String, String>{};

  @override
  Future<bool> existsNow(String path) async => files.containsKey(path);

  @override
  Future<Uint8List> readBytesNow(String path) async =>
      Uint8List.fromList(utf8.encode(files[path]!));
}

SettingsSheet _sheet(VaultStorage storage) => SettingsSheet(
  entries: settingsSearchEntries,
  vaultPath: '/vault',
  storage: storage,
  syncStatusSubtitle: 'Offline',
  onNextcloud: () {},
  vaultCount: 1,
  themeMode: ThemeMode.system,
  onThemeModeChanged: (_) {},
  onManageVaults: () {},
  onEnableReminders: () async {},
  onMigrateEntityTypes: () async {},
  onStripImportNoise: () async {},
  onImportVault: () async {},
  onInstallModule: () async {},
);

Future<void> _pump(WidgetTester tester, Map<String, Object?> writer) async {
  final storage = _MemoryStorage();
  storage.files[aiSettingsPath] = jsonEncode({'_written_by': writer});
  await tester.pumpWidget(MaterialApp(home: AiPage(settings: _sheet(storage))));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a writer with a name shows the name, not the id (W67.G-5)', (
    tester,
  ) async {
    await _pump(tester, {
      'device': 'abcd1234ef567890',
      'name': 'Studio Mac',
      'at': '2026-12-06T13:36:00Z',
    });
    expect(find.textContaining('Last saved by Studio Mac'), findsOneWidget);
    expect(find.textContaining('abcd1234ef567890'), findsNothing);
  });

  testWidgets('a writer without a name shows a short id', (tester) async {
    await _pump(tester, {
      'device': 'abcd1234ef567890',
      'at': '2026-12-06T13:36:00Z',
    });
    expect(find.textContaining('Last saved by device abcd'), findsOneWidget);
    expect(find.textContaining('abcd1234ef567890'), findsNothing);
  });
}
