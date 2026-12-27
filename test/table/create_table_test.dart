import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/table/create_table.dart';
import 'package:anthorum_core/src/storage.dart';

void main() {
  late Directory root;
  late LocalVaultStorage storage;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('create-table-');
    storage = LocalVaultStorage(root);
    await Directory('${root.path}/assets').create();
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test(
    'creates the csv with headers and a sidecar, then numbers a clash',
    () async {
      expect(
        await createDataTable(storage, 'Students', 3),
        'assets/Students.csv',
      );
      expect(
        await storage.readText('assets/Students.csv'),
        'Column 1,Column 2,Column 3\n',
      );
      expect(await storage.exists('assets/Students.csv.table.json'), isTrue);
      expect(
        await createDataTable(storage, 'Students', 3),
        'assets/Students 2.csv',
      );
    },
  );

  test('settings that wait for their table are not written over', () async {
    const waiting = 'assets/Students.csv.table.json';
    await storage.writeText(waiting, '{"mine":1}');
    expect(
      await createDataTable(storage, 'Students', 3),
      'assets/Students 2.csv',
    );
    expect(await storage.readText(waiting), '{"mine":1}');
  });

  test('makes an unsafe name safe', () async {
    final path = await createDataTable(storage, 'a:b/c', 1);
    expect(path, isNot(contains(':')));
    expect(path.substring('assets/'.length), isNot(contains('/')));
    expect(await storage.exists(path), isTrue);
  });
}
