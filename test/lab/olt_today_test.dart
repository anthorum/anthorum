import 'dart:io';

import 'package:anthorum_core/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_openlabtwin/src/lab_results.dart';
import 'package:anthorum_openlabtwin/src/olt_cache.dart';
import 'package:anthorum_openlabtwin/src/olt_client.dart';
import 'package:anthorum_openlabtwin/src/olt_today.dart';

import '../support/temp_dir.dart';

void main() {
  late Directory dir;
  late OltClient client;
  var requests = 0;
  void Function()? onRequest;

  OltToday today() {
    client = OltClient(
      store: _Store(),
      request: (_, _, _, _) async {
        requests++;
        onRequest?.call();
        return const OltResponse(200, '[]');
      },
    );
    final olt = OltToday(directory: () async => dir, client: client);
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
    olt.switched(true);
    await olt.load();
    expect(requests, greaterThan(0));
    expect(olt.cache, isNotEmpty);
    const idea = NoteRef(
      id: 'olt-idea-1',
      path: 'olt:ideas/1',
      title: 'Idea',
      outgoingLinks: [],
    );
    await olt.decided(idea);
    expect(await readDecidedOltIds(dir), {'olt-idea-1'});

    olt.switched(false);
    expect(openLabTwinOn.value, isFalse);
    expect(olt.cache, isEmpty);
    expect(olt.incoming('2026-01-01', pending: true), isEmpty);
    final before = requests;
    await olt.load();
    expect(requests, before);
  });

  test('switched off during a refresh, the answer is not shown', () async {
    final olt = today();
    olt.switched(true);
    onRequest = () => olt.switched(false);
    await olt.load();
    expect(olt.cache, isEmpty);
  });

  test('signing out drops the rows here and on the disk', () async {
    final olt = today();
    olt.switched(true);
    await addDecidedOltId(dir, 'olt-idea-1');
    await olt.load();
    expect(olt.cache, isNotEmpty);

    await signOutOfOlt(client, dir);
    expect(olt.cache, isEmpty);
    expect(await loadOltCache(dir), isEmpty);
    expect(File('${dir.path}/meta.json').existsSync(), isFalse);
    expect(await readDecidedOltIds(dir), {'olt-idea-1'});
  });

  test('signed out during a refresh, nothing is written back', () async {
    final olt = today();
    olt.switched(true);
    Future<void>? out;
    onRequest = () => out ??= signOutOfOlt(client, dir);
    await olt.load();
    await out;
    expect(olt.cache, isEmpty);
    expect(await loadOltCache(dir), isEmpty);
  });

  test('a look that failed is marked, not hidden', () async {
    final failing = OltToday(
      directory: () async => throw const FileSystemException('gone'),
      client: OltClient(store: _Store()),
    );
    addTearDown(failing.dispose);
    failing.switched(true);
    await failing.load();
    expect(failing.meta.error, isNotEmpty);
    expect(failing.offlineSince, isNotNull);
  });
}

class _Store implements OltSessionStore {
  String? _value =
      '{"email":"a@example.com","access":"a","refresh":"r","expiresAt":"2030-01-01T00:00:00Z"}';

  @override
  Future<String?> read() async => _value;
  @override
  Future<void> write(String value) async => _value = value;
  @override
  Future<void> delete() async => _value = null;
}
