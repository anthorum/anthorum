import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'enrich.dart';
import 'enrich_alias.dart';
import 'helper_name.dart';
import 'loan_due.dart';
import 'models.dart';
import 'scanner.dart';
import 'storage.dart';
import 'values.dart';

const labResultsDir = '_system/lab/results';

class LabResult {
  LabResult._(this._steps);
  final Map<(String, String), _LabStep> _steps;

  String stateFor(TaskRef task) {
    if (_steps.values.any((step) => step.status == 'refused')) return 'refused';
    final tags = loanEquipmentIds(task).toSet();
    if (tags.isEmpty) return 'pending';
    for (final tag in tags) {
      if (_steps[(tag, 'out')]?.status != 'recorded' ||
          (task.status == 'done' &&
              _steps[(tag, 'return')]?.status != 'recorded')) {
        return 'pending';
      }
    }
    return 'recorded';
  }

  String? get reason {
    final refused =
        _steps.values.where((step) => step.status == 'refused').toList()
          ..sort((a, b) => b.at.compareTo(a.at));
    return refused.isEmpty ? null : refused.first.reason;
  }
}

class _LabStep {
  _LabStep(this.at, this.status, this.reason);
  final DateTime at;
  final String status;
  final String? reason;
}

Map<String, LabResult> labResults(Iterable<String> jsonlFiles) {
  final results = <String, LabResult>{};
  for (final file in jsonlFiles) {
    for (final line in const LineSplitter().convert(file)) {
      try {
        final row = jsonDecode(line);
        if (row is! Map ||
            row['task'] is! String ||
            row['tag'] is! String ||
            (row['task'] as String).isEmpty ||
            (row['tag'] as String).isEmpty ||
            !const {'out', 'return'}.contains(row['step']) ||
            !const {'recorded', 'refused', 'skipped'}.contains(row['status']) ||
            row['at'] is! String ||
            (row['reason'] != null && row['reason'] is! String)) {
          continue;
        }
        final at = DateTime.tryParse(row['at'] as String);
        if (at == null) continue;
        final result = results.putIfAbsent(
          row['task'] as String,
          () => LabResult._({}),
        );
        final key = (row['tag'] as String, row['step'] as String);
        final previous = result._steps[key];
        if (previous == null || at.isAfter(previous.at)) {
          result._steps[key] = _LabStep(
            at,
            row['status'] as String,
            row['reason'] as String?,
          );
        }
      } catch (_) {
        // Ignore malformed lines, retaining the other outcomes.
      }
    }
  }
  return results;
}

Future<Map<String, LabResult>> loadLabResults(VaultStorage storage) async {
  final files = <String>[];
  try {
    for (final file in await storage.list(path: labResultsDir)) {
      if (!file.isDirectory && file.path.endsWith('.jsonl')) {
        try {
          files.add(await storage.readText(file.path));
        } catch (_) {}
      }
    }
  } catch (_) {}
  return labResults(files);
}

const enrichLoanEntity = 'loan:track';

class EnrichLoanOffer {
  const EnrichLoanOffer({
    required this.line,
    required this.text,
    required this.equipment,
    required this.ledgerSurface,
    this.person,
    this.borrower,
    this.purpose,
    this.topic,
    this.due,
    this.channel = 'llm',
    this.isReturn = false,
    this.openLoan,
    this.equipmentSurface,
    this.equipmentCandidates = const [],
    this.missingEquipment = const [],
    this.studentNumber,
  });

  final int line;
  final String text;
  final String ledgerSurface;
  final List<NoteRef> equipment;
  final NoteRef? person;
  final String? borrower;
  final String? purpose;
  final String? topic;
  final String? due;
  final String channel;
  final bool isReturn;
  final TaskRef? openLoan;
  final String? equipmentSurface;
  final List<NoteRef> equipmentCandidates;

  /// Items a typed line names that match no single equipment note (shown as a
  /// warning on the card; the line text keeps them).
  final List<String> missingEquipment;

  /// A student number written with the borrower (`student Petya 20262033`);
  /// the lab bridge matches OLT people by it, and adds the student if none.
  final String? studentNumber;

  EnrichLoanOffer withEquipment(
    NoteRef note,
    Map<String, List<TaskRef>> openLoans,
  ) {
    final selected = EnrichLoanOffer(
      line: line,
      text: text,
      ledgerSurface: ledgerSurface,
      equipment: [note],
      person: person,
      borrower: borrower,
      purpose: purpose,
      topic: topic,
      due: due,
      channel: channel,
      isReturn: isReturn,
      equipmentSurface: equipmentSurface,
      missingEquipment: missingEquipment,
      studentNumber: studentNumber,
    );
    return EnrichLoanOffer(
      line: line,
      text: text,
      ledgerSurface: ledgerSurface,
      equipment: [note],
      person: person,
      borrower: borrower,
      purpose: purpose,
      topic: topic,
      due: due,
      channel: channel,
      isReturn: isReturn,
      equipmentSurface: equipmentSurface,
      missingEquipment: missingEquipment,
      studentNumber: studentNumber,
      openLoan: openLoanFor(selected, openLoans),
    );
  }
}

/// `/loan` anywhere in a line (after a space or at the start), with an
/// optional verb; the rest is the items, then `to <person>` and `due <date>`.
final _typedLoan = RegExp(
  r'(?:^|\s)/loan(?:\s+(out|sai|выдать|return|devolve|вернуть))?\s+(.+?)\s*$',
  caseSensitive: false,
  unicode: true,
);

/// The borrower written before `/loan` (`- 17:38 student Petya 20262033
/// /loan …`): the text without the list marker, the time and markup.
String? _typedBorrower(String prefix) {
  final text = _taskText(prefix)
      .replaceFirst(RegExp(r'^\s*\d{1,2}[:.h]\d{2}\b\s*'), '')
      .replaceFirst(RegExp(r'[\s,:;–—-]+$'), '')
      .trim();
  return text.isEmpty ? null : text;
}

/// The name inside a borrower phrase: role words and numbers dropped
/// (`student Petya 20262033` -> `Petya`).
String _borrowerName(String borrower) => borrower
    .split(RegExp(r'\s+'))
    .where(
      (word) =>
          !RegExp(r'^\d+$').hasMatch(word) &&
          !const {
            'student',
            'aluno',
            'aluna',
            'estudante',
            'студент',
            'студентка',
            'teacher',
            'professor',
            'professora',
            'преподаватель',
          }.contains(word.toLowerCase()),
    )
    .join(' ');

List<EnrichLoanOffer> typedLoanOffers(
  String source,
  String noteId,
  VaultIndex index, {
  DateTime? noteDate,
}) {
  final notes = index.notesByPath.values.toList();
  final alias = EnrichAliasIndex.build(notes);
  final memory = EnrichMemory.build(index, const []);
  final context =
      notes.where((n) => n.id == noteId).firstOrNull ??
      NoteRef(id: noteId, path: '', title: '', outgoingLinks: const []);
  final code = enrichCodeLines(source);
  final lines = source.split('\n');
  final offers = <EnrichLoanOffer>[];
  var raw = false;
  for (final (i, line) in lines.indexed) {
    if (line.trimLeft().startsWith('```')) {
      raw = !raw;
      continue;
    }
    if (raw || code.contains(i + 1)) continue;
    if (hasHelperCall(line, 'task')) continue;
    final match = _typedLoan.firstMatch(line);
    if (match == null) continue;
    final verb = match[1]?.toLowerCase();
    final returning = const {'return', 'devolve', 'вернуть'}.contains(verb);
    var rest = match[2]!;
    String? borrower;
    String? due;
    String? studentNumber;
    if (!returning) {
      final parts = RegExp(
        r'^(.+?)(?:\s+to\s+(.+?))?(?:\s+due\s+(.+))?$',
        caseSensitive: false,
        unicode: true,
      ).firstMatch(rest)!;
      rest = parts[1]!.trim();
      final written = _typedBorrower(line.substring(0, match.start));
      final name = written == null ? '' : _borrowerName(written);
      borrower = parts[2]?.trim() ?? (name.isEmpty ? written : name);
      studentNumber = RegExp(
        r'(?<!\d)\d{5,10}(?!\d)',
      ).firstMatch(parts[2] ?? written ?? '')?[0];
      if (borrower == null || borrower.isEmpty) continue;
      if (parts[3] != null) {
        final value = parts[3]!.trim();
        final iso = RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)
            ? DateTime.tryParse(value)
            : null;
        due = iso != null && iso.toIso8601String().startsWith(value)
            ? value
            : noteDate == null
            ? null
            : parseLoanDue(value, noteDate) ??
                  parseLoanDue('by $value', noteDate);
      }
    }
    final items = [
      for (final item in rest.split(RegExp(r'[,;]')))
        if (item.trim().replaceFirst(RegExp(r'[.!]+$'), '').isNotEmpty)
          item.trim().replaceFirst(RegExp(r'[.!]+$'), ''),
    ];
    if (items.isEmpty) continue;
    final equipmentText = items.join(', ');
    final resolved = <NoteRef>[];
    final missing = <String>[];
    var candidates = <NoteRef>[];
    for (final item in items) {
      final ids = {for (final hit in alias.scan(item)) ...hit.ids};
      final found = notes
          .where((n) => n.kind == 'equipment' && ids.contains(n.id))
          .toList();
      if (found.length == 1) {
        if (!resolved.any((n) => n.id == found.single.id)) {
          resolved.add(found.single);
        }
      } else {
        missing.add(item);
        if (items.length == 1) candidates = found;
      }
    }
    final equipment = items.length == 1 && missing.isNotEmpty
        ? <NoteRef>[]
        : resolved;
    NoteRef? person;
    if (borrower != null) {
      for (final surface in {borrower, _borrowerName(borrower)}) {
        if (surface.isEmpty) continue;
        final decisions = resolveMentions(
          EnrichMentions(
            note: noteId,
            contentSha: '',
            mentions: [
              EnrichMention(surface: surface, type: 'person', line: i + 1),
            ],
          ),
          context,
          memory,
        );
        if (decisions.length == 1 &&
            !decisions.single.choose &&
            decisions.single.status != EnrichStatus.propose &&
            decisions.single.target?.kind == 'person') {
          person = decisions.single.target;
          break;
        }
      }
    }
    final offer = EnrichLoanOffer(
      line: i + 1,
      text: _taskText(line),
      ledgerSurface: enrichPlainLine(line),
      equipment: equipment,
      person: person,
      borrower: borrower,
      due: due,
      channel: 'typed',
      isReturn: returning,
      equipmentSurface: equipmentText,
      equipmentCandidates: candidates,
      missingEquipment: items.length == 1 ? const [] : missing,
      studentNumber: studentNumber,
    );
    offers.add(
      equipment.isEmpty
          ? offer
          : EnrichLoanOffer(
              line: offer.line,
              text: offer.text,
              ledgerSurface: offer.ledgerSurface,
              equipment: offer.equipment,
              person: person,
              borrower: borrower,
              due: due,
              channel: 'typed',
              isReturn: returning,
              equipmentSurface: equipmentText,
              missingEquipment: offer.missingEquipment,
              studentNumber: studentNumber,
              openLoan: openLoanFor(offer, openLoansByEquipment(index)),
            ),
    );
  }
  return offers;
}

String typedLoanCommand(EnrichLoanOffer offer) {
  final equipment = offer.equipment.isEmpty
      ? (offer.equipmentSurface ?? '')
      : offer.equipment.map((e) => e.title).join(', ');
  if (offer.isReturn) return '/loan return $equipment';
  final borrower = offer.person?.title ?? offer.borrower ?? '';
  return '/loan out $equipment to $borrower${offer.due == null ? '' : ' due ${offer.due}'}';
}

/// [typedLoanCommand] in plain words, for the card that offers it.
String loanSummary(EnrichLoanOffer offer) {
  final equipment = offer.equipment.isEmpty
      ? (offer.equipmentSurface ?? '')
      : offer.equipment.map((e) => e.title).join(', ');
  if (offer.isReturn) return 'Return of $equipment';
  final borrower = offer.person?.title ?? offer.borrower ?? '';
  return [
    'Lend $equipment${borrower.isEmpty ? '' : ' to $borrower'}',
    if (offer.due != null) 'due ${offer.due}',
  ].join(', ');
}

String _taskText(String line) => line
    .replaceAllMapped(
      RegExp(r'#(?:tylog|anthorum)\.[\w-]+\([^)]*\)(\[([^\]]*)\])?'),
      (m) => m.group(2) ?? '',
    )
    .replaceFirst(RegExp(r'^\s*(?:\\-|-)\s+'), '');

List<EnrichLoanOffer> enrichLoanOffers(
  EnrichMentions mentions,
  String source,
  EnrichMemory memory,
  List<EnrichDecision> decisions, {
  DateTime? noteDate,
}) {
  final lines = source.split('\n');
  final code = enrichCodeLines(source);
  final offers = <EnrichLoanOffer>[];
  for (final hint in mentions.loans) {
    if (hint.line < 1 || hint.line > lines.length || code.contains(hint.line)) {
      continue;
    }
    final line = lines[hint.line - 1];
    if (startsWithHelperCall(line.trimLeft(), 'task') ||
        memory.isRejected(enrichPlainLine(line), enrichLoanEntity)) {
      continue;
    }
    final equipment = <NoteRef>[];
    NoteRef? person;
    void add(NoteRef note) {
      if (note.kind == 'equipment' && !equipment.any((e) => e.id == note.id)) {
        equipment.add(note);
      } else if (note.kind == 'person') {
        person ??= note;
      }
    }

    for (final match in RegExp(
      r'#(?:tylog|anthorum)\.ref-note\("((?:\\.|[^"\\])*)"\)',
    ).allMatches(line)) {
      final target = match
          .group(1)!
          .replaceAllMapped(RegExp(r'\\(.)'), (m) => m.group(1)!);
      for (final note in memory.entities.values) {
        if (note.id == target ||
            note.title == target ||
            note.aliases.contains(target)) {
          add(note);
        }
      }
    }
    for (final decision in decisions) {
      final target = decision.target;
      if (decision.mention.line == hint.line &&
          (decision.mention.type == 'equipment' ||
              decision.mention.type == 'person') &&
          target != null &&
          // A lone equipment candidate in review is the item the user means:
          // waiting for a tap per item hid the offer until every link was
          // accepted by hand.
          (decision.status == EnrichStatus.linked ||
              (decision.status == EnrichStatus.review &&
                  decision.mention.type == 'equipment' &&
                  decision.candidates.length == 1))) {
        if (target.kind == decision.mention.type) add(target);
      }
    }
    if (equipment.isNotEmpty) {
      offers.add(
        EnrichLoanOffer(
          line: hint.line,
          text: _taskText(line),
          ledgerSurface: enrichPlainLine(line),
          equipment: equipment,
          person: person,
          borrower: hint.borrower,
          purpose: hint.purpose,
          topic: hint.topic,
          due: noteDate == null
              ? null
              : parseLoanDue(enrichPlainLine(line), noteDate),
        ),
      );
    }
  }
  return offers;
}

/// Applies a return and consumes its command when both are in the same note.
String returnTypedLoan(
  String source,
  EnrichLoanOffer offer,
  TaskRef task,
  DateTime now,
) {
  final lines = source.split('\n');
  if (!offer.isReturn ||
      !isOpenLoan(task) ||
      !offer.equipment.any((e) => loanEquipmentIds(task).contains(e.id)) ||
      offer.line < 1 ||
      offer.line > lines.length ||
      _taskText(lines[offer.line - 1]) != offer.text) {
    return source;
  }
  lines.removeAt(offer.line - 1);
  return applyTaskStatus(lines.join('\n'), task.id, 'done', now);
}

String loanTaskId(String noteId, EnrichLoanOffer offer) =>
    'loan-${sha256.convert(utf8.encode('$noteId|${offer.equipment.map((e) => e.id).join(',')}|${offer.text}')).toString().substring(0, 8)}';

String trackAsLoan(
  String source,
  EnrichLoanOffer offer,
  String id,
  DateTime now,
) {
  final lines = source.split('\n');
  if (offer.line < 1 ||
      offer.line > lines.length ||
      enrichCodeLines(source).contains(offer.line) ||
      hasHelperCall(lines[offer.line - 1], 'task') ||
      _taskText(lines[offer.line - 1]) != offer.text ||
      RegExp(
        r'\bid\s*:\s*' + RegExp.escape(typstString(id)) + r'(?=\s*[,\)])',
      ).hasMatch(source) ||
      locateTypstCalls(
        source,
        names: const {'tylog.task'},
      ).any((call) => taskField(call.source, 'id') == id)) {
    return source;
  }
  final properties = <String>[
    '"loan": true',
    if (offer.channel == 'typed') '"channel": "typed"',
    if (offer.purpose != null) '"purpose": ${typstString(offer.purpose!)}',
    '"equipment": (${offer.equipment.map((e) => typstString(e.id)).join(', ')},)',
    if (offer.borrower != null) '"borrower": ${typstString(offer.borrower!)}',
    if (offer.studentNumber != null)
      '"student_number": ${typstString(offer.studentNumber!)}',
    if (offer.topic != null) '"topic": ${typstString(offer.topic!)}',
  ];
  lines[offer.line - 1] =
      '#$helperName.task(\n'
      '  id: ${typstString(id)},\n'
      '  text: ${typstString(_taskText(lines[offer.line - 1]))},\n'
      '${offer.person == null ? '' : '  assignees: (${typstString(offer.person!.id)},),\n'}'
      '${offer.due == null ? '' : '  due: ${typstString(offer.due!)},\n'}'
      '  properties: (${properties.join(', ')}),\n'
      ')';
  final updated = replaceTaskStatus(lines.join('\n'), id, 'doing');
  // UTC with a Z, like every other clock stamp (applyTaskStatus callers pass
  // UTC). Readers parse with DateTime.tryParse, so older loans written with a
  // naive stamp are read as device-local time; new ones are unambiguous.
  return startTaskClock(updated, id, now.toUtc().toIso8601String());
}

/// Moves the line numbers a sidecar holds past [after] by [delta]. A tracked
/// loan turns one line into several, so without this the sidecar's later
/// offers point at the wrong lines (and, with its hash refreshed, are never
/// re-extracted).
Map<String, Object?> shiftEnrichLines(
  Map<String, Object?> json,
  int after,
  int delta,
) {
  if (delta == 0) return json;
  return {
    for (final entry in json.entries)
      entry.key:
          const {'mentions', 'markers', 'loans'}.contains(entry.key) &&
              entry.value is List
          ? [
              for (final item in entry.value as List)
                item is Map &&
                        item['line'] is int &&
                        (item['line'] as int) > after
                    ? {...item, 'line': (item['line'] as int) + delta}
                    : item,
            ]
          : entry.value,
  };
}

/// Consumes the converted line, including any unresolved new-person proposal.
Map<String, Object?> consumeEnrichLine(
  Map<String, Object?> json,
  int line,
  int delta,
) {
  final remaining = {
    for (final entry in json.entries)
      entry.key:
          const {'mentions', 'markers', 'loans'}.contains(entry.key) &&
              entry.value is List
          ? [
              for (final item in entry.value as List)
                if (item is! Map || item['line'] != line) item,
            ]
          : entry.value,
  };
  return shiftEnrichLines(remaining, line, delta);
}

/// Equipment ids of a loan task. The scanner keeps nested property values as
/// their Typst source (`("TL-0003",)`), so read both that and a real list.
List<String> loanEquipmentIds(TaskRef task) {
  final value = task.properties['equipment'];
  if (value is List) return [for (final id in value) '$id'];
  if (value is! String) return const [];
  return [
    for (final m in RegExp(r'"((?:\\.|[^"\\])*)"').allMatches(value)) m[1]!,
  ];
}

/// Builds stable, export-ready rows for every loan task in [index].
List<Map<String, Object?>> loanRows(VaultIndex index) {
  DateTime? stamp(String? value) {
    final parsed = value == null ? null : DateTime.tryParse(value);
    return parsed?.toUtc();
  }

  final tasks =
      index.tasks.where((task) => task.properties['loan'] == true).toList()
        ..sort((a, b) {
          final byPath = a.notePath.compareTo(b.notePath);
          return byPath != 0 ? byPath : a.id.compareTo(b.id);
        });
  return [
    for (final task in tasks)
      {
        'id': task.id,
        'path': task.notePath,
        'status': task.status,
        'equipment': loanEquipmentIds(task),
        'borrower': task.properties['borrower'] is String
            ? task.properties['borrower']
            : null,
        'student_number': task.properties['student_number'] is String
            ? task.properties['student_number']
            : null,
        'assignees': task.assignees,
        'purpose': task.properties['purpose'] is String
            ? task.properties['purpose']
            : null,
        'due': task.due,
        'start': task.clocked.isEmpty
            ? null
            : stamp(task.clocked.first.start)?.toIso8601String(),
        'end': isOpenLoan(task) || task.clocked.isEmpty
            ? null
            : stamp(task.clocked.last.end)?.toIso8601String(),
        'open': isOpenLoan(task),
        'channel': task.properties['channel'] is String
            ? task.properties['channel']
            : 'llm',
      },
  ];
}

/// Whether [task] is a loan written by [trackAsLoan] that is not returned yet.
bool isOpenLoan(TaskRef task) =>
    task.properties['loan'] == true &&
    task.status != 'done' &&
    task.status != 'cancelled';

int _loanOrder(TaskRef a, TaskRef b) {
  final aStart = a.clocked.isEmpty
      ? null
      : DateTime.tryParse(a.clocked.first.start);
  final bStart = b.clocked.isEmpty
      ? null
      : DateTime.tryParse(b.clocked.first.start);
  final byStart = aStart == null
      ? (bStart == null ? 0 : 1)
      : (bStart == null ? -1 : bStart.compareTo(aStart));
  if (byStart != 0) return byStart;
  final byPath = b.notePath.compareTo(a.notePath);
  return byPath != 0 ? byPath : b.id.compareTo(a.id);
}

List<TaskRef> openLoanTasks(VaultIndex index) =>
    index.tasks.where(isOpenLoan).toList()..sort(_loanOrder);

Map<String, List<TaskRef>> openLoansByEquipment(VaultIndex index) {
  final grouped = <String, List<TaskRef>>{};
  for (final task in openLoanTasks(index)) {
    for (final id in loanEquipmentIds(task).toSet()) {
      (grouped[id] ??= []).add(task);
    }
  }
  return grouped;
}

TaskRef? openLoanFor(
  EnrichLoanOffer offer,
  Map<String, List<TaskRef>> byEquipment,
) {
  TaskRef? oldest;
  DateTime? oldestStart;
  for (final equipment in offer.equipment) {
    for (final task in byEquipment[equipment.id] ?? const <TaskRef>[]) {
      final start = task.clocked.isEmpty
          ? null
          : DateTime.tryParse(task.clocked.first.start);
      if (oldest == null ||
          (start != null &&
              (oldestStart == null || start.isBefore(oldestStart)))) {
        oldest = task;
        oldestStart = start;
      }
    }
  }
  return oldest;
}

String loanOutSinceText(TaskRef task) {
  final date = task.clocked.isEmpty
      ? 'unknown'
      : task.clocked.first.start.split('T').first;
  final borrower = task.properties['borrower'];
  final name = borrower is String && borrower.trim().isNotEmpty
      ? borrower
      : (task.assignees.isEmpty ? null : task.assignees.first);
  return 'Already out since $date${name == null || name.isEmpty ? '' : ' ($name)'}';
}

List<TaskRef> loanHistoryFor(VaultIndex index, String equipmentId) =>
    index.tasks
        .where(
          (task) =>
              task.properties['loan'] == true &&
              loanEquipmentIds(task).contains(equipmentId),
        )
        .toList()
      ..sort(_loanOrder);

class EquipmentUsage {
  const EquipmentUsage({
    required this.loans,
    required this.hoursOut,
    required this.hoursByPurpose,
    required this.borrowers,
    required this.lastReturned,
  });

  final int loans;
  final double hoursOut;
  final Map<String, double> hoursByPurpose;
  final Set<String> borrowers;
  final DateTime? lastReturned;
}

/// Summarizes recorded equipment loans, merging concurrent intervals per item.
Map<String, EquipmentUsage> equipmentUsage(
  VaultIndex index, {
  DateTime? from,
  DateTime? to,
}) {
  final endLimit = to ?? DateTime.now();
  final startLimit = from ?? DateTime.fromMillisecondsSinceEpoch(0);
  final intervals = <String, List<(DateTime, DateTime)>>{};
  final loanCounts = <String, int>{};
  final purposes = <String, Map<String, double>>{};
  final borrowers = <String, Set<String>>{};
  final returned = <String, DateTime>{};
  for (final task in index.tasks.where(
    (task) => task.properties['loan'] == true,
  )) {
    final ids = loanEquipmentIds(task).toSet();
    if (ids.isEmpty) continue;
    final taskIntervals = <(DateTime, DateTime)>[];
    DateTime? taskReturned;
    for (final clock in task.clocked) {
      final start = DateTime.tryParse(clock.start);
      final end = clock.end == null ? endLimit : DateTime.tryParse(clock.end!);
      if (start == null || end == null) continue;
      final clippedStart = start.isBefore(startLimit) ? startLimit : start;
      final clippedEnd = end.isAfter(endLimit) ? endLimit : end;
      if (clippedEnd.isAfter(clippedStart)) {
        taskIntervals.add((clippedStart, clippedEnd));
      }
      if (clock.end != null && !isOpenLoan(task)) {
        final actualEnd = DateTime.tryParse(clock.end!);
        if (actualEnd != null &&
            (taskReturned == null || actualEnd.isAfter(taskReturned))) {
          taskReturned = actualEnd;
        }
      }
    }
    if ((from != null || to != null) && taskIntervals.isEmpty) {
      continue;
    }
    for (final id in ids) {
      loanCounts.update(id, (count) => count + 1, ifAbsent: () => 1);
      final purpose = task.properties['purpose'];
      final key = purpose == null || '$purpose'.trim().isEmpty
          ? 'unspecified'
          : '$purpose';
      final hours = taskIntervals.fold<double>(
        0,
        (sum, interval) =>
            sum + interval.$2.difference(interval.$1).inSeconds / 3600,
      );
      purposes
          .putIfAbsent(id, () => {})
          .update(key, (value) => value + hours, ifAbsent: () => hours);
      intervals.putIfAbsent(id, () => []).addAll(taskIntervals);
      final names = borrowers.putIfAbsent(id, () => {});
      final borrower = task.properties['borrower'];
      if (borrower is String && borrower.trim().isNotEmpty) {
        names.add(borrower.trim());
      }
      names.addAll(task.assignees.where((name) => name.trim().isNotEmpty));
      if (taskReturned != null &&
          (returned[id] == null || taskReturned.isAfter(returned[id]!))) {
        returned[id] = taskReturned;
      }
    }
  }
  return {
    for (final id in loanCounts.keys)
      id: EquipmentUsage(
        loans: loanCounts[id]!,
        hoursOut: _mergedLoanHours(intervals[id]!),
        hoursByPurpose: Map.unmodifiable(purposes[id]!),
        borrowers: Set.unmodifiable(borrowers[id]!),
        lastReturned: returned[id],
      ),
  };
}

double _mergedLoanHours(List<(DateTime, DateTime)> intervals) {
  intervals.sort((a, b) => a.$1.compareTo(b.$1));
  if (intervals.isEmpty) return 0;
  var start = intervals.first.$1;
  var end = intervals.first.$2;
  var seconds = 0;
  for (final interval in intervals.skip(1)) {
    if (!interval.$1.isAfter(end)) {
      if (interval.$2.isAfter(end)) end = interval.$2;
    } else {
      seconds += end.difference(start).inSeconds;
      start = interval.$1;
      end = interval.$2;
    }
  }
  seconds += end.difference(start).inSeconds;
  return seconds / 3600;
}

Duration? loanOutFor(TaskRef task, DateTime now) {
  if (task.clocked.isEmpty) return null;
  final start = DateTime.tryParse(task.clocked.first.start);
  final endStamp = task.clocked.last.end;
  final end = endStamp == null ? now : DateTime.tryParse(endStamp);
  if (start == null || end == null) return null;
  return end.difference(start);
}

/// The most recently started work timer; loan intervals run independently.
TaskRef? runningWorkTask(Iterable<TaskRef> tasks) {
  TaskRef? latest;
  for (final task in tasks) {
    if (task.properties['loan'] == true || task.runningClock == null) continue;
    final start = DateTime.tryParse(task.runningClock!.start) ?? DateTime(0);
    final previous =
        DateTime.tryParse(latest?.runningClock?.start ?? '') ?? DateTime(0);
    if (latest == null || !start.isBefore(previous)) latest = task;
  }
  return latest;
}
