import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

class _Counting extends LocalVaultStorage {
  _Counting(super.root);
  int donorReads = 0;

  @override
  Future<String> readText(String path) {
    if (path == _peer) donorReads++;
    return super.readText(path);
  }
}

class _Inspector implements TypstInspector {
  int calls = 0;

  @override
  Future<List<TypstMetadataRecord>> inspect(TypstDocumentInput input) async {
    calls++;
    return const [
      TypstMetadataRecord(
        label: 'anthorum-note',
        value: {'id': 'read', 'title': 'Read by the engine'},
      ),
    ];
  }
}

const _peer = '${AnthorumVaultPaths.indexDonors}/peer.json';

void main() {
  late Directory root;
  late _Counting storage;
  late _Inspector inspector;
  late VaultMaintenance maintenance;

  Future<void> note(String name, String text) =>
      storage.writeText('notes/$name.typ', '= $name\n$text\n');
  Future<VaultIndex> pass() =>
      maintenance.buildIndex(inspector: inspector, deviceId: 'me');

  setUp(() async {
    root = await Directory.systemTemp.createTemp('donor_reads_');
    addTearDown(() => root.delete(recursive: true));
    storage = _Counting(root);
    inspector = _Inspector();
    // The peer knows both notes; this device has only the first yet.
    await note('one', 'first');
    await note('two', 'second');
    await VaultMaintenance(
      storage,
      publishDonor: true,
    ).buildIndex(inspector: _Inspector(), deviceId: 'peer');
    await storage.delete('notes/two.typ');
    await storage.delete(AnthorumVaultPaths.index);
    maintenance = VaultMaintenance(storage, publishDonor: true);
    await pass();
    expect(storage.donorReads, 1);
    expect(inspector.calls, 0, reason: 'the donor spares the engine');
  });

  test('an unchanged donor is not read again for an edit made here', () async {
    await note('one', 'edited here');
    await note('three', 'new here');
    final index = await pass();
    expect(index.notesByPath, hasLength(2));
    expect(inspector.calls, 2);
    await pass();
    expect(storage.donorReads, 1);
  });

  test('a note that arrives later is still taken from the donor', () async {
    await note('two', 'second');
    final index = await pass();
    expect(index.notesByPath, contains('notes/two.typ'));
    expect(inspector.calls, 0);
    expect(storage.donorReads, 2);
  });

  test('a donor that changed is read again', () async {
    final text = await File('${root.path}/$_peer').readAsString();
    await storage.writeText(_peer, '$text\n');
    await pass();
    expect(storage.donorReads, 2);
  });
}
