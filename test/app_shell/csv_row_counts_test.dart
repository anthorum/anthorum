import 'dart:io';

import 'package:anthorum/table/csv_row_counts.dart';
import 'package:anthorum/vault.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

/// The row count on the chip of a data table.
void main() {
  late Directory root;
  setUp(() async => root = await Directory.systemTemp.createTemp('csv-rows'));
  tearDown(() => deleteTempDir(root));

  Vault vault(String name, String csv) {
    final dir = Directory('${root.path}/$name')..createSync();
    File('${dir.path}/loans.csv').writeAsStringSync(csv);
    return Vault(dir);
  }

  test('follows a change of the file and never crosses vaults', () async {
    var changes = 0;
    final counts = CsvRowCounts(() => changes++);
    Future<int?> read(Vault vault, int revision) async {
      counts.of(vault, 'loans.csv', revision);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      return counts.of(vault, 'loans.csv', revision);
    }

    final one = vault('one', 'a,b\n1,2\n');
    final before = await read(one, 1);
    expect(before, isNotNull);
    File('${root.path}/one/loans.csv').writeAsStringSync('a,b\n1,2\n3,4\n');
    expect(await read(one, 2), before! + 1);
    expect(changes, 2);

    // The same path in another vault starts unknown, not with the old count.
    final two = vault('two', 'a,b\n1,2\n3,4\n5,6\n');
    expect(counts.of(two, 'loans.csv', 2), isNull);
    expect(await read(two, 2), before + 2);
  });

  test('sees a file that another program changed without a scan', () async {
    var now = DateTime(2026, 12, 26, 9);
    final counts = CsvRowCounts(() {}, now: () => now);
    final one = vault('one', 'a,b\n1,2\n');
    Future<int?> read() async {
      counts.of(one, 'loans.csv', 1);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      return counts.of(one, 'loans.csv', 1);
    }

    final before = await read();
    File('${root.path}/one/loans.csv').writeAsStringSync('a,b\n1,2\n3,4\n');
    expect(await read(), before);
    now = now.add(CsvRowCounts.checkEvery);
    expect(await read(), before! + 1);
  });
}
