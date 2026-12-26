import 'dart:convert';
import 'dart:io';

import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/temp_dir.dart';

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

  // The tests with two vaults stay first: after a full start of the app, their
  // real file work does not end under the test clock.
  Future<void> settle(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 60 && finder.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  // A spinner is on screen: nothing to settle.
  Future<void> turn(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  for (final way in ['switching to it', 'disconnecting the open one']) {
    testWidgets('a registered vault whose folder is not there asks when '
        '$way, and Cancel makes nothing', (tester) async {
      final mine = '${base.path}/mine';
      final theirs = '${base.path}/theirs';
      final registry = (await tester.runAsync(() async {
        await Vault(Directory(mine)).ensureCreated();
        await File('${base.path}/vaults.json').writeAsString(
          jsonEncode({
            'version': 3,
            'active': 'mine',
            'deviceId': 'this-device',
            'onboardingComplete': true,
            'vaults': [
              VaultEntry(id: 'mine', name: 'Mine', path: mine).toJson(),
              VaultEntry(id: 'theirs', name: 'Theirs', path: theirs).toJson(),
            ],
          }),
        );
        return VaultRegistry.load();
      }))!;
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(home: HomeScreen(startup: () async {})),
      );
      await tester.pump();
      final dynamic home = tester.state(find.byType(HomeScreen));
      home.vaultRegistry = registry;
      final open = Vault(Directory(mine));
      home.workspace.vault = open;
      home.workspace.notifyListeners();
      await tester.pump(const Duration(seconds: 1));
      final before = folders();

      await tester.tap(find.text('More').last);
      await turn(tester);
      await tester.tap(find.text('Vaults'));
      await settle(tester, find.text('Theirs'));
      await turn(tester);
      if (way == 'switching to it') {
        await tester.tap(find.text('Theirs'));
      } else {
        await tester.tap(find.byTooltip('Vault actions').first);
        await turn(tester);
        await turn(tester);
        await tester.tap(find.text('Disconnect (keep files)'));
        await turn(tester);
        await turn(tester);
        await tester.tap(find.text('Disconnect'));
      }
      await settle(tester, find.text('Theirs did not open'));
      expect(find.text('Theirs did not open'), findsOneWidget);
      expect(folders(), before);

      await tester.tap(find.text('Cancel'));
      await tester.pump(const Duration(seconds: 1));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(folders(), before);
      if (way == 'switching to it') {
        final kept = await tester.runAsync(VaultRegistry.load);
        expect(kept!.active.id, 'mine');
        expect(home.workspace.vault, same(open));
      } else {
        expect(home.workspace.vault, isNull);
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 2));
    });
  }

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
