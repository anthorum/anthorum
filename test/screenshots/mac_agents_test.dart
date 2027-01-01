import 'dart:convert';
import 'dart:io';

import 'package:anthorum/ai/ai_settings.dart';
import 'package:anthorum/ai/api_keys.dart' show resetClaimedApiKeys;
import 'package:anthorum/screenshots_host.dart';
import 'package:anthorum/screenshots_ocr.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_core/storage.dart';
import 'package:flutter/services.dart';
import 'package:anthorum_ui/error_text.dart' show SetUpByHand;
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

const _byHand =
    '<key>ProgramArguments</key><array><string>/bin/bash</string>'
    '<string>/Users/me/workers/screenshots_run_once.sh</string></array>';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory home;
  late File agent;

  setUp(() async {
    home = await Directory.systemTemp.createTemp('mac-agents');
    addTearDown(() => deleteTempDir(home));
    agent = File(
      '${home.path}/Library/LaunchAgents/org.anthorum.screenshots.plist',
    );
    await agent.create(recursive: true);
    await File('${home.path}/.local/bin/uv').create(recursive: true);
  });

  test('every agent names the open vault', () {
    for (final mode in ['watch', 'schedule']) {
      expect(
        screenshotLaunchAgentPlist(
          home: home.path,
          vault: '/My & vault',
          mode: mode,
        ),
        contains(
          '<key>EnvironmentVariables</key><dict><key>VAULT_ROOT</key>'
          '<string>/My &amp; vault</string></dict>',
        ),
      );
    }
  });

  test(
    'a job set up by hand is not taken for the app\'s, nor removed',
    () async {
      await agent.writeAsString(_byHand);
      expect(await installedScreenshotMode(home: home.path), 'other');
      expect(screenshotsToPublish(null, 'other', '03:00'), isNull);
      final calls = <String>[];
      for (final mode in ['off', 'both']) {
        await expectLater(
          configureScreenshotsOcr(
            '/vault',
            mode,
            '03:00',
            home: home.path,
            isMac: true,
            run: (exe, args) async {
              calls.add(args.first);
              return ProcessResult(0, 0, '501', '');
            },
          ),
          throwsA(isA<SetUpByHand>()),
        );
      }
      expect(await agent.readAsString(), _byHand);
      expect(calls, isEmpty);
    },
  );

  test('a job set up by hand beside one of the app stays by hand', () async {
    await agent.writeAsString(_byHand);
    final schedule = File(
      '${home.path}/Library/LaunchAgents/org.anthorum.screenshots.schedule.plist',
    );
    // The app's own second job, and the other way round.
    final own = screenshotLaunchAgentPlist(
      home: home.path,
      vault: '/vault',
      mode: 'schedule',
    );
    await schedule.writeAsString(own);
    expect(await installedScreenshotMode(home: home.path), 'other');
    await agent.writeAsString(own);
    await schedule.writeAsString(_byHand);
    expect(await installedScreenshotMode(home: home.path), 'other');
  });

  test('an agent that does not name the vault is installed again', () async {
    final storage = LocalVaultStorage(Directory('${home.path}/vault'));
    await storage.createDirectory('_system/settings');
    await storage.writeText(
      '_system/settings/ai.json',
      jsonEncode({
        'schema': 1,
        'tasks': {
          'screenshots': {'mode': 'watch', 'time': '03:00'},
        },
      }),
    );
    final registry = VaultRegistry(
      File('${home.path}/vaults.json'),
      [],
      '',
      deviceId: 'd',
    );
    await registry.setScreenshotsOcr('watch', '03:00');
    await agent.writeAsString('python ollama_ocr.py --watch');
    final applied = <String>[];
    Future<void> apply() => applyWantedScreenshots(
      storage,
      registry,
      '/vault',
      home: home.path,
      configure: (vault, mode, time, {scriptsDir}) async {
        applied.add(mode);
        await agent.writeAsString(
          screenshotLaunchAgentPlist(home: home.path, vault: vault, mode: mode),
        );
      },
    );
    await apply();
    await apply();
    expect(applied, ['watch']);
  });

  test('a key that can not be moved does not stop the settings', () async {
    const channel = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'write') throw PlatformException(code: 'locked');
      final key = (call.arguments as Map)['key'];
      return call.method == 'read' && key == 'ai-key:studio' ? 'sk-old' : null;
    });
    resetClaimedApiKeys();
    addTearDown(() {
      resetClaimedApiKeys();
      messenger.setMockMethodCallHandler(channel, null);
    });
    final storage = LocalVaultStorage(Directory('${home.path}/vault'));
    await storage.createDirectory('_system/settings');
    await storage.writeText(
      '_system/settings/ai.json',
      jsonEncode({
        'schema': 1,
        'connections': [
          {
            'id': 'studio',
            'label': 'Studio',
            'url': 'http://studio.example.org/v1',
          },
        ],
        'tasks': {
          'screenshots': {'mode': 'watch', 'time': '03:00'},
        },
      }),
    );
    expect((await readAiSettings(storage)).connections, hasLength(1));
    final applied = <String>[];
    await applyWantedScreenshots(
      storage,
      VaultRegistry(File('${home.path}/vaults.json'), [], '', deviceId: 'd'),
      '/vault',
      home: home.path,
      configure: (vault, mode, time, {scriptsDir}) async => applied.add(mode),
    );
    expect(applied, ['watch']);
  });

  test('Process now writes what the scripts say to the log', () async {
    final uv = File('${home.path}/uv');
    await uv.writeAsString(
      '#!/bin/sh\necho "vault \$VAULT_ROOT"\necho bad >&2\n',
    );
    await Process.run('chmod', ['+x', uv.path]);
    final result = await Process.run('/bin/sh', [
      '-c',
      screenshotsBackfillCommand,
      'anthorum-screenshots',
      uv.path,
      home.path,
      '/my vault',
    ]);
    expect(result.exitCode, 0);
    final log = File('${home.path}/org.anthorum.screenshots.log');
    for (var i = 0; i < 100; i++) {
      if (log.existsSync() && log.readAsStringSync().contains('bad')) break;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(log.readAsStringSync(), contains('vault /my vault'));
    expect(log.readAsStringSync(), contains('bad'));
  }, skip: Platform.isWindows);
}
