import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum/online_access.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/settings/online_access_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/online_door.dart';
import '../support/settle.dart';
import '../support/temp_dir.dart';

const _address = 'https://mac.example.org/mcp';

void main() {
  late Directory dir;
  late VaultRegistry registry;
  late FakeDoor door;
  late OnlineAccess online;

  VaultEntry box(String id) => registry.entries.firstWhere((e) => e.id == id);
  String saved() => registry.file.readAsStringSync();
  void noKey(String key) => fail('a key was made');

  setUp(() {
    dir = Directory.systemTemp.createTempSync('online-access-');
    registry = onlineRegistry(File('${dir.path}/vaults.json'));
    door = FakeDoor();
    online = door.access();
  });
  tearDown(() => deleteTempDir(dir));

  test('off by default: nothing starts', () async {
    online.follow(registry);
    await pumpEventQueue();
    expect(door.runs, isEmpty);
    expect(online.state, OnlineState.off);
    await registry.save();
    expect(saved(), isNot(contains('online')));
  });

  test('on makes one key and starts one process', () async {
    online.follow(registry);
    final keys = <String>[];
    await online.turnOn(box('notes'), keys.add);
    await pumpEventQueue();
    expect(keys, ['made-up-key-1']);
    expect(door.runs, [
      ['mcp', '/boxes/notes', '--new-key'],
      ['mcp', '/boxes/notes', '--http', '--funnel'],
    ]);
    expect(door.command, '/made-up/anthorum');
    expect(online.state, OnlineState.starting);

    door.last.say({'state': 'allow', 'url': 'https://login.example.org/f'});
    await pumpEventQueue();
    expect(online.state, OnlineState.allow);
    expect(online.url, 'https://login.example.org/f');
    door.last.say({'state': 'open', 'url': _address});
    await pumpEventQueue();
    expect(online.state, OnlineState.open);
    expect(online.url, _address);

    final json = jsonDecode(saved()) as Map;
    expect(json['onlineBox'], 'notes');
    expect(json['onlineKeys'], ['notes']);
    expect(saved(), isNot(contains('made-up-key')));
  });

  test('the link stays when Tailscale does not wait for the yes', () async {
    online.follow(registry);
    await online.turnOn(box('notes'), (_) {});
    await pumpEventQueue();
    door.last
      ..say({'state': 'allow', 'url': 'https://login.example.org/f'})
      ..end(0);
    await pumpEventQueue();
    expect(online.state, OnlineState.allow);
    expect(online.url, 'https://login.example.org/f');
    door.timers.last.fire();
    await pumpEventQueue();
    door.last.say({'state': 'open', 'url': _address});
    await pumpEventQueue();
    expect(online.state, OnlineState.open);
  });

  test('off closes stdin, and the second time makes no key', () async {
    online.follow(registry);
    await online.turnOn(box('notes'), (_) {});
    await pumpEventQueue();
    final first = door.last;
    await online.turnOff();
    await pumpEventQueue();
    expect(first.closed, isTrue);
    expect(first.killed, isFalse);
    expect(online.state, OnlineState.off);
    expect(registry.onlineBox, isNull);
    expect(saved(), isNot(contains('onlineBox')));
    // Its end is no failure.
    expect(door.timers.where((timer) => timer.isActive), isEmpty);

    await online.turnOn(box('notes'), noKey);
    await pumpEventQueue();
    expect(door.runs.last, contains('--funnel'));
  });

  test('a process that does not end is killed after 5 seconds', () async {
    online.follow(registry);
    await online.turnOn(box('notes'), (_) {});
    await pumpEventQueue();
    door.last.deaf = true;
    var gone = false;
    unawaited(online.close().then((_) => gone = true));
    await pumpEventQueue();
    expect(door.last.closed, isTrue);
    expect(gone, isFalse);
    expect(door.timers.last.wait, const Duration(seconds: 5));
    door.timers.last.fire();
    await pumpEventQueue();
    expect(door.last.killed, isTrue);
    expect(gone, isTrue);
  });

  test('a restart opens what was left on, without a new key', () async {
    online.follow(registry);
    await online.turnOn(box('notes'), (_) {});
    await online.close();
    door.runs.clear();

    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => dir.path);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final loaded = await VaultRegistry.load();
    final again = door.access()..follow(loaded);
    await pumpEventQueue();
    expect(door.runs, [
      ['mcp', '/boxes/notes', '--http', '--funnel'],
    ]);
    expect(again.hasKey(again.box!), isTrue);

    // The box is taken out of the list: nothing of it stays online.
    await loaded.forget(again.box!, keepSecret: true);
    await pumpEventQueue();
    expect(door.last.closed, isTrue);
    expect(again.state, OnlineState.off);
    expect(loaded.onlineKeys, isEmpty);
  });

  test('each error stays while it tries again: 30 s, then 2 minutes', () async {
    online.follow(registry);
    await online.turnOn(box('notes'), (_) {});
    for (final problem in OnlineProblem.values) {
      await pumpEventQueue();
      door.last
        ..say({'state': 'error', 'code': problem.code, 'message': 'raw'})
        ..end(1);
      await pumpEventQueue();
      expect(online.state, OnlineState.error);
      expect(online.problem, problem);
      expect(
        door.timers.last.wait,
        problem == OnlineProblem.values.first
            ? const Duration(seconds: 30)
            : const Duration(minutes: 2),
      );
      final before = door.runs.length;
      door.timers.last.fire();
      await pumpEventQueue();
      expect(door.runs, hasLength(before + 1));
      door.last.say({'state': 'starting'});
      await pumpEventQueue();
      expect(online.problem, problem);
    }
    // Once it was open the count starts again.
    door.last
      ..say({'state': 'open', 'url': _address})
      ..say('no JSON');
    await pumpEventQueue();
    expect(online.state, OnlineState.open);
    door.last.end(1);
    await pumpEventQueue();
    expect(online.problem, OnlineProblem.failed);
    expect(online.url, isNull);
    expect(door.timers.last.wait, const Duration(seconds: 30));
    await online.turnOff();
    expect(door.timers.last.isActive, isFalse);
  });

  test('a command that is not there is a failure, tried again', () async {
    registry
      ..onlineBox = 'notes'
      ..onlineKeys = ['notes'];
    door.missing = true;
    online.follow(registry);
    await pumpEventQueue();
    expect(online.problem, OnlineProblem.failed);
    expect(door.timers.last.wait, const Duration(seconds: 30));
  });

  test('no key made: the box stays off and the output is not told', () async {
    online.follow(registry);
    door.keyExit = 1;
    Object? error;
    try {
      await online.turnOn(box('notes'), noKey);
    } catch (caught) {
      error = caught;
    }
    expect(error, isStateError);
    expect('$error', isNot(contains('made-up-key')));
    expect(registry.onlineBox, isNull);
    expect(registry.onlineKeys, isEmpty);
    expect(online.busy, isFalse);
    expect(door.runs, hasLength(1));
  });

  test('another box moves it, after the first has ended', () async {
    online.follow(registry);
    await online.turnOn(box('notes'), (_) {});
    await pumpEventQueue();
    final first = door.last..deaf = true;
    await online.turnOn(box('recipes'), (_) {});
    await pumpEventQueue();
    expect(door.runs.last, contains('--new-key'), reason: 'one at a time');
    first.end(0);
    await pumpEventQueue();
    expect(door.runs.last, ['mcp', '/boxes/recipes', '--http', '--funnel']);
    // The first box has no say any more.
    first.say({'state': 'open', 'url': 'https://old.example.org/mcp'});
    await pumpEventQueue();
    expect(online.state, OnlineState.starting);
    expect(registry.onlineBox, 'recipes');
  });

  group('page', () {
    Future<void> settle(WidgetTester tester) async {
      // First the registry file, then what the process says.
      await settleUntil(tester, () => !online.busy);
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(pumpEventQueue);
        await tester.pump();
      }
    }

    Future<List<String>> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(400, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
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
      await tester.runAsync(() async => online.follow(registry));
      await tester.pumpWidget(
        MaterialApp(home: OnlineAccessPage(online: online)),
      );
      return copied;
    }

    testWidgets('on shows the key once, then the address', (tester) async {
      final copied = await open(tester);
      expect(find.text('Off'), findsOneWidget);
      await tester.tap(find.byType(Switch));
      await settle(tester);
      expect(find.text('Starting'), findsOneWidget);
      expect(find.text('made-up-key-1'), findsOneWidget);
      await tester.tap(find.byTooltip('Copy key'));
      await tester.pump();
      expect(copied, ['made-up-key-1']);
      expect(find.text('Key copied'), findsOneWidget);

      door.last.say({'state': 'allow', 'url': 'https://login.example.org/f'});
      await settle(tester);
      expect(find.text('Allow it in Tailscale'), findsOneWidget);
      door.last.say({'state': 'open', 'url': _address});
      await settle(tester);
      expect(find.text('Allow it in Tailscale'), findsNothing);
      await tester.tap(find.byTooltip('Copy address'));
      await tester.pump();
      expect(copied.last, _address);

      // Another visit to the page does not have the key.
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        MaterialApp(home: OnlineAccessPage(online: online)),
      );
      expect(find.text(_address), findsOneWidget);
      expect(find.text('made-up-key-1'), findsNothing);
    });

    testWidgets('each error says what to do', (tester) async {
      await open(tester);
      await tester.tap(find.byType(Switch));
      await settle(tester);
      for (final (code, words) in [
        ('no-tailscale', 'Install Tailscale and sign in'),
        ('tailscale-off', 'Open Tailscale and connect'),
        ('no-key', 'Make a new key below'),
        ('busy', 'Another program on this computer'),
        ('failed', 'The connection stopped'),
      ]) {
        door.last.say({'state': 'error', 'code': code, 'message': 'raw words'});
        await settle(tester);
        expect(find.textContaining(words), findsOneWidget, reason: code);
        expect(find.textContaining('raw words'), findsNothing);
      }
    });

    testWidgets('a new key is asked for first, and ends "no key"', (
      tester,
    ) async {
      await open(tester);
      await tester.tap(find.byType(Switch));
      await settle(tester);
      door.last
        ..say({'state': 'error', 'code': 'no-key'})
        ..end(1);
      await settle(tester);
      final runs = door.runs.length;
      await tester.tap(find.text('Make a new key'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(door.runs, hasLength(runs));

      await tester.tap(find.text('Make a new key'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Make a new key').last);
      await tester.pumpAndSettle();
      await settle(tester);
      expect(find.text('made-up-key-2'), findsOneWidget);
      expect(find.text('made-up-key-1'), findsNothing);
      expect(door.runs.skip(runs).map((run) => run.last), [
        '--new-key',
        '--funnel',
      ]);
    });

    testWidgets('another box has it on', (tester) async {
      registry
        ..onlineBox = 'recipes'
        ..onlineKeys = ['recipes'];
      await open(tester);
      await settle(tester);
      door.last.say({'state': 'open', 'url': _address});
      await settle(tester);
      expect(find.text('On for Recipes'), findsOneWidget);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      expect(find.text('Off'), findsOneWidget);
      expect(find.text(_address), findsNothing);
    });
  });
}
