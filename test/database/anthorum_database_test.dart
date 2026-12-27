import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:anthorum/database/anthorum_database.dart';

void main() {
  group('AnthorumDatabase', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('anthorum_test_');
    });

    tearDown(() async {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('fresh creation has the current schema version', () async {
      final file = File('${tempDir.path}/fresh.db');
      final db = await openDatabaseWithFile(file);
      expect(db.schemaVersion, equals(9));
      await db.close();
    });

    test('fresh creation has DatabaseMetadata table', () async {
      final file = File('${tempDir.path}/fresh_table.db');
      final db = await openDatabaseWithFile(file);

      // Insert a test row to verify table exists and works
      await db
          .into(db.databaseMetadata)
          .insert(
            DatabaseMetadataData(
              key: 'test_key',
              value: 'test_value',
              updatedAtMs: 12345,
            ),
          );

      final rows = await db.select(db.databaseMetadata).get();
      expect(rows.length, equals(1));
      expect(rows[0].key, equals('test_key'));
      expect(rows[0].value, equals('test_value'));
      expect(rows[0].updatedAtMs, equals(12345));

      await db.close();
    });

    test('WAL pragma enabled on fresh creation', () async {
      final file = File('${tempDir.path}/wal.db');
      final db = await openDatabaseWithFile(file);

      final result = await db
          .customSelect('PRAGMA journal_mode')
          .getSingle()
          .then((row) => row.data['journal_mode']);
      expect(result, equals('wal'));

      await db.close();
    });

    test('foreign_keys pragma enabled', () async {
      final file = File('${tempDir.path}/fk.db');
      final db = await openDatabaseWithFile(file);

      final result = await db
          .customSelect('PRAGMA foreign_keys')
          .getSingle()
          .then((row) => row.data['foreign_keys']);
      expect(result, equals(1));

      await db.close();
    });

    test('busy_timeout pragma set to 5000', () async {
      final file = File('${tempDir.path}/timeout.db');
      final db = await openDatabaseWithFile(file);

      // PRAGMA busy_timeout returns a single value (timeout in ms)
      final result = await db
          .customSelect('PRAGMA busy_timeout')
          .getSingle()
          .then((row) => row.data.values.first);
      expect(result, equals(5000));

      await db.close();
    });

    test(
      'a version 1 database migrates to the current one, preserving rows',
      () async {
        final file = File('${tempDir.path}/v1_migration.db');

        // Create a v1 database file using sqlite3
        final sqlite = sqlite3.open(file.path);
        sqlite.execute('''
        PRAGMA user_version = 1;
      ''');
        sqlite.execute('''
        CREATE TABLE database_metadata (
          key TEXT NOT NULL PRIMARY KEY,
          value TEXT NOT NULL
        )
      ''');
        sqlite.execute('''
        INSERT INTO database_metadata (key, value)
        VALUES ('existing_key', 'existing_value')
      ''');
        sqlite.close();

        // Now open with Drift, which should migrate to v5
        final db = await openDatabaseWithFile(file);
        expect(db.schemaVersion, equals(9));

        // Verify the row was preserved
        final rows = await db.select(db.databaseMetadata).get();
        expect(rows.length, equals(1));
        expect(rows[0].key, equals('existing_key'));
        expect(rows[0].value, equals('existing_value'));
        // The migrated row should have the default updatedAtMs value of 0
        expect(rows[0].updatedAtMs, equals(0));

        await db.close();
      },
    );

    test('reopen is idempotent', () async {
      final file = File('${tempDir.path}/reopen.db');

      // First open and insert data
      var db = await openDatabaseWithFile(file);
      await db
          .into(db.databaseMetadata)
          .insert(
            DatabaseMetadataData(
              key: 'persistent_key',
              value: 'persistent_value',
              updatedAtMs: 999,
            ),
          );
      await db.close();

      // Reopen and verify data
      db = await openDatabaseWithFile(file);
      final rows = await db.select(db.databaseMetadata).get();
      expect(rows.length, equals(1));
      expect(rows[0].key, equals('persistent_key'));
      expect(rows[0].value, equals('persistent_value'));
      expect(rows[0].updatedAtMs, equals(999));

      // Verify pragmas are still set
      final walMode = await db
          .customSelect('PRAGMA journal_mode')
          .getSingle()
          .then((row) => row.data['journal_mode']);
      expect(walMode, equals('wal'));

      final fkEnabled = await db
          .customSelect('PRAGMA foreign_keys')
          .getSingle()
          .then((row) => row.data['foreign_keys']);
      expect(fkEnabled, equals(1));

      await db.close();
    });

    test('unsupported migration version is rejected', () async {
      final file = File('${tempDir.path}/unsupported_migration.db');

      // Create a v10 database file (unsupported)
      final sqlite = sqlite3.open(file.path);
      sqlite.execute('''
        PRAGMA user_version = 10;
      ''');
      sqlite.execute('''
        CREATE TABLE database_metadata (
          key TEXT NOT NULL PRIMARY KEY,
          value TEXT NOT NULL,
          updated_at_ms INTEGER NOT NULL DEFAULT 0
        )
      ''');
      sqlite.close();

      // Attempting to open should fail (throws DriftRemoteException wrapping UnsupportedError)
      expect(() => openDatabaseWithFile(file), throwsException);
    });

    group('a file that cannot be read as a database', () {
      Future<File> filled(String name) async {
        final file = File('${tempDir.path}/$name');
        final db = await openDatabaseWithFile(file);
        for (var i = 0; i < 400; i++) {
          await db.writeMetadata('key$i', 'x' * 500);
        }
        await db.close();
        return file;
      }

      List<File> copies() => tempDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.contains('.corrupt-'))
          .where((f) => !f.path.endsWith('-wal') && !f.path.endsWith('-shm'))
          .toList();

      Future<void> opensEmpty(File file) async {
        final db = await openDatabaseWithFile(file);
        expect(await db.select(db.databaseMetadata).get(), isEmpty);
        await db.writeMetadata('after', 'ok');
        expect(await db.readMetadata('after'), 'ok');
        await db.close();
      }

      void cut(File file) {
        final bytes = file.readAsBytesSync();
        file.writeAsBytesSync(bytes.sublist(0, bytes.length ~/ 2));
      }

      test('a shortened file is kept aside and a new one opens', () async {
        final file = await filled('short.db');
        cut(file);
        final before = file.readAsBytesSync();
        await opensEmpty(file);
        expect(copies().single.readAsBytesSync(), before);
      });

      test('other bytes are kept aside, with a stray side file too', () async {
        final file = File('${tempDir.path}/other.db')
          ..writeAsStringSync('not a database ' * 500);
        File('${file.path}-wal').writeAsStringSync('side');
        await opensEmpty(file);
        final copy = copies().single;
        expect(copy.readAsStringSync(), 'not a database ' * 500);
      });

      test('damage found by a query is repaired at the next open', () async {
        final file = File('${tempDir.path}/middle.db');
        var db = await openDatabaseWithFile(file);
        for (var i = 0; i < 200; i++) {
          await db.writeMetadata('key-$i', 'x' * 500);
        }
        await db.customStatement('PRAGMA wal_checkpoint(TRUNCATE)');
        await db.close();
        // The start of the file, which an open reads, stays whole.
        final bytes = await file.readAsBytes();
        bytes.fillRange(bytes.length ~/ 2, bytes.length, 0xff);
        await file.writeAsBytes(bytes);

        db = await openDatabaseWithFile(file);
        await expectLater(
          db.select(db.databaseMetadata).get(),
          throwsA(anything),
        );
        await db.close();

        db = await openDatabaseWithFile(file);
        expect(await db.select(db.databaseMetadata).get(), isEmpty);
        await db.writeMetadata('new', 'kept');
        await db.close();
        // Once only: the new file stays.
        db = await openDatabaseWithFile(file);
        expect(await db.readMetadata('new'), 'kept');
        await db.close();
        final copy = tempDir.listSync().whereType<File>().singleWhere(
          (f) =>
              RegExp(r'\.corrupt-[^/]*$').hasMatch(f.path) &&
              !f.path.endsWith('-wal') &&
              !f.path.endsWith('-shm'),
        );
        expect(await copy.readAsBytes(), bytes);
      });

      test('a stop between two files keeps the pair together', () async {
        final file = File('${tempDir.path}/pair.db')
          ..writeAsStringSync('not a database ' * 500);
        // The journal was moved, then the app stopped.
        const name = 'pair.db.corrupt-1700000000000000';
        File('${file.path}-damaged').writeAsStringSync(name);
        File('${tempDir.path}/$name-wal').writeAsStringSync('side');
        await opensEmpty(file);
        expect(copies().single.path, endsWith(name));
        expect(File('${file.path}-damaged').existsSync(), isFalse);
      });

      test('a second damaged file leaves the first copy', () async {
        final file = File('${tempDir.path}/again.db');
        file.writeAsStringSync('first ' * 500);
        await opensEmpty(file);
        file.writeAsStringSync('second ' * 500);
        await opensEmpty(file);
        expect(copies(), hasLength(2));
      });

      test('a file from a newer version stays where it is', () async {
        final file = await filled('newer.db');
        final raw = sqlite3.open(file.path);
        raw.execute('PRAGMA user_version = 10');
        raw.close();
        cut(file);
        final before = file.readAsBytesSync();
        await expectLater(openDatabaseWithFile(file), throwsException);
        expect(file.readAsBytesSync(), before);
        expect(copies(), isEmpty);
      });

      test('a file that may not be read stays where it is', () async {
        final file = await filled('closed.db');
        Process.runSync('chmod', ['000', file.path]);
        addTearDown(() => Process.runSync('chmod', ['600', file.path]));
        await expectLater(openDatabaseWithFile(file), throwsException);
        expect(copies(), isEmpty);
      }, skip: Platform.isWindows);
    });
  });
}
