import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/src/record_write.dart';
import 'package:test/test.dart';

void main() {
  test('a property set to null is removed, the others stay', () async {
    final vault = await Directory.systemTemp.createTemp('anthorum_record_');
    addTearDown(() => vault.delete(recursive: true));
    await Directory('${vault.path}/notes').create();
    Future<String> write(Map<String, Object?> properties) => writeRecord(
      vault,
      VaultRecord(
        kind: 'news-item',
        id: 'n1',
        title: 'Title',
        owner: 'agent-a',
        properties: properties,
      ),
      NoteWrites(
        LocalVaultStorage(vault),
        'upsert_record',
        client: 'test',
        propose: false,
      ),
      notes: NoteLookup(vault),
    );
    final path = await write({'source': 'Example', 'status': 'draft'});
    await write({'status': null, 'absent': null});
    final properties = scanNote(
      path,
      await File('${vault.path}/$path').readAsString(),
    ).properties;
    expect(properties.keys, isNot(contains('status')));
    expect(properties.keys, isNot(contains('absent')));
    expect(properties, containsPair('source', 'Example'));
    expect(properties, containsPair('owner', 'agent-a'));
  });
}
