import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/database/anthorum_database.dart';

NodeData _shot(String content) => NodeData(
  id: 'shot-7f61352333c11c52',
  type: 'screenshot',
  title: 'Screenshot',
  content: content,
  attributesJson: '{"contentHash":"${content.hashCode}"}',
  createdAtMs: 1,
  updatedAtMs: 1,
);

void main() {
  test('projection refreshes the type of a projected note', () async {
    final db = AnthorumDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await db.projectNodes([
      const NodeData(
        id: 'n1',
        type: 'note',
        title: 'Ana',
        content: 'v1',
        attributesJson: '{}',
        createdAtMs: 1,
        updatedAtMs: 1,
      ),
    ]);
    await db.projectNodes([
      const NodeData(
        id: 'n1',
        type: 'person',
        title: 'Ana',
        content: 'v2',
        attributesJson: '{}',
        createdAtMs: 1,
        updatedAtMs: 1,
      ),
    ]);
    final node = await (db.select(
      db.nodes,
    )..where((t) => t.id.equals('n1'))).getSingle();
    expect(node.type, 'person');
  });

  test('projection refreshes a projected note whose file changed', () async {
    final db = AnthorumDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    // First projection: the screenshot's Text section is still empty.
    await db.projectNodes([_shot('== Description\nA concert\n== Text\n')]);
    // The OCR producer later writes the Text section into the same file.
    await db.projectNodes([
      _shot('== Description\nA concert\n== Text\nMONSANTOS'),
    ]);
    expect(
      await db.searchNodeIds('MONSANTOS'),
      contains('shot-7f61352333c11c52'),
    );
  });
}
