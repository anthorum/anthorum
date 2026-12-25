import 'dart:convert';
import 'dart:io';

import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/temp_dir.dart';

/// A vault that does not open is never swapped for an empty one without a yes
/// (AUD.17).
void main() {
  late Directory base;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    base = await Directory.systemTemp.createTemp('vault_not_opened');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, (_) async => base.path);
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, null);
    await deleteTempDir(base);
  });

  Future<void> register(String path) =>
      File('${base.path}/vaults.json').writeAsString(
        jsonEncode({
          'version': 3,
          'active': 'mine',
          'deviceId': 'this-device',
          'onboardingComplete': true,
          'vaults': [VaultEntry(id: 'mine', name: 'Mine', path: path).toJson()],
        }),
      );

  Future<void> start(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    for (var i = 0; i < 60; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      if (find.text('Mine did not open').evaluate().isNotEmpty) return;
    }
  }

  List<String> folders() => [
    for (final entry in base.listSync().whereType<Directory>())
      entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty),
  ];

  for (final (what, prepare) in [
    (
      'with a marker it cannot read',
      (String path) {
        File('$path/${Vault.settingsPath}')
          ..createSync(recursive: true)
          ..writeAsStringSync('{"schema":99}');
        File('$path/notes/a.typ')
          ..createSync(recursive: true)
          ..writeAsStringSync('My words');
      },
    ),
    ('whose folder is not there', (String path) {}),
  ]) {
    testWidgets('a vault $what asks, and No changes nothing', (tester) async {
      final path = '${base.path}/mine';
      prepare(path);
      final before = folders();
      await tester.runAsync(() => register(path));
      await start(tester);
      expect(find.text('Mine did not open'), findsOneWidget);
      expect(folders(), before);

      await tester.tap(find.text('Cancel'));
      await tester.pump(const Duration(seconds: 1));
      expect(folders(), before);
      final kept = await tester.runAsync(VaultRegistry.load);
      expect(kept!.active.id, 'mine');
      expect(kept.entries, hasLength(1));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 2));
    });
  }
}
