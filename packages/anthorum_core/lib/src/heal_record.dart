import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'storage.dart';

const healDir = '_system/heal';
const healStatuses = [
  'proposed',
  'applied',
  'accepted',
  'rejected',
  'ignored',
  'reverted',
  'outdated',
];

class HealEdit {
  const HealEdit({
    required this.path,
    required this.start,
    required this.before,
    required this.after,
  });
  final String path;
  final int
  start; // UTF-16 offset of [before] in the file; create-page: 0 with before ''
  final String before;
  final String after;
  Map<String, Object?> toJson() => {
    'path': path,
    'start': start,
    'before': before,
    'after': after,
  };
  static HealEdit? fromJson(Object? json) {
    try {
      final map = json as Map;
      return HealEdit(
        path: map['path'] as String,
        start: map['start'] as int,
        before: map['before'] as String,
        after: map['after'] as String,
      );
    } catch (_) {
      return null;
    }
  }
}

class HealRecord {
  const HealRecord({
    required this.id,
    required this.detector,
    required this.tier,
    required this.status,
    required this.at,
    required this.device,
    required this.subject,
    required this.edits,
    this.shaBefore = const {},
    this.shaAfter = const {},
    this.evidence = const {},
  });

  /// status 'proposed'; id = healRecordId(detector, edits.first.path, edits.first.before, edits.first.after),
  /// or healRecordId(detector, subject, evidence['target'] as String? ?? '', '') when [edits] is empty.
  factory HealRecord.proposed({
    required String detector,
    required int tier,
    required String at,
    required String device,
    required String subject,
    required List<HealEdit> edits,
    Map<String, String> shaBefore = const {},
    Map<String, Object?> evidence = const {},
  }) {
    final edit = edits.isEmpty ? null : edits.first;
    return HealRecord(
      id: healRecordId(
        detector,
        edit?.path ?? subject,
        edit?.before ?? (evidence['target'] as String? ?? ''),
        edit?.after ?? '',
      ),
      detector: detector,
      tier: tier,
      status: 'proposed',
      at: at,
      device: device,
      subject: subject,
      edits: edits,
      shaBefore: shaBefore,
      evidence: evidence,
    );
  }
  final String id, detector, status, at, device, subject;
  final int tier;
  final List<HealEdit> edits;
  final Map<String, String> shaBefore, shaAfter;
  final Map<String, Object?> evidence;
  HealRecord copyWith({
    int? tier,
    String? status,
    String? at,
    String? device,
    Map<String, String>? shaBefore,
    Map<String, String>? shaAfter,
    Map<String, Object?>? evidence,
    List<HealEdit>? edits,
  }) => HealRecord(
    id: id,
    detector: detector,
    tier: tier ?? this.tier,
    status: status ?? this.status,
    at: at ?? this.at,
    device: device ?? this.device,
    subject: subject,
    edits: edits ?? this.edits,
    shaBefore: shaBefore ?? this.shaBefore,
    shaAfter: shaAfter ?? this.shaAfter,
    evidence: evidence ?? this.evidence,
  );
  Map<String, Object?> toJson() => {
    'id': id,
    'detector': detector,
    'tier': tier,
    'status': status,
    'at': at,
    'device': device,
    'subject': subject,
    'edits': edits.map((e) => e.toJson()).toList(),
    'sha_before': shaBefore,
    'sha_after': shaAfter,
    'evidence': evidence,
  };
  static HealRecord? fromJson(Object? json) {
    try {
      final map = json as Map;
      final edits = (map['edits'] as List).map(HealEdit.fromJson).toList();
      if (edits.any((e) => e == null)) return null;
      final status = map['status'] as String;
      if (!healStatuses.contains(status)) return null;
      return HealRecord(
        id: map['id'] as String,
        detector: map['detector'] as String,
        tier: map['tier'] as int,
        status: status,
        at: map['at'] as String,
        device: map['device'] as String,
        subject: map['subject'] as String,
        edits: edits.cast<HealEdit>(),
        shaBefore: Map<String, String>.from(map['sha_before'] as Map),
        shaAfter: Map<String, String>.from(map['sha_after'] as Map),
        evidence: Map<String, Object?>.from(map['evidence'] as Map),
      );
    } catch (_) {
      return null;
    }
  }
}

String healRecordId(
  String detector,
  String path,
  String before,
  String after,
) => sha1
    .convert(utf8.encode('$detector\n$path\n$before\n$after'))
    .toString()
    .substring(0, 16);
String encodeHealLine(HealRecord record) => jsonEncode(record.toJson());
List<HealRecord> parseHealLog(String text) {
  final records = <HealRecord>[];
  for (final line in const LineSplitter().convert(text)) {
    try {
      final record = HealRecord.fromJson(jsonDecode(line));
      if (record != null) records.add(record);
    } catch (_) {
      continue;
    }
  }
  return records;
}

class HealLedger {
  HealLedger(Iterable<HealRecord> lines, {DateTime? now}) {
    final ordered = lines.indexed.toList()
      ..sort((a, b) {
        final order = a.$2.at.compareTo(b.$2.at);
        return order != 0 ? order : a.$1.compareTo(b.$1);
      });
    for (final (_, row) in ordered) {
      if (row.status == 'outdated' &&
          _terminal.contains(_latest[row.id]?.status)) {
        continue;
      }
      _latest[row.id] = row;
    }
    final clock = now ?? DateTime.now();
    _latest.removeWhere((_, row) {
      final at = DateTime.tryParse(row.at);
      return row.status == 'ignored' &&
          at != null &&
          clock.difference(at) > const Duration(days: 7);
    });
  }
  static const _terminal = {'applied', 'accepted', 'rejected', 'reverted'};
  final Map<String, HealRecord> _latest = {};
  Map<String, HealRecord> get latest => _latest;
  String? statusOf(String id) => _latest[id]?.status;
  bool blocks(String id) =>
      _terminal.contains(statusOf(id)) || statusOf(id) == 'ignored';
}

/// The repairs made by themselves in the last 30 days and still in place,
/// newest first; with [accepted] also those the owner said yes to.
List<HealRecord> recentHeals(
  HealLedger ledger,
  DateTime now, {
  bool accepted = false,
}) => ledger.latest.values.where((r) {
  final at = DateTime.tryParse(r.at);
  return (r.status == 'applied' || accepted && r.status == 'accepted') &&
      at != null &&
      now.difference(at) <= const Duration(days: 30);
}).toList()..sort((a, b) => b.at.compareTo(a.at));

Future<HealLedger> loadHealLedger(VaultStorage storage, {DateTime? now}) async {
  if (!await storage.exists(healDir)) return HealLedger([], now: now);
  final rows = <HealRecord>[];
  for (final entry in await storage.list(path: healDir)) {
    if (!entry.isDirectory &&
        entry.path.startsWith('$healDir/') &&
        !entry.path.substring(healDir.length + 1).contains('/') &&
        entry.path.endsWith('.jsonl')) {
      rows.addAll(parseHealLog(await storage.readText(entry.path)));
    }
  }
  return HealLedger(rows, now: now);
}

Future<void> appendHealRecords(
  VaultStorage storage,
  String device,
  List<HealRecord> rows,
) async {
  if (rows.isEmpty) return;
  await storage.createDirectory(healDir);
  await storage.appendBytes(
    '$healDir/$device.jsonl',
    utf8.encode('${rows.map(encodeHealLine).join('\n')}\n'),
  );
}

/// Formatting check -> tier. Automatic ones only make visible what the writer
/// typed. A card is shown where the fix adds something (a task, a link to a
/// guessed page) or the text may have been meant as it is.
const formatDetectorTier = <String, int>{
  'markdown-heading': 1,
  'star-bullet': 1,
  'markdown-inline': 1,
  'glued-link': 1,
  'escaped-bullet': 2,
  'plus-bullet': 2,
  'markdown-task': 2,
  'markdown-table': 2,
  'wiki-link': 2,
  'dangling-link': 2,
};
