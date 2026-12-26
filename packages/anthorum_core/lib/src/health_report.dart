// The vault's health report: `anthorum vault-health` and MCP `health_report`.

import 'dart:convert';
import 'dart:io';

import '../anthorum_core.dart';
import 'typst_run.dart';

/// Checks every note and writes `_system/health/<day>.json`; returns its text.
/// With [budget], compiling pages stops after that time; the next run goes on.
Future<String> generateHealthReport(Directory root, {Duration? budget}) async {
  if ((await inspectVaultStorage(LocalVaultStorage(root))).kind !=
      VaultStorageKind.validVault) {
    throw StateError('Anthorum vault marker is missing or invalid');
  }
  final issues = <Map<String, Object?>>[];
  final noteFiles = <String, File>{};
  final links = await _healthLinkResolver(root);
  final unreadable = <String>[];
  await for (final (:path, :source) in readNoteFiles(
    root,
    unreadable: unreadable,
  )) {
    noteFiles[path] = File('${root.path}/$path');
    if (!RegExp(
          r'#show\s*:\s*(?:tylog|anthorum)\.note\.with\s*\(',
        ).hasMatch(source) &&
        !RegExp(
          r'^#metadata\(.*\)\s*<tylog-note>',
          multiLine: true,
        ).hasMatch(source)) {
      issues.add({'path': path, 'code': 'missing-note-header'});
    }
    if (source.split('\n').any(_isAutoEntitiesMarkerLine)) {
      issues.add({'path': path, 'code': 'auto-entities'});
    }
    final lines = source.split('\n');
    for (var i = 0; i < lines.length; i++) {
      if (_plaintextCredential.hasMatch(lines[i])) {
        issues.add({
          'path': path,
          'code': 'plaintext-secret',
          'line': i + 1,
          'message': 'Looks like a password is written in this page',
        });
      }
    }
    if (repairMergeResidue(source, path: path) != null) {
      issues.add({'path': path, 'code': 'merge-residue'});
    }
    if (path.startsWith('daily/')) {
      for (final finding in pageFormatFindings(
        source,
        stem: path.split('/').last.replaceFirst(RegExp(r'\.typ$'), ''),
        linkResolves: links?.resolves,
        suggestTarget: links?.suggest,
      )) {
        issues.add({'path': path, ...finding.toJson()});
      }
    }
  }
  for (final path in unreadable) {
    noteFiles[path] = File('${root.path}/$path');
    issues.add({'path': path, 'code': 'unreadable'});
  }
  final scanned = noteFiles.length;
  // Notes that share an id (GF.3c), from the saved index: the indexer gives
  // a copy its own id, so what is left here it could not rewrite.
  try {
    final index = await loadVaultIndex(LocalVaultStorage(root));
    for (final MapEntry(key: id, value: paths) in sharedNoteIds(
      index?.notes ?? const [],
    ).entries) {
      for (final path in paths) {
        issues.add({
          'path': path,
          'code': 'duplicate-note-id',
          'message':
              'Shares the id $id with ${paths.where((p) => p != path).join(', ')}',
        });
      }
    }
  } on Object {
    // No readable index: nothing to compare.
  }
  final typstCompile = await _checkTypstBatch(
    root,
    noteFiles,
    issues,
    budget: budget,
  );
  issues.sort((a, b) {
    final byName = '${a['path']}/${a['code']}'.compareTo(
      '${b['path']}/${b['code']}',
    );
    return byName != 0
        ? byName
        : ((a['line'] as int?) ?? 0).compareTo((b['line'] as int?) ?? 0);
  });
  final now = DateTime.now();
  final repairLine = await healRunLine(LocalVaultStorage(root), now: now);
  final date =
      '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  final report =
      '${const JsonEncoder.withIndent('  ').convert({'date': date, 'scanned': scanned, 'typstCompile': typstCompile, 'lastRepairRun': ?repairLine, 'issues': issues})}\n';
  await writeFileAtomic(
    File('${root.path}/_system/health/$date.json'),
    utf8.encode(report),
  );
  return report;
}

final _plaintextCredential = RegExp(
  // Not \b: it knows Latin letters only.
  r'(?<![\p{L}\p{N}_])(?:pswrd|password|passwd|пароль|backup\s+code|2fa\s+code)\s*::?\s*\S',
  caseSensitive: false,
  unicode: true,
);

/// Link lookups for format fixes, from the cached index; null without one.
Future<FormatLinks?> _healthLinkResolver(Directory root) async {
  final VaultIndex? index;
  try {
    index = await loadVaultIndex(LocalVaultStorage(root));
  } on Object {
    return null;
  }
  return index == null ? null : formatLinks(index.notesByPath.values);
}

bool _isAutoEntitiesMarkerLine(String line) {
  final content = line.trimLeft();
  if (RegExp(r'^(?:[-+*]|\d+[.)])\s+').hasMatch(content)) return false;
  return content.startsWith('// tylog:auto-entities');
}

const _healthTypstBatchSize = 20;

/// Pages changed since the last run are compiled every run, up to this many,
/// so a page that just broke is reported the same day; the rotating batch
/// still walks the whole vault slowly.
const _healthTypstRecentLimit = 200;

Future<Map<String, Object>> _checkTypstBatch(
  Directory root,
  Map<String, File> noteFiles,
  List<Map<String, Object?>> issues, {
  Duration? budget,
}) async {
  final paths = noteFiles.keys.toList()..sort();
  if (paths.isEmpty) {
    return const {'checked': 0, 'batchSize': _healthTypstBatchSize};
  }
  final startedAt = DateTime.now();
  final cursor = File('${root.path}/_system/health/typst-cursor.json');
  String? lastPath;
  DateTime? lastRun;
  try {
    final saved = jsonDecode(await cursor.readAsString());
    if (saved is Map && saved['lastPath'] is String) {
      lastPath = saved['lastPath'] as String;
    }
    if (saved is Map && saved['checkedAt'] is String) {
      lastRun = DateTime.tryParse(saved['checkedAt'] as String);
    }
  } on FileSystemException {
    // Start at the beginning on the first run.
  } on FormatException {
    // A damaged cursor is disposable; the report remains authoritative.
  }
  var start = lastPath == null
      ? 0
      : paths.indexWhere((path) => path.compareTo(lastPath!) > 0);
  if (start < 0) start = 0;
  final batch = paths.skip(start).take(_healthTypstBatchSize).toList();
  final recent = <String>[];
  if (lastRun != null) {
    final changed = <(String, DateTime)>[];
    for (final path in paths) {
      try {
        final modified = await noteFiles[path]!.lastModified();
        if (modified.isAfter(lastRun)) changed.add((path, modified));
      } on FileSystemException {
        // Gone since the listing.
      }
    }
    changed.sort((a, b) => b.$2.compareTo(a.$2));
    recent.addAll(changed.take(_healthTypstRecentLimit).map((e) => e.$1));
  }
  final output = await Directory.systemTemp.createTemp(
    'anthorum-health-typst-',
  );
  var checked = 0, unfinished = 0;
  final failed = <String>{};
  try {
    final todo = [
      ...recent,
      for (final path in batch)
        if (!recent.contains(path)) path,
    ];
    for (var i = 0; i < todo.length; i++) {
      if (budget != null && DateTime.now().difference(startedAt) > budget) {
        unfinished = todo.length - i;
        break;
      }
      final path = todo[i];
      try {
        final result = await runTypst([
          'compile',
          '--root',
          root.path,
          '--diagnostic-format',
          'short',
          noteFiles[path]!.path,
          '${output.path}/$i.pdf',
        ], workingDirectory: root.path);
        if (batch.contains(path)) checked++;
        if (result.exitCode != 0 && failed.add(path)) {
          final error =
              firstTypstError(result.stderr as String) ??
              firstTypstError(result.stdout as String);
          issues.add({
            'path': path,
            'code': 'typst-compile-error',
            if (error != null) ...{
              'line': error.line,
              'message': error.message,
            },
          });
        }
      } on ProcessException {
        return {
          'checked': checked,
          'batchSize': _healthTypstBatchSize,
          'available': false,
        };
      }
    }
  } finally {
    await output.delete(recursive: true);
  }
  // Stopped early: the same pages are due again next time.
  final next = unfinished > 0 ? lastPath : batch.last;
  final since = unfinished > 0 ? lastRun : startedAt;
  await writeFileAtomic(
    cursor,
    utf8.encode(
      jsonEncode({'lastPath': ?next, 'checkedAt': ?since?.toIso8601String()}),
    ),
  );
  return {
    'checked': checked,
    'recent': recent.length,
    if (unfinished > 0) 'unfinished': unfinished,
    'batchSize': _healthTypstBatchSize,
    'available': true,
  };
}
