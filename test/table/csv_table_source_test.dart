import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/table/csv_table_source.dart';
import 'package:anthorum_core/src/storage.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum/write_turns.dart';
import 'package:anthorum_core/anthorum_core.dart' show UnreadableSettings;

/// Says when the file has been read.
class _Slow extends LocalVaultStorage {
  _Slow(super.root);
  Completer<void>? onRead;

  /// Reads of the settings file wait for this one.
  Completer<void>? settings;

  @override
  Future<bool> existsNow(String path) async {
    if (path.startsWith('assets/') && path.endsWith('.json')) {
      await settings?.future;
    }
    return super.existsNow(path);
  }

  @override
  Future<bool> exists(String path) async {
    if (path.startsWith('assets/') && path.endsWith('.json')) {
      await settings?.future;
    }
    return super.exists(path);
  }

  @override
  Future<Uint8List> readBytes(String path) async {
    final bytes = await super.readBytes(path);
    onRead?.complete();
    onRead = null;
    return bytes;
  }
}

void main() {
  late Directory root;
  late LocalVaultStorage storage;

  Future<void> copyFixture() async {
    final source = File('test/fixtures/students_fake.csv');
    await source.copy('${root.path}/assets/students_fake.csv');
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('csv-table-source-');
    storage = LocalVaultStorage(root);
    await Directory('${root.path}/assets').create();
    await copyFixture();
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('loads table shape and inferred column choices', () async {
    final data = await CsvTableSource(
      storage: storage,
      path: 'assets/students_fake.csv',
    ).load();

    expect(data.title, 'students_fake');
    expect(data.rows, hasLength(300));
    expect(data.columns, hasLength(15));
    final course = data.columns.singleWhere(
      (column) => column.name == 'Course',
    );
    expect(course.type, ColumnType.select);
    expect(course.options, hasLength(6));
  });

  test('saves an edited row and preserves all other rows', () async {
    final source = CsvTableSource(
      storage: storage,
      path: 'assets/students_fake.csv',
    );
    final before = await source.load();
    final edited = [...before.rows[5]];
    edited[before.columns.indexWhere((column) => column.name == 'Status')] =
        'Graduated';

    expect(
      await source.save(TableChanges(edited: {5: edited})),
      SaveResult.saved,
    );
    final after = await source.load();
    expect(after.rows.take(5), before.rows.take(5));
    expect(after.rows.skip(6), before.rows.skip(6));
    expect(after.rows[5], edited);
  });

  test('reports changedOnDisk and preserves external changes', () async {
    final source = CsvTableSource(
      storage: storage,
      path: 'assets/students_fake.csv',
    );
    final before = await source.load();
    final outside = [...before.rows[20]]..[0] = 'External edit';
    final diskRows = [...before.rows]..[20] = outside;
    final diskCsv = CsvDocument.encode(
      before.columns.map((column) => column.name).toList(),
      diskRows,
      const CsvDialect(),
    );
    await storage.writeText('assets/students_fake.csv', diskCsv);
    final edited = [...before.rows[5]];
    edited[before.columns.indexWhere((column) => column.name == 'Status')] =
        'Graduated';

    expect(
      await source.save(TableChanges(edited: {5: edited})),
      SaveResult.changedOnDisk,
    );
    final after = await CsvTableSource(
      storage: storage,
      path: 'assets/students_fake.csv',
    ).load();
    expect(after.rows, diskRows);
  });

  test(
    'saveCopy creates a conflict copy with edit and leaves original alone',
    () async {
      final source = CsvTableSource(
        storage: storage,
        path: 'assets/students_fake.csv',
      );
      final before = await source.load();
      final original = await storage.readBytes('assets/students_fake.csv');
      final edited = [...before.rows[5]];
      edited[before.columns.indexWhere((column) => column.name == 'Status')] =
          'Graduated';

      final copyPath = await source.saveCopy(TableChanges(edited: {5: edited}));

      expect(copyPath, 'assets/students_fake (conflict).csv');
      expect(await storage.exists(copyPath!), isTrue);
      expect(await storage.readBytes('assets/students_fake.csv'), original);
      final copy = await CsvTableSource(
        storage: storage,
        path: copyPath,
      ).load();
      expect(copy.rows[5], edited);
    },
  );

  test('persists settings in the table sidecar', () async {
    final settings = TableSettings(types: {'Course': ColumnType.text});
    final source = CsvTableSource(
      storage: storage,
      path: 'assets/students_fake.csv',
    );

    await source.saveSettings(settings);

    expect(await storage.exists('assets/students_fake.csv.table.json'), isTrue);
    final reloaded = CsvTableSource(
      storage: storage,
      path: 'assets/students_fake.csv',
    );
    await reloaded.load();
    expect(reloaded.settings.types['Course'], ColumnType.text);
  });

  test('a sync does not write between the look and the save', () async {
    const path = 'assets/students_fake.csv';
    final slow = _Slow(root);
    final source = CsvTableSource(storage: slow, path: path);
    final data = await source.load();
    final known = await storage.readText(path);
    final read = slow.onRead = Completer();
    final saving = source.save(
      TableChanges(edited: {0: List.of(data.rows[0])..[0] = 'Changed'}),
    );
    await read.future;
    final synced = await inWriteTurn(slow, path, () async {
      if (await storage.readText(path) != known) return false;
      await storage.writeText(path, 'Name\nFrom sync\n');
      return true;
    });
    final saved = await saving == SaveResult.saved;
    expect(synced && saved, isFalse, reason: 'one replaced the other');
    expect(await storage.readText(path), contains('Changed'));
  });

  group('settings file', () {
    const path = 'assets/students_fake.csv';
    const sidecar = '$path.table.json';
    late CsvTableSource source;
    setUp(() => source = CsvTableSource(storage: storage, path: path));

    for (final (name, text) in [
      ('damaged', '{"version": 1, "types": '),
      ('newer', '{"version": 9, "types": {"Course": "text"}}'),
    ]) {
      test('$name: stays as it is, and the save says so', () async {
        await storage.writeText(sidecar, text);
        await source.load();
        await expectLater(
          source.saveSettings(
            const TableSettings(types: {'City': ColumnType.text}),
          ),
          throwsA(isA<UnreadableSettings>()),
        );
        expect(await storage.readText(sidecar), text);
        expect(source.settings.types, isEmpty);
      });
    }

    test('what a sync brought meanwhile stays', () async {
      await source.saveSettings(
        const TableSettings(types: {'Course': ColumnType.text}),
      );
      await source.load();
      await storage.writeText(
        sidecar,
        '{"version": 1, "types": {"Course": "text", "Email": "email"}, '
        '"sortColumn": "Course"}',
      );
      await source.saveSettings(
        source.settings.copyWith(
          types: {...source.settings.types, 'City': ColumnType.select},
        ),
      );
      expect(source.settings.types, {
        'Course': ColumnType.text,
        'Email': ColumnType.email,
        'City': ColumnType.select,
      });
      await source.load();
      expect(source.settings.types, hasLength(3));
      expect(source.settings.sortColumn, 'Course');
    });
  });

  test(
    'project CSV is read only and does not write settings sidecar',
    () async {
      await storage.createDirectory('projects/x');
      await storage.writeText(
        'projects/x/a.csv',
        'Name,Status\nAlice,Active\n',
      );
      final source = CsvTableSource(storage: storage, path: 'projects/x/a.csv');
      final data = await source.load();

      expect(data.readOnly, isTrue);
      expect(await source.save(const TableChanges()), SaveResult.readOnly);
      await source.saveSettings(const TableSettings());
      expect(await storage.exists('projects/x/a.csv.table.json'), isFalse);
    },
  );

  test('invalid UTF-8 loads as read only with a notice', () async {
    await storage.writeBytes('assets/bad.csv', [0x66, 0x6f, 0x80, 0x0a]);
    final data = await CsvTableSource(
      storage: storage,
      path: 'assets/bad.csv',
    ).load();

    expect(data.readOnly, isTrue);
    expect(data.notice, isNotNull);
  });

  // the table controller writes saved rows back into data.rows.
  test('loaded rows can be updated in place after a save', () async {
    final source = CsvTableSource(
      storage: storage,
      path: 'assets/students_fake.csv',
    );
    final data = await source.load();
    final row = List<String>.of(data.rows[0])..[0] = 'Changed';
    expect(await source.save(TableChanges(edited: {0: row})), SaveResult.saved);
    data.rows[0] = row;
    data.rows[0][1] = 'Also changed';
    expect(data.rows[0].take(2), ['Changed', 'Also changed']);
  });

  group('a large file read again while a cell is saved', () {
    const path = 'assets/large.csv';
    late File file;
    late _Slow slow;
    late CsvTableSource source;
    String rows(String first) =>
        'Name,Note\n$first,x\n${'Someone,a longer note about them\n' * 9000}';

    setUp(() async {
      file = File('${root.path}/$path');
      await file.writeAsString(rows('Ana'));
      slow = _Slow(root);
      source = CsvTableSource(storage: slow, path: path);
      await source.load();
    });

    test('an outside change is not overwritten, a copy keeps both', () async {
      await file.writeAsString(
        'Name,Note\nZed,new\n${rows('Ana').substring(10)}',
      );
      final read = slow.onRead = Completer();
      final loading = source.load();
      await read.future;
      const changes = TableChanges(
        edited: {
          0: ['Anna', 'x'],
        },
      );
      expect(await source.save(changes), SaveResult.changedOnDisk);
      expect(await file.readAsString(), startsWith('Name,Note\nZed,new\nAna'));
      await loading;
      // The copy is of the table the cell was typed in, not one row further.
      final copy = await source.saveCopy(changes);
      expect(
        await File('${root.path}/$copy').readAsString(),
        startsWith('Name,Note\nAnna,x\nSomeone'),
      );
    });

    test('a cell saved near the end of the load is in it too', () async {
      final settings = slow.settings = Completer();
      final loading = source.load();
      // The table is read; only its settings are not.
      await Future<void>.delayed(const Duration(seconds: 1));
      const changes = TableChanges(
        edited: {
          0: ['Anna', 'x'],
        },
      );
      expect(await source.save(changes), SaveResult.saved);
      settings.complete();
      expect((await loading).rows.first, ['Anna', 'x']);
    });

    test('the saved cell is in what the load gives back', () async {
      final read = slow.onRead = Completer();
      final loading = source.load();
      await read.future;
      expect(
        await source.save(
          const TableChanges(
            edited: {
              0: ['Anna', 'x'],
            },
          ),
        ),
        SaveResult.saved,
      );
      expect((await loading).rows.first, ['Anna', 'x']);
    });
  });
}
