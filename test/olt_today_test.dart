import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/lab_results.dart';
import 'package:anthorum/olt/olt_client.dart';
import 'package:anthorum/connectors/olt_today.dart';

import 'support/temp_dir.dart';

void main() {
  late Directory dir;
  var requests = 0;
  void Function()? onRequest;

  OltToday today() {
    final olt = OltToday(
      onEntities: (_) {},
      directory: () async => dir,
      client: OltClient(
        store: _Store(),
        request: (_, _, _, _) async {
          requests++;
          onRequest?.call();
          return const OltResponse(200, '[]');
        },
      ),
    );
    addTearDown(olt.dispose);
    return olt;
  }

  setUp(() async {
    requests = 0;
    onRequest = null;
    dir = await Directory.systemTemp.createTemp('olt_today');
    await File('${dir.path}/places.json').writeAsString('[{"id":1}]');
  });
  tearDown(() => deleteTempDir(dir));

  test('switched off it asks nothing and holds nothing', () async {
    final olt = today();
    await olt.load();
    expect(requests, 0);
    expect(olt.cache, isEmpty);
  });

  test('switching off drops what was loaded and stops asking', () async {
    final olt = today();
    expect(olt.follow({'olt'}), isTrue);
    await olt.load();
    expect(requests, greaterThan(0));
    expect(olt.cache, isNotEmpty);
    olt.markDecided('a');

    expect(olt.follow({'family'}), isTrue);
    expect(openLabTwinOn.value, isFalse);
    expect(olt.cache, isEmpty);
    expect(olt.decided, isEmpty);
    final before = requests;
    await olt.load();
    expect(requests, before);
  });

  test('switched off during a refresh, the answer is not shown', () async {
    final olt = today();
    olt.follow({'olt'});
    onRequest = () => olt.follow(const {});
    await olt.load();
    expect(olt.cache, isEmpty);
  });
}

class _Store implements OltSessionStore {
  @override
  Future<String?> read() async =>
      '{"email":"a@example.com","access":"a","refresh":"r","expiresAt":"2030-01-01T00:00:00Z"}';
  @override
  Future<void> write(String value) async {}
  @override
  Future<void> delete() async {}
}
