import 'dart:convert';
import 'dart:io';
import 'package:anthorum_openlabtwin/src/lab_results.dart';
import 'package:anthorum_openlabtwin/src/olt_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_openlabtwin/src/olt_cache.dart';
import '../support/temp_dir.dart';

void main() {
  setUp(() => openLabTwinOn.value = true);
  tearDown(() => openLabTwinOn.value = false);

  test('pages every cached table until a short page', () async {
    final dir = await Directory.systemTemp.createTemp('olt_pages');
    addTearDown(() => deleteTempDir(dir));
    final client = OltClient(
      store: _Store(),
      request: (_, uri, _, _) async {
        final offset = int.parse(uri.queryParameters['offset'] ?? '0');
        final limit = int.parse(uri.queryParameters['limit'] ?? '1000');
        expect(uri.queryParameters['order'], isNotNull);
        return OltResponse(
          200,
          jsonEncode(
            List.generate(offset == 0 ? limit : 1, (i) => {'id': offset + i}),
          ),
        );
      },
    );
    await syncOltCache(client, dir);
    final cache = await loadOltCache(dir);
    expect(cache.keys.toSet(), {'activities', 'ideas', 'places'});
    expect(cache.values.every((rows) => rows.length == 1001), isTrue);
  });

  test('signed out loads cached rows without making requests', () async {
    final dir = await Directory.systemTemp.createTemp('olt_signed_out');
    addTearDown(() => deleteTempDir(dir));
    await File('${dir.path}/places.json').writeAsString('[{"id":1}]');
    final client = OltClient(
      store: _EmptyStore(),
      request: (_, _, _, _) async => throw StateError('unexpected request'),
    );
    final snapshot = await refreshOltCache(client, dir);
    expect(snapshot.cache['places'], hasLength(1));
    expect(snapshot.signedOut, isTrue);
  });

  test('a sign-out during the writes leaves no rows on the disk', () async {
    for (final when in ['activities', 'ideas', 'places']) {
      final dir = await Directory.systemTemp.createTemp('olt_race');
      addTearDown(() => deleteTempDir(dir));
      final client = OltClient(
        store: _Store(),
        request: (_, _, _, _) async => OltResponse(
          200,
          jsonEncode([
            for (var i = 0; i < 900; i++) {'id': i},
          ]),
        ),
      );
      final refresh = refreshOltCache(client, dir);
      while (!dir.listSync().any((f) => f.path.contains('$when.json'))) {
        await Future<void>.delayed(Duration.zero);
      }
      await signOutOfOlt(client, dir);
      await refresh;
      expect(dir.listSync(), isEmpty, reason: 'signed out at $when');
    }
  });

  test('switched off makes no request, also with a session', () async {
    openLabTwinOn.value = false;
    final dir = await Directory.systemTemp.createTemp('olt_off');
    addTearDown(() => deleteTempDir(dir));
    final client = OltClient(
      store: _Store(),
      request: (_, _, _, _) async => throw StateError('unexpected request'),
    );
    final snapshot = await refreshOltCache(client, dir);
    expect(snapshot.meta.error, isNull);
    expect(snapshot.cache.values.every((rows) => rows.isEmpty), isTrue);
  });

  test(
    'failed refresh persists error and last success while keeping rows',
    () async {
      final dir = await Directory.systemTemp.createTemp('olt_error');
      addTearDown(() => deleteTempDir(dir));
      var fail = false;
      final client = OltClient(
        store: _Store(),
        request: (_, _, _, _) async => fail
            ? const OltResponse(500, '{"message":"offline"}')
            : const OltResponse(200, '[{"id":1}]'),
      );
      await refreshOltCache(client, dir);
      fail = true;
      final result = await refreshOltCache(client, dir);
      final meta = await loadOltCacheMeta(dir);
      expect(result.cache['places'], hasLength(1));
      expect(meta.lastSuccess, isNotNull);
      expect(meta.error, contains('offline'));
      expect(meta.failedAt, isNotNull);
    },
  );

  test('403 keeps the entire previous cache', () async {
    final dir = await Directory.systemTemp.createTemp('olt_cache_test');
    addTearDown(() => deleteTempDir(dir));
    await File('${dir.path}/places.json').writeAsString(
      jsonEncode([
        {'id': 1},
      ]),
    );
    final client = OltClient(
      store: _Store(),
      request: (_, uri, _, _) async => uri.path.endsWith('/activities')
          ? const OltResponse(403, '{}')
          : const OltResponse(200, '[]'),
    );
    await expectLater(
      syncOltCache(client, dir),
      throwsA(isA<OltSignInNeeded>()),
    );
    final cache = await loadOltCache(dir);
    expect(cache['places'], [
      {'id': 1},
    ]);
  });

  test('OLT calendar includes approved bookings on their local start day', () {
    final start = DateTime.parse('2026-10-21T23:30:00Z').toLocal();
    final day =
        '${start.year.toString().padLeft(4, '0')}-${start.month.toString().padLeft(2, '0')}-${start.day.toString().padLeft(2, '0')}';
    final items = oltCalendarOnDay({
      'activities': [
        {
          'id': 1,
          'title': 'Approved booking',
          'status': 'approved',
          'starts_at': '2026-10-21T23:30:00Z',
          'ends_at': '2026-10-22T00:30:00Z',
          'place_ids': [5],
        },
        {
          'id': 2,
          'title': 'Requested booking',
          'status': 'requested',
          'starts_at': '2026-10-21T23:30:00Z',
        },
        {
          'id': 3,
          'title': 'Another day',
          'status': 'approved',
          'starts_at': '2026-10-20T23:30:00Z',
          'location_text': 'Remote',
        },
        {
          'id': 4,
          'title': 'Location fallback',
          'status': 'approved',
          'starts_at': '2026-10-21T23:30:00Z',
          'location_text': 'Studio B',
        },
      ],
      'places': [
        {'id': 5, 'name': 'Lab 5'},
      ],
    }, day);

    expect(items.map((item) => item.title), [
      'Approved booking',
      'Location fallback',
    ]);
    expect(items.first.date, day);
    expect(
      items.first.start,
      '${start.hour.toString().padLeft(2, '0')}:${start.minute.toString().padLeft(2, '0')}',
    );
    expect(items.first.detail, 'Lab 5');
    expect(items.first.source, 'openlabtwin');
    expect(items.last.detail, 'Studio B');
  });

  test('OLT incoming filters local day, status, and decided ids', () {
    final items = oltIncomingOnDay(
      {
        'activities': [
          {
            'id': 1,
            'title': 'Requested',
            'status': 'requested',
            'starts_at': '2026-10-21T23:30:00Z',
            'ends_at': '2026-10-22T00:30:00Z',
            'place_ids': [5],
          },
          {
            'id': 2,
            'title': 'Approved',
            'status': 'approved',
            'starts_at': '2026-10-21T09:00:00Z',
          },
          {
            'id': 3,
            'title': 'Other day',
            'status': 'requested',
            'starts_at': '2026-10-20T09:00:00Z',
          },
        ],
        'ideas': [
          {
            'id': 9,
            'body':
                'A sufficiently long body used as fallback title for an idea that continues past sixty characters',
            'created_at': '2026-10-19T12:00:00Z',
          },
        ],
        'places': [
          {'id': 5, 'name': 'Lab 5'},
        ],
      },
      {'olt-activity-3'},
      // The local day of activity 1 (2026-10-22 in Lisbon, 2026-10-21 on UTC CI).
      _localDay('2026-10-21T23:30:00Z'),
    );
    expect(items.map((item) => item.id), ['olt-activity-1']);
    expect(items.single.properties['places'], 'Lab 5');

    final ideas = oltIncomingOnDay(
      {
        'ideas': [
          {
            'id': 9,
            'body':
                'A sufficiently long body used as fallback title for an idea that continues past sixty characters',
            'created_at': '2026-10-21T12:00:00Z',
          },
        ],
      },
      const {},
      '2026-10-21',
    );
    expect(
      ideas.single.title,
      'A sufficiently long body used as fallback title for an idea ',
    );
  });

  test('pending mode lists future requests and all new ideas on today', () {
    final cache = <String, List>{
      'activities': [
        {
          'id': 1,
          'title': 'Next week',
          'status': 'requested',
          'starts_at': '2026-11-10T10:00:00Z',
        },
        {
          'id': 2,
          'title': 'Past',
          'status': 'requested',
          'starts_at': '2026-10-01T10:00:00Z',
        },
      ],
      'ideas': [
        {'id': 9, 'body': 'Old idea', 'created_at': '2026-10-01T12:00:00Z'},
      ],
    };
    expect(oltIncomingOnDay(cache, {}, '2026-11-03'), isEmpty);
    final items = oltIncomingOnDay(cache, {}, '2026-11-03', pending: true);
    expect(items.map((item) => item.id), ['olt-activity-1', 'olt-idea-9']);
    expect(items.first.date, '2026-11-10');
  });

  test('cached OLT entities become external notes in table and cache order', () {
    final ideaBody =
        'A very long idea that continues beyond sixty characters for fallback title.';
    final cache = <String, List>{
      'places': [
        {'id': 7, 'name': 'Main lab'},
      ],
      'activities': [
        {
          'id': 3,
          'title': 'Workshop',
          'status': 'requested',
          'starts_at': '2026-12-05T10:00:00Z',
          'place_ids': [7],
        },
      ],
      'ideas': [
        {'id': 9, 'ai_title': null, 'body': ideaBody},
      ],
    };

    final notes = oltEntityNotes(cache);

    expect(notes.map((note) => note.id), [
      'olt-place-7',
      'olt-activity-3',
      'olt-idea-9',
    ]);
    expect(notes.map((note) => note.path), [
      'olt:places/7',
      'olt:activities/3',
      'olt:ideas/9',
    ]);
    expect(notes.map((note) => note.kind), ['place', 'booking', 'idea']);
    expect(notes.map((note) => note.title), [
      'Main lab',
      'Workshop',
      ideaBody.substring(0, 60),
    ]);
    expect(oltIncomingOnDay(cache, {}, '2026-12-05').single.id, notes[1].id);
    for (final note in notes) {
      expect(note.properties['source'], 'openlabtwin');
      expect(note.outgoingLinks, isEmpty);
    }
  });

  test('cached OLT idea prefers ai_title over body', () {
    final notes = oltEntityNotes({
      'ideas': [
        {'id': 9, 'ai_title': 'Chosen title', 'body': 'Body text'},
      ],
    });
    expect(notes.single.title, 'Chosen title');
  });

  test('cached OLT entities skip invalid rows and tolerate missing tables', () {
    final notes = oltEntityNotes({
      'places': [
        {'id': null, 'name': 'No id'},
        {'id': 1, 'name': ''},
        {'id': 2},
        {'id': 3, 'name': 'Valid place'},
      ],
      'activities': [
        {'id': null, 'title': 'No id'},
        {'id': 1, 'title': ''},
        {'id': 2},
        {'id': 3, 'title': 'Valid activity'},
      ],
      'ideas': [
        {'id': null, 'ai_title': 'No id', 'body': 'Body'},
        {'id': 1, 'ai_title': '', 'body': ''},
        {'id': 2, 'body': ''},
        {'id': 3, 'ai_title': 'Valid idea'},
      ],
    });
    expect(notes.map((note) => note.id), [
      'olt-place-3',
      'olt-activity-3',
      'olt-idea-3',
    ]);
    expect(oltEntityNotes({}), isEmpty);
  });

  test('a damaged file does not stop the refresh', () async {
    final dir = await Directory.systemTemp.createTemp('olt_damaged');
    addTearDown(() => deleteTempDir(dir));
    await File('${dir.path}/places.json').writeAsString('[{"id":');
    final client = OltClient(
      store: _Store(),
      request: (_, _, _, _) async => const OltResponse(200, '[{"id":1}]'),
    );
    final result = await refreshOltCache(client, dir);
    expect(result.meta.error, isNull);
    expect(result.cache['places'], hasLength(1));
  });

  test('decisions made in a row all stay', () async {
    final dir = await Directory.systemTemp.createTemp('olt_decided');
    addTearDown(() => deleteTempDir(dir));
    await Future.wait([
      for (var i = 0; i < 5; i++) addDecidedOltId(dir, 'olt-idea-$i'),
    ]);
    expect(await readDecidedOltIds(dir), hasLength(5));
  });

  test('damaged decisions are kept beside the new file', () async {
    final dir = await Directory.systemTemp.createTemp('olt_decided');
    addTearDown(() => deleteTempDir(dir));
    await File('${dir.path}/decided.json').writeAsString('["olt-idea-1","ol');
    await addDecidedOltId(dir, 'olt-idea-2');
    expect(await readDecidedOltIds(dir), {'olt-idea-2'});
    final kept = await dir
        .list()
        .where((f) => f.path.contains('decided.json.corrupt-'))
        .toList();
    expect(await File(kept.single.path).readAsString(), contains('olt-idea-1'));
  });
}

String _localDay(String utc) {
  final local = DateTime.parse(utc).toLocal();
  return '${local.year}-${local.month.toString().padLeft(2, '0')}-'
      '${local.day.toString().padLeft(2, '0')}';
}

class _Store implements OltSessionStore {
  @override
  Future<String?> read() async => _value;
  @override
  Future<void> write(String value) async => _value = value;
  @override
  Future<void> delete() async => _value = null;

  String? _value =
      '{"email":"a@example.com","access":"a","refresh":"r","expiresAt":"2030-01-01T00:00:00.000"}';
}

class _EmptyStore implements OltSessionStore {
  @override
  Future<String?> read() async => null;
  @override
  Future<void> write(String value) async {}
  @override
  Future<void> delete() async {}
}
