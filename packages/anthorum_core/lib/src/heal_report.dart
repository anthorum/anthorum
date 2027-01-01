// Feature: healing

// One look of the repair engine at the whole vault: `anthorum vault-health`,
// MCP `health_report`, and once a day in `anthorum heal --apply` and in the
// app on a computer.

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../anthorum_core.dart';
import 'typst_run.dart';

/// Which page Typst compiles next, and when the pages were last looked at.
const _cursorPath = '$healDir/typst-cursor.json';

/// Whether the page checks are due in a run that comes every few minutes:
/// once a day, because they read every page and compile some.
Future<bool> pageChecksDue(Directory root, {required DateTime now}) async {
  final ran = (await _readCursor(root))['ranAt'];
  final at = ran is String ? DateTime.tryParse(ran) : null;
  return at == null || now.difference(at) >= const Duration(hours: 20);
}

/// The page checks of an app that stays open, where `heal --apply` stands back:
/// when they are due, [checkVaultPages] for about [budget] of compiling, off the
/// caller's isolate. A round that did not fit goes on in the next call. Null
/// when not due.
Future<({bool typst, int cards})?> checkDuePages(
  String root, {
  required DateTime now,
  Duration budget = const Duration(seconds: 5),
}) => Isolate.run(() async {
  final folder = Directory(root);
  if (!await pageChecksDue(folder, now: now)) return null;
  final looked = await checkVaultPages(
    folder,
    index: await _indexOrNull(LocalVaultStorage(folder)),
    now: now,
    budget: budget,
    executable: _installedTypst(),
  );
  return (
    typst: looked.typstCompile['available'] != false,
    cards: looked.cards,
  );
});

/// An app started from the desktop may not have the shell's PATH.
String _installedTypst() {
  for (final path in [
    '/opt/homebrew/bin/typst',
    '/usr/local/bin/typst',
    '${Platform.environment['HOME']}/.cargo/bin/typst',
  ]) {
    if (File(path).existsSync()) return path;
  }
  return 'typst';
}

/// What the repair engine finds in the vault now, for a person or an agent to
/// read. It repairs nothing itself. With [checkPages] it reads every page
/// ([checkVaultPages]); without it the cards of the last look are listed.
/// [view] is the vault as the caller may see it, when that is not all of it.
Future<Map<String, Object?>> healReport(
  Directory root, {
  bool checkPages = true,
  Duration? budget,
  VaultStorage? view,
}) async {
  final storage = view ?? LocalVaultStorage(root);
  if ((await inspectVaultStorage(storage)).kind !=
      VaultStorageKind.validVault) {
    throw StateError('Anthorum vault marker is missing or invalid');
  }
  final now = DateTime.now();
  final index = await _indexOrNull(storage);
  final looked = checkPages
      ? await checkVaultPages(root, index: index, now: now, budget: budget)
      : null;
  final ledger = await loadHealLedger(storage, now: now);
  final checks = healChecks(
    ledger,
    await loadDecisions(storage, includeEnrichment: false),
  );
  String? refused;
  var records = <HealRecord>[];
  if (index == null) {
    refused = 'no index: run anthorum index first';
  } else {
    try {
      records = await askForOutsideText(
        storage,
        await detectHeal(
          index,
          storage.readText,
          ledger,
          now: now,
          device: healHost(),
          redirects: await loadRedirects(storage),
        ),
      );
    } on HealRefused catch (error) {
      refused = error.reason;
    }
  }
  records =
      [
            ...records,
            ...await openPageCards(
              storage,
              ledger,
              now: now,
              device: healHost(),
              limit: ledger.latest.length + 1,
            ),
          ]
          .where((r) => r.tier == 1 || !(checks[r.detector]?.stopped ?? false))
          .toList();
  final texts = <String, String>{};
  Future<int?> lineOf(HealRecord record) async {
    if (record.edits.isEmpty) return record.evidence['line'] as int?;
    final edit = record.edits.first;
    if (!await storage.exists(edit.path)) return null;
    final text = texts[edit.path] ??= await storage.readText(edit.path);
    return edit.start > text.length
        ? null
        : '\n'.allMatches(text.substring(0, edit.start)).length + 1;
  }

  final issues =
      [
        for (final record in records)
          {
            'path': record.subject,
            'code': record.detector,
            'automatic': record.tier == 1,
            'line': ?await lineOf(record),
            'message': ?record.evidence['message'],
            if (record.edits.isNotEmpty) ...{
              'original': record.edits.first.before,
              'fix': record.edits.first.after,
              'places': record.edits.length,
            },
          },
      ]..sort((a, b) {
        final byName = '${a['path']}/${a['code']}'.compareTo(
          '${b['path']}/${b['code']}',
        );
        return byName != 0
            ? byName
            : ((a['line'] as int?) ?? 0).compareTo((b['line'] as int?) ?? 0);
      });
  return {
    'date': now.toIso8601String().substring(0, 10),
    'scanned': looked?.scanned ?? index?.notesByPath.length ?? 0,
    'typstCompile': ?looked?.typstCompile,
    'lastRepairRun': ?await healRunLine(storage, now: now),
    // Links and formatting were not looked at, and why.
    'refused': ?refused,
    'automatic': records.where((r) => r.tier == 1).length,
    'cards': records.where((r) => r.tier == 2).length,
    'issues': issues,
  };
}

Future<VaultIndex?> _indexOrNull(VaultStorage storage) async {
  try {
    return await loadVaultIndex(storage);
  } on Object {
    return null;
  }
}

/// Reads every page for what only a person can mend and brings the repair
/// cards up to date ([recordPageCards]); no page changes. [index] finds pages
/// that share an id. With [budget], compiling stops after that time; the next
/// run goes on.
Future<({int scanned, Map<String, Object> typstCompile, int cards})>
checkVaultPages(
  Directory root, {
  required VaultIndex? index,
  required DateTime now,
  Duration? budget,
  String executable = 'typst',
}) async {
  final storage = LocalVaultStorage(root);
  final cards = <HealRecord>[];
  final noteFiles = <String, File>{};
  final unreadable = <String>[];
  await for (final (:path, :source) in readNoteFiles(
    root,
    unreadable: unreadable,
  )) {
    noteFiles[path] = File('${root.path}/$path');
    void add(String check, {String target = '', int? line, String? message}) =>
        cards.add(
          pageCard(
            check: check,
            path: path,
            source: source,
            now: now,
            device: healHost(),
            target: target,
            line: line,
            message: message,
          ),
        );
    if (!RegExp(
          r'#show\s*:\s*(?:tylog|anthorum)\.note\.with\s*\(',
        ).hasMatch(source) &&
        !RegExp(
          r'^#metadata\(.*\)\s*<tylog-note>',
          multiLine: true,
        ).hasMatch(source)) {
      add('missing-note-header');
    }
    final lines = source.split('\n');
    if (lines.any(_isAutoEntitiesMarkerLine)) add('auto-entities');
    // Never the text itself: only where, and how many.
    final secrets = [
      for (final (i, line) in lines.indexed)
        if (_plaintextCredential.hasMatch(line)) i + 1,
    ];
    if (secrets.isNotEmpty) {
      add(
        'plaintext-secret',
        target: '${secrets.length}',
        line: secrets.first,
        message: secrets.length == 1 ? null : 'Lines ${secrets.join(', ')}',
      );
    }
    if (repairMergeResidue(source, path: path) != null) add('merge-residue');
    if (path.startsWith('daily/')) {
      // What has a fix is a repair or a card already (`heal_format.dart`).
      for (final finding in cachedFormatFindings(
        path,
        source,
        path.split('/').last.replaceFirst(RegExp(r'\.typ$'), ''),
      )) {
        if (finding.fix != null) continue;
        add(
          finding.code,
          target: finding.original,
          line: finding.line,
          message: finding.message,
        );
      }
    }
  }
  for (final path in unreadable) {
    noteFiles[path] = File('${root.path}/$path');
    cards.add(
      pageCard(
        check: 'unreadable',
        path: path,
        source: null,
        now: now,
        device: healHost(),
      ),
    );
  }
  // Notes that share an id (GF.3c), from the saved index: the indexer gives
  // a copy its own id, so what is left here it could not rewrite.
  for (final MapEntry(key: id, value: paths) in sharedNoteIds(
    index?.notes ?? const [],
  ).entries) {
    for (final path in paths) {
      if (!noteFiles.containsKey(path)) continue;
      String? source;
      try {
        source = await storage.readText(path);
      } on Object {
        continue; // Its "unreadable" card says it.
      }
      cards.add(
        pageCard(
          check: 'duplicate-note-id',
          path: path,
          source: source,
          now: now,
          device: healHost(),
          target: id,
          message:
              'Shares the id $id with ${paths.where((p) => p != path).join(', ')}',
        ),
      );
    }
  }
  final compiled = await _checkTypstBatch(
    root,
    noteFiles,
    now,
    budget: budget,
    executable: executable,
  );
  for (final MapEntry(key: path, value: error) in compiled.failed.entries) {
    String? source;
    try {
      source = await storage.readText(path);
    } on Object {
      continue;
    }
    cards.add(
      pageCard(
        check: 'typst-compile-error',
        path: path,
        source: source,
        now: now,
        device: healHost(),
        target: error?.message ?? '',
        line: error?.line,
        message: error?.message,
      ),
    );
  }
  await recordPageCards(
    storage,
    healHost(),
    cards,
    now: now,
    lookedAt: (open) =>
        !noteFiles.containsKey(open.subject) ||
        switch (open.detector) {
          'typst-compile-error' => compiled.passed.contains(open.subject),
          'duplicate-note-id' => index != null,
          _ => true,
        },
  );
  return (
    scanned: noteFiles.length,
    typstCompile: compiled.summary,
    cards: cards.length,
  );
}

final _plaintextCredential = RegExp(
  // Not \b: it knows Latin letters only.
  r'(?<![\p{L}\p{N}_])(?:pswrd|password|passwd|пароль|backup\s+code|2fa\s+code)\s*::?\s*\S',
  caseSensitive: false,
  unicode: true,
);

bool _isAutoEntitiesMarkerLine(String line) {
  final content = line.trimLeft();
  if (RegExp(r'^(?:[-+*]|\d+[.)])\s+').hasMatch(content)) return false;
  return content.startsWith('// tylog:auto-entities');
}

const _typstBatchSize = 20;

/// Pages changed since the last run are compiled every run, up to this many,
/// so a page that just broke is reported the same day; the rotating batch
/// still walks the whole vault slowly.
const _typstRecentLimit = 200;

typedef _Compiled = ({
  Map<String, Object> summary,
  Set<String> passed,
  Map<String, ({int line, String message})?> failed,
});

Future<Map<Object?, Object?>> _readCursor(Directory root) async {
  try {
    final saved = jsonDecode(
      await File('${root.path}/$_cursorPath').readAsString(),
    );
    return saved is Map ? saved : const {};
  } on FileSystemException {
    return const {}; // The first run starts at the beginning.
  } on FormatException {
    return const {}; // A damaged cursor is disposable.
  }
}

Future<_Compiled> _checkTypstBatch(
  Directory root,
  Map<String, File> noteFiles,
  DateTime now, {
  Duration? budget,
  required String executable,
}) async {
  final passed = <String>{};
  final failed = <String, ({int line, String message})?>{};
  _Compiled result(Map<String, Object> summary) =>
      (summary: summary, passed: passed, failed: failed);

  final paths = noteFiles.keys.toList()..sort();
  if (paths.isEmpty) {
    return result(const {'checked': 0, 'batchSize': _typstBatchSize});
  }
  final startedAt = DateTime.now();
  final saved = await _readCursor(root);
  final lastPath = saved['lastPath'] as String?;
  final lastRun = DateTime.tryParse('${saved['checkedAt']}');
  // The pages done in this round, each with its time then: one that was changed
  // again is due again.
  var recentDone = <String, int>{
    if (saved['recentDone'] case final Map<Object?, Object?> done)
      for (final MapEntry(:key, :value) in done.entries)
        if (key is String && value is int) key: value,
  };
  final times = <String, int>{};
  Future<void> remember(String? next, DateTime? since, {bool whole = true}) =>
      writeFileAtomic(
        File('${root.path}/$_cursorPath'),
        utf8.encode(
          jsonEncode({
            'lastPath': ?next,
            'checkedAt': ?since?.toIso8601String(),
            if (recentDone.isNotEmpty) 'recentDone': recentDone,
            // A part of the round leaves the whole one due.
            'ranAt': ?whole ? now.toIso8601String() : saved['ranAt'],
          }),
        ),
      );
  var start = lastPath == null
      ? 0
      : paths.indexWhere((path) => path.compareTo(lastPath) > 0);
  if (start < 0) start = 0;
  final batch = paths.skip(start).take(_typstBatchSize).toList();
  final recent = <String>[];
  if (lastRun != null) {
    final changed = <(String, DateTime)>[];
    for (final path in paths) {
      try {
        final modified = await noteFiles[path]!.lastModified();
        times[path] = modified.microsecondsSinceEpoch;
        if (modified.isAfter(lastRun)) changed.add((path, modified));
      } on FileSystemException {
        // Gone since the listing.
      }
    }
    changed.sort((a, b) => b.$2.compareTo(a.$2));
    recent.addAll(
      changed
          .take(_typstRecentLimit)
          .map((e) => e.$1)
          .where((path) => recentDone[path] != times[path]),
    );
  }
  final todo = [
    ...recent,
    for (final path in batch)
      if (!recent.contains(path)) path,
  ];
  final output = await Directory.systemTemp.createTemp('anthorum-heal-typst-');
  var checked = 0, unfinished = 0;
  try {
    for (var i = 0; i < todo.length; i++) {
      // One page at least, or a slow vault would never get on.
      if (i > 0 &&
          budget != null &&
          DateTime.now().difference(startedAt) > budget) {
        unfinished = todo.length - i;
        break;
      }
      final path = todo[i];
      try {
        final run = await runTypst(
          [
            'compile',
            '--root',
            root.path,
            '--diagnostic-format',
            'short',
            noteFiles[path]!.path,
            '${output.path}/$i.pdf',
          ],
          executable: executable,
          workingDirectory: root.path,
        );
        if (batch.contains(path)) checked++;
        if (run.exitCode == 0) {
          passed.add(path);
        } else {
          failed[path] =
              firstTypstError(run.stderr as String) ??
              firstTypstError(run.stdout as String);
        }
      } on ProcessException {
        await remember(lastPath, lastRun, whole: false);
        return result({
          'checked': checked,
          'batchSize': _typstBatchSize,
          'available': false,
        });
      }
    }
  } finally {
    await output.delete(recursive: true);
  }
  // Stopped early: the next run goes on where this one stopped.
  final seen = todo.length - unfinished;
  final next = unfinished == 0
      ? batch.last
      : seen > recent.length
      ? todo[seen - 1]
      : lastPath;
  if (seen < recent.length) {
    for (final path in recent.take(seen)) {
      recentDone[path] = times[path]!;
    }
  } else {
    recentDone = {};
  }
  final since = seen < recent.length ? lastRun : startedAt;
  await remember(next, since, whole: unfinished == 0);
  return result({
    'checked': checked,
    'recent': recent.length,
    if (unfinished > 0) 'unfinished': unfinished,
    'batchSize': _typstBatchSize,
    'available': true,
  });
}
