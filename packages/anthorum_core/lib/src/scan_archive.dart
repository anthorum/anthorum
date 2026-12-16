import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'scanner.dart' show withAnthorumImport;
import 'storage.dart';

/// Digitisation extension (DS.1): paper scans and their collections in an
/// Archive vault. Plan: docs/plans/2026-12-14-digitisation-extension-plan.md.
///
/// Layout (vault-relative):
/// - `collections/<collection>.typ`: one note per collection (name, type)
/// - `scans/<collection>/<id>.typ`: one note per scan, rendered from its record
/// - `assets/scans/<collection>/<id>/original.jpg`: the photo as taken
/// - `assets/scans/<collection>/<id>/page.jpg`: the flat colour page
/// - `assets/scans/<collection>/<id>/scan.json`: the record (status, fields)
/// - `assets/scans/<collection>/<id>/reading.json`: written by the PC reader
///
/// The JSON record is the source of truth, so the PC reader (Python) and the
/// app read and write the same file; the note only makes the scan searchable.
const scanNotesDir = 'scans';
const scanAssetsDir = 'assets/scans';
const scanCollectionsDir = 'collections';

/// Collection types: a loan form gets the request-form field reader, a paper
/// gets plain text (DS.15).
const scanCollectionTypes = {'loan-form', 'paper'};

/// new (phone) -> read (PC wrote reading.json) -> reviewed (a person) -> sent
/// (rows are in openlabtwin).
enum ScanStatus {
  fresh('new'),
  read('read'),
  reviewed('reviewed'),
  sent('sent');

  const ScanStatus(this.label);
  final String label;

  static ScanStatus parse(Object? value) => ScanStatus.values.firstWhere(
    (status) => status.label == value,
    orElse: () => ScanStatus.fresh,
  );
}

final _slugPattern = RegExp(r'^[a-z0-9][a-z0-9-]{0,63}$');
final _idPattern = RegExp(r'^\d{8}-\d{6}-[0-9a-f]{4}$');

/// A collection id from a name: lowercase ASCII words joined by `-`.
String scanCollectionSlug(String name) {
  const accents = {
    'á': 'a', 'à': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'é': 'e', 'è': 'e', //
    'ê': 'e', 'ë': 'e', 'í': 'i', 'ì': 'i', 'î': 'i', 'ï': 'i', 'ó': 'o',
    'ò': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', 'ú': 'u', 'ù': 'u', 'û': 'u',
    'ü': 'u', 'ç': 'c', 'ñ': 'n',
  };
  final lower = name.toLowerCase().split('').map((c) => accents[c] ?? c).join();
  final slug = lower
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  final cut = slug.length > 64 ? slug.substring(0, 64) : slug;
  return cut.replaceAll(RegExp(r'-+$'), '');
}

/// `yyyymmdd-hhmmss-xxxx` (local time and 4 hex digits).
String newScanId(DateTime at, [Random? random]) {
  String two(int v) => v.toString().padLeft(2, '0');
  final hex = (random ?? Random.secure())
      .nextInt(1 << 16)
      .toRadixString(16)
      .padLeft(4, '0');
  return '${at.year.toString().padLeft(4, '0')}${two(at.month)}${two(at.day)}'
      '-${two(at.hour)}${two(at.minute)}${two(at.second)}-$hex';
}

String scanFolder(String collection, String id) =>
    '$scanAssetsDir/$collection/$id';
String scanOriginalPath(String collection, String id) =>
    '${scanFolder(collection, id)}/original.jpg';
String scanPagePath(String collection, String id) =>
    '${scanFolder(collection, id)}/page.jpg';
String scanRecordPath(String collection, String id) =>
    '${scanFolder(collection, id)}/scan.json';
String scanReadingPath(String collection, String id) =>
    '${scanFolder(collection, id)}/reading.json';
String scanNotePath(String collection, String id) =>
    '$scanNotesDir/$collection/$id.typ';
String scanCollectionNotePath(String collection) =>
    '$scanCollectionsDir/$collection.typ';
String scanCollectionRecordPath(String collection) =>
    '$scanAssetsDir/$collection/collection.json';

class ScanCollection {
  const ScanCollection({
    required this.id,
    required this.name,
    required this.type,
    this.description = '',
  });

  final String id;
  final String name;
  final String type;
  final String description;

  bool get readsLoanForms => type == 'loan-form';

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'type': type,
    if (description.isNotEmpty) 'description': description,
  };

  static ScanCollection? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final name = json['name'];
    if (id is! String || !_slugPattern.hasMatch(id) || name is! String) {
      return null;
    }
    final type = json['type'];
    return ScanCollection(
      id: id,
      name: name,
      type: type is String && scanCollectionTypes.contains(type)
          ? type
          : 'paper',
      description: json['description'] is String
          ? json['description'] as String
          : '',
    );
  }
}

/// One scan's record (`scan.json`). Unknown keys are kept on rewrite.
class ScanRecord {
  ScanRecord({
    required this.id,
    required this.collection,
    required this.created,
    this.status = ScanStatus.fresh,
    this.skip,
    Map<String, Object?>? fields,
    this.text,
    this.reviewedAt,
    this.sentAt,
    this.source,
    Map<String, Object?>? extra,
  }) : fields = fields ?? {},
       extra = extra ?? {};

  final String id;
  final String collection;
  final DateTime created;
  ScanStatus status;

  /// Why this scan is never sent (not a form, a duplicate of another scan).
  String? skip;

  /// Reviewed fields. For a loan form: the openlabtwin archive shape
  /// (`out_on`, `back_on`, `name`, `student_number`, `course`,
  /// `lines` [{text, qty}], `notes`).
  Map<String, Object?> fields;

  /// Plain text of the page (papers), or a reviewer's note.
  String? text;
  DateTime? reviewedAt;
  DateTime? sentAt;

  /// Where an imported scan came from (for example `batch01/GOPR1912.JPG`).
  String? source;
  final Map<String, Object?> extra;

  static const _known = {
    'id',
    'collection',
    'created',
    'status',
    'skip',
    'fields',
    'text',
    'reviewed_at',
    'sent_at',
    'source',
  };

  Map<String, Object?> toJson() => {
    ...extra,
    'id': id,
    'collection': collection,
    'created': created.toIso8601String(),
    'status': status.label,
    if (skip != null) 'skip': skip,
    'fields': fields,
    if (text != null) 'text': text,
    if (reviewedAt != null) 'reviewed_at': reviewedAt!.toIso8601String(),
    if (sentAt != null) 'sent_at': sentAt!.toIso8601String(),
    if (source != null) 'source': source,
  };

  static ScanRecord? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final collection = json['collection'];
    final created = DateTime.tryParse('${json['created']}');
    if (id is! String ||
        !_idPattern.hasMatch(id) ||
        collection is! String ||
        !_slugPattern.hasMatch(collection) ||
        created == null) {
      return null;
    }
    final fields = json['fields'];
    return ScanRecord(
      id: id,
      collection: collection,
      created: created,
      status: ScanStatus.parse(json['status']),
      skip: json['skip'] is String ? json['skip'] as String : null,
      fields: fields is Map ? Map<String, Object?>.from(fields) : {},
      text: json['text'] is String ? json['text'] as String : null,
      reviewedAt: DateTime.tryParse('${json['reviewed_at']}'),
      sentAt: DateTime.tryParse('${json['sent_at']}'),
      source: json['source'] is String ? json['source'] as String : null,
      extra: {
        for (final entry in json.entries)
          if (entry.key is String && !_known.contains(entry.key))
            entry.key as String: entry.value,
      },
    );
  }
}

/// What the PC reader wrote (`reading.json`): the reader's fields in the
/// archive shape, its raw text, and which model read it.
class ScanReading {
  const ScanReading({
    required this.fields,
    this.text,
    this.model,
    this.kind,
    this.duplicateOf,
    this.confidence = const {},
  });

  final Map<String, Object?> fields;
  final String? text;
  final String? model;

  /// `form` or `not_form` for loan forms.
  final String? kind;

  /// Another scan id of the same paper.
  final String? duplicateOf;
  final Map<String, double> confidence;

  static ScanReading? fromJson(Object? json) {
    if (json is! Map) return null;
    final fields = json['fields'];
    final confidence = json['confidence'];
    return ScanReading(
      fields: fields is Map ? Map<String, Object?>.from(fields) : {},
      text: json['text'] is String ? json['text'] as String : null,
      model: json['model'] is String ? json['model'] as String : null,
      kind: json['kind'] is String ? json['kind'] as String : null,
      duplicateOf: json['duplicate_of'] is String
          ? json['duplicate_of'] as String
          : null,
      confidence: {
        if (confidence is Map)
          for (final entry in confidence.entries)
            if (entry.key is String && entry.value is num)
              entry.key as String: (entry.value as num).toDouble(),
      },
    );
  }
}

/// The loan-form fields compared for the reader's accuracy figure.
const scanCheckedFields = [
  'out_on',
  'back_on',
  'name',
  'student_number',
  'course',
  'lines',
];

/// Which of the reader's fields a person changed when reviewing a scan.
class ScanCorrections {
  const ScanCorrections({required this.checked, this.changed = const []});

  /// Fields that had a value on either side.
  final int checked;
  final List<String> changed;

  int get right => checked - changed.length;

  Map<String, Object?> toJson() => {'checked': checked, 'changed': changed};

  static ScanCorrections? fromJson(Object? json) {
    if (json is! Map || json['checked'] is! int) return null;
    final changed = json['changed'];
    return ScanCorrections(
      checked: json['checked'] as int,
      changed: [if (changed is List) ...changed.whereType<String>()],
    );
  }
}

/// One field as compared text: trimmed, case and spacing ignored; item
/// lines as `qty text` per line.
String scanFieldText(Object? value) {
  if (value is List) {
    return [
      for (final line in value)
        if (line is Map && line['text'] is String)
          '${line['qty'] is num ? line['qty'] : 1} ${scanFieldText(line['text'])}',
    ].join('\n');
  }
  if (value == null) return '';
  return '$value'.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
}

ScanCorrections scanCorrections(
  Map<String, Object?> read,
  Map<String, Object?> reviewed,
) {
  var checked = 0;
  final changed = <String>[];
  for (final key in scanCheckedFields) {
    final a = scanFieldText(read[key]), b = scanFieldText(reviewed[key]);
    if (a.isEmpty && b.isEmpty) continue;
    checked++;
    if (a != b) changed.add(key);
  }
  return ScanCorrections(checked: checked, changed: changed);
}

/// Totals over reviewed scans that kept their corrections.
class ScanAccuracy {
  const ScanAccuracy({
    this.scans = 0,
    this.checked = 0,
    this.right = 0,
    this.perfect = 0,
    this.byField = const {},
  });

  /// Reviewed scans with a correction record.
  final int scans;
  final int checked;
  final int right;

  /// Scans the person did not change at all.
  final int perfect;

  /// Field -> how many times a person changed it.
  final Map<String, int> byField;

  /// Share of fields the reader got right, 0..1; null before any review.
  double? get share => checked == 0 ? null : right / checked;

  static ScanAccuracy of(Iterable<ScanRecord> records) {
    var scans = 0, checked = 0, right = 0, perfect = 0;
    final byField = <String, int>{};
    for (final record in records) {
      final c = ScanCorrections.fromJson(record.extra['corrections']);
      if (c == null || record.skip != null) continue;
      scans++;
      checked += c.checked;
      right += c.right;
      if (c.changed.isEmpty) perfect++;
      for (final key in c.changed) {
        byField[key] = (byField[key] ?? 0) + 1;
      }
    }
    return ScanAccuracy(
      scans: scans,
      checked: checked,
      right: right,
      perfect: perfect,
      byField: byField,
    );
  }
}

/// Read and write scans in a vault.
class ScanArchive {
  ScanArchive(this.storage, {DateTime Function()? clock, this.random})
    : _clock = clock ?? DateTime.now;

  final VaultStorage storage;
  final DateTime Function() _clock;

  /// Id randomness; tests pass a seeded one.
  final Random? random;

  Future<Object?> _readJson(String path) async {
    try {
      if (!await storage.exists(path)) return null;
      return jsonDecode(await storage.readText(path));
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeJson(String path, Object json) => storage.writeText(
    path,
    '${const JsonEncoder.withIndent('  ').convert(json)}\n',
  );

  Future<List<ScanCollection>> collections() async {
    final out = <ScanCollection>[];
    for (final entry in await storage.list(path: scanAssetsDir)) {
      if (!entry.isDirectory) continue;
      final id = entry.path.split('/').last;
      final collection = ScanCollection.fromJson(
        await _readJson(scanCollectionRecordPath(id)),
      );
      if (collection != null && collection.id == id) out.add(collection);
    }
    out.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return out;
  }

  Future<ScanCollection?> collection(String id) async =>
      _slugPattern.hasMatch(id)
      ? ScanCollection.fromJson(await _readJson(scanCollectionRecordPath(id)))
      : null;

  /// Creates a collection; a name whose id is taken gets `-2`, `-3`, ...
  Future<ScanCollection> createCollection(
    String name, {
    String type = 'loan-form',
    String description = '',
    String? id,
  }) async {
    if (!scanCollectionTypes.contains(type)) {
      throw ArgumentError.value(type, 'type', 'unknown collection type');
    }
    final trimmed = name.trim();
    if (trimmed.isEmpty) throw ArgumentError.value(name, 'name', 'empty');
    final base = id ?? scanCollectionSlug(trimmed);
    if (!_slugPattern.hasMatch(base)) {
      throw ArgumentError.value(name, 'name', 'no letters or digits');
    }
    var candidate = base;
    for (
      var n = 2;
      await storage.exists(scanCollectionRecordPath(candidate));
      n++
    ) {
      final suffix = '-$n';
      candidate =
          '${base.length + suffix.length > 64 ? base.substring(0, 64 - suffix.length) : base}$suffix';
    }
    final collection = ScanCollection(
      id: candidate,
      name: trimmed,
      type: type,
      description: description.trim(),
    );
    await _writeJson(scanCollectionRecordPath(candidate), collection.toJson());
    await _writeNote(
      scanCollectionNotePath(candidate),
      renderScanCollectionNote(collection),
    );
    return collection;
  }

  /// Saves a new scan: both images, its record and its note.
  Future<ScanRecord> addScan(
    ScanCollection collection, {
    required Uint8List original,
    required Uint8List page,
    String? source,
    DateTime? at,
  }) async {
    final created = at ?? _clock();
    var id = newScanId(created, random);
    while (await storage.exists(scanRecordPath(collection.id, id))) {
      id = newScanId(created, random);
    }
    await storage.writeBytes(scanOriginalPath(collection.id, id), original);
    await storage.writeBytes(scanPagePath(collection.id, id), page);
    final record = ScanRecord(
      id: id,
      collection: collection.id,
      created: created,
      source: source,
    );
    await save(record);
    return record;
  }

  /// A scan's record; a `new` scan the PC has read counts as `read`.
  Future<ScanRecord?> scan(String collection, String id) async {
    if (!_slugPattern.hasMatch(collection) || !_idPattern.hasMatch(id)) {
      return null;
    }
    final record = ScanRecord.fromJson(
      await _readJson(scanRecordPath(collection, id)),
    );
    if (record == null || record.id != id || record.collection != collection) {
      return null;
    }
    if (record.status == ScanStatus.fresh &&
        await storage.exists(scanReadingPath(collection, id))) {
      record.status = ScanStatus.read;
    }
    return record;
  }

  /// Every scan of a collection, newest first.
  Future<List<ScanRecord>> scans(String collection) async {
    if (!_slugPattern.hasMatch(collection)) return [];
    final out = <ScanRecord>[];
    for (final entry in await storage.list(
      path: '$scanAssetsDir/$collection',
    )) {
      if (!entry.isDirectory) continue;
      final record = await scan(collection, entry.path.split('/').last);
      if (record != null) out.add(record);
    }
    out.sort((a, b) => b.created.compareTo(a.created));
    return out;
  }

  Future<ScanReading?> reading(ScanRecord record) async => ScanReading.fromJson(
    await _readJson(scanReadingPath(record.collection, record.id)),
  );

  /// Counts by status label (and `skip`) for a collection list.
  Future<Map<String, int>> counts(String collection) async {
    final out = <String, int>{};
    for (final record in await scans(collection)) {
      final key = record.skip != null ? 'skip' : record.status.label;
      out[key] = (out[key] ?? 0) + 1;
    }
    return out;
  }

  /// A person checked the fields: they become the record's fields. With
  /// the reader's fields ([read]), which ones the person changed is kept
  /// under `corrections` for the reader's accuracy figure.
  Future<ScanRecord> review(
    ScanRecord record, {
    required Map<String, Object?> fields,
    String? text,
    Map<String, Object?>? read,
  }) async {
    if (record.status == ScanStatus.sent) {
      throw StateError('a sent scan is changed in openlabtwin, not here');
    }
    if (read != null) {
      record.extra['corrections'] = scanCorrections(read, fields).toJson();
    }
    record
      ..fields = Map.of(fields)
      ..text = text ?? record.text
      ..skip = null
      ..status = ScanStatus.reviewed
      ..reviewedAt = _clock();
    await save(record);
    return record;
  }

  /// Marks a scan as never sent, with a reason; null clears it.
  Future<ScanRecord> setSkip(ScanRecord record, String? reason) async {
    if (record.status == ScanStatus.sent) {
      throw StateError('a sent scan cannot be skipped');
    }
    final trimmed = reason?.trim();
    record.skip = trimmed == null || trimmed.isEmpty ? null : trimmed;
    await save(record);
    return record;
  }

  /// The reviewed rows reached openlabtwin.
  Future<ScanRecord> markSent(ScanRecord record) async {
    if (record.status != ScanStatus.reviewed || record.skip != null) {
      throw StateError('only a reviewed, not skipped scan can be sent');
    }
    record
      ..status = ScanStatus.sent
      ..sentAt = _clock();
    await save(record);
    return record;
  }

  Future<void> save(ScanRecord record) async {
    await _writeJson(
      scanRecordPath(record.collection, record.id),
      record.toJson(),
    );
    final collection = await this.collection(record.collection);
    await _writeNote(
      scanNotePath(record.collection, record.id),
      renderScanNote(record, collectionName: collection?.name),
    );
  }

  Future<void> _writeNote(String path, String source) async {
    final marker = await storage.markIndexDirty(path);
    await storage.writeText(path, withAnthorumImport(path, source));
    await storage.commitIndexWrite(marker, path);
  }
}

String _typstString(String value) =>
    '"${value.replaceAll(r'\', r'\\').replaceAll('"', r'\"').replaceAll('\n', r'\n')}"';

String _typstText(String value) =>
    value.replaceAllMapped(RegExp(r'[\\#\[\]*_`$<>@=/~-]'), (m) => '\\${m[0]}');

String renderScanCollectionNote(ScanCollection collection) {
  final buffer = StringBuffer()
    ..writeln('#show: tylog.note.with(')
    ..writeln('  id: ${_typstString('collection-${collection.id}')},')
    ..writeln('  title: ${_typstString(collection.name)},')
    ..writeln('  kind: "collection",')
    ..writeln(
      '  properties: (collection: ${_typstString(collection.id)}, '
      'collection_type: ${_typstString(collection.type)}),',
    )
    ..writeln(')')
    ..writeln()
    ..writeln('= ${_typstText(collection.name)}');
  if (collection.description.isNotEmpty) {
    buffer
      ..writeln()
      ..writeln(_typstText(collection.description));
  }
  return buffer.toString();
}

/// The scan's note: header with status and fields, then the page image and
/// the reviewed text. Rewritten on every save; edit the record, not the note.
String renderScanNote(ScanRecord record, {String? collectionName}) {
  String value(Object? v) => switch (v) {
    null => 'none',
    num() || bool() => '$v',
    _ => _typstString('$v'),
  };
  final fields = record.fields;
  final name = fields['name'];
  final title = [
    collectionName ?? record.collection,
    if (name is String && name.trim().isNotEmpty) name.trim(),
    record.id,
  ].join(' · ');
  final buffer = StringBuffer()
    ..writeln('#show: tylog.note.with(')
    ..writeln('  id: ${_typstString('scan-${record.id}')},')
    ..writeln('  title: ${_typstString(title)},')
    ..writeln('  kind: "scan",')
    ..writeln(
      '  date: ${_typstString(record.created.toIso8601String().substring(0, 10))},',
    )
    ..writeln('  properties: (')
    ..writeln(
      '    part_of: ${_typstString('collection-${record.collection}')},',
    )
    ..writeln('    collection: ${_typstString(record.collection)},')
    ..writeln('    scan_status: ${_typstString(record.status.label)},');
  if (record.skip != null) {
    buffer.writeln('    skip: ${_typstString(record.skip!)},');
  }
  if (record.source != null) {
    buffer.writeln('    source: ${_typstString(record.source!)},');
  }
  for (final key in ['out_on', 'back_on', 'name', 'student_number', 'course']) {
    if (fields[key] != null) buffer.writeln('    $key: ${value(fields[key])},');
  }
  buffer
    ..writeln('  ),')
    ..writeln(')')
    ..writeln()
    ..writeln('= ${_typstText(title)}')
    ..writeln()
    ..writeln(
      '#image("/${scanPagePath(record.collection, record.id)}", width: 100%)',
    );
  final lines = fields['lines'];
  if (lines is List && lines.isNotEmpty) {
    buffer.writeln();
    for (final line in lines) {
      if (line is Map && line['text'] is String) {
        final qty = line['qty'] is num ? line['qty'] : 1;
        buffer.writeln('- $qty × ${_typstText(line['text'] as String)}');
      }
    }
  }
  for (final text in [fields['notes'], record.text]) {
    if (text is String && text.trim().isNotEmpty) {
      buffer
        ..writeln()
        ..writeln(_typstText(text.trim()));
    }
  }
  return buffer.toString();
}
