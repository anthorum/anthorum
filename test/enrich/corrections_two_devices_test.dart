import 'dart:convert';
import 'dart:io';

import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/src/fact_write.dart' show proposeFact;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../packages/anthorum_core/bin/mcp.dart' show callMcpTool;
import '../support/temp_dir.dart';

String _page(String id, String body) =>
    '#import "/_system/tylog.typ" as tylog\n'
    '#show: tylog.note.with(id: "$id", title: "$id", kind: "note")\n\n$body';

/// SL.9: the person corrects and deletes on one device, an agent reads on the
/// other. The real sync engine carries the files; the vaults are made up.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    // The binding answers every request with 400; the sync here is real.
    HttpOverrides.global = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => Directory.systemTemp.path,
        );
  });

  test('a correction on one device reaches the agent on the other', () async {
    final root = await Directory.systemTemp.createTemp('corrections-');
    addTearDown(() => deleteTempDir(root));
    Future<Vault> open(String name) async {
      final vault = Vault(await Directory('${root.path}/$name').create());
      await vault.ensureCreated();
      return vault;
    }

    final mac = await open('mac'), phone = await open('phone');
    final macRoot = Directory('${root.path}/mac');
    final phoneRoot = Directory('${root.path}/phone');
    const rent = 'The rent of the workshop is 900 a month.';
    const key = 'Mira keeps the spare key under the green pot.';
    await mac.saveNote(
      'notes/rent.typ',
      _page('rent', '$rent\n\nIt is dry.\n'),
    );
    await mac.saveNote('notes/key.typ', _page('key', '$key\n'));
    await mac.saveNote('notes/other.typ', _page('other', 'Paint is blue.\n'));
    for (final (statement, cite) in [
      ('Plan with a workshop rent of 900', 'note:rent "$rent"'),
      ('The workshop key is under the pot', 'note:key'),
      ('Workshop paint is blue', 'note:other'),
    ]) {
      final id = await proposeFact(
        macRoot,
        statement: statement,
        cites: [cite],
        source: 'chat',
        agent: 'test',
      );
      final fact = (await readFactRecords(
        mac.storage,
      )).singleWhere((f) => f.id == id);
      await recordFactDecision(mac.storage, fact, 'accepted');
    }
    // What an app made from the note that will be deleted.
    await writeEnrichRecord(mac.storage, 'notes/key.typ', {
      'items': [key],
    });

    final server = VaultDavServer(
      storage: mac.storage,
      password: 'secret',
      generation: mac.writeGeneration,
    );
    final port = await server.start();
    addTearDown(server.close);
    final config = NextcloudConfig(
      serverUrl: 'http://127.0.0.1:$port${VaultDavServer.rootPath}',
      username: 'peer',
      password: 'secret',
      kind: 'peer',
      peerId: 'a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6',
    );
    Future<void> sync() => NextcloudSync(config).sync(phone);
    Future<String> ask(Directory root) async {
      final result =
          await callMcpTool(root, {
                'name': 'recall',
                'arguments': {'query': 'workshop'},
              })
              as Map;
      return (result['content'] as List).first['text'] as String;
    }

    await sync();
    for (final text in [await ask(macRoot), await ask(phoneRoot)]) {
      expect(text, contains('[same] Plan with a workshop rent of 900'));
      expect(text, contains('[same] The workshop key is under the pot'));
    }
    final session = SessionReads(phone.storage)
      ..read('rent', await phone.storage.readText('notes/rent.typ'));

    // The person corrects one note and deletes another on the Mac.
    await mac.saveNote(
      'notes/rent.typ',
      _page('rent', '${rent.replaceAll('900', '950')}\n\nIt is dry.\n'),
    );
    final app =
        WorkspaceController(
            taskScheduler: TaskScheduler(),
            reconcileTasks: (_) async {},
          )
          ..vault = mac
          ..deviceId = 'mac';
    addTearDown(app.dispose);
    app.index = await scanVaultStorage(mac.storage);
    expect(await app.deleteNote('notes/key.typ'), isTrue);

    // Before the sync the phone can't know.
    expect(await ask(phoneRoot), contains('rent of 900'));
    await sync();

    for (final (name, root) in [('mac', macRoot), ('phone', phoneRoot)]) {
      final text = await ask(root);
      expect(text, contains('Held back: 2 decisions rest'), reason: name);
      expect(text, isNot(contains('rent of 900')), reason: name);
      expect(text, isNot(contains('under the pot')), reason: name);
      // Nothing happened to this one.
      expect(text, contains('[same] Workshop paint is blue'), reason: name);
    }
    expect(await session.corrected(), contains('note:rent (changed)'));

    // Deleted, not just missing: the receipt came along.
    final waiting = await waitingFacts(phone.storage);
    expect(
      {
        for (final item in waiting)
          for (final e in item.now.entries) e.key: e.value?.text,
      },
      {'note:rent': rent.replaceAll('900', '950'), 'note:key': null},
    );
    for (final vault in [mac, phone]) {
      final left = await correctionLeftovers(vault.storage);
      expect(
        left.where((l) => l.kind == 'use').map((l) => l.path),
        isEmpty,
        reason: vault == mac ? 'mac' : 'phone',
      );
    }

    // The phone notes when it met them: the time to reach.
    await recordArrived(phone.storage, device: 'phone');
    final seen = const LineSplitter()
        .convert(await phone.storage.readText('$correctionsDir/phone.jsonl'))
        .map((line) => (jsonDecode(line) as Map)['seen'] as String);
    expect(seen.where((s) => s.startsWith('deleted:key@')), hasLength(1));
    expect(seen.where((s) => s.startsWith('held:')), hasLength(1));

    // "Still holds" on the phone goes back to the Mac.
    final item = waiting.singleWhere((w) => !w.now.containsValue(null));
    expect(await acceptWaitingFact(phone.storage, item), isTrue);
    await sync();
    expect(await ask(macRoot), contains('[same] Plan with a workshop rent'));
  });
}
