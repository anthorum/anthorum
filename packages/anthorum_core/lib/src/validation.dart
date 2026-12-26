import 'graph_claims.dart' show Claim, readVaultClaims;
import 'models.dart';
import 'ontology.dart' show loadOntology;
import 'scanner.dart';
import 'storage.dart';

class PkmsValidationReport {
  const PkmsValidationReport({required this.problems});

  final List<PkmsProblem> problems;

  int count(String code) =>
      problems.where((problem) => problem.code == code).length;

  String summary() =>
      'validation errors=${problems.where((p) => p.severity == PkmsSeverity.error).length} '
      'warnings=${problems.where((p) => p.severity == PkmsSeverity.warning).length}';
}

Future<PkmsValidationReport> validatePkmsStorage(
  VaultStorage storage,
  VaultIndex index, {
  List<VaultStorageEntry>? entries,
  bool Function()? isCancelled,
}) async {
  final problems = <PkmsProblem>[...index.problems];
  if (await storage.exists('_system/tylog.typ') &&
      classifyAnthorumHelper(await storage.readText('_system/tylog.typ')) ==
          AnthorumHelperKind.custom) {
    problems.add(
      const PkmsProblem(
        code: 'custom-typst-helper',
        severity: PkmsSeverity.warning,
        subject: '_system/tylog.typ',
        message: 'Custom Typst helper compatibility cannot be verified.',
        fix:
            'Keep the custom helper compatible with note, ref-note, tag, task, date-ref, and attachment.',
      ),
    );
  }
  if (await storage.exists('_system/theme.typ') &&
      !(await storage.readText(
        '_system/theme.typ',
      )).contains(RegExp(r'// tylog-theme-version: [123](?:\s|$)'))) {
    problems.add(
      const PkmsProblem(
        code: 'custom-typst-theme',
        severity: PkmsSeverity.warning,
        subject: '_system/theme.typ',
        message: 'Custom Typst theme compatibility cannot be verified.',
        fix: 'Keep the custom theme compatible with tylog.document.',
      ),
    );
  }

  // The shared vocabulary in models.dart plus every class the vault's
  // ontology defines (core `paper`, domain packs' `room`/`lab`), and the kinds
  // the app itself gives Typst project files and audio notes.
  final knownKinds = {
    ...standardNoteKinds,
    ...(await loadOntology(storage)).ontology.classes.keys,
    'chapter',
    'typst-file',
    'audio',
    // The page that keeps the highlights and comments of another page.
    'review',
    'scan',
    'collection',
    // A page with a book's highlights (highlights_import.dart).
    'book',
  };
  const priorities = {'low', 'normal', 'high', 'urgent'};

  // One recursive listing answers every attachment-existence check; a
  // per-attachment exists() was thousands of serial SAF binder calls on a
  // web-clip vault (tens of minutes with the UI stuck on "building search…").
  final listing = entries ?? await storage.list(recursive: true);
  final presentPaths = {
    for (final entity in listing)
      if (!entity.isDirectory) entity.path,
  };

  for (final note in index.notes) {
    if (isCancelled?.call() ?? false) throw const IndexBuildCancelled();
    if (note.id.trim().isEmpty) {
      problems.add(
        PkmsProblem(
          code: 'invalid-note-id',
          severity: PkmsSeverity.error,
          subject: note.path,
          message: 'Page ID must be a non-empty stable string.',
        ),
      );
    }
    if (!knownKinds.contains(note.kind)) {
      problems.add(
        PkmsProblem(
          code: 'extension-note-kind',
          severity: PkmsSeverity.warning,
          subject: note.path,
          message: 'Unknown page kind is preserved: ${note.kind}',
        ),
      );
    }
    if (note.metadataSource != 'typst-query') {
      problems.add(
        PkmsProblem(
          code: 'unverified-note-metadata',
          severity: PkmsSeverity.info,
          subject: note.path,
          message: 'Typst metadata was read by the safe fallback scanner.',
          fix: 'Fix Typst compilation errors to restore query verification.',
        ),
      );
    }
    for (final attachment in note.attachments) {
      if (!isSafeVaultPath(attachment.path)) {
        problems.add(
          PkmsProblem(
            code: 'unsafe-attachment-path',
            severity: PkmsSeverity.error,
            subject: note.path,
            message: 'Attachment path must stay inside the vault.',
            fix: 'Choose a path under assets/.',
          ),
        );
      } else if (!presentPaths.contains(attachment.path)) {
        problems.add(
          PkmsProblem(
            code: 'missing-attachment',
            severity: PkmsSeverity.error,
            subject: note.path,
            message: 'Missing attachment: ${attachment.path}',
            fix: 'Restore the file or remove the attachment call.',
          ),
        );
      }
    }
  }

  for (final task in index.tasks) {
    if (isCancelled?.call() ?? false) throw const IndexBuildCancelled();
    for (final field in {
      'due': task.due,
      'scheduled': task.scheduled,
      'remind': task.remind,
    }.entries) {
      if (field.value != null && !_validTaskDate(field.value!)) {
        problems.add(
          PkmsProblem(
            code: 'invalid-task-date',
            severity: PkmsSeverity.error,
            subject: task.id,
            message: 'Invalid ${field.key} date: ${field.value}',
          ),
        );
      }
    }
    if (task.id.trim().isEmpty) {
      problems.add(
        PkmsProblem(
          code: 'invalid-task-id',
          severity: PkmsSeverity.error,
          subject: task.notePath,
          message: 'Task ID must be a non-empty stable string.',
        ),
      );
    }
    if (task.text.trim().isEmpty) {
      problems.add(
        PkmsProblem(
          code: 'invalid-task-text',
          severity: PkmsSeverity.warning,
          subject: task.id.isEmpty ? task.notePath : task.id,
          message: 'This task has no text.',
          fix: 'Write what to do, or delete the line.',
        ),
      );
    }
    if (!taskStatuses.contains(task.status)) {
      problems.add(
        PkmsProblem(
          code: 'invalid-task-status',
          severity: PkmsSeverity.error,
          subject: task.id,
          message: 'Unknown task status: ${task.status}',
        ),
      );
    }
    if (!priorities.contains(task.priority)) {
      problems.add(
        PkmsProblem(
          code: 'invalid-task-priority',
          severity: PkmsSeverity.error,
          subject: task.id,
          message: 'Unknown task priority: ${task.priority}',
        ),
      );
    }
  }

  for (final entity in listing) {
    if (isCancelled?.call() ?? false) throw const IndexBuildCancelled();
    if (entity.isDirectory || !entity.path.contains('.remote-conflict-')) {
      continue;
    }
    final subject = entity.path;
    problems.add(
      PkmsProblem(
        code: 'sync-conflict',
        severity: PkmsSeverity.error,
        subject: subject,
        message: 'A synced file has a conflict copy.',
        fix: 'Tap to compare and merge the versions.',
      ),
    );
  }

  _duplicates(
    index.notes.map((note) => MapEntry(note.id, note.path)),
    'duplicate-note-id',
    problems,
  );
  _duplicates(
    [
      for (final note in index.notes)
        for (final alias in note.aliases) MapEntry(alias, note.path),
    ],
    'duplicate-alias',
    problems,
  );
  problems.addAll(
    unsureClaimProblems(await readVaultClaims(storage), index: index),
  );
  problems.sort((a, b) {
    final severity = b.severity.index.compareTo(a.severity.index);
    return severity != 0 ? severity : a.subject.compareTo(b.subject);
  });
  return PkmsValidationReport(problems: problems);
}

final _taskDatePattern = RegExp(
  r'^(\d{4})-(\d{2})-(\d{2})(?:T(?:[01]\d|2[0-3]):[0-5]\d(?::[0-5]\d(?:\.\d+)?)?(?:Z|[+-](?:[01]\d|2[0-3]):[0-5]\d)?)?$',
);

bool _validTaskDate(String value) {
  final match = _taskDatePattern.firstMatch(value);
  if (match == null) return false;
  final year = int.parse(match[1]!);
  final month = int.parse(match[2]!);
  final day = int.parse(match[3]!);
  final date = DateTime.utc(year, month, day);
  return date.year == year && date.month == month && date.day == day;
}

bool isSafeVaultPath(String path) {
  try {
    validateVaultPath(path);
    return true;
  } on ArgumentError {
    return false;
  }
}

void _duplicates(
  Iterable<MapEntry<String, String>> values,
  String code,
  List<PkmsProblem> problems,
) {
  final owners = <String, Set<String>>{};
  for (final entry in values) {
    if (entry.key.isNotEmpty) {
      owners.putIfAbsent(entry.key, () => {}).add(entry.value);
    }
  }
  for (final entry in owners.entries.where((entry) => entry.value.length > 1)) {
    final targets = entry.value.toList()..sort();
    problems.add(
      PkmsProblem(
        code: code,
        severity: PkmsSeverity.error,
        subject: entry.key,
        message: '${entry.key} is owned by ${targets.join(', ')}',
        fix: 'Keep one canonical owner and rename or merge the others.',
        targets: targets,
      ),
    );
  }
}

/// Machine claims waiting for a person (graph format GF.6): `held` claims,
/// and `ambiguous` ones a model or agent made (its `maybe` names the
/// choices). A note's own ambiguous or missing links are `ambiguous-link` and
/// `broken-link`; a parser's ambiguous code calls are left out, nothing in
/// the app can settle them.
List<PkmsProblem> unsureClaimProblems(
  List<({String file, Claim claim})> claims, {
  VaultIndex? index,
}) {
  // The note a claim comes from, by path, so the row opens it.
  final pathOf = {
    for (final note in index?.notes ?? const <NoteRef>[])
      if (note.id.isNotEmpty) note.id: note.path,
  };
  return [
    for (final (:file, :claim) in claims)
      if (claim.sure == 'held' ||
          (claim.sure == 'ambiguous' && !claim.by.startsWith('parser:')))
        PkmsProblem(
          code: 'unsure-claim',
          severity: PkmsSeverity.info,
          subject: pathOf[claim.src.id] ?? claim.src.id,
          message: '${claim.s} ${claim.r} ${claim.o}',
          fix: [
            claim.sure == 'held'
                ? 'Held'
                : 'Could be ${claim.maybe?.join(', ') ?? '?'}',
            claim.by,
            ?claim.why,
            if (claim.src.quote case final quote?) '“$quote”',
            if (claim.src.line case final line?) 'line $line',
          ].join(' · '),
          detail: file,
        ),
  ];
}
