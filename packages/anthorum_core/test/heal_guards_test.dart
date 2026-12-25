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
}
