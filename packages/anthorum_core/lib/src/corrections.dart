// A deletion is a correction too (SL.9). A note that isn't here may be
// deleted or may not have arrived yet, so a deletion writes a receipt. It
// never holds the deleted words, only their fingerprints.

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'agent_facts.dart';
import 'attention.dart' show loadDecisions, redirectDecisionSource;
import 'enrich.dart' show loadAllEnrichRecords, removeEnrichRecord;
import 'models.dart' show PkmsProblem, PkmsSeverity, VaultIndex;
import 'passages.dart';
import 'scanner.dart';
import 'storage.dart';

/// One file per device, so two devices never write the same one.
const correctionsDir = '_system/corrections';

class DeletionReceipt {
  const DeletionReceipt({
    required this.at,
    required this.device,
    required this.note,
    this.path = '',
    this.passages = const {},
  });

  final String at, device, note;

  /// Fingerprint of the note's path: a path holds words of the title.
  final String path;

  /// Fingerprints of what the note said, passages of a few words left out: a
  /// short one stands in other notes by itself.
  final Set<String> passages;

  Map<String, Object> toJson() => {
    'at': at,
    'device': device,
    'deleted': note,
    'path': path,
    'passages': passages.toList(),
  };
}

bool _telling(String passage) => passage.split(' ').length >= 5;

String _logPath(String device) =>
    '$correctionsDir/${device.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '-')}.jsonl';

Future<void> _append(VaultStorage storage, String device, Object row) async {
  await storage.createDirectory(correctionsDir);
  await storage.appendBytes(
    _logPath(device),
    utf8.encode('${jsonEncode(row)}\n'),
  );
}

/// Notes that the note at [path], which said [source], is deleted by the
/// person on [device], and removes what was derived from it.
Future<void> recordDeletion(
  VaultStorage storage, {
  required String path,
  required String source,
  required String device,
  DateTime? now,
}) async {
  final id = scanNote(path, source).id;
  if (id.isEmpty) return;
  await _append(
    storage,
    device,
    DeletionReceipt(
      at: (now ?? DateTime.now()).toUtc().toIso8601String(),
      device: device,
      note: id,
      path: passageSha(path),
      passages: {
        for (final passage in notePassages(source))
          if (_telling(passage)) passageSha(passage),
      },
    ).toJson(),
  );
  await removeDerived(storage, path);
}

/// Suggestions made from the note at [path], which a machine can make again.
Future<void> removeDerived(VaultStorage storage, String path) async {
  await removeEnrichRecord(storage, path);
  final sha = sha1.convert(utf8.encode(path));
  for (final dir in ['audio', 'actions']) {
    final file = '_system/enrich/$dir/$sha.json';
    if (await storage.exists(file)) await storage.delete(file);
  }
}

Stream<Map<Object?, Object?>> _rows(VaultStorage storage) async* {
  if (!await storage.exists(correctionsDir)) return;
  for (final file in await storage.list(path: correctionsDir)) {
    if (file.isDirectory || !file.path.endsWith('.jsonl')) continue;
    for (final line in const LineSplitter().convert(
      await storage.readText(file.path),
    )) {
      try {
        if (jsonDecode(line) case final Map<Object?, Object?> row) yield row;
      } catch (_) {
        // A half-synced last line.
      }
    }
  }
}

/// The latest deletion of each note id, from every device. A note that is
/// here again (undo) counts more than its receipt: ask for the note first.
Future<Map<String, DeletionReceipt>> readDeletionReceipts(
  VaultStorage storage,
) async {
  final out = <String, DeletionReceipt>{
    // Deletions before SL.9 left only a row in the decision log.
    for (final row in await loadDecisions(storage, includeEnrichment: false))
      if (row.source == redirectDecisionSource &&
          (row.target ?? '').isEmpty &&
          row.context == 'delete')
        row.item: DeletionReceipt(
          at: DateTime.tryParse(row.at)?.toUtc().toIso8601String() ?? row.at,
          device: row.device,
          note: row.item,
        ),
  };
  await for (final row in _rows(storage)) {
    if (row
        case {
          'at': final String at,
          'device': final String device,
          'deleted': final String note,
          'passages': final List<Object?> passages,
        }
        when out[note] == null ||
            out[note]!.path.isEmpty ||
            out[note]!.at.compareTo(at) < 0) {
      out[note] = DeletionReceipt(
        at: at,
        device: device,
        note: note,
        path: '${row['path'] ?? ''}',
        passages: passages.whereType<String>().toSet(),
      );
    }
  }
  return out;
}

/// Writes when [device] first met each of [corrections]: a deletion
/// (`deleted:<note>@<at>`) or a decision held back (`held:<fact>@<sha>`).
/// The difference to the time of the correction is the time it took to reach
/// this device.
Future<void> recordSeen(
  VaultStorage storage,
  Iterable<String> corrections, {
  required String device,
  DateTime? now,
}) async {
  if (corrections.isEmpty) return;
  final seen = {
    await for (final row in _rows(storage))
      if (row['device'] == device) ?row['seen'],
  };
  final at = (now ?? DateTime.now()).toUtc().toIso8601String();
  for (final correction in corrections) {
    if (seen.add(correction)) {
      await _append(storage, device, {
        'at': at,
        'device': device,
        'seen': correction,
      });
    }
  }
}

/// A place that still names a deleted note or holds a passage of it.
class Leftover {
  const Leftover(this.note, this.path, this.what, this.kind);

  /// The deleted note's id, the file and how it was found: `id` or `text`.
  final String note, path, what;

  /// `use`: something can still build on it. `held`: a decision held back that
  /// waits for the person. `history`: a log or an earlier version, which no
  /// agent tool reads.
  final String kind;

  Map<String, Object> toJson() => {
    'note': note,
    'path': path,
    'found': what,
    'kind': kind,
  };
}

/// Logs that only grow, and the earlier versions that undo needs.
bool _isHistory(String path) =>
    path.startsWith('.anthorum/local-history/') ||
    path.startsWith('_system/revisions/') ||
    path.startsWith('_system/heal/') ||
    path.startsWith('_system/health/') ||
    path.startsWith('_system/enrich/feedback/') ||
    path.startsWith('_system/enrich/shown/') ||
    path.startsWith('_system/decisions/');

/// Everything in the vault that still names a deleted note or holds one of
/// its passages. References are found by note id, copies by fingerprint, so
/// no copy of the deleted text is needed; a reworded copy without the id is
/// not found. Links the person wrote in notes are theirs and show on Problems.
///
/// [inUse] looks only at what can still be built on and leaves out notes,
/// logs and earlier versions, for a check that runs often; [since] skips
/// older deletions (`YYYY-MM-DD`); [scanned] as in [readNotesById]. [onUnread]
/// is told of a file that could not be read, so was not looked at.
Future<List<Leftover>> correctionLeftovers(
  VaultStorage storage, {
  bool inUse = false,
  String since = '',
  List<VaultStorageEntry>? entries,
  VaultIndex? scanned,
  void Function(String path)? onUnread,
}) async {
  final receipts = await readDeletionReceipts(storage);
  receipts.removeWhere((_, receipt) => receipt.at.compareTo(since) < 0);
  if (receipts.isEmpty) return [];
  final here = await readNotesById(
    storage,
    receipts.keys.toSet(),
    scanned: scanned,
  );
  receipts.removeWhere((id, _) => here.containsKey(id));
  if (receipts.isEmpty) return [];
  final byPassage = {
    for (final receipt in receipts.values)
      for (final sha in receipt.passages) sha: receipt.note,
  };
  final byPath = {
    for (final receipt in receipts.values)
      if (receipt.path.isNotEmpty) receipt.path: receipt.note,
  };
  final out = <Leftover>[];
  for (final entry
      in entries ??
          await storage.list(path: inUse ? '_system' : '', recursive: true)) {
    final path = entry.path;
    if (entry.isDirectory ||
        (inUse &&
            (!path.startsWith('_system/') ||
                path.endsWith('.typ') ||
                _isHistory(path))) ||
        path.startsWith('$correctionsDir/') ||
        // This device's own bookkeeping, made again at any time.
        (path.startsWith('.') && !_isHistory(path)) ||
        path == factDecisionsPath ||
        !RegExp(r'\.(typ|jsonl?|txt|md)$').hasMatch(path)) {
      continue;
    }
    final String text;
    try {
      text = await storage.readText(path);
    } on PathNotFoundException {
      continue; // Gone since the listing.
    } on FileSystemException {
      onUnread?.call(path);
      continue;
    } catch (_) {
      continue; // Not text.
    }
    final found = <(String, String)>{};
    if (path.endsWith('.typ')) {
      for (final passage in notePassages(text)) {
        if (!_telling(passage)) continue;
        if (byPassage[passageSha(passage)] case final note?) {
          found.add((note, 'text'));
        }
      }
      if (path.startsWith('notes/records/$factKind/')) {
        for (final note in receipts.keys) {
          if (text.contains('"note:$note"')) found.add((note, 'id'));
        }
      }
    } else {
      void visit(Object? value, String key) {
        switch (value) {
          case final Map<Object?, Object?> map:
            for (final MapEntry(:key, :value) in map.entries) {
              visit('$key', '');
              visit(value, '$key');
            }
          case final List<Object?> list:
            for (final item in list) {
              visit(item, key);
            }
          case final String string:
            // A daily page's id is a date; a date alone names no page.
            if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(string) ||
                const {'id', 'note', 'src', 's', 'o'}.contains(key)) {
              final id = string
                  .replaceFirst(RegExp(r'^note:'), '')
                  .split('#')
                  .first;
              if (receipts.containsKey(id)) found.add((id, 'id'));
            }
            if (string.endsWith('.typ')) {
              if (byPath[passageSha(string)] case final note?) {
                found.add((note, 'id'));
              }
            }
            if (string.length < 200000 && string.contains(' ')) {
              for (final passage in {
                normalPassage(string),
                ...notePassages(string),
              }) {
                if (!_telling(passage)) continue;
                if (byPassage[passageSha(passage)] case final note?) {
                  found.add((note, 'text'));
                }
              }
            }
        }
      }

      for (final part
          in path.endsWith('.jsonl')
              ? const LineSplitter().convert(text)
              : [text]) {
        try {
          visit(jsonDecode(part), '');
        } catch (_) {
          visit(part, '');
        }
      }
    }
    for (final (note, what) in found) {
      out.add(
        Leftover(
          note,
          path,
          what,
          _isHistory(path)
              ? 'history'
              : path.startsWith('notes/records/$factKind/')
              ? 'held'
              : 'use',
        ),
      );
    }
  }
  out.sort((a, b) => '${a.note} ${a.path}'.compareTo('${b.note} ${b.path}'));
  return out;
}

/// For the Problems page: what was made from a page deleted in the last two
/// weeks and is still in use. [scanned] as in [readNotesById]. [onUnread] gets
/// the files that could not be looked at.
Future<List<PkmsProblem>> leftoverProblems(
  VaultStorage storage, {
  DateTime? now,
  VaultIndex? scanned,
  void Function(String path)? onUnread,
}) async => [
  for (final left in await correctionLeftovers(
    storage,
    inUse: true,
    scanned: scanned,
    onUnread: onUnread,
    since: (now ?? DateTime.now())
        .subtract(const Duration(days: 14))
        .toUtc()
        .toIso8601String(),
  ))
    PkmsProblem(
      code: 'deleted-note-leftover',
      severity: PkmsSeverity.warning,
      subject: left.path,
      message: 'Still holds something from the deleted page ${left.note}.',
      fix: 'Run anthorum corrections clean, or make the file again.',
    ),
];

/// Removes the suggestions made from deleted notes, which a deletion outside
/// the app leaves behind. Returns how many records and files went.
Future<int> cleanLeftovers(VaultStorage storage) async {
  final receipts = await readDeletionReceipts(storage);
  final here = await readNotesById(storage, receipts.keys.toSet());
  final gone = {
    for (final receipt in receipts.values)
      if (!here.containsKey(receipt.note) && receipt.path.isNotEmpty)
        receipt.path,
  };
  final paths = <String>{
    ...(await loadAllEnrichRecords(storage)).keys,
    for (final dir in const ['audio', 'actions'])
      ...await _sidecarNotes(storage, '_system/enrich/$dir'),
  };
  var removed = 0;
  for (final path in paths) {
    if (!gone.contains(passageSha(path)) || await storage.exists(path)) {
      continue;
    }
    await removeDerived(storage, path);
    removed++;
  }
  return removed;
}

Future<List<String>> _sidecarNotes(VaultStorage storage, String dir) async {
  if (!await storage.exists(dir)) return const [];
  final out = <String>[];
  for (final file in await storage.list(path: dir)) {
    if (file.isDirectory || !file.path.endsWith('.json')) continue;
    try {
      if (jsonDecode(await storage.readText(file.path)) case {
        'note': final String note,
      }) {
        out.add(note);
      }
    } catch (_) {
      // Damaged: no suggestion is read from it either.
    }
  }
  return out;
}

/// What one agent session was given, so its next answer can say what the
/// person corrected since. Words already in the agent's context can't be
/// taken back; this only tells it to read again.
class SessionReads {
  SessionReads(this.storage);

  final VaultStorage storage;

  /// Passage fingerprints per note, the latest read last.
  final _given = <String, Set<String>>{};

  // shortcut: a longer session forgets its oldest notes.
  static const _most = 50;

  void _add(String id, Set<String> shas) {
    _given[id] = {...?_given.remove(id), ...shas};
    if (_given.length > _most) _given.remove(_given.keys.first);
  }

  void read(String id, String source) => _add(id, passageShas(source));

  void gave(AgentFact fact) {
    for (final cite in fact.cites) {
      if (cite.note case final id?) _add(id, {?fact.shas['$cite']});
    }
  }

  /// Takes the notes as they are now, without a word.
  Future<void> refresh() async => corrected();

  /// What changed since it was given, as a line for the agent; told once.
  Future<String?> corrected() async {
    if (_given.isEmpty) return null;
    final now = await readPassageShas(storage, _given.keys.toSet());
    final changed = <String>[];
    for (final id in _given.keys.toList()) {
      final here = now[id];
      if (here == null) {
        _given.remove(id);
        changed.add('note:$id (gone)');
      } else if (!here.containsAll(_given[id]!)) {
        _given[id] = _given[id]!.intersection(here);
        changed.add('note:$id (changed)');
      }
    }
    return changed.isEmpty
        ? null
        : 'Corrected since you read it: ${changed.join(', ')}. Read it again '
              'before you use what it said.';
  }
}
