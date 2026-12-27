/// Imports a Logseq or Obsidian vault: each note is converted once, a day that
/// exists gets the other journal's text added, and the files the notes show are
/// copied. No screen in here (`app_mobile/vault_import_flow.dart` has it).
library;

import 'dart:async';
import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:typst_flutter/typst_flutter.dart' show convertVaultNote;

import '../database/anthorum_database.dart';
import '../write_turns.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/error_text.dart';
import '../vault.dart';
import 'legacy_import_plan.dart';
import 'legacy_import_runner.dart';
import 'vault_import_assets.dart';

/// What the converter gives back for one note; the native library's answer.
typedef ConvertedVaultNote = ({
  String relPath,
  String typst,
  String title,
  String kind,
  String? date,
  List<String> aliases,
  List<String> referencedAssets,
  List<String> wikilinkTargets,
  List<String> diagnostics,
});

typedef VaultNoteConverter =
    Future<ConvertedVaultNote?> Function(
      String dialect,
      String path,
      String markdown,
    );

Future<ConvertedVaultNote?> convertNatively(
  String dialect,
  String path,
  String markdown,
) async {
  final note = await convertVaultNote(
    dialect: dialect,
    sourceRelPath: path,
    markdown: markdown,
  );
  return note == null
      ? null
      : (
          relPath: note.relPath,
          typst: note.typst,
          title: note.title,
          kind: note.kind,
          date: note.date,
          aliases: note.aliases,
          referencedAssets: note.referencedAssets,
          wikilinkTargets: note.wikilinkTargets,
          diagnostics: note.diagnostics,
        );
}

/// Code and comments, which stay as they are, or a Markdown link.
final _codeOrLink = RegExp(
  r'^[ \t]*(?:[-*] +)?(`{3,}|~{3,})[\s\S]*?(?:^[ \t]*\1|(?![\s\S]))'
  r'|<!--[\s\S]*?-->'
  r'|(`+)(?:(?!\n[ \t]*\n)[\s\S])*?\2'
  r'|(?<![!\\\[])\[([^\[\]|\n]+)\]\((<[^<>\n]+>|[^()<>\s]+)\)',
  multiLine: true,
);

/// Turns a relative Markdown link to one of [pages] into `[[Page|text]]`, which
/// the converter makes a page link. A page goes by its name alone, so a name
/// that two of them have is left as it is.
String Function(String path, String markdown) _pageLinker(
  Iterable<LegacyImportEntry> pages,
  String dialect,
) {
  final names = <String, String>{};
  final uses = <String, int>{};
  for (final page in pages) {
    var name = page.path.split('/').last;
    name = name.substring(0, name.length - '.md'.length);
    if (dialect == 'logseq') {
      name = decodedReference(name).replaceAll('___', '/');
      if (page.kind == LegacyImportEntryKind.journal) {
        name = name.replaceAll('_', '-');
      }
    }
    names[page.path] = name;
    uses.update(name.toLowerCase(), (n) => n + 1, ifAbsent: () => 1);
  }
  return (from, markdown) => markdown.replaceAllMapped(_codeOrLink, (match) {
    final whole = match[0]!;
    var link = match[4];
    if (link == null) return whole;
    if (link.startsWith('<')) link = link.substring(1, link.length - 1);
    if (link.startsWith('/') || link.contains(':')) return whole;
    final hash = link.indexOf('#');
    final file = decodedReference(hash < 0 ? link : link.substring(0, hash));
    final part = hash < 0 ? '' : decodedReference(link.substring(hash + 1));
    // From the note's folder, else from the vault's own.
    String at(String base) => decodedReference(
      Uri(path: base).resolveUri(Uri(path: file)).path.substring(1),
    );
    final name = names[at('/$from')] ?? names[at('/')];
    if (name == null ||
        uses[name.toLowerCase()] != 1 ||
        '$name$part'.contains(RegExp(r'[\[\]|]')) ||
        name.contains('#')) {
      return whole;
    }
    return '[[$name${part.isEmpty ? '' : '#$part'}|${match[3]}]]';
  });
}

/// The name of a journal's file.
final _dayFile = RegExp(r'^\d{4}[-_]\d\d[-_]\d\d\.md$', caseSensitive: false);

enum ImportSourceDecision { importNew, skipUnchanged, importChangedCopy }

ImportSourceDecision decideImportAction({
  required String sourceName,
  required String sha,
  required Map<String, Set<String>> imported,
}) {
  final hashes = imported[sourceName];
  if (hashes == null) return ImportSourceDecision.importNew;
  return hashes.contains(sha)
      ? ImportSourceDecision.skipUnchanged
      : ImportSourceDecision.importChangedCopy;
}

String assignImportOutputPath(
  String relPath,
  Set<String> used,
  bool Function(String) exists,
) {
  var candidate = relPath;
  var suffix = 2;
  // [used] and [exists] hold names as [importPathKey] gives them.
  while (used.contains(importPathKey(candidate)) ||
      exists(importPathKey(candidate))) {
    final stem = relPath.endsWith('.typ')
        ? relPath.substring(0, relPath.length - 4)
        : relPath;
    candidate = '$stem (${suffix++})${relPath.endsWith('.typ') ? '.typ' : ''}';
  }
  used.add(importPathKey(candidate));
  return candidate;
}

/// Two paths with the same key are one file on a Mac or on Windows.
String importPathKey(String path) => path.toLowerCase();

String importedNoteBody(String typst) {
  final heading = RegExp(r'(^|\n)= [^\r\n]*(?:\r?\n|$)').firstMatch(typst);
  if (heading == null) return typst;
  return typst.substring(heading.end).replaceFirst(RegExp(r'^(?:\r?\n)+'), '');
}

String detectVaultDialect({
  required bool hasObsidianDir,
  required bool hasLogseqDir,
  required bool hasJournalsDir,
}) {
  final logseq = hasLogseqDir || hasJournalsDir;
  if (hasObsidianDir == logseq) return '';
  return hasObsidianDir ? 'obsidian' : 'logseq';
}

String legacyImportJobId(String dialect, String fingerprint) =>
    'legacy-${sha256.convert(utf8.encode('$dialect\n$fingerprint')).toString().substring(0, 32)}';

String legacyImportNodeId(String jobId, String path, String sha) =>
    _legacyImportId('node', jobId, path, sha);

String legacyImportRevisionId(String jobId, String path, String sha) =>
    _legacyImportId('revision', jobId, path, sha);

/// The text of a day or page after the import. A day that exists keeps its
/// text; the journal goes below it under a line that names the source, so the
/// next import knows it. [current] is the day's text, null for a new page.
({String content, bool appended, bool changed}) materializeLegacyImportNote({
  required String typst,
  required String? current,
  required String sourceName,
  required String sourceHash,
  required String dialect,
}) {
  if (current == null) return (content: typst, appended: false, changed: false);
  final heading = '== From ${dialect == 'logseq' ? 'Logseq' : 'Obsidian'}\n\n';
  final body = importedNoteBody(typst);
  if (current.contains(sourceHash) ||
      // Added by an import before the line with the source was written.
      body.trim().isNotEmpty &&
          current.contains('$heading${body.trimRight()}')) {
    return (content: current, appended: false, changed: false);
  }
  final name = '"import_source_name": ${jsonEncode(sourceName)}';
  return (
    content:
        '$current\n$heading'
        '// {$name, "import_sha256": ${jsonEncode(sourceHash)}}\n'
        '$body',
    appended: true,
    changed: current.contains(name),
  );
}

int completedImportUnchangedCount({
  required Iterable<String> sourcePaths,
  required Map<String, String?> sourceHashes,
  required Map<String, Set<String>> imported,
}) => sourcePaths.where((path) {
  final hash = sourceHashes[path];
  if (hash == null) return false;
  return decideImportAction(
        sourceName: path.split('/').last,
        sha: hash,
        imported: imported,
      ) ==
      ImportSourceDecision.skipUnchanged;
}).length;

({int pages, int journals, int appended, int changedCopies})
legacyImportedCounts(Iterable<Map<String, dynamic>> attributes) {
  var pages = 0;
  var journals = 0;
  var appended = 0;
  var changedCopies = 0;
  for (final value in attributes) {
    if (value['import_is_journal'] == true) {
      journals++;
    } else {
      pages++;
    }
    if (value['import_appended'] == true) appended++;
    if (value['import_changed_copy'] == true) changedCopies++;
  }
  return (
    pages: pages,
    journals: journals,
    appended: appended,
    changedCopies: changedCopies,
  );
}

String vaultImportReportTitle(bool complete) =>
    complete ? 'Vault import complete' : 'Vault import paused';

Future<({String id, int createdAtMs, String? parentRevisionId})>
legacyImportTargetIdentity({
  required AnthorumDatabase database,
  required String path,
  required String current,
  required int now,
}) async {
  final mapped =
      await (database.select(database.importItems)
            ..where(
              (item) =>
                  item.targetPath.equals(path) & item.targetNodeId.isNotNull(),
            )
            ..orderBy([
              (item) => OrderingTerm.desc(item.updatedAtMs),
              (item) => OrderingTerm.desc(item.targetNodeId),
            ])
            ..limit(1))
          .getSingleOrNull();
  final id = mapped?.targetNodeId ?? scanNote(path, current).id;
  final existing = await (database.select(
    database.nodes,
  )..where((node) => node.id.equals(id))).getSingleOrNull();
  final latest =
      await (database.select(database.revisions)
            ..where(
              (revision) =>
                  revision.entityKind.equals('node') &
                  revision.entityId.equals(id),
            )
            ..orderBy([
              (revision) => OrderingTerm.desc(revision.createdAtMs),
              (revision) => OrderingTerm.desc(revision.id),
            ])
            ..limit(1))
          .getSingleOrNull();
  return (
    id: id,
    createdAtMs: existing?.createdAtMs ?? now,
    parentRevisionId: latest?.id,
  );
}

/// What an import did, for the person to read.
class VaultImportReport {
  /// Nothing is left to do; false when it stopped and can go on.
  bool complete = false;

  /// The pages written now.
  final writtenPaths = <String>{};
  int pages = 0;
  int journals = 0;
  int appended = 0;
  int skippedEmpty = 0;
  int unchanged = 0;
  int changedCopies = 0;
  int assetsCopied = 0;
  int assetsSkipped = 0;

  /// Files that were in this vault already.
  int assetsPresent = 0;
  int assetsMissing = 0;
  int unresolvedWikilinks = 0;
  final details = <String>[];

  int get notes => pages + journals;
}

String _legacyImportId(String kind, String jobId, String path, String sha) =>
    '$kind-${sha256.convert(utf8.encode('$jobId\n$path\n$sha')).toString().substring(0, 32)}';

/// What was kept about each note [jobId] wrote.
Future<List<String>> _writtenAttributes(
  AnthorumDatabase database,
  String jobId,
) async {
  final rows =
      await (database.selectOnly(database.nodes, distinct: true)
            ..addColumns([database.nodes.id, database.nodes.attributesJson])
            ..join([
              innerJoin(
                database.importItems,
                database.importItems.targetNodeId.equalsExp(database.nodes.id),
                useColumns: false,
              ),
            ])
            ..where(
              database.importItems.jobId.equals(jobId) &
                  database.importItems.state.equals('written'),
            ))
          .get();
  return [for (final row in rows) row.read(database.nodes.attributesJson)!];
}

/// Imports [source] into [opened], or goes on where the same import stopped.
/// [notes] are the notes [opened] has.
Future<VaultImportReport> importVault({
  required Vault opened,
  required VaultStorage source,
  required String dialect,
  required AnthorumDatabase database,
  required Iterable<NoteRef> notes,
  required void Function(String message) onProgress,
  required bool Function() cancelled,
  VaultNoteConverter converter = convertNatively,
}) async {
  final manifest = await buildLegacyImportManifest(
    source,
    dialect == 'logseq'
        ? LegacyImportDialect.logseq
        : LegacyImportDialect.obsidian,
  );
  final jobId = legacyImportJobId(dialect, manifest.fingerprint);
  final now = DateTime.now().millisecondsSinceEpoch;
  await database.createOrResumeImportJob(
    ImportJobData(
      id: jobId,
      sourceKind: dialect,
      sourceFingerprint: manifest.fingerprint,
      status: 'running',
      totalCount: manifest.entries.length,
      completedCount: 0,
      createdAtMs: now,
      updatedAtMs: now,
      errorJson: '{}',
    ),
    [
      for (final entry in manifest.entries)
        ImportItemData(
          jobId: jobId,
          sourcePath: entry.path,
          sourceSha256: null,
          state: 'pending',
          targetNodeId: null,
          targetPath: null,
          errorJson: '{}',
          updatedAtMs: now,
        ),
    ],
  );
  final storedItems = await (database.select(
    database.importItems,
  )..where((item) => item.jobId.equals(jobId))).get();
  final checkpointedPaths = <String, String>{
    for (final item in storedItems)
      if (item.targetPath != null) item.sourcePath: item.targetPath!,
  };
  final existingPaths = {
    for (final entry in await opened.storage.list(recursive: true))
      if (!entry.isDirectory) entry.path.replaceAll('\\', '/'),
  };
  // Every page imported before, by file name and content; and those that no
  // file of this vault has answered for yet. Two folders can each have a file
  // of one name, so a page stands for one of them only.
  final imported = <String, Set<String>>{};
  final unclaimed = <String, List<String>>{};
  for (final note in notes) {
    final sourceName = note.properties['import_source_name'];
    if (sourceName is! String) continue;
    final hashes = imported.putIfAbsent(sourceName, () => <String>{});
    final left = unclaimed.putIfAbsent(sourceName, () => []);
    final sourceHash = note.properties['import_sha256'];
    if (sourceHash is String) {
      hashes.add(sourceHash);
      left.add(sourceHash);
    }
  }
  void claim(String path, String? hash) {
    final name = path.split('/').last;
    // All files of one day go to the same page.
    if (_dayFile.hasMatch(name)) return;
    final left = unclaimed[name];
    if (left != null && left.remove(hash) && left.isEmpty) {
      unclaimed.remove(name);
    }
  }

  for (final item in storedItems) {
    if (item.state != 'pending') {
      claim(item.sourcePath, item.sourceSha256);
    }
  }
  // Nothing was left to do before this run began.
  final repeated = storedItems.every(
    (item) => item.state == 'written' || item.state == 'skipped',
  );
  final report = VaultImportReport();
  final existingKeys = existingPaths.map(importPathKey).toSet();
  final used = <String>{};
  final wikilinks = <String>{};
  final resolvedLinks = <String>{};
  final writtenPaths = report.writtenPaths;
  var convertedNotes = 0;
  final pageEntries = manifest.entries.where(
    (entry) =>
        entry.kind == LegacyImportEntryKind.page ||
        entry.kind == LegacyImportEntryKind.journal,
  );
  final noteCount = pageEntries.length;
  final linked = _pageLinker(pageEntries, dialect);
  final files = VaultImportAssets(
    source: source,
    target: opened.storage,
    dialect: dialect,
    files: manifest.entries.map((entry) => entry.path),
  );
  final metadata =
      <
        String,
        ({
          bool appendExisting,
          String sourceName,
          String sourceHash,
          bool journal,
          String typst,
        })
      >{};
  final runner = LegacyImportRunner(
    database: database,
    storage: source,
    manifest: manifest,
    shouldCancel: cancelled,
    converter: (entry, markdown, sourceHash) async {
      if (entry.kind == LegacyImportEntryKind.asset ||
          entry.kind == LegacyImportEntryKind.unsupported) {
        return null;
      }
      final name = entry.path.split('/').last;
      onProgress('Converting ${++convertedNotes} of $noteCount\n$name');
      final decision = decideImportAction(
        sourceName: name,
        sha: sourceHash,
        imported: {name: ?unclaimed[name]?.toSet()},
      );
      if (decision == ImportSourceDecision.skipUnchanged) {
        claim(entry.path, sourceHash);
        report.unchanged++;
        return null;
      }
      final result = await converter(
        dialect,
        entry.path,
        linked(entry.path, markdown),
      );
      if (result == null) {
        return null;
      }
      final placed = await files.place(
        entry.path,
        result.typst,
        result.referencedAssets,
      );
      final typst = migrateEntityTypeToKind(
        replaceNoteProperty(
          renameHelperCalls(placed.typst, to: helperName).text,
          'import_sha256',
          sourceHash,
        ),
      );
      final isJournal =
          entry.kind == LegacyImportEntryKind.journal || result.kind == 'daily';
      final path =
          checkpointedPaths[entry.path] ??
          (isJournal &&
                  existingPaths.contains(result.relPath) &&
                  !used.contains(importPathKey(result.relPath))
              ? result.relPath
              : assignImportOutputPath(
                  result.relPath,
                  used,
                  existingKeys.contains,
                ));
      used.add(importPathKey(path));
      final current = isJournal && existingPaths.contains(path)
          ? await opened.storage.readText(path)
          : null;
      final materialized = materializeLegacyImportNote(
        typst: typst,
        current: current,
        sourceName: name,
        sourceHash: sourceHash,
        dialect: dialect,
      );
      final content = materialized.content;
      final appendExisting = isJournal && current != null;
      var nodeId = legacyImportNodeId(jobId, entry.path, sourceHash);
      String? parentRevisionId;
      var createdAtMs = now;
      if (appendExisting) {
        final identity = await legacyImportTargetIdentity(
          database: database,
          path: path,
          current: current,
          now: now,
        );
        nodeId = identity.id;
        createdAtMs = identity.createdAtMs;
        parentRevisionId = identity.parentRevisionId;
      }
      metadata[entry.path] = (
        appendExisting: appendExisting,
        sourceName: name,
        sourceHash: sourceHash,
        journal: isJournal,
        typst: typst,
      );
      final revisionId = legacyImportRevisionId(jobId, entry.path, sourceHash);
      return (
        node: NodeData(
          id: nodeId,
          type: result.kind,
          title: result.title,
          content: content,
          attributesJson: jsonEncode({
            'path': path,
            'import_source_path': entry.path,
            'import_source_name': name,
            'import_sha256': sourceHash,
            'import_is_journal': isJournal,
            'import_appended': materialized.appended,
            'import_changed_copy':
                materialized.changed ||
                decision == ImportSourceDecision.importChangedCopy,
            'asset_copies': placed.copies,
            'wikilink_targets': result.wikilinkTargets,
            'resolved_links': [result.title, ...result.aliases, ?result.date],
            'diagnostics': [...result.diagnostics, ...placed.problems],
            'missing_assets': placed.missing,
          }),
          createdAtMs: createdAtMs,
          updatedAtMs: now,
        ),
        revision: RevisionData(
          id: revisionId,
          entityKind: 'node',
          entityId: nodeId,
          parentRevisionId: parentRevisionId,
          payloadJson: jsonEncode({'source': entry.path, 'sha256': sourceHash}),
          createdAtMs: now,
        ),
        targetPath: path,
      );
    },
    materializer: (item, node, targetPath) async {
      final info = metadata[item.sourcePath];
      // The runner commits the imported node and revision after this
      // callback. Materialize bytes only here so appending to an existing
      // journal does not create a second normal edit revision first.
      final written = await inWriteTurn(opened.storage, targetPath, () async {
        final now = await opened.storage.exists(targetPath)
            ? await opened.storage.readText(targetPath)
            : null;
        if (now == null) {
          await opened.saveNote(targetPath, node.content);
          return node.content;
        }
        // Written before the import stopped; it may have been edited since.
        if (info != null && now.contains(info.sourceHash)) return now;
        if (info == null || !info.journal) {
          throw const ImportTargetTaken();
        }
        // The day may have been written on since it was read.
        final added = materializeLegacyImportNote(
          typst: info.typst,
          current: now,
          sourceName: info.sourceName,
          sourceHash: info.sourceHash,
          dialect: dialect,
        );
        await opened.saveNote(targetPath, added.content);
        return added.content;
      });
      if (info != null && _dayFile.hasMatch(info.sourceName)) {
        (imported[info.sourceName] ??= {}).add(info.sourceHash);
        (unclaimed[info.sourceName] ??= []).add(info.sourceHash);
      }
      writtenPaths.add(targetPath);
      return written;
    },
  );
  var interrupted = false;
  try {
    var more = true;
    while (more && !cancelled()) {
      more = await runner.runBatch(jobId);
    }
  } catch (error, stack) {
    interrupted = true;
    unawaited(AppLog.instance?.record('vault import', error, stack));
    report.details.add(
      'The import stopped. ${errorCause(error) ?? ''} Import the vault again to go on.'
          .replaceAll('  ', ' '),
    );
  }
  if (cancelled()) {
    report.details.add('Cancelled. Import the vault again to go on.');
  }
  final finalItems = await (database.select(
    database.importItems,
  )..where((item) => item.jobId.equals(jobId))).get();
  final notePaths = manifest.entries
      .where(
        (entry) =>
            entry.kind == LegacyImportEntryKind.page ||
            entry.kind == LegacyImportEntryKind.journal,
      )
      .map((entry) => entry.path)
      .toSet();
  final skippedNotes = finalItems.where(
    (item) => item.state == 'skipped' && notePaths.contains(item.sourcePath),
  );
  report.unchanged = completedImportUnchangedCount(
    sourcePaths: skippedNotes.map((item) => item.sourcePath),
    sourceHashes: {
      for (final item in finalItems) item.sourcePath: item.sourceSha256,
    },
    imported: imported,
  );
  report.skippedEmpty = skippedNotes.length - report.unchanged;
  for (final item in finalItems.where((item) => item.state == 'failed')) {
    final cause = (jsonDecode(item.errorJson) as Map)['cause'];
    report.details.add(
      '${item.sourcePath}: could not be imported${cause == null ? '' : '. $cause'}',
    );
  }
  report.complete = finalItems.every(
    (item) => item.state != 'pending' && item.state != 'failed',
  );
  final imports = [
    for (final raw in await _writtenAttributes(database, jobId))
      jsonDecode(raw) as Map<String, dynamic>,
  ];
  final importedCounts = legacyImportedCounts(imports);
  report
    ..pages = importedCounts.pages
    ..journals = importedCounts.journals
    ..appended = importedCounts.appended
    ..changedCopies = importedCounts.changedCopies;
  if (repeated) {
    // The same files as last time: everything they gave is there already.
    report
      ..unchanged += report.notes
      ..pages = 0
      ..journals = 0
      ..appended = 0
      ..changedCopies = 0;
  }
  final copies = <String, String>{};
  for (final attributes in imports) {
    copies.addAll(importedAssetCopies(attributes, dialect));
    report.assetsMissing += (attributes['missing_assets'] as num? ?? 0).toInt();
    wikilinks.addAll(
      (attributes['wikilink_targets'] as Iterable? ?? const [])
          .whereType<String>(),
    );
    resolvedLinks.addAll(
      (attributes['resolved_links'] as Iterable? ?? const [])
          .whereType<String>(),
    );
    report.details.addAll(
      (attributes['diagnostics'] as Iterable? ?? const [])
          .whereType<String>()
          .map((value) => '${attributes['import_source_path']}: $value'),
    );
  }

  if (!interrupted && !cancelled()) {
    onProgress('Copying ${copies.length} files');
    final copied = await files.copy(copies);
    report
      ..assetsCopied = copied.copied
      ..assetsSkipped = copied.skipped
      ..assetsPresent = copied.present
      ..assetsMissing += copied.missing
      ..details.addAll(copied.problems);
  }

  // As a link finds its page (`LinkResolver`): by id, name, other name or file
  // name, letter case included.
  for (final note in notes) {
    resolvedLinks.addAll([note.id, note.title, ...note.aliases]);
  }
  for (final path in {...existingPaths, ...writtenPaths}) {
    if (!path.toLowerCase().endsWith('.typ')) continue;
    final name = path.split('/').last;
    resolvedLinks.add(name.substring(0, name.length - '.typ'.length));
  }
  final unresolved = wikilinks.difference(resolvedLinks);
  report.unresolvedWikilinks = unresolved.length;
  report.details.addAll(
    unresolved.map((target) => 'Link with no page: $target'),
  );

  return report;
}
