import 'dart:convert';
import 'dart:io';

import 'package:anthorum/ai/ai_settings.dart';
import 'package:anthorum/nextcloud_sync.dart' show NextcloudConfig;
import 'package:anthorum/screenshots_host.dart';
import 'package:anthorum/screenshots_pull.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_core/storage.dart';
import 'package:flutter_test/flutter_test.dart';

const _cloud = NextcloudConfig(
  serverUrl: 'http://127.0.0.1:1',
  username: 'me',
  password: 'secret',
);

void main() {
  late Directory root;
  late LocalVaultStorage storage;
  late VaultRegistry registry;
  late List<DateTime> sent;
  late List<bool> asked;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('host');
    storage = LocalVaultStorage(Directory('${root.path}/vault'));
    await storage.createDirectory('_system/screenshots');
    await storage.createDirectory('_system/settings');
    await storage.writeText(
      '_system/screenshots/status.json',
      jsonEncode({'last_run': '2026-12-20T03:00:00Z'}),
    );
    registry = VaultRegistry(
      File('${root.path}/vaults.json'),
      [],
      '',
      deviceId: 'd',
    );
    sent = [];
    asked = [];
  });
  tearDown(() => root.delete(recursive: true));

  ScreenshotsHost host({
    Future<bool> Function(Future<bool> Function(String) allowed)? process,
  }) => ScreenshotsHost(
    home: root.path,
    logs: '${root.path}/logs',
    isMac: false,
    sources: () async => [(dir: root, namedOnly: false)],
    send: ({config, clientFolder, required sources, required since}) async {
      sent.add(since);
      return ['2026/12/a.png'];
    },
    process:
        ({
          required config,
          required vault,
          required folder,
          required allowed,
          imagesSince,
          runAnyway = false,
        }) async => await process!(allowed)
        ? const ScreenshotsPullResult(downloaded: [], listed: 0)
        : null,
  );

  Future<void> pass(
    ScreenshotsHost host, {
    bool? answer,
    Future<bool?> Function(String)? askScripts,
  }) => host.pass(
    storage: storage,
    vaultPath: root.path,
    cloud: _cloud,
    registry: registry,
    askSend: (before) async {
      asked.add(before);
      return answer;
    },
    askScripts: askScripts ?? (_) async => null,
  );

  test('nothing is sent before a yes on this device', () async {
    final it = host();
    await pass(it);
    await pass(it);
    expect(sent, isEmpty);
    // Asked once per start; no answer is not a no.
    expect(asked, [false]);
    expect(registry.sendScreenshots, isNull);
    await pass(host(), answer: false);
    await pass(host(), answer: true);
    expect(asked, [false, false]);
    expect(sent, isEmpty);
  });

  test('after a first yes only screenshots from then on go', () async {
    final before = DateTime.now();
    final it = host();
    await pass(it, answer: true);
    await pass(it);
    expect(asked, [false]);
    expect(sent, hasLength(2));
    expect(sent.first.isBefore(before), isFalse);
  });

  test('a device that sent before is asked, and a yes leaves no gap', () async {
    await Directory('${root.path}/logs').create();
    await File('${root.path}/logs/screenshots-pull.log').writeAsString(
      '2026-12-21T10:00:00Z pass\n2026-12-21T10:00:01Z sent 2 own\n',
    );
    final it = host();
    await pass(it);
    expect(sent, isEmpty);
    await pass(host(), answer: true);
    expect(asked, [true, true]);
    expect(sent.single, DateTime.utc(2026, 12, 19, 3));
  });

  test('reading switched off sends and asks nothing', () async {
    await registry.setSendScreenshots(true);
    await storage.writeText(
      aiSettingsPath,
      jsonEncode({
        'tasks': {
          'screenshots': {'mode': 'off'},
        },
      }),
    );
    await pass(host());
    expect([...sent, ...asked], isEmpty);
  });

  test('scripts run after a yes, and again after a change', () async {
    await registry.setSendScreenshots(false);
    await storage.writeText(
      aiSettingsPath,
      jsonEncode({
        'tasks': {
          'screenshots': {'mode': 'both', 'host': aiDeviceName()},
        },
      }),
    );
    var hash = 'one';
    final ran = <String>[];
    final questions = <String>[];
    bool? yes;
    final it = host(
      process: (allowed) async {
        final ok = await allowed(hash);
        if (ok) ran.add(hash);
        return ok;
      },
    );
    Future<void> run() => pass(
      it,
      askScripts: (folder) async {
        questions.add(hash);
        return yes;
      },
    );
    await run();
    await run();
    expect(ran, isEmpty);
    expect(questions, ['one']);
    yes = true;
    hash = 'two';
    await run();
    await run();
    expect(ran, ['two', 'two']);
    yes = false;
    hash = 'three';
    await run();
    expect(ran, ['two', 'two']);
    expect(questions, ['one', 'two', 'three']);
    expect(registry.screenshotScripts, 'two');
  });
}
