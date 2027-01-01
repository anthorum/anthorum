import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:anthorum/ai/api_keys.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/ai/ai_settings.dart';
import 'package:anthorum/ai/connection_probe.dart';
import 'package:anthorum/audio/processing_policy.dart';
import 'package:anthorum/widgets/ai_connections_settings.dart';
import 'package:anthorum/widgets/ai_processing_settings.dart';

const studio = AiConnection(
  id: 'studio',
  label: 'Studio',
  url: 'http://studio/v1',
);

Future<ProbeResult> fakeProbe(
  String url, {
  String? key,
  String kind = 'openai-compatible',
  HttpClient? client,
}) async => const ProbeResult(
  ok: true,
  latencyMs: 12,
  models: [
    ProbeModel(id: 'llm', loaded: true, contextLength: 4096),
    ProbeModel(id: 'other', loaded: false),
  ],
);
Future<ModelTestResult> fakeTest(
  String url,
  String model, {
  String? key,
  String kind = 'openai-compatible',
  HttpClient? client,
}) async => const ModelTestResult(ok: true, reply: 'Bom dia', latencyMs: 25);

Finder field(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);
Finder dropdown(String label) => find.byWidgetPredicate(
  (widget) =>
      widget is DropdownButtonFormField<String> &&
      widget.decoration.labelText == label,
);
Future<void> tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> pumpSection(
  WidgetTester tester, {
  AiSettings initial = const AiSettings(),
  required ValueChanged<AiSettings> onChanged,
  bool saves = true,
  ServerProbe probe = fakeProbe,
  ModelTest testModel = fakeTest,
}) async {
  await tester.binding.setSurfaceSize(const Size(800, 1000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  var settings = initial;
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => SingleChildScrollView(
            child: AiConnectionsSection(
              settings: settings,
              probe: probe,
              testModel: testModel,
              onChanged: (next) {
                setState(() => settings = next);
                onChanged(next);
                return saves;
              },
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('the form of a server fits a narrow phone', (tester) async {
    await pumpSection(tester, onChanged: (_) {});
    await tester.binding.setSurfaceSize(const Size(320, 700));
    await tap(tester, find.text('Add server'));
    await tap(tester, find.text('Ollama'));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'add validates URL, normalizes, makes unique ids and omits keys',
    (tester) async {
      AiSettings? saved;
      await pumpSection(
        tester,
        initial: const AiSettings(connections: [studio]),
        onChanged: (next) => saved = next,
      );
      await tap(tester, find.text('Add server'));
      await tap(tester, find.text('Other server…'));
      await tester.enterText(field('Name'), 'Studio');
      await tester.enterText(field('Server URL'), 'ftp://studio');
      await tap(tester, find.text('Save'));
      expect(saved, isNull);
      expect(
        find.text('Enter an http or https URL with a server host'),
        findsOneWidget,
      );
      await tester.enterText(field('Server URL'), 'http://localhost:8888');
      await tester.enterText(field('API key'), 'secret');
      await tap(tester, find.text('Save'));
      expect(saved!.connections.last.id, 'studio-2');
      expect(saved!.connections.last.url, 'http://localhost:8888/v1');
      expect(saved!.toJson().toString(), isNot(contains('secret')));
    },
  );

  testWidgets(
    'Test discovers models, shows loaded state, tests selected model and remembers',
    (tester) async {
      String? testedModel;
      String? testedKey;
      await pumpSection(
        tester,
        initial: const AiSettings(connections: [studio]),
        onChanged: (_) {},
        testModel:
            (url, model, {key, kind = 'openai-compatible', client}) async {
              testedModel = model;
              testedKey = key;
              return fakeTest(url, model);
            },
      );
      expect(find.byIcon(Icons.help_outline), findsOneWidget);
      await tap(tester, find.text('Studio'));
      await tester.enterText(field('API key'), 'test-key');
      await tap(tester, find.text('Test connection'));
      expect(find.text('Reachable · 12 ms'), findsOneWidget);
      expect(find.text('llm · loaded · context 4096'), findsOneWidget);
      expect(find.text('other · not loaded'), findsOneWidget);
      await tap(tester, dropdown('Test model'));
      await tap(tester, find.text('other').last);
      await tap(tester, find.widgetWithText(TextButton, 'Test model'));
      expect(testedModel, 'other');
      expect(testedKey, 'test-key');
      expect(find.text('Bom dia · 25 ms'), findsOneWidget);
      await tap(tester, find.text('Save'));
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      await tap(tester, find.text('Studio'));
      expect(find.text('llm · loaded · context 4096'), findsOneWidget);
      expect(
        tester.widget<TextField>(field('API key')).controller!.text,
        'test-key',
      );
      await tap(tester, find.text('Save'));
    },
  );

  testWidgets('a cloud preset saves a cloud connection, key kept off it', (
    tester,
  ) async {
    AiSettings? saved;
    await pumpSection(
      tester,
      initial: const AiSettings(connections: [studio]),
      onChanged: (next) => saved = next,
    );
    await tap(tester, find.text('Add server'));
    await tap(tester, find.text('OpenAI (cloud)'));
    expect(
      tester.widget<TextField>(field('Server URL')).controller!.text,
      'https://api.openai.com/v1',
    );
    await tester.enterText(field('API key'), 'sk-cloud');
    await tap(tester, find.text('Save'));
    final added = saved!.connections.last;
    expect(added.cloud, isTrue);
    expect(saved!.toJson().toString(), isNot(contains('sk-cloud')));
    expect((await readApiKey(added.id, added.url)).key, 'sk-cloud');
    expect(saved!.defaultConnection?.id, 'studio');
  });

  testWidgets('a typed public address is a cloud server', (tester) async {
    AiSettings? saved;
    await pumpSection(tester, onChanged: (next) => saved = next);
    await tap(tester, find.text('Add server'));
    await tap(tester, find.text('Other server…'));
    await tester.enterText(field('Name'), 'Mine');
    await tester.enterText(field('Server URL'), 'http://studio:8888');
    await tester.pump();
    SwitchListTile cloud() =>
        tester.widget<SwitchListTile>(find.byType(SwitchListTile));
    expect(cloud().value, isFalse);
    await tester.enterText(field('Server URL'), 'https://llm.example.com');
    await tester.pump();
    expect(cloud().value, isTrue);
    // A public address cannot be called local.
    expect(cloud().onChanged, isNull);
    await tap(tester, find.text('Save'));
    expect(saved!.connections.single.cloud, isTrue);
    expect(saved!.defaultConnection, isNull);
    expect(find.text('Cloud (sends your text off-device)'), findsOneWidget);
  });

  testWidgets('a local server that passes text on can be marked cloud', (
    tester,
  ) async {
    AiSettings? saved;
    await pumpSection(
      tester,
      initial: const AiSettings(connections: [studio]),
      onChanged: (next) => saved = next,
    );
    await tap(tester, find.text('Studio'));
    await tap(tester, find.byType(SwitchListTile));
    await tap(tester, find.text('Save'));
    expect(saved!.connections.single.cloud, isTrue);
    await tap(tester, find.text('Studio'));
    await tap(tester, find.byType(SwitchListTile));
    await tap(tester, find.text('Save'));
    expect(saved!.connections.single.cloud, isFalse);
  });

  testWidgets('Test failures are visible', (tester) async {
    await pumpSection(
      tester,
      initial: const AiSettings(connections: [studio]),
      onChanged: (_) {},
      probe: (url, {key, kind = 'openai-compatible', client}) async =>
          const ProbeResult(ok: false, error: 'Timed out'),
    );
    await tap(tester, find.text('Studio'));
    await tap(tester, find.text('Test connection'));
    expect(find.text('Timed out'), findsOneWidget);
    await tap(tester, find.text('Save'));
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
  });

  testWidgets('delete requires confirmation and clears references', (
    tester,
  ) async {
    AiSettings? saved;
    await pumpSection(
      tester,
      initial: const AiSettings(
        connections: [studio],
        translate: AiTask(connection: 'studio', model: 'llm'),
      ),
      onChanged: (next) => saved = next,
    );
    await writeApiKey('studio', studio.url, 'sk-1');
    await tap(tester, find.text('Studio'));
    await tap(tester, find.text('Delete'));
    expect(find.text('Delete server?'), findsOneWidget);
    expect(saved, isNull);
    await tap(tester, find.text('Cancel'));
    expect(saved, isNull);
    await tap(tester, find.text('Delete'));
    await tap(
      tester,
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Delete'),
      ),
    );
    expect(saved!.connections, isEmpty);
    // The next server with this id must not open with the old key.
    expect((await readApiKey('studio', studio.url)).key, isNull);
    expect(saved!.translate.connection, isNull);
    expect(saved!.translate.model, isNull);
    expect(find.text('Studio'), findsNothing);
  });

  testWidgets(
    'translation Server and Model write and clear the contract keys',
    (tester) async {
      AiSettings? saved;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AiProcessingSettings(
                read: () async => const AudioPolicy(),
                write: (_) async {},
                processNow: () async {},
                readAi: () async =>
                    saved ??
                    const AiSettings(
                      connections: [studio],
                      translate: AiTask(model: 'explicit'),
                    ),
                writeAi: (next) async => saved = next,
                readWorkers: () async => [
                  WorkerStatus(
                    host: 'Mac',
                    lastSeen: DateTime.now(),
                    connections: const {
                      'studio': (reachable: true, loaded: ['llm']),
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tap(tester, dropdown('Server').first);
      await tap(tester, find.text('Studio').last);
      expect(saved!.translate.connection, 'studio');
      expect(saved!.translate.model, 'explicit');
      tester
          .widget<AiConnectionsSection>(find.byType(AiConnectionsSection))
          .onModelsChanged!('studio', const [ProbeModel(id: 'discovered')]);
      await tester.pump();
      await tap(tester, dropdown('Model').first);
      expect(find.text('discovered'), findsWidgets);
      expect(find.text('explicit'), findsWidgets);
      await tap(tester, find.text('llm').last);
      expect(saved!.toJson()['tasks'], {
        'articles': {},
        'screenshots': {},
        'enrich': {},
        'transcribe': {'quality': 'best'},
        'translate': {
          'quality': 'best',
          'connection': 'studio',
          'model': 'llm',
        },
      });
      await tap(tester, dropdown('Model').first);
      await tap(tester, find.text('Auto (ollama/ornith-1.5:35b)').last);
      expect(saved!.translate.model, isNull);
      await tap(tester, dropdown('Server').first);
      await tap(tester, find.text('Default (set on your computer)').last);
      expect(saved!.translate.connection, isNull);
      expect(saved!.translate.toJson(), {'quality': 'best'});
      // A key can take a while to be kept: its server is saved also when the
      // page is left by then.
      final section = tester.widget<AiConnectionsSection>(
        find.byType(AiConnectionsSection),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      section.onModelsChanged!('new', const []);
      expect(await section.onChanged(const AiSettings()), isTrue);
      expect(saved!.connections, isEmpty);
    },
  );

  testWidgets('Save leaves a key that the field did not show', (tester) async {
    await pumpSection(
      tester,
      initial: const AiSettings(connections: [studio]),
      onChanged: (_) {},
    );
    // The editor opens with an empty field, as when the read is late or fails.
    await tap(tester, find.text('Studio'));
    await writeApiKey('studio', studio.url, 'sk-1');
    await tap(tester, find.text('Save'));
    expect((await readApiKey('studio', studio.url)).key, 'sk-1');
    // Emptied by hand, it goes.
    await tap(tester, find.text('Studio'));
    await tester.enterText(field('API key'), '');
    await tap(tester, find.text('Save'));
    expect((await readApiKey('studio', studio.url)).key, isNull);
  });

  testWidgets('a key opens only the server at its own address', (tester) async {
    await writeApiKey('studio', studio.url, 'sk-1');
    // Another server under the same id, as from a pack or another vault.
    const other = AiConnection(
      id: 'studio',
      label: 'Studio',
      url: 'https://other.example.org/v1',
    );
    String? sent;
    await pumpSection(
      tester,
      initial: const AiSettings(connections: [other]),
      onChanged: (_) {},
      probe: (url, {key, kind = 'openai-compatible', client}) async {
        sent = key;
        return const ProbeResult(ok: true);
      },
    );
    await tap(tester, find.text('Studio'));
    await tap(tester, find.text('Test connection'));
    expect(sent, '');
    await tap(tester, find.text('Save'));
    expect((await readApiKey('studio', other.url)).key, isNull);
    expect((await readApiKey('studio', '${studio.url}/')).key, 'sk-1');
  });

  testWidgets('the old key stays when the new address was not saved', (
    tester,
  ) async {
    await writeApiKey('studio', studio.url, 'sk-1');
    await pumpSection(
      tester,
      initial: const AiSettings(connections: [studio]),
      onChanged: (_) {},
      saves: false,
    );
    await tap(tester, find.text('Studio'));
    await tester.enterText(field('Server URL'), 'http://new:1/v1');
    await tap(tester, find.text('Save'));
    expect((await readApiKey('studio', studio.url)).key, 'sk-1');
  });

  testWidgets('a key moves with the address the person changes', (
    tester,
  ) async {
    await writeApiKey('studio', studio.url, 'sk-1');
    await pumpSection(
      tester,
      initial: const AiSettings(connections: [studio]),
      onChanged: (_) {},
    );
    await tap(tester, find.text('Studio'));
    await tester.enterText(field('Server URL'), 'http://new:1/v1');
    await tap(tester, find.text('Save'));
    expect((await readApiKey('studio', 'http://new:1/v1')).key, 'sk-1');
    expect((await readApiKey('studio', studio.url)).key, isNull);
  });

  testWidgets('a stored address with a slash at the end keeps its key', (
    tester,
  ) async {
    await writeApiKey('studio', studio.url, 'sk-1');
    await pumpSection(
      tester,
      initial: AiSettings(
        connections: [studio.copyWith(url: '${studio.url}/')],
      ),
      onChanged: (_) {},
    );
    await tap(tester, find.text('Studio'));
    await tap(tester, find.text('Save'));
    expect((await readApiKey('studio', studio.url)).key, 'sk-1');
  });

  testWidgets('a server saved after its page was left undoes nothing', (
    tester,
  ) async {
    const channel = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    FlutterSecureStoragePlatform.instance = MethodChannelFlutterSecureStorage();
    final key = Completer<void>();
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'write') await key.future;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    var file = const AiSettings();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AiProcessingSettings(
              read: () async => const AudioPolicy(),
              write: (_) async {},
              processNow: () async {},
              readAi: () async => file,
              writeAi: (next) async => file = next,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, find.text('Add server'));
    await tap(tester, find.text('Other server…'));
    await tester.enterText(field('Name'), 'Slow');
    await tester.enterText(field('Server URL'), 'http://localhost:8888');
    await tester.enterText(field('API key'), 'secret');
    await tap(tester, find.text('Save'));
    expect(file.connections, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    file = const AiSettings(connections: [studio]);
    key.complete();
    await tester.pumpAndSettle();
    expect(file.connections.map((c) => c.label), ['Studio', 'Slow']);
  });

  testWidgets('a save that fails after the page was left is said', (
    tester,
  ) async {
    final write = Completer<void>();
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: const Scaffold(body: Text('Home')),
      ),
    );
    unawaited(
      navigator.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: SingleChildScrollView(
              child: AiProcessingSettings(
                section: AiSettingsSection.audio,
                read: () async => const AudioPolicy(),
                write: (_) async {},
                processNow: () async {},
                readAi: () async => const AiSettings(connections: [studio]),
                writeAi: (_) => write.future,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, dropdown('Server').first);
    await tap(tester, find.text('Studio').last);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    write.completeError(const FileSystemException('refused'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not save the AI settings'), findsOne);
  });

  testWidgets('the old key stays when the new one was not kept', (
    tester,
  ) async {
    const channel = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    FlutterSecureStoragePlatform.instance = MethodChannelFlutterSecureStorage();
    final deleted = <Object?>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final key = (call.arguments as Map)['key'];
      switch (call.method) {
        case 'read':
          return key == 'ai-key:studio ${studio.url}' ? 'sk-1' : null;
        case 'delete':
          deleted.add(key);
          return null;
        default:
          throw PlatformException(code: 'locked');
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await pumpSection(
      tester,
      initial: const AiSettings(connections: [studio]),
      onChanged: (_) {},
    );
    await tap(tester, find.text('Studio'));
    await tester.enterText(field('Server URL'), 'http://new:1/v1');
    await tap(tester, find.text('Save'));
    expect(find.textContaining('but not its key'), findsOneWidget);
    expect(deleted, isNot(contains('ai-key:studio ${studio.url}')));
  });

  testWidgets('a key from before is asked for again, not used', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'ai-key:studio': 'sk-old'});
    await pumpSection(
      tester,
      initial: const AiSettings(connections: [studio]),
      onChanged: (_) {},
    );
    await tap(tester, find.text('Studio'));
    expect(
      tester.widget<TextField>(field('API key')).controller!.text,
      isEmpty,
    );
    expect(find.textContaining('Enter the key again'), findsOneWidget);
    await tester.enterText(field('API key'), 'sk-new');
    await tap(tester, find.text('Save'));
    final saved = await readApiKey('studio', studio.url);
    expect((saved.key, saved.old), ('sk-new', false));
  });

  testWidgets('a key that can not be read says so and stays', (tester) async {
    const channel = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    final calls = <String>[];
    FlutterSecureStoragePlatform.instance = MethodChannelFlutterSecureStorage();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call.method);
      throw PlatformException(code: 'locked');
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await pumpSection(
      tester,
      initial: const AiSettings(connections: [studio]),
      onChanged: (_) {},
    );
    await tap(tester, find.text('Studio'));
    expect(find.textContaining('could not be read'), findsOneWidget);
    calls.clear();
    // With another address the key would stay behind.
    final address = find.byType(TextFormField).at(1);
    await tester.enterText(address, 'http://192.168.1.9:1234');
    await tap(tester, find.text('Save'));
    expect(find.textContaining('Enter the key again'), findsOneWidget);
    await tester.enterText(address, studio.url);
    await tap(tester, find.text('Save'));
    expect(calls, isEmpty);
    expect(find.text('Save'), findsNothing);
  });

  test('old keys go to the servers of the first vault, once', () async {
    final home = await Directory.systemTemp.createTemp('claim-');
    addTearDown(() => home.delete(recursive: true));
    final file = File('${home.path}/keys.json');
    await file.writeAsString('{"studio": "sk-old", "hand": "sk-hand"}');
    FlutterSecureStorage.setMockInitialValues({
      'ai-key:studio': 'sk-old',
      'ai-key:elsewhere': 'sk-2',
    });
    resetClaimedApiKeys();
    addTearDown(resetClaimedApiKeys);
    await claimOldApiKeys([
      (id: 'studio', url: studio.url),
      (id: 'hand', url: 'http://hand/v1/'),
      (id: 'none', url: 'http://none/v1'),
    ], supportDir: home.path);
    expect((await readApiKey('studio', studio.url)).key, 'sk-old');
    expect(jsonDecode(await file.readAsString()), {
      'studio': 'sk-old',
      'hand': 'sk-hand',
      'studio http://studio/v1': 'sk-old',
      'hand http://hand/v1': 'sk-hand',
    });
    // A server that comes later gets no old key.
    resetClaimedApiKeys();
    const later = 'https://other.example.org/v1';
    await claimOldApiKeys([(id: 'elsewhere', url: later)]);
    expect((await readApiKey('elsewhere', later)).key, isNull);
  });

  test('old keys are given out once the keychain answers', () async {
    final home = await Directory.systemTemp.createTemp('claim-');
    addTearDown(() => home.delete(recursive: true));
    final file = File('${home.path}/keys.json');
    const channel = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    final kept = {
      'ai-key:studio': 'sk-old',
      'ai-key:studio http://studio/v1': 'sk-new',
    };
    var locked = true;
    FlutterSecureStoragePlatform.instance = MethodChannelFlutterSecureStorage();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (locked) throw PlatformException(code: 'locked');
      final {'key': key as String} = call.arguments as Map;
      return switch (call.method) {
        'read' => kept[key],
        'write' => () {
          kept[key] = (call.arguments as Map)['value'] as String;
        }(),
        'delete' => () {
          kept.remove(key);
        }(),
        _ => null,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    resetClaimedApiKeys();
    addTearDown(resetClaimedApiKeys);
    final servers = [(id: 'studio', url: studio.url)];
    await claimOldApiKeys(servers, supportDir: home.path);
    expect(await file.exists(), isFalse);
    locked = false;
    // No restart in between; the key entered since is the one that counts.
    await claimOldApiKeys(servers, supportDir: home.path);
    expect(jsonDecode(await file.readAsString()), {
      'studio http://studio/v1': 'sk-new',
    });
    expect(kept, isNot(contains('ai-key:studio')));
  });
}
