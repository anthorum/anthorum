import 'dart:convert';
import 'dart:io' show FileSystemException;
import 'dart:math';
import 'dart:typed_data';

import 'helper_name.dart';
import 'scanner.dart' show withAnthorumImport;
import 'storage.dart';
import 'values.dart' show escapeMarkup, slugify, typstLineString;
import 'write_turns.dart';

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
const scanCollectionTypes = {'loan-form', 'paper', 'form'};

/// Kinds of a form collection's own fields.
const scanFormFieldKinds = {'text', 'date', 'number', 'list'};

/// Note property names a form field may not take (they hold the scan's own
/// facts); such a field is written as `f_<key>`.
const _reservedScanProperties = {
  'id',
  'title',
  'kind',
  'date',
  'part_of',
  'collection',
  'scan_status',
  'skip',
  'source',
  'tags',
  'properties',
};

/// One field of a form collection, drafted from its empty form on the PC
/// (tylog-form-ocr `scan-fields`) and checked by a person.
class ScanFormField {
  const ScanFormField({
    required this.key,
    required this.label,
    this.kind = 'text',
  });

  final String key;
  final String label;

  /// text, date (YYYY-MM-DD), number or list (one item per line).
  final String kind;

  bool get isList => kind == 'list';

  /// The note property this field is written to.
  String get property => _reservedScanProperties.contains(key) ? 'f_$key' : key;

  Map<String, Object?> toJson() => {'key': key, 'label': label, 'kind': kind};

  static ScanFormField? fromJson(Object? json) {
    if (json is! Map) return null;
    final key = json['key'], label = json['label'], kind = json['kind'];
    if (key is! String || !_fieldKeyPattern.hasMatch(key)) return null;
    return ScanFormField(
      key: key,
      label: label is String && label.trim().isNotEmpty ? label.trim() : key,
      kind: kind is String && scanFormFieldKinds.contains(kind) ? kind : 'text',
    );
  }
}

final _fieldKeyPattern = RegExp(r'^[a-z][a-z0-9_]{0,63}$');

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
String scanCollectionSlug(String name) => slugify(name, max: 64, fold: true);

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

/// A collection's records as last read, so an unchanged collection opens
/// without reading them again. A cache of this device: safe to delete.
String scanSummaryPath(String collection) =>
    '.anthorum/scan-summaries/$collection.json';

const _summaryVersion = 1;

/// One record in a summary, with the size and time `scan.json` had.
typedef _Summarised = ({int? size, int modified, Map<String, Object?> json});

class ScanCollection {
  const ScanCollection({
    required this.id,
    required this.name,
    required this.type,
    this.description = '',
    this.fields = const [],
    this.template,
  });

  final String id;
  final String name;
  final String type;
  final String description;

  /// A form collection's own fields; empty for the other types.
  final List<ScanFormField> fields;

  /// The scan of the empty form a form collection's fields came from; it
  /// is never read or reviewed.
  final String? template;

  bool get readsLoanForms => type == 'loan-form';

  /// A form with its own fields (not the IADE loan form).
  bool get readsOwnForm => type == 'form' && fields.isNotEmpty;

  /// Fields shown and checked on review: the form's own, else the loan
  /// form's.
  List<String> get checkedFields =>
      readsOwnForm ? [for (final f in fields) f.key] : scanCheckedFields;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'type': type,
    if (description.isNotEmpty) 'description': description,
    if (fields.isNotEmpty) 'fields': [for (final f in fields) f.toJson()],
    if (template != null) 'template': template,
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
      fields: [
        if (json['fields'] is List)
          for (final f in json['fields'] as List) ?ScanFormField.fromJson(f),
      ],
      template: json['template'] is String ? json['template'] as String : null,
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

/// The fields of a loan form, the one list of them.
const loanFormFields = [
  ScanFormField(key: 'out_on', label: 'Taken on', kind: 'date'),
  ScanFormField(key: 'back_on', label: 'Returned on', kind: 'date'),
  ScanFormField(key: 'name', label: 'Name'),
  ScanFormField(key: 'student_number', label: 'Student number'),
  ScanFormField(key: 'course', label: 'Course or project'),
  ScanFormField(key: 'lines', label: 'Items', kind: 'list'),
];

/// The loan-form fields compared for the reader's accuracy figure.
final scanCheckedFields = [for (final field in loanFormFields) field.key];

/// How many of [records] stand where: by status, or `skip`.
Map<String, int> scanCounts(Iterable<ScanRecord> records) {
  final out = <String, int>{};
  for (final record in records) {
    final key = record.skip != null ? 'skip' : record.status.label;
    out[key] = (out[key] ?? 0) + 1;
  }
  return out;
}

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
          '${line['qty'] is num ? line['qty'] : 1} ${scanFieldText(line['text'])}'
        else if (line is String && line.trim().isNotEmpty)
          scanFieldText(line),
    ].join('\n');
  }
  if (value == null) return '';
  return '$value'.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
}

ScanCorrections scanCorrections(
  Map<String, Object?> read,
  Map<String, Object?> reviewed, {
  List<String>? keys,
}) {
  var checked = 0;
  final changed = <String>[];
  for (final key in keys ?? scanCheckedFields) {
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
  ScanArchive(
    this.storage, {
    DateTime Function()? clock,
    this.random,
    Future<VaultStorage>? summaries,
  }) : _clock = clock ?? DateTime.now,
       _summaries = summaries ?? Future.value(storage);

  final VaultStorage storage;
  final DateTime Function() _clock;

  /// Id randomness; tests pass a seeded one.
  final Random? random;

  /// Where the summaries are kept.
  final Future<VaultStorage> _summaries;

  /// Records written here since they were last read: a second write can
  /// keep both the size and the time, so a summary is not trusted for them.
  final _rewritten = <String>{};

  /// Scans whose record could not be read, as [scans] last saw them.
  final damaged = <String>{};

  /// Notes the last save of their scan could not rewrite.
  final outdated = <String>{};

  /// Summaries whose write has not ended yet, used in place of the file.
  final _unsaved = <String, Map<String, _Summarised>>{};

  Future<void> _summaryWrites = Future.value();

  /// Completes when the summaries [scans] built so far are on disk.
  Future<void> get summariesSaved => _summaryWrites;

  Future<Object?> _readJson(String path) async {
    try {
      return jsonDecode(await storage.readText(path));
    } catch (_) {
      return null;
    }
  }

  /// [_readJson] for a waiting person: not behind a sync's files. A file
  /// caught in the middle of a write is read again in turn.
  Future<Object?> _readJsonNow(String path) async {
    try {
      return jsonDecode(utf8.decode(await storage.readBytesNow(path)));
    } catch (_) {
      return _readJson(path);
    }
  }

  Future<void> _writeJson(String path, Object json) => storage.writeText(
    path,
    '${const JsonEncoder.withIndent('  ').convert(json)}\n',
  );

  /// With [now] a person waits for it: a running sync does not go first.
  Future<List<ScanCollection>> collections({bool now = false}) async {
    final out = <ScanCollection>[];
    for (final entry
        in now
            ? await storage.listNow(path: scanAssetsDir)
            : await storage.list(path: scanAssetsDir)) {
      if (!entry.isDirectory) continue;
      final id = entry.path.split('/').last;
      final collection = ScanCollection.fromJson(
        await (now ? _readJsonNow : _readJson)(scanCollectionRecordPath(id)),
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

  /// Saves a new scan: both images, its record and its note. A scan [id] that
  /// is stored already is returned as it is.
  Future<ScanRecord> addScan(
    ScanCollection collection, {
    required Uint8List original,
    required Uint8List page,
    String? source,
    DateTime? at,
    String? id,
  }) async {
    final created = at ?? _clock();
    if (id != null) {
      if (await scan(collection.id, id) case final stored?) {
        // The note is written after the record: it may still be missing.
        if (!await storage.exists(scanNotePath(collection.id, id))) {
          await save(stored);
        }
        return stored;
      }
      // Its corrections would go with it.
      final path = scanRecordPath(collection.id, id);
      if (await storage.exists(path)) {
        throw FileSystemException('The scan is there and cannot be read', path);
      }
    } else {
      do {
        id = newScanId(created, random);
      } while (await storage.exists(scanRecordPath(collection.id, id)));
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
  Future<ScanRecord?> scan(
    String collection,
    String id, {
    bool now = false,
  }) async {
    if (!_slugPattern.hasMatch(collection) || !_idPattern.hasMatch(id)) {
      return null;
    }
    final record = _record(
      await (now ? _readJsonNow : _readJson)(scanRecordPath(collection, id)),
      collection,
      id,
    );
    if (record == null) return null;
    final reading = scanReadingPath(collection, id);
    if (record.status == ScanStatus.fresh &&
        await (now ? storage.existsNow(reading) : storage.exists(reading))) {
      record.status = ScanStatus.read;
    }
    return record;
  }

  ScanRecord? _record(Object? json, String collection, String id) {
    final record = ScanRecord.fromJson(json);
    return record == null || record.id != id || record.collection != collection
        ? null
        : record;
  }

  /// Every scan of a collection, newest first. [now] as in [collections].
  ///
  /// One listing tells which records changed since the summary was saved;
  /// only those are read.
  Future<List<ScanRecord>> scans(String collection, {bool now = false}) async {
    if (!_slugPattern.hasMatch(collection)) return [];
    final folder = '$scanAssetsDir/$collection';
    final entries = now
        ? await storage.listNow(path: folder, recursive: true)
        : await storage.list(path: folder, recursive: true);
    final files = {
      for (final entry in entries)
        if (!entry.isDirectory) entry.path: entry,
    };
    final saved = await _readSummary(collection, now: now);
    final next = <String, _Summarised>{};
    final out = <ScanRecord>[];
    var changed = false;
    void add(String id, ScanRecord record) {
      if (record.status == ScanStatus.fresh &&
          files.containsKey(scanReadingPath(collection, id))) {
        record.status = ScanStatus.read;
      }
      out.add(record);
    }

    final stale = <(String, VaultStorageEntry)>[];
    for (final file in files.values) {
      final parts = file.path.split('/');
      final id = parts.length < 2 ? '' : parts[parts.length - 2];
      if (!_idPattern.hasMatch(id) ||
          file.path != scanRecordPath(collection, id)) {
        continue;
      }
      final known = saved[id];
      final record =
          known != null &&
              !_rewritten.contains(file.path) &&
              known.size == file.size &&
              known.modified == file.modified?.microsecondsSinceEpoch
          ? _record(known.json, collection, id)
          : null;
      if (record == null) {
        stale.add((id, file));
      } else {
        next[id] = known!;
        add(id, record);
      }
    }

    // Keep a bounded number of file reads in flight on large collections.
    final queue = stale.iterator;
    Future<void> readNext() async {
      while (queue.moveNext()) {
        final (id, file) = queue.current;
        _rewritten.remove(file.path);
        final json = await (now ? _readJsonNow : _readJson)(file.path);
        final record = _record(json, collection, id);
        if (record == null) {
          damaged.add(id);
          continue;
        }
        damaged.remove(id);
        // Without a time a later change could not be told: read it again.
        if (file.modified case final modified?) {
          next[id] = (
            size: file.size,
            modified: modified.microsecondsSinceEpoch,
            json: Map<String, Object?>.from(json as Map),
          );
          changed = true;
        }
        add(id, record);
      }
    }

    await Future.wait(List.generate(8, (_) => readNext()));
    if (changed || saved.keys.any((id) => !next.containsKey(id))) {
      _saveSummary(collection, next);
    }
    out.sort((a, b) => b.created.compareTo(a.created));
    return out;
  }

  /// Empty when there is no summary or it can't be read.
  Future<Map<String, _Summarised>> _readSummary(
    String collection, {
    required bool now,
  }) async {
    // Never wait for the write: it can be stuck behind a sync.
    if (_unsaved[collection] case final scans?) return scans;
    try {
      final local = await _summaries;
      final path = scanSummaryPath(collection);
      final json = jsonDecode(
        utf8.decode(
          await (now ? local.readBytesNow(path) : local.readBytes(path)),
        ),
      );
      if (json is! Map || json['version'] != _summaryVersion) return {};
      return {
        for (final MapEntry(:key, :value) in (json['scans'] as Map).entries)
          if (value case {
            'modified': final int modified,
            'record': final Map record,
          })
            key as String: (
              size: value['size'] as int?,
              modified: modified,
              json: Map<String, Object?>.from(record),
            ),
      };
    } catch (_) {
      return {};
    }
  }

  /// Not awaited by [scans]: on Android a write waits behind a running sync.
  void _saveSummary(String collection, Map<String, _Summarised> scans) {
    final text = jsonEncode({
      'version': _summaryVersion,
      'scans': {
        for (final MapEntry(:key, :value) in scans.entries)
          key: {
            'size': value.size,
            'modified': value.modified,
            'record': value.json,
          },
      },
    });
    _unsaved[collection] = scans;
    Future<void> write() async {
      try {
        await (await _summaries).writeText(scanSummaryPath(collection), text);
      } catch (_) {
        // A cache: the next opening reads the records again.
      }
      if (identical(_unsaved[collection], scans)) _unsaved.remove(collection);
    }

    // In order, so an older summary never lands after a newer one.
    _summaryWrites = _summaryWrites.then((_) => write());
  }

  Future<ScanReading?> reading(ScanRecord record) async => ScanReading.fromJson(
    await _readJson(scanReadingPath(record.collection, record.id)),
  );

  /// Counts by status label (and `skip`) for a collection list.
  Future<Map<String, int>> counts(String collection) async =>
      scanCounts(await scans(collection));

  /// A person checked the fields: they become the record's fields. With
  /// the reader's fields ([read]), which ones the person changed is kept
  /// under `corrections` for the reader's accuracy figure.
  Future<ScanRecord> review(
    ScanRecord record, {
    required Map<String, Object?> fields,
    String? text,
    Map<String, Object?>? read,
    List<String>? checked,
  }) async {
    return _change(record, (record) {
      if (record.status == ScanStatus.sent) {
        throw StateError('a sent scan is changed in openlabtwin, not here');
      }
      if (read != null) {
        record.extra['corrections'] = scanCorrections(
          read,
          fields,
          keys: checked,
        ).toJson();
      }
      record
        ..fields = Map.of(fields)
        ..text = text ?? record.text
        ..skip = null
        ..status = ScanStatus.reviewed
        ..reviewedAt = _clock();
    });
  }

  /// Makes [change] on the record as it is stored by now, so that a list or a
  /// sheet opened earlier puts nothing old back, and brings [record] up to it.
  Future<ScanRecord> _change(
    ScanRecord record,
    void Function(ScanRecord stored) change,
  ) => inWriteTurn(
    storage,
    scanRecordPath(record.collection, record.id),
    () async {
      final stored = await scan(record.collection, record.id) ?? record;
      if (identical(stored, record) &&
          await storage.exists(scanRecordPath(record.collection, record.id))) {
        // What is there may be newer than [record].
        throw FileSystemException(
          'The record of this scan could not be read',
          scanRecordPath(record.collection, record.id),
        );
      }
      change(stored);
      await _save(stored);
      if (!identical(stored, record)) {
        record
          ..status = stored.status
          ..skip = stored.skip
          ..fields = stored.fields
          ..text = stored.text
          ..reviewedAt = stored.reviewedAt
          ..sentAt = stored.sentAt
          ..source = stored.source;
        record.extra
          ..clear()
          ..addAll(stored.extra);
      }
      return record;
    },
  );

  /// Marks a scan as never sent, with a reason; null clears it.
  Future<ScanRecord> setSkip(ScanRecord record, String? reason) =>
      _change(record, (record) {
        if (record.status == ScanStatus.sent) {
          throw StateError('a sent scan cannot be skipped');
        }
        final trimmed = reason?.trim();
        record.skip = trimmed == null || trimmed.isEmpty ? null : trimmed;
      });

  /// The reviewed rows reached openlabtwin.
  Future<ScanRecord> markSent(ScanRecord record) => _change(record, (record) {
    if (record.status != ScanStatus.reviewed || record.skip != null) {
      throw StateError('only a reviewed, not skipped scan can be sent');
    }
    record
      ..status = ScanStatus.sent
      ..sentAt = _clock();
  });

  /// Deletes every file of [record] (photo, page, record, reading, note) and
  /// returns them by path, so Undo can put them back with [restoreScan].
  ///
  /// The photo can't be taken again: it goes last, and when a file can't be
  /// deleted, those already gone are written back before the error is thrown.
  Future<Map<String, Uint8List>> deleteScan(ScanRecord record) async {
    final c = record.collection;
    final id = record.id;
    final kept = <String, Uint8List>{};
    for (final path in [
      scanOriginalPath(c, id),
      scanPagePath(c, id),
      scanReadingPath(c, id),
      scanRecordPath(c, id),
      scanNotePath(c, id),
    ]) {
      if (await storage.exists(path)) {
        kept[path] = await storage.readBytes(path);
      }
    }
    final gone = <String, Uint8List>{};
    try {
      for (final path in kept.keys.toList().reversed) {
        final marker = await storage.markIndexDirty(path);
        gone[path] = kept[path]!;
        await storage.delete(path);
        await storage.commitIndexWrite(marker, path);
      }
    } catch (_) {
      await restoreScan(gone);
      rethrow;
    }
    try {
      await storage.deleteEmptyDirectory(scanFolder(c, id));
    } on Exception catch (_) {
      // An empty folder does no harm; Undo needs the files' bytes.
    }
    return kept;
  }

  /// Writes back what [deleteScan] removed. One file that can't be written
  /// doesn't hold back the others; the first error is thrown at the end.
  Future<void> restoreScan(Map<String, Uint8List> files) async {
    (Object, StackTrace)? failed;
    for (final MapEntry(key: path, value: bytes) in files.entries) {
      try {
        final marker = await storage.markIndexDirty(path);
        await storage.writeBytes(path, bytes);
        await storage.commitIndexWrite(marker, path);
      } catch (error, stack) {
        failed ??= (error, stack);
      }
    }
    if (failed case (final error, final stack)) {
      Error.throwWithStackTrace(error, stack);
    }
  }

  Future<void> save(ScanRecord record) => inWriteTurn(
    storage,
    scanRecordPath(record.collection, record.id),
    () => _save(record),
  );

  Future<void> _save(ScanRecord record) async {
    final path = scanRecordPath(record.collection, record.id);
    _rewritten.add(path);
    await _writeJson(path, record.toJson());
    final collection = await this.collection(record.collection);
    final note = scanNotePath(record.collection, record.id);
    // A collection that can't be read now has a name and own fields still: a
    // page without them must not take the place of the one that has them.
    if (collection == null &&
        await storage.exists(scanCollectionRecordPath(record.collection)) &&
        await storage.exists(note)) {
      outdated.add(note);
      return;
    }
    outdated.remove(note);
    await _writeNote(
      note,
      renderScanNote(
        record,
        collectionName: collection?.name,
        formFields: collection?.fields ?? const [],
      ),
    );
  }

  Future<void> _writeNote(String path, String source) async {
    final marker = await storage.markIndexDirty(path);
    await storage.writeText(path, withAnthorumImport(path, source));
    await storage.commitIndexWrite(marker, path);
  }
}

/// [escapeMarkup], and also the characters that make a dash, a comment, a
/// heading or a list out of what a form says.
String _typstText(String value) =>
    escapeMarkup(value, links: false).replaceAllMapped(
      // What is escaped already stays as it is.
      RegExp(r'(\\.)|[>=/~-]'),
      (m) => m[1] ?? '\\${m[0]}',
    );

String renderScanCollectionNote(ScanCollection collection) {
  final buffer = StringBuffer()
    ..writeln('#show: $helperName.note.with(')
    ..writeln('  id: ${typstLineString('collection-${collection.id}')},')
    ..writeln('  title: ${typstLineString(collection.name)},')
    ..writeln('  kind: "collection",')
    ..writeln(
      '  properties: (collection: ${typstLineString(collection.id)}, '
      'collection_type: ${typstLineString(collection.type)}),',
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
String renderScanNote(
  ScanRecord record, {
  String? collectionName,
  List<ScanFormField> formFields = const [],
}) {
  String value(Object? v) => switch (v) {
    null => 'none',
    num() || bool() => '$v',
    _ => typstLineString('$v'),
  };
  final fields = record.fields;
  final name = fields['name'];
  final title = [
    collectionName ?? record.collection,
    if (name is String && name.trim().isNotEmpty) name.trim(),
    record.id,
  ].join(' · ');
  final buffer = StringBuffer()
    ..writeln('#show: $helperName.note.with(')
    ..writeln('  id: ${typstLineString('scan-${record.id}')},')
    ..writeln('  title: ${typstLineString(title)},')
    ..writeln('  kind: "scan",')
    ..writeln(
      '  date: ${typstLineString(record.created.toIso8601String().substring(0, 10))},',
    )
    ..writeln('  properties: (')
    ..writeln(
      '    part_of: ${typstLineString('collection-${record.collection}')},',
    )
    ..writeln('    collection: ${typstLineString(record.collection)},')
    ..writeln('    scan_status: ${typstLineString(record.status.label)},');
  if (record.skip != null) {
    buffer.writeln('    skip: ${typstLineString(record.skip!)},');
  }
  if (record.source != null) {
    buffer.writeln('    source: ${typstLineString(record.source!)},');
  }
  if (formFields.isEmpty) {
    for (final key in [
      'out_on',
      'back_on',
      'name',
      'student_number',
      'course',
    ]) {
      if (fields[key] != null) {
        buffer.writeln('    $key: ${value(fields[key])},');
      }
    }
  }
  // A form collection's own fields become note properties, so the
  // collection opens as a table: one row per form, a column per field.
  for (final field in formFields) {
    final v = fields[field.key];
    if (v is List) {
      final items = [
        for (final item in v)
          if ('$item'.trim().isNotEmpty) typstLineString('$item'.trim()),
      ];
      if (items.isNotEmpty) {
        buffer.writeln(
          '    ${field.property}: (${items.join(', ')}${items.length == 1 ? ',' : ''}),',
        );
      }
    } else if (v != null && '$v'.trim().isNotEmpty) {
      buffer.writeln('    ${field.property}: ${value('$v'.trim())},');
    }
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
