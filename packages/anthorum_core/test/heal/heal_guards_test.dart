import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/src/heal_run.dart';
import 'package:anthorum_core/src/storage.dart';

void main() {
  late Directory root;
  late LocalVaultStorage storage;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('heal-guards-');
    storage = LocalVaultStorage(root);
  });

  tearDown(() async {
    await root.delete(recursive: true);
  });

  test(
    'healHost uses the local hostname off macOS',
    () => expect(healHost(), Platform.localHostname),
    skip: Platform.isMacOS ? 'macOS uses the Bonjour name (heal_host_test)' : false,
  );

  test('readHealer handles missing and malformed claims; claim writes ISO time', () async {
    expect(await readHealer(storage), isNull);

    await storage.writeText(healerPath, 'not json');
    expect(await readHealer(storage), isNull);

    await storage.writeText(healerPath, '{"host": 3}');
    expect(await readHealer(storage), isNull);

    await claimHealer(
      storage,
      host: 'mac-1',
      now: DateTime.utc(2026, 12, 3),
    );
    expect(await readHealer(storage), 'mac-1');
    final decoded = jsonDecode(await storage.readText(healerPath)) as Map;
    expect(decoded['host'], 'mac-1');
    expect(decoded['claimed_at'], '2026-12-03T00:00:00.000Z');
  });

  test('claimHealer replaces the host when the role moves', () async {
    await claimHealer(
      storage,
      host: 'mac-1',
      now: DateTime.utc(2026, 12, 3),
    );
    await claimHealer(
      storage,
      host: 'mac-2',
      now: DateTime.utc(2026, 12, 4),
    );
    expect(await readHealer(storage), 'mac-2');
  });

  test('healApplyBlocker checks claim, host, then app state', () async {
    expect(
      await healApplyBlocker(storage, host: 'mac-1', appRunning: () => false),
      'no healer host claimed',
    );

    await claimHealer(
      storage,
      host: 'mac-1',
      now: DateTime.utc(2026, 12, 3),
    );
    expect(
      await healApplyBlocker(storage, host: 'mac-2', appRunning: () => false),
      'this host is not the healer host',
    );
    expect(
      await healApplyBlocker(storage, host: 'mac-1', appRunning: () => true),
      'Anthorum is running',
    );
    expect(
      await healApplyBlocker(storage, host: 'mac-1', appRunning: () => false),
      isNull,
    );
    expect(
      await healApplyBlocker(storage, host: 'mac-2', appRunning: () => true),
      'this host is not the healer host',
    );
  });

  test('the command line under the same name is not the app', () async {
    ProcessResult said(String text, [int code = 0]) =>
        ProcessResult(0, code, text, '');
    bool running(String os, ProcessResult result) => anthorumAppRunning(
      environment: const {},
      os: os,
      run: (_, _) => result,
    );
    expect(running('macos', said('12\n')), isTrue);
    expect(running('macos', said('', 1)), isFalse);
    // This test runs on `dart`, which has no Flutter files beside it.
    expect(running('linux', said('$pid\n')), Platform.isLinux ? isFalse : isTrue);
    expect(running('linux', said('$pid\n999999999\n')), isTrue);
    expect(running('linux', said('', 1)), isFalse);
    expect(
      running('windows', said('"Anthorum.exe","7","flutter_windows.dll"\r\n')),
      isTrue,
    );
    expect(
      running('windows', said('"other.exe","7","flutter_windows.dll"\r\n')),
      isFalse,
    );
    // What can't be found out counts as running.
    expect(running('windows', said('', 1)), isTrue);
    expect(
      anthorumAppRunning(
        environment: const {},
        run: (name, _) => throw ProcessException(name, const []),
      ),
      isTrue,
    );
  });

  test('a program with Flutter files beside it is the app', () async {
    final folder = await Directory.systemTemp.createTemp('anthorum_running_');
    addTearDown(() => folder.delete(recursive: true));
    await Directory('${folder.path}/data/flutter_assets').create(recursive: true);
    final program = '${folder.path}/anthorum';
    await File('/bin/sh').copy(program);
    final process = await Process.start(program, ['-c', 'read x']);
    addTearDown(process.kill);
    expect(
      anthorumAppRunning(
        environment: const {},
        run: (_, _) => ProcessResult(0, 0, '${process.pid}\n', ''),
      ),
      isTrue,
    );
  }, testOn: 'linux');

  test('anthorumAppRunning supports skip and tolerates missing pgrep', () {
    expect(
      anthorumAppRunning(environment: {'ANTHORUM_HEAL_SKIP_APP_CHECK': '1'}),
      isFalse,
    );
    expect(() => anthorumAppRunning(environment: const {}), returnsNormally);
    expect(anthorumAppRunning(environment: const {}), isA<bool>());
  });

  test('a phone takes over a job another phone left a week ago', () async {
    final start = DateTime.utc(2026, 12, 1);
    Future<bool> may(String device, DateTime at) =>
        phoneMayHeal(storage, device: device, name: device, now: at);
    await may('p1', start);
    expect(await may('p1', start.add(const Duration(minutes: 9))), isFalse);
    expect(await may('p1', start.add(const Duration(minutes: 10))), isTrue);
    await writeHealRun(storage, host: 'p1', now: start.add(const Duration(days: 3)));
    expect(await may('p2', start.add(const Duration(days: 9))), isFalse);
    expect((await readHealerClaim(storage))!.host, 'p1');
    await may('p2', start.add(const Duration(days: 11)));
    expect((await readHealerClaim(storage))!.host, 'p2');
    // The command line heals only where the owner said so.
    expect(await readHealer(storage), isNull);
  });

  test("a lost phone's claim ends though another device repairs", () async {
    final start = DateTime.utc(2026, 12, 1);
    await claimHealer(storage, host: 'p1', now: start, auto: true);
    await writeHealRun(storage, host: 'mac', now: start.add(const Duration(days: 6)));
    await phoneMayHeal(storage, device: 'p2', name: 'p2', now: start.add(const Duration(days: 8)));
    expect((await readHealerClaim(storage))!.host, 'p2');
  });

  test('a phone that syncs repairs only after a sync since its claim', () async {
    final start = DateTime.utc(2026, 12, 1);
    Future<bool> may(DateTime? synced) => phoneMayHeal(
      storage,
      device: 'p1',
      name: 'p1',
      now: start.add(const Duration(hours: 1)),
      syncs: true,
      syncedAt: synced,
    );
    await claimHealer(storage, host: 'p1', now: start, auto: true);
    expect(await may(null), isFalse);
    expect(await may(start.subtract(const Duration(minutes: 1))), isFalse);
    expect(await may(start.add(const Duration(minutes: 1))), isTrue);
  });

  test('a choice that cannot be read counts as off', () async {
    final now = DateTime.utc(2026, 12, 1);
    await claimHealer(storage, host: 'p1', now: now, auto: true);
    await storage.writeText('_system/heal/healer.json', '{"host": "m');
    expect((await readHealerClaim(storage))!.off, isTrue);
    expect(
      await phoneMayHeal(storage, device: 'p1', name: 'p1', now: now.add(const Duration(days: 1))),
      isFalse,
    );
  });
}
