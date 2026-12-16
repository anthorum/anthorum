import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/legacy_data.dart';

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('legacy-data-'));
  tearDown(() => root.deleteSync(recursive: true));

  test('moves old Linux data and replaces an empty destination', () {
    final old = Directory('${root.path}/org.tylog.tylog')..createSync();
    File('${old.path}/vault').writeAsStringSync('kept');
    Directory('${root.path}/org.anthorum.app').createSync();
    adoptLegacyData(
      environment: {'HOME': root.path, 'XDG_DATA_HOME': root.path},
      os: 'linux',
    );
    expect(
      File('${root.path}/org.anthorum.app/vault').readAsStringSync(),
      'kept',
    );
    expect(old.existsSync(), isFalse);
  });

  test('does not touch a non-empty destination or missing source', () {
    final old = Directory('${root.path}/org.tylog.tylog')..createSync();
    final next = Directory('${root.path}/org.anthorum.app')..createSync();
    File('${next.path}/keep').writeAsStringSync('new');
    adoptLegacyData(
      environment: {'HOME': root.path, 'XDG_DATA_HOME': root.path},
      os: 'linux',
    );
    expect(old.existsSync(), isTrue);
    expect(File('${next.path}/keep').readAsStringSync(), 'new');
    old.deleteSync(recursive: true);
    adoptLegacyData(
      environment: {'HOME': root.path, 'XDG_DATA_HOME': root.path},
      os: 'linux',
    );
  });
}
