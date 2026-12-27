import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  late Directory dir;
  late LocalVaultStorage storage;
  late ScanArchive archive;
  var now = DateTime(2026, 12, 14, 19, 30, 5);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('scan-archive-test');
    storage = LocalVaultStorage(dir);
    now = DateTime(2026, 12, 14, 19, 30, 5);
    archive = ScanArchive(storage, clock: () => now, random: Random(1));
  });
  tearDown(() async {
    await archive.summariesSaved;
    await dir.delete(recursive: true);
  });

  final original = Uint8List.fromList([1, 2, 3]);
  final page = Uint8List.fromList([4, 5]);

  test('slugs and ids', () {
    expect(
      scanCollectionSlug('Formulários de Requisição 2025'),
      'formularios-de-requisicao-2025',
    );
    expect(scanCollectionSlug('  --  '), '');
    expect(
      newScanId(DateTime(2026, 1, 2, 3, 4, 5), Random(1)),
      matches(RegExp(r'^20260102-030405-[0-9a-f]{4}$')),
    );
  });

  test('a delete that fails half way leaves the page whole', () async {
    final forms = await archive.createCollection('Forms');
    final scan = await archive.addScan(
      forms,
      original: original,
      page: page,
      source: 'a.jpg',
    );
    final failing = _FailingStorage(dir);
    final broken = ScanArchive(failing, clock: () => now, random: Random(1));
    failing.keep = scanOriginalPath(forms.id, scan.id);
    await expectLater(
      broken.deleteScan(scan),
      throwsA(isA<FileSystemException>()),
    );
    for (final path in [
      scanOriginalPath(forms.id, scan.id),
      scanPagePath(forms.id, scan.id),
      scanRecordPath(forms.id, scan.id),
      scanNotePath(forms.id, scan.id),
    ]) {
      expect(await storage.exists(path), isTrue, reason: path);
    }

    // Undo writes what it can and still says what went wrong.
    failing.keep = null;
    final files = await broken.deleteScan(scan);
    failing.full = scanPagePath(forms.id, scan.id);
    await expectLater(
      broken.restoreScan(files),
      throwsA(isA<FileSystemException>()),
    );
    expect(
      await storage.readBytes(scanOriginalPath(forms.id, scan.id)),
      original,
    );
    expect(await storage.exists(scanNotePath(forms.id, scan.id)), isTrue);
  });

  test('a folder that cannot be tidied does not cost the Undo', () async {
    final forms = await archive.createCollection('Forms');
    final scan = await archive.addScan(forms, original: original, page: page);
    final failing = _FailingStorage(dir)..tidy = false;
    final broken = ScanArchive(failing, clock: () => now, random: Random(1));
    final files = await broken.deleteScan(scan);
    expect(files[scanOriginalPath(forms.id, scan.id)], original);
    await broken.restoreScan(files);
    expect(
      await storage.readBytes(scanOriginalPath(forms.id, scan.id)),
      original,
    );
  });

  test('create collections, unique ids, list sorted', () async {
    final a = await archive.createCollection('IADE loan forms');
    final b = await archive.createCollection('IADE loan forms', type: 'paper');
    expect(a.id, 'iade-loan-forms');
    expect(b.id, 'iade-loan-forms-2');
    expect(b.type, 'paper');
    await archive.createCollection('Annual reports', type: 'paper');
    expect((await archive.collections()).map((c) => c.name).toList(), [
      'Annual reports',
      'IADE loan forms',
      'IADE loan forms',
    ]);
    final note = await storage.readText(scanCollectionNotePath(a.id));
    expect(note, contains('kind: "collection"'));
    expect(note, contains('collection_type: "loan-form"'));
    expect(
      () => archive.createCollection('x', type: 'video'),
      throwsArgumentError,
    );
    expect(() => archive.createCollection('   '), throwsArgumentError);
  });

  test('a collection that cannot be read costs the page nothing', () async {
    final forms = await archive.createCollection('Request forms');
    final scan = await archive.addScan(
      forms,
      original: original,
      page: page,
      source: 'a.jpg',
    );
    final note = scanNotePath(forms.id, scan.id);
    final before = await storage.readText(note);
    expect(before, contains('Request forms'));
    await storage.writeText(scanCollectionRecordPath(forms.id), '{"id":');
    await archive.save(scan);
    expect(await storage.readText(note), before);
  });

  test('add a scan writes images, record and note', () async {
    final c = await archive.createCollection('IADE loan forms');
    final scan = await archive.addScan(
      c,
      original: original,
      page: page,
      source: 'batch01/GOPR1912.JPG',
    );
    expect(scan.status, ScanStatus.fresh);
    expect(await storage.readBytes(scanOriginalPath(c.id, scan.id)), original);
    expect(await storage.readBytes(scanPagePath(c.id, scan.id)), page);
    final json =
        jsonDecode(await storage.readText(scanRecordPath(c.id, scan.id)))
            as Map;
    expect(json['status'], 'new');
    expect(json['source'], 'batch01/GOPR1912.JPG');
    final note = await storage.readText(scanNotePath(c.id, scan.id));
    expect(note, contains('kind: "scan"'));
    expect(note, contains('scan_status: "new"'));
    expect(
      note,
      contains('#image("/assets/scans/iade-loan-forms/${scan.id}/page.jpg"'),
    );
    expect((await archive.scans(c.id)).single.id, scan.id);
  });

  test('scan and collection notes are indexed and can compile', () async {
    final c = await archive.createCollection('IADE loan forms');
    final scan = await archive.addScan(c, original: original, page: page);
    final index = await scanVaultStorage(storage);
    expect(
      {for (final note in index.notes) note.path: note.kind},
      {
        scanCollectionNotePath(c.id): 'collection',
        scanNotePath(c.id, scan.id): 'scan',
      },
    );
    for (final note in index.notes) {
      expect(
        await storage.readText(note.path),
        startsWith('#import "/_system/tylog.typ" as tylog'),
      );
    }
    final report = await validatePkmsStorage(storage, index);
    expect(
      report.problems.where((p) => p.code == 'extension-note-kind'),
      isEmpty,
    );
  });

  test('a reading moves new to read; review, skip and send', () async {
    final c = await archive.createCollection('IADE loan forms');
    final scan = await archive.addScan(c, original: original, page: page);
    await storage.writeText(
      scanReadingPath(c.id, scan.id),
      jsonEncode({
        'model': 'tylog-form-ocr iade-techlab v1 gemma',
        'kind': 'form',
        'fields': {
          'name': 'Ana Teste',
          'lines': [
            {'text': 'Arduino', 'qty': 2},
          ],
        },
        'confidence': {'name': 0.6},
      }),
    );
    var loaded = (await archive.scan(c.id, scan.id))!;
    expect(loaded.status, ScanStatus.read);
    final reading = (await archive.reading(loaded))!;
    expect(reading.fields['name'], 'Ana Teste');
    expect(reading.confidence['name'], 0.6);

    expect(() => archive.markSent(loaded), throwsStateError);
    await archive.setSkip(loaded, 'not a form');
    expect((await archive.counts(c.id)), {'skip': 1});
    now = now.add(const Duration(minutes: 1));
    loaded = await archive.review(
      loaded,
      fields: {
        'name': 'Ana Teste',
        'student_number': '20230001',
        'lines': [
          {'text': 'Arduino Uno', 'qty': 2},
        ],
      },
    );
    expect(loaded.skip, isNull);
    expect(loaded.reviewedAt, now);
    final note = await storage.readText(scanNotePath(c.id, scan.id));
    expect(note, contains('scan_status: "reviewed"'));
    expect(note, contains('student_number: "20230001"'));
    expect(note, contains('- 2 × Arduino Uno'));
    expect(note, contains('IADE loan forms · Ana Teste'));

    await archive.markSent(loaded);
    loaded = (await archive.scan(c.id, scan.id))!;
    expect(loaded.status, ScanStatus.sent);
    expect(() => archive.review(loaded, fields: {}), throwsStateError);
    expect(() => archive.setSkip(loaded, 'x'), throwsStateError);
    expect(await archive.counts(c.id), {'sent': 1});
  });

  test(
    'unknown record keys survive a rewrite; bad records are ignored',
    () async {
      final c = await archive.createCollection('Papers', type: 'paper');
      final scan = await archive.addScan(c, original: original, page: page);
      final path = scanRecordPath(c.id, scan.id);
      final json = jsonDecode(await storage.readText(path)) as Map;
      json['pc_hint'] = 'keep';
      await storage.writeText(path, jsonEncode(json));
      final loaded = (await archive.scan(c.id, scan.id))!;
      await archive.review(loaded, fields: {}, text: 'Minutes of a meeting');
      expect(
        (jsonDecode(await storage.readText(path)) as Map)['pc_hint'],
        'keep',
      );

      await storage.writeText(
        '$scanAssetsDir/${c.id}/20260101-000000-abcd/scan.json',
        '{broken',
      );
      expect((await archive.scans(c.id)).length, 1);
      expect(await archive.scan(c.id, '../x'), isNull);
      expect(await archive.scan('../x', scan.id), isNull);
    },
  );

  test('an unchanged collection opens without reading a record', () async {
    final c = await archive.createCollection('Forms');
    final a = await archive.addScan(c, original: original, page: page);
    final b = await archive.addScan(c, original: original, page: page);
    final counting = _CountingStorage(dir);
    var reader = ScanArchive(counting);
    Future<Map<String, String>> open() async {
      counting.reads.clear();
      final scans = await reader.scans(c.id);
      await reader.summariesSaved;
      return {for (final s in scans) s.id: s.status.label};
    }

    List<String> records() => [
      for (final path in counting.reads)
        if (path.endsWith('/scan.json')) path,
    ];

    expect(await open(), {a.id: 'new', b.id: 'new'});
    expect(records(), hasLength(2));
    reader = ScanArchive(counting); // the app was started again
    expect(await open(), {a.id: 'new', b.id: 'new'});
    expect(records(), isEmpty);

    // A new reading shows with no record read; a deleted one goes.
    final reading = scanReadingPath(c.id, a.id);
    await storage.writeText(reading, '{}');
    expect(await open(), {a.id: 'read', b.id: 'new'});
    expect(records(), isEmpty);
    await storage.delete(reading);
    expect(await open(), {a.id: 'new', b.id: 'new'});

    // A record changed elsewhere, a new scan, a deleted scan.
    await archive.setSkip(a, 'not a form');
    await open();
    expect(records(), [scanRecordPath(c.id, a.id)]);
    expect(
      (await reader.scans(c.id)).map((s) => s.skip),
      contains('not a form'),
    );
    await reader.summariesSaved;
    final added = await archive.addScan(c, original: original, page: page);
    expect((await open()).keys, {a.id, b.id, added.id});
    expect(records(), [scanRecordPath(c.id, added.id)]);
    await archive.deleteScan(b);
    expect((await open()).keys, {a.id, added.id});
    expect(records(), isEmpty);

    // A missing or damaged summary is built again.
    for (final damage in [
      () => storage.delete(scanSummaryPath(c.id)),
      () => storage.writeText(scanSummaryPath(c.id), '{broken'),
      () => storage.writeText(
        scanSummaryPath(c.id),
        '{"version": 1, "scans": []}',
      ),
    ]) {
      await damage();
      expect((await open()).keys, {a.id, added.id});
      expect(records(), hasLength(2));
      await open();
      expect(records(), isEmpty);
    }
  });

  test('the newest summary is the one left on disk', () async {
    final c = await archive.createCollection('Forms');
    final a = await archive.addScan(c, original: original, page: page);
    final slow = _SlowSummaryStorage(dir);
    final reader = ScanArchive(slow);
    await reader.scans(c.id); // its summary write is held
    final b = await archive.addScan(c, original: original, page: page);
    await reader.scans(c.id);
    var saved = false;
    final done = reader.summariesSaved.then((_) => saved = true);
    // Time for a second write to overtake the held one.
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(saved, isFalse);
    slow.gate.complete();
    await done;
    final summary =
        jsonDecode(await storage.readText(scanSummaryPath(c.id))) as Map;
    expect((summary['scans'] as Map).keys, unorderedEquals([a.id, b.id]));
  });

  test('note text is escaped', () {
    final record = ScanRecord(
      id: '20261214-193005-00ab',
      collection: 'papers',
      created: DateTime(2026, 12, 14),
      fields: {'name': 'A "quoted" #name'},
      text: '= not a heading // nor a comment',
    );
    final note = renderScanNote(record, collectionName: 'Papers');
    expect(
      note,
      contains(r'title: "Papers · A \"quoted\" #name · 20261214-193005-00ab"'),
    );
    expect(note, contains(r'\= not a heading \/\/ nor a comment'));
  });

  test('review keeps which fields a person corrected (DS.16)', () async {
    final forms = await archive.createCollection('Forms');
    final a = await archive.addScan(forms, original: original, page: page);
    final b = await archive.addScan(forms, original: original, page: page);
    final read = {
      'name': 'Ana  Example',
      'out_on': '2026-03-10',
      'student_number': null,
      'lines': [
        {'text': 'Arduino Uno', 'qty': 2},
      ],
    };
    // Spacing and case are not corrections; a changed date and items are.
    await archive.review(
      a,
      fields: {
        'name': 'ana example',
        'out_on': '2026-03-11',
        'student_number': '',
        'lines': [
          {'text': 'Arduino Uno', 'qty': 3},
        ],
      },
      read: read,
    );
    expect(a.extra['corrections'], {
      'checked': 3,
      'changed': ['out_on', 'lines'],
    });
    await archive.review(b, fields: Map.of(read), read: read);
    final stored = await archive.scans(forms.id);
    final accuracy = ScanAccuracy.of(stored);
    expect(accuracy.scans, 2);
    expect(accuracy.checked, 6);
    expect(accuracy.right, 4);
    expect(accuracy.perfect, 1);
    expect(accuracy.byField, {'out_on': 1, 'lines': 1});
    expect(accuracy.share, closeTo(4 / 6, 1e-9));
    expect(ScanAccuracy.of(const []).share, isNull);
  });

  test(
    'a form collection with its own fields: note properties, corrections',
    () async {
      final collection = ScanCollection.fromJson({
        'id': 'game-design-ps4-loans',
        'name': 'Game design PS4 loans',
        'type': 'form',
        'template': '20261217-120000-0001',
        'fields': [
          {'key': 'nome', 'label': 'Nome', 'kind': 'text'},
          {'key': 'date', 'label': 'Data', 'kind': 'date'},
          {'key': 'equipamento', 'label': 'Equipamento', 'kind': 'list'},
          {'key': 'Bad Key', 'label': 'x'},
          {'key': 'odd', 'kind': 'weird'},
        ],
      })!;
      expect(collection.readsOwnForm, isTrue);
      expect(collection.template, '20261217-120000-0001');
      expect(
        [for (final f in collection.fields) '${f.key}:${f.kind}'],
        ['nome:text', 'date:date', 'equipamento:list', 'odd:text'],
      );
      expect(ScanCollection.fromJson(collection.toJson())!.fields.length, 4);
      expect(collection.checkedFields, ['nome', 'date', 'equipamento', 'odd']);

      final record = ScanRecord.fromJson({
        'id': '20261217-120100-0002',
        'collection': collection.id,
        'created': '2026-12-17T12:01:00',
        'status': 'reviewed',
        'fields': {
          'nome': 'Ana "A"',
          'date': '2026-12-17',
          'equipamento': ['PS4 #3', 'Comando'],
          'odd': null,
        },
      })!;
      final note = renderScanNote(
        record,
        collectionName: collection.name,
        formFields: collection.fields,
      );
      expect(note, contains(r'nome: "Ana \"A\"",'));
      expect(note, contains('f_date: "2026-12-17",')); // date is the note's own
      expect(note, contains('equipamento: ("PS4 #3", "Comando"),'));
      expect(note, isNot(contains('odd:')));
      expect(note, isNot(contains('student_number')));

      final fixes = scanCorrections(
        {
          'nome': 'Ana',
          'equipamento': ['PS4 #3'],
        },
        {
          'nome': 'Ana',
          'equipamento': ['PS4 #3', 'Comando'],
        },
        keys: collection.checkedFields,
      );
      expect(fixes.checked, 2);
      expect(fixes.changed, ['equipamento']);
    },
  );

  test('a list opened earlier puts no old record back', () async {
    final c = await archive.createCollection('Papers', type: 'paper');
    final scan = await archive.addScan(c, original: original, page: page);
    final old = (await archive.scans(c.id)).single;
    await archive.review(scan, fields: const {}, text: 'The words');
    // Still "new" in that list.
    await archive.setSkip(old, 'a copy');
    expect((old.text, old.status), ('The words', ScanStatus.reviewed));
    final stored = (await archive.scan(c.id, scan.id))!;
    expect((stored.text, stored.skip), ('The words', 'a copy'));
  });

  test('a record that cannot be read is counted', () async {
    final c = await archive.createCollection('Papers', type: 'paper');
    final scan = await archive.addScan(c, original: original, page: page);
    final path = scanRecordPath(c.id, scan.id);
    final whole = await storage.readText(path);
    await storage.writeText(path, '{"id": ');
    final other = ScanArchive(storage, clock: () => now);
    expect(await other.scans(c.id), isEmpty);
    expect(other.damaged, {scan.id});
    await storage.writeText(path, whole);
    expect(await other.scans(c.id), hasLength(1));
    expect(other.damaged, isEmpty);
    await other.summariesSaved;
  });
}

class _CountingStorage extends LocalVaultStorage {
  _CountingStorage(super.root);

  final reads = <String>[];

  @override
  Future<Uint8List> readBytes(String path) {
    reads.add(path);
    return super.readBytes(path);
  }
}

/// The first summary write waits for [gate].
class _SlowSummaryStorage extends LocalVaultStorage {
  _SlowSummaryStorage(super.root);

  final gate = Completer<void>();
  var _held = false;

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    if (!_held && path.startsWith('.anthorum/scan-summaries/')) {
      _held = true;
      await gate.future;
    }
    await super.writeBytes(path, bytes);
  }
}

/// Refuses to delete [keep] and to write [full].
class _FailingStorage extends LocalVaultStorage {
  _FailingStorage(super.root);

  String? keep;
  String? full;
  bool tidy = true;

  @override
  Future<void> deleteEmptyDirectory(String path) async {
    if (!tidy) throw const FileSystemException('in use');
    await super.deleteEmptyDirectory(path);
  }

  @override
  Future<void> delete(String path) async {
    if (path == keep) throw const FileSystemException('no access');
    await super.delete(path);
  }

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    if (path == full) throw const FileSystemException('disk full');
    await super.writeBytes(path, bytes);
  }
}
