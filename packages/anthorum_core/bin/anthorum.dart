import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

import 'package:anthorum_core/removed_by_hand.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/src/table/table_query.dart' show rowsToTsv;
import 'package:anthorum_core/src/add_note.dart';
import 'package:anthorum_core/src/command_docs.dart';
import 'package:anthorum_core/src/fact_write.dart';
import 'package:anthorum_core/src/heal_report.dart';
import 'package:anthorum_core/src/learn_report.dart';
import 'package:anthorum_core/src/typst_run.dart';
import 'package:anthorum_core/src/audit_findings.dart';
import 'package:anthorum_core/src/doc_edges.dart';
import 'package:anthorum_core/src/native_edges.dart';

import 'mcp.dart';
import 'mcp_funnel.dart';
import 'mcp_http.dart';
import 'page_commands.dart';

void main(List<String> arguments) =>
    runZonedGuarded(() => _main(arguments), (error, stack) {
      // Whoever read the output has seen enough (`| head`).
      if (error is FileSystemException &&
          const {32, 109, 232}.contains(error.osError?.errorCode)) {
        exit(0);
      }
      stderr.writeln('Unhandled exception:\n$error\n$stack');
      exit(255);
    });

Future<void> _main(List<String> arguments) async {
  try {
    exitCode = await runAnthorum(arguments);
  } on _UsageException catch (error) {
    stderr.writeln(error.message);
    stderr.writeln(cliHelp());
    exitCode = 64;
  } catch (error) {
    stderr.writeln(
      arguments.firstOrNull == 'heal'
          ? 'anthorum: heal failed'
          : 'anthorum: $error',
    );
    exitCode = 1;
  }
}

Future<int> runAnthorum(List<String> arguments) async {
  if (arguments.isEmpty || arguments.first == '--help') {
    stdout.writeln(cliHelp());
    return 0;
  }
  if (arguments.first == '--version') {
    stdout.writeln('anthorum ${cliVersion()} (${Platform.resolvedExecutable})');
    return 0;
  }
  final command = arguments.first;
  final args = arguments.skip(1).toList();
  await _loadHelperName(args);
  return switch (command) {
    'init' => _init(args),
    'add-note' => _addNote(args),
    'rename-page' =>
      await _pageCommand(command, args) ??
          (throw const _UsageException(
            'rename-page requires <vault> <page> <new title> [--later]',
          )),
    'join-pages' =>
      await _pageCommand(command, args) ??
          (throw const _UsageException(
            'join-pages requires <vault> <page to keep> <page to remove> '
            '[--later]',
          )),
    'import-contacts' => _importContacts(args),
    'index' => _index(args),
    'clean-legacy' => _cleanLegacy(args),
    'rename-helper' => _renameHelper(args),
    'project-move' => _projectMove(args),
    'cluster' => _cluster(args),
    'eval-links' => _evalLinks(args),
    'cluster-diff' => _clusterDiff(args),
    'export-domain' => _exportDomain(args),
    'slm-readiness' => _slmReadiness(args),
    'loans' => _loans(args),
    'doctor' => _doctor(args),
    'vault-health' => _vaultHealth(args),
    'learn-report' => _learnReport(args),
    'heal' => _heal(args),
    'dedupe' => _dedupe(args),
    'migrate-mentions' => _migrateMentions(args),
    'repair-merges' => _repairMerges(args),
    'export' => _export(args),
    'show' => _show(args),
    'pack-build' => _packBuild(args),
    'pack-validate' => _packValidate(args),
    'pack-vault' => _packVault(args),
    'ai-pack' => _aiPack(args),
    'share-build' => _shareBuild(args),
    'share-open' => _shareOpen(args),
    'review-build' => _reviewBuild(args),
    'group-sync-build' => _groupSyncBuild(args),
    'group-sync-open' => _groupSyncOpen(args),
    'review-open' => _reviewOpen(args),
    'mcp' => _mcp(args),
    'call' => _call(args),
    'lsp' => _lsp(args),
    'preview' => _preview(args),
    'session-log' => _sessionLog(args),
    'repo-map' => _repoMap(args),
    'dead-code' => _deadCode(args),
    'audit' => _audit(args),
    'disk-space' => _diskSpace(args),
    'recap' => _recap(args),
    'facts' => _facts(args),
    'proposals' => _proposals(args),
    'corrections' => _corrections(args),
    'graph' => _graph(args),
    'explore' => _explore(args),
    'recall' => _recallCli(args),
    'tasks' => _tasks(args),
    'task' => _task(args),
    _ => throw _UsageException('Unknown command: $command'),
  };
}

/// `anthorum lsp [--stdio]`: the vault-aware language server on stdin/stdout.
Future<int> _lsp(List<String> args) async {
  var syntaxOnly = false;
  var offline = false;
  for (final arg in args) {
    if (arg == '--syntax-only') {
      syntaxOnly = true;
    } else if (arg == '--offline') {
      offline = true;
    } else if (arg != '--stdio') {
      throw _UsageException('Unknown lsp option: $arg');
    }
  }
  await serveLanguageServer(
    stdin,
    stdout,
    // --syntax-only: no Typst engine, so no compiles: a few MB of memory on
    // weak machines and laptops on battery; the vault features stay.
    create: syntaxOnly
        ? (notify, request) => AnthorumLanguageServer(
            notify: notify,
            requestClient: request,
            startEngine: (_) async => null,
          )
        : offline
        // --offline: packages only from the vault and local folders.
        ? (notify, request) => AnthorumLanguageServer(
            notify: notify,
            requestClient: request,
            startEngine: (root) =>
                TypstEngineProcess.start(root, offline: true),
          )
        : null,
  );
  await stdout.flush();
  return 0;
}

/// `anthorum preview <file.typ>`: live preview in the browser, redrawn when a
/// file in the project changes. A click on a page prints `path:line:column`.
/// Whether the preview of a project at [root] follows a change at [path]:
/// files in dot folders inside the project don't count. Only the part below
/// [root] is looked at, because a project can itself be in a dot folder.
bool previewWatches(String root, String path) {
  final inside = path.startsWith(root) ? path.substring(root.length) : path;
  return !inside.contains('${Platform.pathSeparator}.');
}

Future<int> _preview(List<String> args) async {
  String? target;
  var port = 0;
  var open = true;
  var offline = false;
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--port':
        if (i + 1 >= args.length) {
          throw _UsageException('Missing value: --port');
        }
        port =
            int.tryParse(args[++i]) ??
            (throw _UsageException('--port needs a number'));
      case '--no-open':
        open = false;
      case '--offline':
        offline = true;
      default:
        if (args[i].startsWith('--')) {
          throw _UsageException('Unknown option: ${args[i]}');
        }
        if (target != null) throw _UsageException('preview takes one file');
        target = args[i];
    }
  }
  if (target == null) throw _UsageException('preview requires a file');
  final file = File(target).absolute;
  if (!await file.exists()) {
    stderr.writeln('anthorum: no file ${file.path}');
    return 1;
  }
  final root = await _vaultRoot(file.parent);
  final engine = await TypstEngineProcess.start(root.path, offline: offline);
  if (engine == null) {
    stderr.writeln(
      'anthorum: preview needs anthorum-engine next to anthorum or on the PATH '
      '(docs/editors.md)',
    );
    return 1;
  }
  final preview = await PreviewServer.start(
    engine,
    file.path,
    port: port,
    onJump: (jump) {
      if (jump['path'] case final String path) {
        final line = (jump['line'] as int) + 1;
        final column = (jump['character'] as int) + 1;
        stdout.writeln('$path:$line:$column');
      }
    },
  );
  stdout.writeln('Preview of ${file.path} at ${preview.url} (Ctrl+C stops)');
  void report() {
    final errors = preview.diagnostics.cast<Map>().where(
      (d) => d['severity'] == 'error',
    );
    for (final error in errors) {
      final start = (error['range'] as Map)['start'] as Map;
      stderr.writeln(
        '${error['path']}:${(start['line'] as int) + 1}:'
        '${(start['character'] as int) + 1}: ${error['message']}',
      );
    }
  }

  report();
  if (open) {
    final (command, extra) = Platform.isMacOS
        ? ('open', <String>[])
        : Platform.isWindows
        ? ('cmd', ['/c', 'start', ''])
        : ('xdg-open', <String>[]);
    try {
      await Process.start(command, [...extra, preview.url.toString()]);
    } on ProcessException {
      // No browser opener: the URL is printed above.
    }
  }
  Stream<FileSystemEvent> changes;
  try {
    changes = Platform.isLinux
        ? watchFolders(root)
        : root.watch(recursive: true);
  } on FileSystemException {
    changes = file.parent.watch();
  }
  Timer? pending;
  await for (final change in changes) {
    if (!previewWatches(root.path, change.path)) continue;
    pending?.cancel();
    pending = Timer(const Duration(milliseconds: 150), () async {
      try {
        await preview.refresh();
        report();
      } catch (error) {
        stderr.writeln('anthorum: preview not refreshed: $error');
      }
    });
  }
  return 0;
}

/// Linux has no recursive watch: every folder outside the dot folders gets its
/// own, and so does one that is made later.
Stream<FileSystemEvent> watchFolders(Directory root) {
  final events = StreamController<FileSystemEvent>();
  void watch(Directory folder, {bool first = false}) {
    try {
      folder.watch().listen((event) {
        events.add(event);
        final path = event is FileSystemMoveEvent
            ? event.destination ?? event.path
            : event.path;
        if (event.type != FileSystemEvent.delete &&
            event.type != FileSystemEvent.modify &&
            !path.split('/').last.startsWith('.') &&
            FileSystemEntity.isDirectorySync(path)) {
          watch(Directory(path));
        }
      }, onError: (Object _) {});
      for (final below in folder.listSync(followLinks: false)) {
        if (below is Directory && !below.path.split('/').last.startsWith('.')) {
          watch(below);
        }
      }
    } on FileSystemException {
      // Gone again, or not readable: the other folders are still watched.
      if (first) rethrow;
    }
  }

  watch(root, first: true);
  return events.stream;
}

Future<int> _diskSpace(List<String> args) async {
  String? dir;
  var json = false, limit = 20;
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--json') {
      json = true;
    } else if (arg == '--limit' && i + 1 < args.length) {
      final value = int.tryParse(args[++i]);
      if (value == null || value < 1) {
        throw _UsageException('--limit needs a number from 1');
      }
      limit = value;
    } else if (arg.startsWith('-') || dir != null) {
      throw _UsageException('Invalid disk-space option: $arg');
    } else {
      dir = arg;
    }
  }
  if (dir == null) throw _UsageException('disk-space needs a folder');
  final scan = scanDiskSpace(dir);
  stdout.writeln(
    json
        ? jsonEncode(scan.tree.toJson())
        : diskSpaceText(scan, limit: limit, disk: await diskFree(dir)),
  );
  return 0;
}

/// The year in numbers, from the vault's saved index. It writes nothing.
Future<int> _recap(List<String> args) async {
  String? dir;
  int? year;
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--year' && i + 1 < args.length) {
      year = int.tryParse(args[++i]);
      if (year == null) throw _UsageException('--year needs a year');
    } else if (arg.startsWith('-') || dir != null) {
      throw _UsageException('Invalid recap option: $arg');
    } else {
      dir = arg;
    }
  }
  if (dir == null) throw _UsageException('recap needs a vault');
  final storage = LocalVaultStorage(Directory(dir).absolute);
  final index = await loadVaultIndex(storage);
  if (index == null) {
    throw StateError('No readable vault index; run anthorum index first');
  }
  final now = DateTime.now();
  final recap = await countYear(
    index,
    year ?? recapYear(now),
    today: now,
    read: (path) async {
      try {
        return await storage.readText(path);
      } catch (_) {
        return null;
      }
    },
  );
  stdout.writeln(const JsonEncoder.withIndent('  ').convert(recap.toJson()));
  return 0;
}

Future<int> _repoMap(List<String> args) async {
  String? dir, repo, commit, out, area;
  var budget = 6000;
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg.startsWith('--')) {
      if (i + 1 >= args.length) throw _UsageException('Missing value: $arg');
      final value = args[++i];
      switch (arg) {
        case '--repo':
          repo = value;
        case '--commit':
          commit = value;
        case '--out':
          out = value;
        case '--area':
          area = value;
        case '--budget':
          budget =
              int.tryParse(value) ??
              (throw _UsageException('Invalid budget: $value'));
        default:
          throw _UsageException('Invalid repo-map option: $arg');
      }
    } else if (dir == null) {
      dir = arg;
    } else {
      throw _UsageException('Unexpected argument: $arg');
    }
  }
  final root = Directory(dir ?? '.');
  if (!await root.exists()) {
    throw _UsageException('No such folder: ${root.path}');
  }
  final (files, tooBig) = await readRepoDirectory(root);
  final map = buildRepoMap(
    files,
    repo:
        repo ?? root.absolute.uri.pathSegments.where((s) => s.isNotEmpty).last,
    commit: commit,
    skipped: tooBig,
  )..at = DateTime.now().toIso8601String().substring(0, 10);
  map.dead = findDeadCode(files, map).certain;
  if (out != null) {
    final file = File(out).absolute;
    await _writeOut(file.path, utf8.encode(map.encode()));
    // Saved into a vault's repo map folder: write the map's claims beside it
    // (docs/graph-format.md section 2). A failure never undoes the map.
    if (file.parent.uri.path.endsWith('/$repoMapDir/')) {
      try {
        final vault = file.parent.parent.parent.parent;
        final written = await writeRepoMapClaims(
          LocalVaultStorage(vault),
          map,
          at: map.at!,
        );
        stderr.writeln('Graph claims: $written');
      } catch (e) {
        stderr.writeln('Graph claims not written: $e');
      }
    }
  }
  stdout.writeln(repoMapFreshness(map));
  stdout.write(repoMapSummary(map, area: area, budget: budget));
  return 0;
}

/// `anthorum dead-code <dir>`: [findDeadCode] over a checkout; reads only.
Future<int> _deadCode(List<String> args) async {
  const usage =
      'Expected dead-code <dir> [--under <path>]... [--entry <path>]... [--json] [--limit <n>]';
  String? dir;
  final under = <String>[], entries = <String>[];
  var json = false;
  int? limit;
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--json') {
      json = true;
    } else if (arg.startsWith('--')) {
      if (i + 1 >= args.length) throw _UsageException(usage);
      final value = args[++i];
      switch (arg) {
        case '--under':
          under.add(value);
        case '--entry':
          entries.add(value);
        case '--limit' when (int.tryParse(value) ?? 0) > 0:
          limit = int.parse(value);
        default:
          throw _UsageException(usage);
      }
    } else if (dir == null) {
      dir = arg;
    } else {
      throw _UsageException(usage);
    }
  }
  if (dir == null) throw _UsageException(usage);
  final root = Directory(dir);
  if (!await root.exists()) {
    throw _UsageException('No such folder: ${root.path}');
  }
  final (files, tooBig) = await readRepoDirectory(root);
  // In a git checkout only its own files: no build output or caches.
  try {
    final git = await Process.run(
      'git',
      ['ls-files', '-z', '--cached', '--others', '--exclude-standard'],
      workingDirectory: root.path,
      stdoutEncoding: utf8,
    );
    if (git.exitCode == 0) {
      final own = (git.stdout as String).split('\x00').toSet();
      files.removeWhere((path, _) => !own.contains(path));
    }
  } on ProcessException {
    // No git here: every file counts.
  }
  final map = buildRepoMap(files, repo: dir, skipped: tooBig);
  var report = findDeadCode(files, map, entries: entries);
  if (under.isNotEmpty) report = report.under(under);
  stdout.writeln(
    json
        ? jsonEncode(report.toJson(limit: limit))
        : report.toText(lines: limit ?? 60),
  );
  if (!json) {
    final channels = unsentChannelText({
      for (final f in map.files)
        if (files[f.path] case final bytes? when f.lang != 'binary')
          f.path: utf8.decode(bytes, allowMalformed: true),
    }, under: under);
    if (channels.isNotEmpty) stdout.writeln('\n$channels');
  }
  return 0;
}

/// `anthorum audit`: the coverage list of a total audit ([auditLedger]).
/// Writes only in the state folder.
Future<int> _audit(List<String> args) async {
  const usage =
      'Expected audit <dir> <state-dir> start <name> [--lines N] | '
      'slice <name> <N> [--cycles FILE] | read <name> <N> <path>...|--all | '
      'status <name> [--all] | features [<name>] | paths [<path>...] | '
      'findings <ledger.tsv> [<results-dir>] [--all]';
  if (args.length < 3) throw _UsageException(usage);
  final [dir, stateDir, action, ...named] = args;
  if (action == 'findings') {
    final all = named.remove('--all');
    if (named.isEmpty || named.length > 2) throw _UsageException(usage);
    final results = <String, Map<String, String>>{};
    if (named.length == 2) {
      for (final f in Directory(named[1]).listSync().whereType<File>()) {
        if (!f.path.endsWith('.tsv')) continue;
        final task = f.uri.pathSegments.last;
        results[task.substring(0, task.length - 4)] = decodeResults(
          f.readAsStringSync(),
        );
      }
    }
    stdout.writeln(
      findingsText(
        decodeFindings(File(named[0]).readAsStringSync()),
        results,
        most: all ? null : 40,
      ),
    );
    return 0;
  }
  final ofFeatures = action == 'features', ofPaths = action == 'paths';
  if (named.length < (ofFeatures || ofPaths ? 0 : 1) ||
      (ofFeatures && named.length > 1)) {
    throw _UsageException(usage);
  }
  final name = named.isEmpty ? '' : named.first;
  final rest = named.skip(1).toList();
  if (!ofFeatures && !ofPaths && !isAuditName(name)) {
    throw _UsageException('An audit name has letters, digits, . _ - only');
  }
  Future<String> git(List<String> words) async {
    final run = await Process.run('git', [
      '-C',
      dir,
      ...words,
    ], stdoutEncoding: utf8);
    if (run.exitCode != 0) {
      throw StateError('git ${words.first} failed in $dir');
    }
    return run.stdout as String;
  }

  final top = (await git(['rev-parse', '--show-toplevel'])).trim();
  final folder = Directory('$stateDir/$name');
  final list = File('${folder.path}/ledger.tsv');

  // Every tracked file that is on the disk. A link counts as the path it
  // holds, a submodule as an empty file.
  final files = <String, List<int>>{};
  final tracked = await git(['-C', top, 'ls-files', '-z']);
  for (final path in tracked.split('\x00').toSet()..remove('')) {
    final at = '$top/$path';
    switch (FileSystemEntity.typeSync(at, followLinks: false)) {
      case FileSystemEntityType.link:
        files[path] = utf8.encode(Link(at).targetSync());
      case FileSystemEntityType.directory:
        files[path] = const [];
      case FileSystemEntityType.file:
        files[path] = File(at).readAsBytesSync();
      default: // removed, not yet committed
    }
  }

  // What the map reads: no build output, nothing too large.
  Map<String, List<int>> mapped() => {
    for (final e in files.entries)
      if (!repoMapSkips(e.key) && e.value.length <= repoMapMaxFileBytes)
        e.key: e.value,
  };
  final listText = files['design/features.json'];
  final features = listText == null
      ? null
      : FeatureList.parse(utf8.decode(listText));

  if (ofPaths) {
    // Documents that are not a record of their day, with the paths in them
    // that lead nowhere.
    final docs = DocPaths(files.keys);
    final broken = <(String, DocPath)>[];
    for (final path in files.keys.toList()..sort()) {
      if (!docLangs.contains(repoLangOf(path)) || historyFile.hasMatch(path)) {
        continue;
      }
      if (named.isNotEmpty &&
          !named.any((n) => path == n || path.startsWith('$n/'))) {
        continue;
      }
      for (final p in docs.of(path, auditText(files[path]!) ?? '')) {
        if (p.files.isEmpty) broken.add((path, p));
      }
    }
    // Build output and local files are named on purpose.
    final ignore = await Process.start('git', [
      '-C', top, 'check-ignore', '--stdin', '--no-index', //
    ]);
    ignore.stdin.writeln(broken.map((b) => b.$2.written).toSet().join('\n'));
    final said = ignore.stdout.transform(utf8.decoder).join();
    await ignore.stdin.close();
    final ignored = const LineSplitter().convert(await said).toSet();
    broken.removeWhere((b) => ignored.contains(b.$2.written));
    stdout.writeln('${broken.length} paths in documents lead nowhere');
    for (final (path, p) in broken) {
      stdout.writeln('$path:${p.line} ${p.written}');
    }
    return 0;
  }
  if (ofFeatures) {
    if (features == null) throw StateError('No design/features.json in $top');
    final code = {
      for (final r in auditLedger(files))
        if (r.kind == 'code') r.path: r.lines,
    };
    if (name.isEmpty) {
      stdout.writeln(features.overview(code.keys));
      return 0;
    }
    final found = features.named(name);
    if (found.isEmpty) throw StateError('No feature is called $name');
    final surfaces = files['design/surface_map.json'];
    final read = mapped();
    final users = FileUsers(
      buildRepoMap(read, repo: dir),
      (path) => read[path] == null ? null : auditText(read[path]!),
    );
    stdout.writeln(
      [
        for (final f in found)
          features.describe(
            f,
            lines: code,
            pages: surfaces == null
                ? const {}
                : ((jsonDecode(utf8.decode(surfaces)) as Map)['pages'] as Map)
                      .cast<String, String>(),
            users: users,
          ),
      ].join('\n\n'),
    );
    return 0;
  }

  if (action == 'start') {
    var lines = 8500;
    if (rest.isNotEmpty) {
      final given = rest.length == 2 && rest[0] == '--lines'
          ? int.tryParse(rest[1]) ?? 0
          : 0;
      if (given < 1) throw _UsageException(usage);
      lines = given;
    }
    if (folder.existsSync()) {
      throw StateError('There is already an audit $name in $stateDir');
    }
    final rows = auditLedger(files, lines: lines);
    await writeFileAtomic(list, utf8.encode(encodeAuditLedger(rows)));
    final head = (await git(['rev-parse', '--short', 'HEAD'])).trim();
    stdout.writeln('audit $name at $head: ${rows.length} files');
    for (final kind in auditKinds) {
      final of = rows.where((r) => r.kind == kind).toList();
      if (of.isEmpty) continue;
      final total = of.fold(0, (n, r) => n + r.lines);
      stdout.writeln(
        '  $kind: ${of.length} files, $total lines, '
        'slices ${of.first.slice} to ${of.last.slice}',
      );
    }
    return 0;
  }
  if (!list.existsSync()) throw StateError('No audit $name in $stateDir');
  final rows = decodeAuditLedger(list.readAsStringSync());

  if (action == 'status') {
    if (rest.isNotEmpty && (rest.length > 1 || rest[0] != '--all')) {
      throw _UsageException(usage);
    }
    final marks = [
      for (final f in folder.listSync().whereType<File>())
        if (RegExp(r'^read-\d+\.tsv$').hasMatch(f.uri.pathSegments.last))
          ...decodeAuditMarks(f.readAsStringSync()),
    ];
    stdout.writeln(
      AuditStatus(rows, marks, {
        for (final e in files.entries) e.key: auditSha(e.value),
      }).toText(most: rest.isEmpty ? 40 : null),
    );
    return 0;
  }

  final number = rest.isEmpty ? null : int.tryParse(rest.first);
  if (number == null) throw _UsageException(usage);
  final slice = rows.where((r) => r.slice == number).toList();
  if (slice.isEmpty) throw StateError('No slice $number in audit $name');

  if (action == 'read') {
    final given = rest.skip(1).toSet();
    if (given.isEmpty) throw _UsageException(usage);
    final own = {for (final r in slice) r.path};
    final paths = given.length == 1 && given.first == '--all'
        ? own.where(files.containsKey)
        : given;
    for (final path in paths) {
      if (!own.contains(path)) {
        throw StateError('$path is not in slice $number; nothing is marked');
      }
      if (!files.containsKey(path)) {
        throw StateError('$path is gone; nothing is marked');
      }
    }
    // One file for each slice: readers of two slices never share one.
    final read = File('${folder.path}/read-$number.tsv');
    await writeFileAtomic(read, [
      if (read.existsSync()) ...read.readAsBytesSync(),
      ...utf8.encode(
        encodeAuditMarks([
          for (final p in paths) (path: p, sha: auditSha(files[p]!)),
        ]),
      ),
    ]);
    stdout.writeln('${paths.length} files of slice $number marked as read');
    return 0;
  }
  if (action != 'slice') throw _UsageException(usage);
  final cycles = <String, String>{};
  if (rest.length > 1) {
    if (rest.length != 3 || rest[1] != '--cycles') throw _UsageException(usage);
    for (final line in File(rest[2]).readAsLinesSync()) {
      if (line.split('\t') case [final path, final said]) cycles[path] = said;
    }
  }
  final changed = <String, String>{};
  if ((await git(['rev-parse', '--is-shallow-repository'])).trim() == 'false') {
    // Newest first, so the first day of a path is its last change.
    var day = '';
    final log = await git([
      '-C', top, '-c', 'core.quotePath=false', //
      'log', '--format=%x01%cs', '--name-only', '--no-renames', '--',
      ...slice.map((r) => ':(literal)${r.path}'),
    ]);
    for (final line in const LineSplitter().convert(log)) {
      if (line.startsWith('\x01')) {
        day = line.substring(1);
      } else if (line.isNotEmpty) {
        changed.putIfAbsent(line, () => day);
      }
    }
  }
  final read = mapped();
  stdout.writeln(
    auditFacts(
      slice,
      read,
      buildRepoMap(read, repo: dir),
      changed: changed,
      cycles: cycles,
      features: features,
    ),
  );
  return 0;
}

Future<int> _heal(List<String> args) async {
  String? vault;
  String? only;
  String? out;
  String? undo;
  var claim = false;
  var apply = false;
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--claim' || arg == '--apply') {
      if (arg == '--claim' ? claim : apply) {
        throw _UsageException('Invalid heal option: $arg');
      }
      if (arg == '--claim') {
        claim = true;
      } else {
        apply = true;
      }
    } else if (arg == '--only' || arg == '--json' || arg == '--undo') {
      if (i + 1 >= args.length ||
          args[i + 1].startsWith('--') ||
          (arg == '--only'
              ? only != null
              : arg == '--json'
              ? out != null
              : undo != null)) {
        throw _UsageException('Invalid heal option: $arg');
      }
      if (arg == '--only') {
        only = args[++i];
      } else if (arg == '--json') {
        out = args[++i];
      } else {
        undo = args[++i];
      }
    } else if (arg.startsWith('--') || vault != null) {
      throw _UsageException('heal requires <vault> [--only D] [--json OUT]');
    } else {
      vault = arg;
    }
  }
  if (vault == null ||
      (only != null && !detectorTier.containsKey(only)) ||
      [claim, apply, undo != null].where((selected) => selected).length > 1 ||
      ((claim || undo != null) && (only != null || out != null)) ||
      (apply && out != null)) {
    throw _UsageException('heal requires <vault> [--only D] [--json OUT]');
  }
  final root = Directory(vault).absolute;
  final storage = LocalVaultStorage(root);
  // Before anything is written: a mistyped path stays as it is.
  if ((await inspectVaultStorage(storage)).kind !=
      VaultStorageKind.validVault) {
    stderr.writeln('heal: ${root.path} is not an Anthorum vault');
    return 1;
  }
  final host = healHost();
  if (claim) {
    await claimHealer(storage, host: host, now: DateTime.now());
    stdout.writeln('claimed');
    return 0;
  }
  Future<void> logRun({
    int found = 0,
    int applied = 0,
    int undone = 0,
    String? refused,
  }) => writeHealRun(
    storage,
    host: host,
    now: DateTime.now(),
    found: found,
    applied: applied,
    undone: undone,
    refused: refused,
    by: 'job',
  );
  if (apply) {
    final blocker = await healApplyBlocker(
      storage,
      host: host,
      appRunning: anthorumAppRunning,
    );
    if (blocker != null) {
      // Another machine's attempt is not a run of the healer.
      if (blocker != 'this host is not the healer host') {
        await logRun(refused: blocker);
      }
      stdout.writeln('refused: $blocker');
      return 2;
    }
  }
  if (undo != null) {
    final record = (await loadHealLedger(storage)).latest[undo];
    if (record == null) {
      stdout.writeln('unknown id');
      return 4;
    }
    if (record.edits.any((edit) => isHealProtectedPath(edit.path))) {
      stdout.writeln('cannot undo');
      return 2;
    }
    Future<String?> read(String path) async =>
        await storage.exists(path) ? storage.readText(path) : null;
    final outcome = await undoHealRecord(
      record,
      read: read,
      write: (path, transform) async {
        final current = await read(path) ?? '';
        final next = transform(current);
        if (next != current) await storage.writeText(path, next);
        return true;
      },
      append: (rows) => appendHealRecords(storage, host, rows),
      device: host,
      now: DateTime.now(),
    );
    stdout.writeln(outcome == HealOutcome.done ? 'reverted' : 'cannot undo');
    return outcome == HealOutcome.done ? 0 : 2;
  }
  final index = await loadVaultIndex(storage);
  if (index == null) {
    if (apply) await logRun(refused: 'no index');
    stderr.writeln('Run anthorum index first');
    return 1;
  }
  String? refused;
  var broken = 0;
  var records = <HealRecord>[];
  try {
    broken = healContextFor(index, storage.readText).problems.length;
    records = await askForOutsideText(
      storage,
      await detectHeal(
        index,
        storage.readText,
        await loadHealLedger(storage),
        only: only == null ? null : {only},
        redirects: await loadRedirects(storage),
      ),
    );
  } on HealRefused catch (error) {
    refused = error.reason;
  }
  if (out != null) {
    await _writeOut(
      out,
      utf8.encode(
        jsonEncode({
          'refused': refused,
          'broken': broken,
          'records': records.map((record) => record.toJson()).toList(),
        }),
      ),
      ownerOnly: true,
    );
  }
  if (refused != null) {
    if (apply) await logRun(refused: refused);
    stdout.writeln('refused: $refused');
    return 2;
  }
  if (apply) {
    // After the repairs: a card is tied to the text of its page.
    Future<void> checkPages() async {
      final now = DateTime.now();
      if (only != null || !await pageChecksDue(root, now: now)) return;
      final looked = await checkVaultPages(root, index: index, now: now);
      stdout.writeln('pages ${looked.scanned}; page cards ${looked.cards}');
    }

    if (!records.any((record) => record.tier == 1 && record.edits.isNotEmpty)) {
      await logRun(found: records.length);
      await checkPages();
      stdout.writeln('applied none');
      return 0;
    }
    final result = await runHealApply(
      storage: storage,
      records: records,
      device: host,
      backupDir: Directory(
        '${AppPaths.current().backups}/heal-${DateTime.now().microsecondsSinceEpoch}',
      ),
      compiles: (path) => typstCompiles(root, path),
      // Only the healed files changed: a forced rebuild took 22 min on the
      // real vault for 6 files (W59.28).
      reindex: () => _republishIndexArtifacts(
        storage,
        root,
        announce: false,
        force: false,
        stale: {
          for (final record in records)
            if (record.tier == 1 && record.edits.isNotEmpty)
              record.edits.first.path,
        },
      ),
      brokenBefore: index.problems.where((p) => p.code == 'broken-link').length,
    );
    await logRun(
      found: records.length,
      applied: result.applied.values.fold(0, (a, b) => a + b),
      undone: result.undone,
    );
    await checkPages();
    final counts = result.applied.entries
        .map((e) => '${e.key} ${e.value}')
        .join(', ');
    stdout.writeln(
      'applied ${counts.isEmpty ? 'none' : counts}; cards ${records.where((r) => r.tier == 2).length}; broken ${result.brokenBefore} -> ${result.brokenAfter}',
    );
    return 0;
  }
  stdout.writeln('heal dry-run');
  for (final detector in healDetectors.keys) {
    final count = records.where((record) => record.detector == detector).length;
    if (count > 0) stdout.writeln('$detector $count');
  }
  stdout.writeln('tier1 ${records.where((record) => record.tier == 1).length}');
  stdout.writeln('tier2 ${records.where((record) => record.tier == 2).length}');
  stdout.writeln('broken $broken');
  return 0;
}

Future<int> _loans(List<String> args) async {
  final options = <String, String>{};
  String? vault;
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (const {'--from', '--to', '--csv', '--jsonl'}.contains(arg)) {
      if (i + 1 >= args.length ||
          args[i + 1].startsWith('--') ||
          options.containsKey(arg)) {
        throw _UsageException('Invalid loans option: $arg');
      }
      options[arg] = args[++i];
    } else if (arg.startsWith('--') || vault != null) {
      throw _UsageException(
        'loans requires <vault> [--from YYYY-MM-DD] [--to YYYY-MM-DD] [--csv out] [--jsonl out]',
      );
    } else {
      vault = arg;
    }
  }
  if (vault == null) throw _UsageException('loans requires <vault>');
  DateTime? date(String option) {
    final value = options[option];
    if (value == null) return null;
    final parsed = DateTime.tryParse(value);
    if (parsed == null || parsed.toIso8601String().substring(0, 10) != value) {
      throw _UsageException('Invalid $option date: $value');
    }
    return DateTime.utc(parsed.year, parsed.month, parsed.day);
  }

  final from = date('--from');
  final toDate = date('--to');
  final to = toDate?.add(const Duration(days: 1));
  if (from != null && to != null && !from.isBefore(to)) {
    throw _UsageException('--from must not be after --to');
  }
  final root = Directory(vault).absolute;
  for (final option in ['--csv', '--jsonl']) {
    final outputPath = options[option];
    if (outputPath == null) continue;
    final output = File(outputPath).absolute.path;
    if (output == root.path ||
        output.startsWith('${root.path}${Platform.pathSeparator}')) {
      throw _UsageException('$option output must be outside the vault');
    }
  }
  final storage = LocalVaultStorage(root);
  if ((await inspectVaultStorage(storage)).kind !=
      VaultStorageKind.validVault) {
    throw StateError('Anthorum vault marker is missing or invalid');
  }
  // The stored index already holds loan lines; a forced scan ran typst on
  // every note (27k subprocesses, hours) for the same answer.
  final index =
      await loadVaultIndex(storage) ??
      await scanVaultStorage(storage, inspector: CliTypstInspector(root));
  final usage = equipmentUsage(index, from: from, to: to);
  final entries = usage.entries.toList()
    ..sort((a, b) => b.value.hoursOut.compareTo(a.value.hoursOut));
  final rows = entries.map((entry) {
    final note = index.notesByPath.values
        .where((note) => note.id == entry.key)
        .firstOrNull;
    final summary = entry.value;
    final purposes = summary.hoursByPurpose.entries
        .map((e) => '${e.key}: ${e.value.toStringAsFixed(1)} h')
        .join('; ');
    return [
      note?.title ?? entry.key,
      '${summary.loans}',
      summary.hoursOut.toStringAsFixed(1),
      summary.lastReturned == null
          ? ''
          : summary.lastReturned!.toIso8601String().substring(0, 10),
      purposes,
    ];
  }).toList();
  const header = [
    'Equipment',
    'Loans',
    'Hours out',
    'Last returned',
    'Purposes',
  ];
  if (options['--csv'] case final path?) {
    String quote(String value) => '"${value.replaceAll('"', '""')}"';
    await _writeOut(
      path,
      utf8.encode(
        '${[header, ...rows].map((row) => row.map(quote).join(',')).join('\n')}\n',
      ),
    );
  }
  if (options['--jsonl'] case final path?) {
    final rows = loanRows(index);
    await _writeOut(
      path,
      utf8.encode(rows.isEmpty ? '' : '${rows.map(jsonEncode).join('\n')}\n'),
    );
  }
  stdout.writeln(header.join('\t'));
  for (final row in rows) {
    stdout.writeln(row.join('\t'));
  }
  return 0;
}

/// `anthorum call`: one MCP tool call without a server, so an agent can use
/// Anthorum through a skill and a shell instead of a connected MCP server.
Future<int> _call(List<String> args) async {
  if (args.isEmpty || args.length > 3 || args.first.startsWith('--')) {
    throw _UsageException("call requires <vault> [tool] ['{json}']");
  }
  final root = Directory(args.first).absolute;
  if ((await inspectVaultStorage(LocalVaultStorage(root))).kind !=
      VaultStorageKind.validVault) {
    throw StateError('Anthorum vault marker is missing or invalid');
  }
  if (args.length == 1) {
    for (final tool in mcpTools) {
      final schema = tool['inputSchema'] as Map;
      final properties = (schema['properties'] as Map).keys.join(', ');
      stdout.writeln('${tool['name']}($properties): ${tool['description']}');
    }
    return 0;
  }
  Object? arguments = <String, Object?>{};
  if (args.length == 3) {
    try {
      arguments = jsonDecode(args[2]);
    } on FormatException {
      throw _UsageException('call arguments must be a JSON object');
    }
    if (arguments is! Map) {
      throw _UsageException('call arguments must be a JSON object');
    }
  }
  final result =
      await callMcpTool(root, {'name': args[1], 'arguments': arguments}) as Map;
  final text = [
    for (final block in result['content'] as List) (block as Map)['text'],
  ].join('\n');
  if (result['isError'] == true) {
    stderr.writeln('call: $text');
    return 1;
  }
  stdout.writeln(text);
  return 0;
}

Future<int> _mcp(List<String> args) async {
  if (args.length == 1 && !args.single.startsWith('--')) {
    await serveMcp(Directory(args.single).absolute, stdin, stdout);
    return 0;
  }
  if (args.isEmpty || args.first.startsWith('--')) {
    throw _UsageException('mcp requires <vault>');
  }
  final root = Directory(args.first).absolute;
  final folder = Directory(AppPaths.current().mcpDoor);
  if (args.length == 2 && args[1] == '--new-key') {
    await checkMcpVault(root);
    final key = await DoorKeys(folder, root).newKey();
    stderr.writeln(
      'The door key, shown only now. The old key and every sign-in have ended.',
    );
    stdout.writeln(key);
    return 0;
  }
  var http = false, funnel = false;
  int? port;
  String? publicUrl;
  for (var i = 1; i < args.length; i++) {
    if (args[i] == '--http') {
      http = true;
    } else if (args[i] == '--funnel') {
      funnel = true;
    } else if (args[i] == '--port' && i + 1 < args.length) {
      port = int.tryParse(args[++i]) ?? -1;
    } else if (args[i] == '--public-url' && i + 1 < args.length) {
      publicUrl = args[++i];
    } else {
      throw _UsageException('mcp: unknown or unfinished option ${args[i]}');
    }
  }
  if (!http ||
      funnel == (publicUrl != null) ||
      (port != null && (port < 0 || port > 65535))) {
    throw _UsageException(
      'mcp over the web requires --http and one of --funnel and '
      '--public-url https://name.example.org',
    );
  }
  final keys = DoorKeys(folder, root);
  if (publicUrl == null) return serveFunnel(root, keys: keys, port: port ?? 0);
  await checkMcpVault(root);
  final server = await McpHttp.start(
    root,
    keys: keys,
    publicUrl: publicUrl,
    port: port ?? mcpHttpPort,
  );
  stderr.writeln(
    'The online door listens on http://${server.address.address}:'
    '${server.port} for ${server.publicUrl}/mcp. Stop this program to close '
    'it.',
  );
  await server.done;
  return 0;
}

/// Logs a Claude Code session's commits and pull requests to the vault when
/// the agent did not log the session itself (run by `.claude/session-log.sh`).
Future<int> _sessionLog(List<String> args) async {
  String? vault, repo, transcript, project, projectTitle, date;
  var agent = 'Claude Code';
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg.startsWith('--')) {
      if (i + 1 >= args.length) throw _UsageException('Missing value: $arg');
      final value = args[++i];
      switch (arg) {
        case '--repo':
          repo = value;
        case '--transcript':
          transcript = value;
        case '--project':
          project = value;
        case '--project-title':
          projectTitle = value;
        case '--agent':
          agent = value;
        case '--date':
          date = value;
        default:
          throw _UsageException('Invalid session-log option: $arg');
      }
    } else if (vault == null) {
      vault = arg;
    } else {
      throw _UsageException('Unexpected argument: $arg');
    }
  }
  if (vault == null || repo == null || transcript == null) {
    throw _UsageException(
      'session-log requires <vault> --repo <dir> --transcript <file>',
    );
  }
  final root = Directory(vault).absolute;
  final transcriptFile = File(transcript);
  if (!await transcriptFile.exists()) {
    stdout.writeln('session-log: no transcript, nothing logged');
    return 0;
  }
  final session = readSessionTranscript(await transcriptFile.readAsString());
  final transcriptPath = transcriptFile.absolute.path;
  if (session.logged) {
    final added = await _linkLoggedNotes(
      root,
      session.loggedNotes,
      transcriptPath,
      session.prs,
    );
    stdout.writeln(
      'session-log: the agent already logged this session'
      '${added > 0 ? '; transcript and PR links added to $added note(s)' : ''}',
    );
    return 0;
  }
  final commits = <SessionCommit>[];
  if (session.start != null) {
    final since = '--since=${session.start!.toUtc().toIso8601String()}';
    // Commits that came in with a pull are somebody else's work: only the
    // log of this folder knows which ones were made in it.
    final made = await Process.run('git', [
      '-C',
      repo,
      'log',
      '-g',
      'HEAD',
      since,
      '--format=%h%x1f%gs',
    ]);
    final own = {
      for (final line in const LineSplitter().convert('${made.stdout}'))
        if (RegExp(
          '\x1f(commit|cherry-pick|rebase(?!.*\\(start\\))|revert'
          '|pull.* \\((pick|reword|squash|fixup)\\))',
        ).hasMatch(line))
          line.split('\x1f').first,
    };
    final log = await Process.run('git', [
      '-C',
      repo,
      'log',
      'HEAD',
      '--no-merges',
      since,
      '--format=%h%x1f%s%x1f%b%x1e',
    ]);
    if (log.exitCode == 0) {
      for (final record in (log.stdout as String).split('\x1e')) {
        final fields = record.trim().split('\x1f');
        if (fields.length < 3 || !own.contains(fields[0])) continue;
        commits.add((hash: fields[0], subject: fields[1], body: fields[2]));
      }
    }
  }
  final repoName = Directory(
    repo,
  ).absolute.uri.pathSegments.where((s) => s.isNotEmpty).last;
  final entry = buildSessionLog(
    repo: repoName,
    commits: commits.reversed.toList(),
    prs: session.prs,
  );
  if (entry == null) {
    stdout.writeln('session-log: no commits or pull requests, nothing logged');
    return 0;
  }
  project ??= projectTitle == null
      ? null
      : await _projectIdByTitle(root, projectTitle);
  final result = await callMcpTool(root, {
    'name': 'save_conversation',
    'arguments': {
      'title': entry.title,
      'agent': agent,
      'model': ?session.model,
      'mode': 'summary',
      'summary': entry.summary,
      'date': ?date,
      'project': ?project,
      'tags': ['work-log'],
      if (session.prs.isNotEmpty) 'prs': session.prs,
      'transcript': transcriptPath,
    },
  });
  final content = (result as Map)['content'] as List;
  final text = (content.single as Map)['text'] as String;
  if (result['isError'] == true) {
    stderr.writeln('session-log: $text');
    return 1;
  }
  stdout.writeln('session-log: $text');
  return 0;
}

/// Adds the transcript path and the session's pull request links to the work
/// log notes the agent saved itself (AMS.4). Keeps a transcript already
/// recorded; PR links are merged. Returns how many notes changed. Best
/// effort: a note that is gone or unreadable is skipped.
Future<int> _linkLoggedNotes(
  Directory root,
  List<String> paths,
  String transcript,
  List<String> prs,
) async {
  final storage = LocalVaultStorage(root);
  var changed = 0;
  for (final path in paths) {
    if (!isWorkLogNotePath(path)) continue;
    try {
      if (await FileSystemEntity.type(
            '${root.path}/$path',
            followLinks: false,
          ) !=
          FileSystemEntityType.file) {
        continue;
      }
      final source = await storage.readText(path);
      final note = scanNote(path, source);
      var next = source;
      final existing = note.properties['transcript'];
      if (existing is! String || existing.isEmpty) {
        next = replaceNoteProperty(next, 'transcript', transcript);
      }
      final links = workLogLinks(note.properties['prs']);
      final merged = {...links, ...prs}.toList();
      if (merged.length != links.length) {
        next = replaceNoteProperty(next, 'prs', merged);
      }
      if (next == source) continue;
      guardNoteWrite(path, utf8.encode(next));
      await storage.writeText(path, next);
      changed++;
    } on Object catch (error) {
      stderr.writeln('session-log: $path not updated: $error');
    }
  }
  return changed;
}

/// The ID of the project note in `projects/` titled [title] (case ignored).
Future<String?> _projectIdByTitle(Directory root, String title) async {
  await for (final (:path, :source) in readNoteFiles(root)) {
    if (!path.startsWith('projects/')) continue;
    final note = scanNote(path, source);
    if (note.title.toLowerCase() == title.toLowerCase()) return note.id;
  }
  return null;
}

Future<int> _vaultHealth(List<String> args) async {
  if (args.length != 1 || args.single.startsWith('--')) {
    throw _UsageException('vault-health requires <vault>');
  }
  final root = Directory(args.single).absolute;
  final report = await healReport(root);
  stdout.writeln(
    'Scanned ${report['scanned']} notes; ${report['automatic']} automatic '
    'repairs wait for `heal --apply`, ${report['cards']} cards',
  );
  if (report['refused'] case final reason?) {
    stdout.writeln('links and formatting not checked: $reason');
  }
  for (final issue in report['issues'] as List) {
    stdout.writeln('${issue['code']}: ${issue['path']}');
  }
  return 0;
}

/// `--apply` needs the app closed and copies each page it changes to
/// `<app folder>/backups/mentions-<stamp>/` first.
Future<int> _migrateMentions(List<String> args) async {
  final apply = args.remove('--apply');
  if (args.length != 1 || args.single.startsWith('--')) {
    throw _UsageException('migrate-mentions requires <vault> [--apply]');
  }
  final root = withoutEndSlash(Directory(args.single).absolute);
  final storage = LocalVaultStorage(root);
  if ((await inspectVaultStorage(storage)).kind !=
      VaultStorageKind.validVault) {
    throw StateError('Anthorum vault marker is missing or invalid');
  }
  if (apply && _appIsOpen('migrate-mentions')) return 1;
  final backup = NoteBackup('mentions');
  final files = await root
      .list(recursive: true, followLinks: false)
      .where((e) {
        if (e is! File || !e.path.endsWith('.typ')) return false;
        final relative = e.path.substring(root.path.length + 1);
        return !relative
            .split(Platform.pathSeparator)
            .any((part) => part.startsWith('_system') || part.startsWith('.'));
      })
      .cast<File>()
      .toList();
  files.sort((a, b) => a.path.compareTo(b.path));
  for (final file in files) {
    final relative = file.path
        .substring(root.path.length + 1)
        .replaceAll(Platform.pathSeparator, '/');
    final String source;
    try {
      source = utf8.decode(await file.readAsBytes());
    } on FormatException {
      stderr.writeln('$relative | skipped: not readable as text');
      continue;
    }
    final marker = RegExp(
      r'^// tylog:auto-entities\r?\n== Mentions\r?\n',
      multiLine: true,
    ).firstMatch(source);
    if (marker == null) continue;
    final lines = source.substring(marker.end).split('\n');
    final entries = <String>[];
    var count = 0;
    while (count < lines.length &&
        (lines[count].trim().isEmpty ||
            RegExp(
              r'^\s*(?:[-+*]\s*)?#(?:tylog|anthorum)\.(?:ref-note|tag)\(',
            ).hasMatch(lines[count]))) {
      entries.add(lines[count++]);
    }
    final tail = lines.skip(count).join('\n');
    var body = source.substring(0, marker.start);
    final added = <String>[],
        dropped = <String>[],
        moved = <String>[],
        remaining = <String>[];
    for (final line in entries) {
      final link = RegExp(
        r'^\s*[-+*]\s*#(?:tylog|anthorum)\.ref-note\("([^"\\]+)"\)\[([^\[\]]+)\]\s*\r?$',
      ).firstMatch(line);
      final tagLine = RegExp(
        r'^\s*(?:#(?:tylog|anthorum)\.tag\("[^"\\]+"\)\s*)+\r?$',
      ).hasMatch(line);
      if (link != null) {
        final id = link[1]!, surface = link[2]!;
        if (scanNote(relative, body).outgoingLinks.contains(id)) {
          dropped.add(id);
          continue;
        }
        final target = NoteRef(
          id: id,
          path: '',
          title: surface,
          outgoingLinks: const [],
        );
        var next = body;
        for (var i = 0; i < body.split('\n').length && next == body; i++) {
          next = linkMentionInline(
            body,
            EnrichMention(surface: surface, type: '', line: i + 1),
            target,
          );
        }
        if (next != body) {
          body = next;
          added.add(id);
          continue;
        }
      } else if (tagLine) {
        final tags = RegExp(
          r'#(?:tylog|anthorum)\.tag\("([^"\\]+)"\)',
        ).allMatches(line).map((m) => m[1]!).toList();
        final next = addEnrichHeaderTags(body, relative, tags);
        if (next != body ||
            tags.every((t) => scanNote(relative, body).tags.contains(t))) {
          body = next;
          moved.addAll(tags);
          continue;
        }
      }
      if (line.trim().isNotEmpty) remaining.add(line);
    }
    final result =
        '$body${remaining.isEmpty ? '' : '${source.substring(marker.start, marker.end)}${remaining.join('\n')}\n'}$tail';
    stdout.writeln(
      '$relative | links to add inline: ${added.join(', ')} | links dropped as already inline: ${dropped.join(', ')} | tags moved to header: ${moved.join(', ')} | retained: ${remaining.join('; ')}',
    );
    if (apply && result != source) {
      await backup.keep(relative, source);
      await replaceNoteIfUnchanged(storage, relative, source, result);
    }
  }
  if (await backup.folder.exists()) {
    stdout.writeln('Backup: ${backup.folder.path}');
  }
  return 0;
}

/// Says first what became of the requests that nobody waited for (`--later`).
Future<int?> _pageCommand(String command, List<String> args) async {
  final vault = args.where((arg) => !arg.startsWith('--')).firstOrNull;
  if (vault != null) await tellRefusals(Directory(vault).absolute);
  return runPageCommand(command, args);
}

/// Says to quit Anthorum when it runs: it may hold a page open and save it
/// over what [command] writes.
bool _appIsOpen(String command) {
  if (!anthorumAppRunning()) return false;
  stderr.writeln('$command: quit Anthorum first (it may hold a page open)');
  return true;
}

/// Repairs pages damaged by the 2026-11-13 bulk merge and Logseq property
/// lines stranded below a heading ([repairMergeResidue]). Dry run by default.
/// `--apply` needs the app closed, backs every page up to
/// `<app folder>/backups/repair-merges-<stamp>/` and puts back a page that
/// compiled before and not after.
Future<int> _repairMerges(List<String> args) async {
  final apply = args.remove('--apply');
  String? only;
  final onlyAt = args.indexOf('--only');
  if (onlyAt >= 0) {
    if (onlyAt + 1 >= args.length) {
      throw _UsageException('--only requires a vault-relative path');
    }
    only = args[onlyAt + 1];
    args.removeRange(onlyAt, onlyAt + 2);
  }
  if (args.length != 1 || args.single.startsWith('--')) {
    throw _UsageException(
      'repair-merges requires <vault> [--apply] [--only PATH]',
    );
  }
  final root = Directory(args.single).absolute;
  final storage = LocalVaultStorage(root);
  if ((await inspectVaultStorage(storage)).kind !=
      VaultStorageKind.validVault) {
    throw StateError('Anthorum vault marker is missing or invalid');
  }
  if (apply && _appIsOpen('repair-merges')) return 1;
  final backup = NoteBackup('repair-merges');
  var pages = 0, markers = 0, headings = 0, properties = 0, reverted = 0;
  for (final folder in noteFolders) {
    final directory = Directory('${root.path}/$folder');
    if (!await directory.exists()) continue;
    final files = await directory
        .list(recursive: true, followLinks: false)
        .where((e) => e is File && e.path.endsWith('.typ'))
        .cast<File>()
        .toList();
    files.sort((a, b) => a.path.compareTo(b.path));
    for (final file in files) {
      final relative = file.path
          .substring(root.path.length + 1)
          .replaceAll(Platform.pathSeparator, '/');
      if (only != null && relative != only) continue;
      final String source;
      try {
        source = await file.readAsString();
      } on FileSystemException {
        continue;
      } on FormatException {
        continue;
      }
      final repair = repairMergeResidue(source, path: relative);
      if (repair == null) continue;
      pages++;
      markers += repair.markers;
      headings += repair.headings;
      properties += repair.propertyLines;
      stdout.writeln(
        '$relative | merge notes ${repair.markers} | repeated titles ${repair.headings} | property lines ${repair.propertyLines}'
        '${repair.addedTags.isEmpty ? '' : ' | tags + ${repair.addedTags.join(', ')}'}'
        '${repair.addedAliases.isEmpty ? '' : ' | aliases + ${repair.addedAliases.join(', ')}'}',
      );
      if (!apply) continue;
      final compiledBefore = await typstCompiles(root, relative);
      await backup.keep(relative, source);
      await replaceNoteIfUnchanged(storage, relative, source, repair.source);
      if (compiledBefore && !await typstCompiles(root, relative)) {
        await replaceNoteIfUnchanged(storage, relative, repair.source, source);
        reverted++;
        stdout.writeln('$relative | put back: did not compile after repair');
      }
    }
  }
  stdout.writeln(
    'repair-merges ${apply ? 'applied' : 'dry-run'}: $pages pages, '
    '$markers merge notes, $headings repeated titles, $properties property lines'
    '${apply ? ', $reverted put back, backup ${backup.folder.path}' : ''}',
  );
  return 0;
}

Future<int> _addNote(List<String> args) async {
  if (args.length < 2 || args.take(2).any((arg) => arg.startsWith('--'))) {
    throw _UsageException('add-note requires <vault> and <file>');
  }
  final options = <String, String>{};
  for (var i = 2; i < args.length; i += 2) {
    if (!const {'--id', '--title'}.contains(args[i]) ||
        i + 1 >= args.length ||
        options.containsKey(args[i])) {
      throw _UsageException('Invalid add-note option: ${args[i]}');
    }
    options[args[i]] = args[i + 1];
  }
  final vault = Directory(args.first).absolute;
  if ((await inspectVaultStorage(LocalVaultStorage(vault))).kind !=
      VaultStorageKind.validVault) {
    throw StateError('Anthorum vault marker is missing or invalid');
  }
  final note = await addNote(
    vault,
    File(args[1]),
    id: options['--id'],
    title: options['--title'],
  );
  stdout.writeln('${note.path}\n${note.id}');
  return 0;
}

Future<int> _importContacts(List<String> args) async {
  final write = args.remove('--write');
  final options = <String, String>{};
  for (var i = 0; i < args.length; i += 2) {
    if (!const {'--vault', '--file'}.contains(args[i]) ||
        i + 1 >= args.length ||
        args[i + 1].startsWith('--') ||
        options.containsKey(args[i])) {
      throw _UsageException('Invalid import-contacts option: ${args[i]}');
    }
    options[args[i]] = args[i + 1];
  }
  if (options.length != 2) {
    throw _UsageException('import-contacts requires --vault and --file');
  }
  final vault = Directory(options['--vault']!).absolute;
  if ((await inspectVaultStorage(LocalVaultStorage(vault))).kind !=
      VaultStorageKind.validVault) {
    throw StateError('Anthorum vault marker is missing or invalid');
  }
  final result = await importContacts(
    vault,
    File(options['--file']!),
    write: write,
  );
  stdout.writeln(
    '${write ? 'Created' : 'Would create'} ${result.created}; skipped ${result.skipped}',
  );
  return 0;
}

Future<int> _clusterDiff(List<String> args) async {
  final options = <String, String>{};
  for (var i = 0; i < args.length; i += 2) {
    if (!const {'--vault', '--from', '--to'}.contains(args[i]) ||
        i + 1 >= args.length ||
        args[i + 1].startsWith('--') ||
        options.containsKey(args[i])) {
      throw _UsageException('Invalid cluster-diff option: ${args[i]}');
    }
    options[args[i]] = args[i + 1];
  }
  if (options.length != 3) {
    throw _UsageException('cluster-diff requires --vault, --from and --to');
  }
  final storage = LocalVaultStorage(Directory(options['--vault']!).absolute);
  stdout.writeln(
    await clusterDiffReport(storage, options['--from']!, options['--to']!),
  );
  return 0;
}

Future<int> _evalLinks(List<String> args) async {
  final withOntology = args.contains('--ontology');
  final perSource = args.contains('--per-source');
  final ambiguous = args.contains('--ambiguous');
  final ask = args.contains('--ask');
  args = [...args]
    ..remove('--ask')
    ..remove('--ontology')
    ..remove('--per-source')
    ..remove('--ambiguous');
  final options = <String, String>{};
  for (var i = 0; i < args.length; i += 2) {
    if (!const {
          '--vault',
          '--gold',
          '--sample',
          '--out',
          '--ledger-before',
        }.contains(args[i]) ||
        i + 1 >= args.length ||
        args[i + 1].startsWith('--') ||
        options.containsKey(args[i])) {
      throw _UsageException('Invalid eval-links option: ${args[i]}');
    }
    options[args[i]] = args[i + 1];
  }
  final sample = options['--sample'];
  final count = sample == null ? null : int.tryParse(sample);
  if (options['--vault'] == null ||
      (sample == null &&
          (options['--gold'] == null || ask != (options['--out'] != null))) ||
      (sample != null &&
          (count == null || count <= 0 || options['--out'] == null))) {
    throw _UsageException(
      'eval-links requires --vault and --gold (with --ask also --out), '
      'or --sample N --out',
    );
  }
  final storage = LocalVaultStorage(Directory(options['--vault']!).absolute);
  final index = await loadVaultIndex(storage);
  if (index == null) {
    throw StateError('No readable vault index; run anthorum index first');
  }
  if (count != null) {
    final rows = await sampleLinks(storage, index, count, ambiguous: ambiguous);
    await _writeOut(
      options['--out']!,
      utf8.encode('${rows.map(jsonEncode).join('\n')}\n'),
    );
    stdout.writeln('Wrote ${rows.length} mentions to ${options['--out']}');
  } else if (ask) {
    final (:rows, :leftOut) = await linkQuestions(
      storage,
      index,
      await File(options['--gold']!).readAsString(),
      ledgerBefore: options['--ledger-before'],
    );
    await writeFileAtomic(
      File(options['--out']!),
      utf8.encode(rows.map((row) => '${jsonEncode(row)}\n').join()),
    );
    stdout.writeln('To ask: ${rows.length} mentions, in ${options['--out']}');
    for (final MapEntry(key: reason, value: count) in leftOut.entries) {
      stdout.writeln('Left out, $reason: $count');
    }
  } else {
    stdout.write(
      await evaluateLinks(
        storage,
        index,
        await File(options['--gold']!).readAsString(),
        ontology: withOntology ? (await loadOntology(storage)).ontology : null,
        ledgerBefore: options['--ledger-before'],
        perSource: perSource,
      ),
    );
  }
  return 0;
}

/// Per class: how much decision data exists, and what is missing before the
/// class can be suggested for a small model.
Future<int> _slmReadiness(List<String> args) async {
  if (args.length != 2 || args.first != '--vault') {
    throw _UsageException('slm-readiness requires --vault');
  }
  final storage = LocalVaultStorage(Directory(args[1]).absolute);
  final index = await loadVaultIndex(storage);
  if (index == null) {
    throw StateError('No readable vault index; run anthorum index first');
  }
  stdout.write(
    slmReadinessReport(
      classReadiness(
        index,
        await loadEnrichFeedback(storage),
        (await loadOntology(storage)).ontology,
      ),
    ),
  );
  return 0;
}

/// Writes one field of application as files; see [exportDomain].
Future<int> _exportDomain(List<String> args) async {
  final options = {
    for (var i = 0; i + 1 < args.length; i += 2) args[i]: args[i + 1],
  };
  if (args.length.isOdd ||
      !const {'--vault', '--id', '--out'}.every(options.containsKey) ||
      options.keys.any(
        (key) => !const {'--vault', '--id', '--out', '--class'}.contains(key),
      )) {
    throw _UsageException('export-domain requires --vault, --id and --out');
  }
  final storage = LocalVaultStorage(Directory(options['--vault']!).absolute);
  final index = await loadVaultIndex(storage);
  if (index == null) {
    throw StateError('No readable vault index; run anthorum index first');
  }
  final files = await exportDomain(
    storage,
    index,
    options['--id']!,
    onlyClass: options['--class'],
  );
  final out = await Directory(options['--out']!).create(recursive: true);
  for (final entry in files.entries) {
    await _writeOut('${out.path}/${entry.key}', utf8.encode(entry.value));
  }
  stdout.writeln('Wrote ${files.keys.join(', ')} to ${out.path}');
  return 0;
}

Future<int> _packBuild(List<String> args) async {
  final options = <String, String>{};
  var dryRun = false;
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--dry-run' && !dryRun) {
      dryRun = true;
    } else if (const {'--vault', '--spec', '--out'}.contains(arg) &&
        !options.containsKey(arg) &&
        i + 1 < args.length &&
        !args[i + 1].startsWith('--')) {
      options[arg] = args[++i];
    } else {
      throw _UsageException('pack-build requires --vault, --spec and --out');
    }
  }
  if (options.length != 3) {
    throw _UsageException('pack-build requires --vault, --spec and --out');
  }
  final ClassPackSpec spec;
  try {
    final json =
        jsonDecode(await File(options['--spec']!).readAsString())
            as Map<String, dynamic>;
    spec = ClassPackSpec(
      id: json['id'] as String,
      name: json['name'] as String,
      sourceMarkers: (json['source_markers'] as List).cast<String>(),
      unit: (json['unit'] as String?) ?? 'notes',
      lang: json['lang'] as String?,
      description: json['description'] as String?,
    );
    if (spec.sourceMarkers.isEmpty ||
        spec.sourceMarkers.any((marker) => marker.isEmpty)) {
      throw const FormatException('Empty source markers');
    }
  } on Object {
    throw _UsageException('pack-build requires a readable, valid spec');
  }
  final storage = LocalVaultStorage(Directory(options['--vault']!).absolute);
  final index = await loadVaultIndex(storage);
  if (index == null) {
    throw StateError('No readable vault index; run anthorum index first');
  }
  final pack = await buildClassPack(storage, index, spec);
  if (!dryRun) await _writeOut(options['--out']!, pack.zip);
  final plan = pack.plan;
  stdout.writeln(
    '${spec.id} 1.0.0: ${plan.notePaths.length} notes, '
    '${plan.assetPaths.length} assets, ${plan.externalLinks.length} external links',
  );
  if (dryRun) {
    for (final path in plan.notePaths) {
      stdout.writeln(path);
    }
    for (final link in plan.externalLinks) {
      stdout.writeln('${link.fromPath} -> ${link.target}');
    }
  }
  return 0;
}

/// Packs a whole folder as a vault pack, file bytes unchanged; dotfiles and
/// links are left out.
Future<int> _packVault(List<String> args) async {
  const usage =
      'pack-vault <folder> <id> <name> <version> <out.anthorumpack> '
      '[--requires-app ">=x.y.z"] [--description text]';
  if (args.length < 5) throw _UsageException(usage);
  final options = <String, String>{};
  for (var i = 5; i < args.length; i++) {
    if (const {'--requires-app', '--description'}.contains(args[i]) &&
        i + 1 < args.length) {
      options[args[i]] = args[++i];
    } else {
      throw _UsageException(usage);
    }
  }
  final requiresApp = options['--requires-app'];
  // No app version satisfies a malformed one, so such a pack never installs.
  if (!appSatisfies(requiresApp, '999999999.0.0')) throw _UsageException(usage);
  final files = <String, Uint8List>{};
  Future<void> add(Directory dir, String prefix) async {
    await for (final entry in dir.list(followLinks: false)) {
      final name = entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
      if (name.startsWith('.')) continue;
      if (entry is Directory) {
        await add(entry, '$prefix$name/');
      } else if (entry is File) {
        files['$prefix$name'] = await entry.readAsBytes();
      }
    }
  }

  await add(Directory(args[0]), '');
  final Uint8List bytes;
  final ModulePack pack;
  try {
    bytes = buildVaultPack(
      id: args[1],
      name: args[2],
      version: args[3],
      files: files,
      requiresApp: requiresApp,
      description: options['--description'],
    );
    pack = ModulePack.parse({
      for (final f in ZipDecoder().decodeBytes(bytes))
        if (f.isFile) f.name: f.content,
    });
  } on FormatException catch (error) {
    stderr.writeln('invalid: ${error.message}');
    return 1;
  }
  await _writeOut(args[4], bytes);
  stdout.writeln(
    '${pack.id} ${pack.version}: ${pack.files.length} files, '
    'sha256 ${sha256.convert(bytes)}',
  );
  return 0;
}

/// Cuts a piece of the vault's AI settings into an AI setup pack
/// (ai_pack.dart): server addresses and task routing only, never keys.
Future<int> _aiPack(List<String> args) async {
  const usage =
      'ai-pack <vault> <id> <name> <out.anthorumpack> '
      '[--connections a,b] [--tasks screenshots,transcribe] [--version V]';
  if (args.length < 4) throw _UsageException(usage);
  final options = <String, String>{};
  for (var i = 4; i < args.length; i++) {
    if (const {'--connections', '--tasks', '--version'}.contains(args[i]) &&
        i + 1 < args.length) {
      options[args[i]] = args[++i];
    } else {
      throw _UsageException(usage);
    }
  }
  Set<String>? list(String key) =>
      options[key]?.split(',').map((s) => s.trim()).toSet();
  final storage = LocalVaultStorage(Directory(args[0]).absolute);
  final path = await storage.exists(aiSettingsLocalFile)
      ? aiSettingsLocalFile
      : aiSettingsFile;
  if (!await storage.exists(path)) {
    stderr.writeln('No AI settings in this vault ($aiSettingsFile)');
    return 1;
  }
  final piece = aiSettingsPieceFrom(
    Map<String, Object?>.from(jsonDecode(await storage.readText(path)) as Map),
    connections: list('--connections'),
    tasks: list('--tasks'),
  );
  if (piece.isEmpty) {
    stderr.writeln('Nothing to share: no matching servers or tasks');
    return 1;
  }
  final bytes = buildAiSettingsPack(
    id: args[1],
    name: args[2],
    version: options['--version'] ?? '1.0.0',
    piece: piece,
  );
  ModulePack.parse({
    for (final f in ZipDecoder().decodeBytes(bytes))
      if (f.isFile) f.name: f.content,
  });
  await _writeOut(args[3], bytes);
  stdout.writeln(
    '${args[1]}: ${(piece['connections'] as List?)?.length ?? 0} servers, '
    'tasks ${((piece['tasks'] as Map?)?.keys ?? const []).join(', ')}',
  );
  return 0;
}

/// Builds a `.anthorumshare` from the vault's `_system/shares/<id>.json`
/// (docs/sharing.md). Reads the vault; writes only the owner id on first use
/// and, unless --dry-run, the record's new version.
Future<int> _shareBuild(List<String> args) async {
  if (args.length < 3) {
    throw _UsageException(
      'share-build <vault> <share-id> <out.anthorumshare> [--owner NAME] '
      '[--recipient age1…]… [--passphrase P] [--dry-run]',
    );
  }
  final storage = LocalVaultStorage(Directory(args[0]).absolute);
  final id = args[1];
  String? owner;
  var dryRun = false;
  String? passphrase;
  final recipients = <String>[];
  final rest = args.skip(3).toList();
  for (var i = 0; i < rest.length; i++) {
    if (rest[i] == '--dry-run') {
      dryRun = true;
    } else if (rest[i] == '--owner' && i + 1 < rest.length) {
      owner = rest[++i];
    } else if (rest[i] == '--recipient' &&
        i + 1 < rest.length &&
        isAgeRecipient(rest[i + 1])) {
      recipients.add(rest[++i]);
    } else if (rest[i] == '--passphrase' && i + 1 < rest.length) {
      passphrase = rest[++i];
    } else {
      throw _UsageException('Unknown share-build option: ${rest[i]}');
    }
  }
  if (!isValidShareId(id) || !await storage.exists(shareRecordPath(id))) {
    throw _UsageException('No share record ${shareRecordPath(id)}');
  }
  final record = ShareRecord.fromJson(
    jsonDecode(await storage.readText(shareRecordPath(id)))
        as Map<String, Object?>,
  );
  if (recipients.isNotEmpty && passphrase != null) {
    throw _UsageException(
      'Give --recipient or --passphrase, not both: a share file is locked '
      'one way',
    );
  }
  if (!record.password && (recipients.isNotEmpty || passphrase != null)) {
    throw _UsageException(
      'The share $id is set to be sent without a password, so the file would '
      'not be locked. Turn its password on in the app, or leave out '
      '--recipient and --passphrase',
    );
  }
  // As the app reads it: without spaces at its ends.
  passphrase = _passphrase(passphrase)?.trim();
  if (passphrase?.isEmpty ?? false) {
    throw _UsageException('The passphrase is empty');
  }
  final index = await loadVaultIndex(storage);
  if (index == null) {
    throw StateError('No readable vault index; run anthorum index first');
  }
  final now = DateTime.now().toUtc();
  final package = await buildSharePackage(
    storage,
    index,
    record,
    ownerId: await ensureShareOwnerId(storage, save: !dryRun),
    ownerName: owner ?? record.from,
    builtAt: now,
  );
  final plan = package.plan;
  stdout.writeln(
    '${record.id} v${package.manifest['version']}: ${plan.notes.length} notes, '
    '${plan.assetPaths.length} assets, ${plan.boardPaths.length} boards, '
    '${package.cutLinks.length} links cut, '
    '${plan.limitedPeople.length} living people limited',
  );
  for (final warning in package.warnings) {
    stdout.writeln('warning: ${warning.name}');
  }
  if (dryRun) {
    for (final path in plan.notePaths) {
      stdout.writeln(path);
    }
    return 0;
  }
  var bytes = package.zip;
  if (record.password) {
    if (recipients.isEmpty && passphrase == null) {
      passphrase = generateSharePassphrase();
      stdout.writeln('passphrase: $passphrase');
    }
    bytes = await lockSharePackage(
      bytes,
      recipients: recipients,
      passphrase: passphrase,
    );
  }
  await _writeOut(args[2], bytes);
  await writeShareRecord(
    storage,
    record.copyWith(
      version: package.manifest['version'] as int,
      builtAt: now.toIso8601String(),
    ),
  );
  return 0;
}

/// The passphrase given on the command line; `-` reads it from the first line
/// of standard input, so that it is not in the shell's history.
String? _passphrase(String? given) {
  if (given != '-') return given;
  final line = stdin.readLineSync() ?? '';
  if (line.isEmpty) throw _UsageException('No passphrase on standard input');
  return line;
}

/// Opens a `.anthorumshare` into a shared-space folder (created when missing).
Future<int> _shareOpen(List<String> args) async {
  if (args.length < 2) {
    throw _UsageException(
      'share-open <file.anthorumshare> <space-dir> [--identity FILE] [--passphrase P]',
    );
  }
  final identities = <AgeIdentity>[];
  String? passphrase;
  final rest = args.skip(2).toList();
  for (var i = 0; i < rest.length; i++) {
    if (rest[i] == '--identity' && i + 1 < rest.length) {
      for (final line in await File(rest[++i]).readAsLines()) {
        if (line.startsWith('AGE-SECRET-KEY-')) {
          identities.add(await AgeIdentity.parse(line));
        }
      }
    } else if (rest[i] == '--passphrase' && i + 1 < rest.length) {
      passphrase = rest[++i];
    } else {
      throw _UsageException('Unknown share-open option: ${rest[i]}');
    }
  }
  passphrase = _passphrase(passphrase);
  final SharePackageContents contents;
  try {
    contents = await readShareFile(
      await File(args[0]).readAsBytes(),
      identities: identities,
      passphrase: passphrase,
    );
  } on FormatException catch (error) {
    stderr.writeln('invalid: ${error.message}');
    return 1;
  } on AgeNoMatch catch (error) {
    stderr.writeln('locked: $error');
    return 1;
  }
  final dir = Directory(args[1])..createSync(recursive: true);
  final result = await installShare(LocalVaultStorage(dir.absolute), contents);
  stdout.writeln(
    '${contents.id} v${contents.version}: ${result.written.length} written, '
    '${result.removed.length} removed, ${result.keptEdited.length} kept',
  );
  return 0;
}

/// Builds a `.anthorumreview` from a shared space's `mine/reviews/` notes.
Future<int> _reviewBuild(List<String> args) async {
  if (args.length != 4) {
    throw _UsageException(
      'review-build <space-dir> <out.anthorumreview> <reviewer name> <reviewer-id>',
    );
  }
  final ReviewPackage package;
  try {
    package = await buildReviewPackage(
      LocalVaultStorage(Directory(args[0]).absolute),
      reviewer: args[2],
      reviewerId: args[3],
      builtAt: DateTime.now(),
    );
  } on StateError catch (error) {
    stderr.writeln(error.message);
    return 1;
  }
  await _writeOut(args[1], package.zip);
  stdout.writeln('${package.paths.length} review notes -> ${args[1]}');
  return 0;
}

/// Builds a `.anthorumsync` of a member's edits in a group space (GW.1).
Future<int> _groupSyncBuild(List<String> args) async {
  if (args.length != 3) {
    throw _UsageException(
      'group-sync-build <space-dir> <member-id> <out.anthorumsync>',
    );
  }
  final storage = LocalVaultStorage(Directory(args[0]).absolute);
  try {
    final bundle = await buildGroupBundle(
      storage,
      memberId: args[1],
      now: DateTime.now(),
    );
    await _writeOut(args[2], bundle.zip);
    await markGroupBundleSent(storage, bundle);
    stdout.writeln('${bundle.changes.length} changes -> ${args[2]}');
    return 0;
  } on StateError catch (error) {
    stderr.writeln(error.message);
    return 1;
  }
}

/// Applies a `.anthorumsync` to a group space: new changes once, keep-both copies
/// where both sides edited.
Future<int> _groupSyncOpen(List<String> args) async {
  if (args.length != 2) {
    throw _UsageException('group-sync-open <file.anthorumsync> <space-dir>');
  }
  try {
    final result = await applyGroupBundle(
      LocalVaultStorage(Directory(args[1]).absolute),
      await File(args[0]).readAsBytes(),
      now: DateTime.now(),
    );
    stdout.writeln(
      '${result.applied.length} applied, ${result.skipped.length} already here, '
      '${result.kept.length} kept both',
    );
    for (final copy in result.kept) {
      stdout.writeln('  kept both: $copy');
    }
    return 0;
  } on FormatException catch (error) {
    stderr.writeln('invalid: ${error.message}');
    return 1;
  } on StateError catch (error) {
    stderr.writeln(error.message);
    return 1;
  }
}

/// Installs a `.anthorumreview` into the owner's vault under `notes/reviews/from-…/`.
Future<int> _reviewOpen(List<String> args) async {
  if (args.length != 2) {
    throw _UsageException('review-open <file.anthorumreview> <vault>');
  }
  final storage = LocalVaultStorage(Directory(args[1]).absolute);
  try {
    final contents = parseReviewPackage(await File(args[0]).readAsBytes());
    final result = await installReview(
      storage,
      contents,
      ownerId: await ensureShareOwnerId(storage),
    );
    stdout.writeln(
      '${result.folder}: ${result.written.length} notes, '
      '${result.annotations} annotations, ${result.removed.length} removed',
    );
    return 0;
  } on FormatException catch (error) {
    stderr.writeln('invalid: ${error.message}');
    return 1;
  } on StateError catch (error) {
    stderr.writeln(error.message);
    return 1;
  }
}

/// Checks a `.anthorumpack` against docs/modules/PACK-SPEC.md: manifest, hashes,
/// paths, and that notes import nothing but the tylog helper (the in-app
/// compile has no other files).
Future<int> _packValidate(List<String> args) async {
  if (args.length != 1) throw _UsageException('pack-validate takes one pack');
  final zip = ZipDecoder().decodeBytes(await File(args.single).readAsBytes());
  final entries = {
    for (final f in zip.files)
      if (f.isFile) f.name: Uint8List.fromList(f.content),
  };
  final ModulePack pack;
  try {
    pack = ModulePack.parse(entries);
  } on FormatException catch (error) {
    stderr.writeln('invalid: ${error.message}');
    return 1;
  }
  var problems = 0;
  for (final entry in pack.files.entries) {
    if (!entry.key.endsWith('.typ')) continue;
    for (final line in utf8.decode(entry.value).split('\n')) {
      final m = RegExp(r'^\s*#import\s+"([^"]+)"').firstMatch(line);
      if (m != null &&
          m[1] != '/_system/tylog.typ' &&
          m[1] != '/_system/anthorum.typ') {
        stderr.writeln('${entry.key}: unsupported import ${m[1]}');
        problems++;
      }
    }
  }
  stdout.writeln(
    '${pack.id} ${pack.version}: ${pack.files.length} files, $problems problems',
  );
  stdout.writeln('kind: ${pack.kind}');
  if (pack.requiresBuiltin.isNotEmpty || pack.requiresApp != null) {
    stdout.writeln(
      'requires: ${[...pack.requiresBuiltin, if (pack.requiresApp != null) 'app ${pack.requiresApp}'].join(', ')}',
    );
  }
  return problems == 0 ? 0 : 1;
}

Future<int> _init(List<String> args) async {
  if (args.length > 1) throw _UsageException('init accepts one vault path');
  final root = Directory(args.firstOrNull ?? '.').absolute;
  final assets = await _RepositoryAssets.load();
  await initializeVaultStorage(
    LocalVaultStorage(root),
    managedFiles: assets.managedFiles,
    currentHelper: assets.currentHelper,
    legacyHelper: assets.legacyHelper,
    onSyncExcludesFailed: _sayExcludesFailed,
  );
  stdout.writeln('Initialized Anthorum v5 vault at ${root.path}');
  stdout.writeln(_packageHint);
  return 0;
}

Future<int> _index(List<String> args) async {
  final force = args.remove('--force');
  if (args.length > 1 || args.any((arg) => arg.startsWith('--'))) {
    throw _UsageException('index accepts [vault] [--force]');
  }
  final root = Directory(args.firstOrNull ?? '.').absolute;
  final storage = LocalVaultStorage(root);
  await _openVault(storage);
  // The same routine the app's worker and the background service run: scan,
  // write the index, publish this machine's donor, rebuild search, sweep the
  // leftovers. Indexing on a desktop is minutes of Typst compiles that every
  // other device would otherwise repeat for itself, so the donor is the whole
  // point of running it here — and until this shared it, the CLI published one
  // but never *consumed* the peers', and never swept.
  final maintenance = VaultMaintenance(storage, publishDonor: true);
  final deviceId = await _cliDeviceId();
  late final VaultIndex index;
  await for (final event in maintenance.run(
    inspector: CliTypstInspector(root),
    force: force,
    deviceId: deviceId,
    // Nothing here renders a problems report; `anthorum doctor` is the command
    // that does, and it prints them.
    validate: false,
    flushSearchOnFinish: true,
  )) {
    switch (event) {
      case MaintenanceIndexed(index: final built):
        index = built;
      case MaintenanceSwept(:final deleted):
        if (deleted > 0) stdout.writeln('Swept $deleted leftover file(s)');
      default:
        break;
    }
  }
  stdout.writeln(
    'Indexed ${index.notes.length} notes and ${index.tasks.length} tasks '
    '(${index.problems.length} warnings); published donor $deviceId',
  );
  for (final problem in index.problems) {
    stderr.writeln(
      '${problem.severity.name}: ${problem.subject}: ${problem.message}',
    );
  }
  return 0;
}

/// New text calls the helper by the name of the vault a command works on.
/// Stops for a vault of a newer format, whatever the command does with it.
Future<void> _loadHelperName(List<String> args) async {
  for (final path in [...args, Directory.current.path]) {
    if (path.startsWith('--') || !FileSystemEntity.isDirectorySync(path)) {
      continue;
    }
    final storage = LocalVaultStorage(await _vaultRoot(Directory(path)));
    await storage.checkVaultFormat(fresh: true);
    if (await storage.exists(helperNamePath)) {
      return loadHelperName(storage);
    }
  }
}

Future<int> _renameHelper(List<String> args) async {
  String? to, backup;
  final paths = <String>[];
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--to' && i + 1 < args.length) {
      to = args[++i];
    } else if (args[i] == '--backup' && i + 1 < args.length) {
      backup = args[++i];
    } else {
      paths.add(args[i]);
    }
  }
  if (paths.length != 1 ||
      paths.single.startsWith('--') ||
      (to != null && !helperNames.contains(to))) {
    throw _UsageException(
      'rename-helper <vault> [--to tylog|anthorum] [--backup <dir>]',
    );
  }
  final root = Directory(paths.single).absolute;
  final storage = LocalVaultStorage(root);
  if ((await inspectVaultStorage(storage)).kind !=
      VaultStorageKind.validVault) {
    throw _UsageException('${root.path} is not an Anthorum vault');
  }
  final backupFolder = backup == null ? null : Directory(backup).absolute;
  if (backupFolder != null &&
      '${backupFolder.path}/'.startsWith('${root.path}/')) {
    throw _UsageException('The backup folder must be outside the vault');
  }
  final name = to ?? newHelperName;
  if (backupFolder != null) await _openVault(storage);
  final result = await renameVaultHelper(root, to: name, backup: backupFolder);
  stdout.writeln(
    '${result.changed} of ${result.notes} notes '
    '${backup == null ? 'would call' : 'now call'} the helper `$name`',
  );
  for (final path in result.left) {
    stdout.writeln('the other name stays in code or a comment: $path');
  }
  for (final entry in result.skipped.entries) {
    stdout.writeln('skipped, ${entry.value}: ${entry.key}');
  }
  return result.skipped.isEmpty ? 0 : 1;
}

/// Moves a project into a vault of its own, or back. Without --write it only
/// says what would go.
Future<int> _projectMove(List<String> args) async {
  const usage =
      'project-move <vault> <project> <own-vault> [--also PATH]… '
      '[--without PATH]… [--copy | --back] [--write]';
  final given = <String>[];
  final also = <String>{}, without = <String>{};
  var copy = false, back = false, write = false;
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--also' when i + 1 < args.length:
        also.add(args[++i]);
      case '--without' when i + 1 < args.length:
        without.add(args[++i]);
      case '--copy':
        copy = true;
      case '--back':
        back = true;
      case '--write':
        write = true;
      case final value when !value.startsWith('--'):
        given.add(value);
      default:
        throw _UsageException(usage);
    }
  }
  if (given.length != 3 || copy && back) throw _UsageException(usage);
  final root = Directory(given[0]).absolute, own = Directory(given[2]).absolute;
  final main = LocalVaultStorage(root), target = LocalVaultStorage(own);
  if ((await inspectVaultStorage(main)).kind != VaultStorageKind.validVault) {
    throw _UsageException('${root.path} is not an Anthorum vault');
  }
  final index = await scanVaultStorage(
    main,
    previous: await loadVaultIndex(main),
  );
  final project = index.notes
      .where((n) => n.id == given[1] || n.path == given[1])
      .firstOrNull;
  final found =
      project ??
      index.notes.where((n) => n.title == given[1]).singleOrNull ??
      (throw _UsageException('No page, or more than one, is "${given[1]}"'));
  if (write && _appIsOpen('project-move')) return 1;
  final device = await removedByHandDevice(main) ?? 'command-line';
  if (back) {
    final id =
        ownVaultOf(found) ??
        (throw StateError('${found.title} is not in a vault of its own'));
    if (await projectVaultId(target) != id) {
      throw StateError('${own.path} is not the vault of ${found.title}');
    }
    if (!write) {
      stdout.writeln('${found.title} would go back; add --write to do it');
      return 0;
    }
    await putProjectBack(main: main, from: target, id: id, device: device);
    stdout.writeln(
      '${found.title} is back. ${own.path} is not needed any more; delete it '
      'when you have looked.',
    );
    return 0;
  }
  if (await FileSystemEntity.type(own.path) != FileSystemEntityType.notFound) {
    throw _UsageException('${own.path} is there already');
  }
  if ('${own.path}/'.startsWith('${root.path}/')) {
    throw _UsageException('The new vault must be outside the old one');
  }
  final choice = await chooseProject(main, index, found);
  final listed = {for (final part in choice.parts) part.path};
  final paths = {
    ...choice.chosen,
    for (final path in also)
      listed.contains(path) || index.notesByPath.containsKey(path)
          ? path
          : throw _UsageException('No page or board $path'),
  }.difference(without);
  for (final part in choice.parts) {
    final goes = paths.contains(part.path);
    stdout.writeln(
      '${goes ? 'goes ' : 'stays'} ${part.path}'
      '${part.why.isEmpty ? '' : ' (${part.why})'}',
    );
  }
  for (final path in paths.difference(listed)) {
    stdout.writeln('goes  $path');
  }
  for (final file in choice.filesOf(paths).toList()..sort()) {
    stdout.writeln('file  $file');
  }
  if (choice.stayingTasks > 0) {
    stdout.writeln('${choice.stayingTasks} tasks of it are on pages that stay');
  }
  if (!write) {
    stdout.writeln('Nothing was changed; add --write to do it');
    return 0;
  }
  await _init([own.path]);
  try {
    final moved = await moveProject(
      main: main,
      target: target,
      index: index,
      project: found,
      paths: paths,
      name: own.uri.pathSegments.lastWhere((part) => part.isNotEmpty),
      folder: own.path,
      device: device,
      keep: copy,
    );
    stdout.writeln(
      copy
          ? 'Copied ${moved.shared.length} files to ${own.path}'
          : 'Moved ${moved.moved.length} files to ${own.path}',
    );
  } catch (error) {
    // This run made the folder. It stays when it holds the only good copies,
    // which can be after its marker is written.
    final safe = error is ProjectNotMoved
        ? error.lost.isEmpty
        : !await target.exists(projectVaultMarkerPath);
    if (safe) await own.delete(recursive: true);
    rethrow;
  }
  return 0;
}

/// Lists (default) or moves the old TyLog files outside the vault into the
/// app folders (docs/app-folders.md). Never touches notes.
Future<int> _cleanLegacy(List<String> args) async {
  final apply = args.contains('--apply');
  if (args.any((arg) => arg != '--apply')) {
    throw _UsageException('clean-legacy [--apply]');
  }
  final paths = AppPaths.resolve();
  if (paths == null) {
    stderr.writeln('clean-legacy: unknown home folder');
    return 1;
  }
  final moves = legacyMoves(paths);
  final previous = Directory(paths.previousSupport);
  if (previous.existsSync() && previous.path != paths.support) {
    final names = previous
        .listSync()
        .map((entry) => entry.uri.pathSegments.lastWhere((p) => p.isNotEmpty))
        .where(
          (name) =>
              paths.previousSupport != paths.machine ||
              !machineOnly.contains(name),
        )
        .toList();
    if (names.isNotEmpty) {
      stdout.writeln(
        'app state in ${previous.path} moves to ${paths.support} '
        'when the app starts: ${names.join(', ')}',
      );
    }
  }
  if (!apply) {
    for (final move in moves) {
      stdout.writeln(move);
    }
    if (moves.isEmpty) stdout.writeln('nothing to move');
  } else {
    applyLegacyMoves(moves, paths).forEach(stdout.writeln);
  }
  final left = legacyLeftovers(
    paths,
  ).where((path) => !moves.any((move) => move.from == path)).toList();
  if (left.isNotEmpty) {
    stdout.writeln('left for you to check:');
    for (final path in left) {
      stdout.writeln('  $path');
    }
  }
  if (!apply && moves.isNotEmpty) stdout.writeln('run with --apply to move');
  return 0;
}

Future<int> _cluster(List<String> args) async {
  if (args.length != 1 || args.single.startsWith('--')) {
    throw _UsageException('cluster requires <vault>');
  }
  final root = Directory(args.single).absolute;
  final storage = LocalVaultStorage(root);
  await _openVault(storage);
  final stateFile = File('${AppPaths.current().support}/cluster-state.json');
  Map state = {};
  try {
    state = jsonDecode(await stateFile.readAsString()) as Map;
  } on Object {
    // No run history yet.
  }
  final requestFile = File('${root.path}/_system/clusters/run-request.json');
  Object? requested;
  if (await requestFile.exists()) {
    try {
      final request = jsonDecode(await requestFile.readAsString());
      if (request is Map) requested = request['requested_at'];
    } on FormatException {
      // Ignore malformed optional request; the nightly run still proceeds.
    }
  }
  final nowLocal = DateTime.now();
  final date =
      '${nowLocal.year.toString().padLeft(4, '0')}-${nowLocal.month.toString().padLeft(2, '0')}-${nowLocal.day.toString().padLeft(2, '0')}';
  final scheduledRun =
      // Once per day after 03:00: the agent wakes every 10 minutes, so an
      // exact-minute check would almost never fire.
      nowLocal.hour >= 3 && state['last_scheduled_date'] != date;
  final requestedRun =
      requested != null && requested != state['last_run_request'];
  if (!scheduledRun && !requestedRun) return 0;
  final maintenance = VaultMaintenance(storage, publishDonor: true);
  final deviceId = await _cliDeviceId();
  late final VaultIndex index;
  await for (final event in maintenance.run(
    inspector: CliTypstInspector(root),
    deviceId: deviceId,
    validate: false,
    flushSearchOnFinish: true,
  )) {
    if (event case MaintenanceIndexed(index: final built)) index = built;
  }
  final result = await runClusterStep(storage, index, now: DateTime.now());
  if (requestedRun) state['last_run_request'] = requested;
  if (scheduledRun) state['last_scheduled_date'] = date;
  await writeFileAtomic(stateFile, utf8.encode(jsonEncode(state)));
  stdout.writeln(
    'Wrote ${result.clusterCount} clusters and ${result.proposalCount} proposal(s)',
  );
  return 0;
}

/// The name of this computer's donor in `_system/index/`, so repeated runs
/// republish one file instead of leaving a new donor per run.
///
/// Random, and kept outside the vault and the Anthorum folder: both can be
/// copied to another computer, and two computers with one name would write over
/// each other's donor. The donor of an earlier name goes after 30 days
/// ([IndexDonorStore.staleDonorAge]).
Future<String> _cliDeviceId() async {
  final file = File(AppPaths.current().cliDeviceId);
  try {
    final id = (await file.readAsString()).trim();
    if (id.isNotEmpty) return id;
  } on FileSystemException {
    // Not made yet.
  }
  final random = Random.secure();
  final id =
      'cli-${[for (var i = 0; i < 12; i++) random.nextInt(16).toRadixString(16)].join()}';
  try {
    await writeFileAtomic(file, utf8.encode(id));
  } on FileSystemException catch (error) {
    stderr.writeln('anthorum: this computer\'s id is not saved: $error');
  }
  return id;
}

Future<int> _doctor(List<String> args) async {
  if (args.length > 1) throw _UsageException('doctor accepts one vault path');
  final root = Directory(args.firstOrNull ?? '.').absolute;
  final storage = LocalVaultStorage(root);
  await _openVault(storage);
  final index = await scanVaultStorage(
    storage,
    inspector: CliTypstInspector(root),
    force: true,
  );
  final report = await validatePkmsStorage(storage, index);
  for (final problem in report.problems) {
    stdout.writeln(
      '${problem.severity.name}: ${problem.code}: ${problem.subject}: ${problem.message}',
    );
  }
  stdout.writeln(report.summary());
  return report.problems.any(
        (problem) => problem.severity == PkmsSeverity.error,
      )
      ? 1
      : 0;
}

/// Finds notes that share an id. `--apply` needs the app closed and first
/// copies each page it changes or deletes to `<app folder>/backups/dedupe-<stamp>/`.
Future<int> _dedupe(List<String> args) async {
  final apply = args.remove('--apply');
  if (args.length != 1 || args.any((arg) => arg.startsWith('--'))) {
    throw _UsageException('dedupe requires <vault> [--apply]');
  }
  final storage = LocalVaultStorage(Directory(args.single).absolute);
  if ((await inspectVaultStorage(storage)).kind !=
      VaultStorageKind.validVault) {
    throw StateError('Anthorum vault marker is missing or invalid');
  }
  if (apply && _appIsOpen('dedupe')) return 1;
  final backup = NoteBackup('dedupe');
  // With an inspector, like index and doctor. Without one every note falls to
  // the source parser, and this command decides which files to *delete* from
  // `id` and `import_sha256` — reading those from a fallback parse and then
  // acting on it under --apply is the one place a wrong id is destructive.
  final index = await scanVaultStorage(
    storage,
    inspector: CliTypstInspector(Directory(args.single).absolute),
    force: true,
  );
  final groups = <String, List<NoteRef>>{};
  for (final note in index.notes) {
    groups.putIfAbsent(note.id, () => []).add(note);
  }
  final duplicates =
      groups.entries.where((entry) => entry.value.length > 1).toList()
        ..sort((a, b) => a.key.compareTo(b.key));
  var deletions = 0;
  var merges = 0;
  var reassigned = 0;
  var skipped = 0;
  var failed = 0;

  /// Pages left for the user: the reindex below must not touch them.
  final leftAlone = <String>{};
  final sharing = <NoteRef>[];
  void skip(List<NoteRef> notes) {
    sharing.addAll(notes);
    leftAlone.addAll(notes.map((note) => note.path));
    skipped++;
  }

  /// Moves what only [copies] say into [keep], then deletes them. Every page
  /// is backed up first, and one that changed meanwhile is left alone.
  Future<void> mergeInto(
    NoteRef keep,
    List<NoteRef> copies,
    Map<String, String> sources, {
    List<String> bodies = const [],
  }) async {
    for (final note in [keep, ...copies]) {
      await backup.keep(note.path, sources[note.path]!);
    }
    final source = sources[keep.path]!;
    var merged = _withHeaderOf(keep, source, copies);
    for (final body in bodies) {
      merged = appendAboveAutoBlock(
        merged,
        '\n== Merged from duplicate\n\n$body',
      );
    }
    if (merged != source) {
      await replaceNoteIfUnchanged(storage, keep.path, source, merged);
    }
    for (final copy in copies) {
      if (await storage.readText(copy.path) != sources[copy.path]) {
        throw FormatException('${copy.path} changed meanwhile; kept');
      }
      await storage.delete(copy.path);
    }
  }

  Future<Map<String, String>> read(List<NoteRef> notes) async => {
    for (final note in notes) note.path: await storage.readText(note.path),
  };

  Future<void> handle(MapEntry<String, List<NoteRef>> group) async {
    final id = group.key;
    final owners = group.value..sort((a, b) => a.path.compareTo(b.path));
    final hashes = owners
        .map((note) => note.properties['import_sha256'])
        .whereType<String>()
        .toList();
    if (owners.every((note) => note.path.startsWith('articles/')) &&
        hashes.length == owners.length &&
        hashes.every((hash) => hash.isNotEmpty) &&
        hashes.toSet().length == 1) {
      final modified = <String, DateTime>{};
      for (final note in owners) {
        modified[note.path] =
            (await storage.stat(note.path))?.modified ?? DateTime(0);
      }
      owners.sort((a, b) => _compareArticleOwners(a, b, modified));
      final keep = owners.first.path;
      final remove = owners.skip(1).map((note) => note.path).toList();
      // The hash is of the imported file, so it says nothing about what was
      // written in the page since.
      final sources = await read(owners);
      final texts = {
        for (final note in owners) _textAroundHeader(note, sources[note.path]!),
      };
      if (texts.length > 1 || texts.contains(null)) {
        stdout.writeln(
          '$id | skipped: same import but the text differs, merge by hand: '
          '${owners.map((note) => note.path).join(', ')}',
        );
        skip(owners);
        return;
      }
      if (apply) {
        await mergeInto(owners.first, owners.skip(1).toList(), sources);
      }
      deletions += remove.length;
      stdout.writeln(
        '$id | ${apply ? 'applied' : 'dry-run'}: keep $keep, delete ${remove.join(', ')}',
      );
      return;
    }

    final canonical = _dailyCanonicalPath(id);
    final twinPattern = canonical == null
        ? null
        : RegExp(
            '^${RegExp.escape(canonical.substring(0, canonical.length - 4))}-[^/]+\\.typ\$',
          );
    final canonicalNotes = canonical == null
        ? const <NoteRef>[]
        : owners.where((note) => note.path == canonical).toList();
    final twins = twinPattern == null
        ? const <NoteRef>[]
        : owners.where((note) => twinPattern.hasMatch(note.path)).toList();
    if (canonicalNotes.length == 1 &&
        twins.isNotEmpty &&
        canonicalNotes.length + twins.length == owners.length) {
      final sources = await read(owners);
      final bodies = <String>[];
      String? bodyError;
      for (final twin in twins) {
        final text = _textAroundHeader(twin, sources[twin.path]!);
        if (text == null) {
          bodyError = '${twin.path} has no note header';
          break;
        }
        final body = [
          text.above,
          text.below,
        ].where((part) => part.isNotEmpty).join('\n\n');
        if (body.isNotEmpty) bodies.add(body);
      }
      if (bodyError == null) {
        if (apply) {
          await mergeInto(
            canonicalNotes.single,
            twins,
            sources,
            bodies: bodies,
          );
        }
        deletions += twins.length;
        merges += twins.length;
        stdout.writeln(
          '$id | ${apply ? 'applied' : 'dry-run'}: merge ${twins.map((note) => note.path).join(', ')} into $canonical',
        );
        return;
      }
      stdout.writeln('$id | skipped: $bodyError');
      skip(owners);
      return;
    }

    // Id collision: different articles that derived the same id (weak id
    // source in the producer). Content differs, so nothing may be deleted —
    // reassign fresh unique ids to all but the oldest owner instead.
    if (owners.every((note) => note.path.startsWith('articles/')) &&
        owners.map((note) => note.title).toSet().length == owners.length) {
      final modified = <String, DateTime>{};
      for (final note in owners) {
        modified[note.path] =
            (await storage.stat(note.path))?.modified ?? DateTime(0);
      }
      owners.sort((a, b) {
        final byTime = modified[a.path]!.compareTo(modified[b.path]!);
        return byTime != 0 ? byTime : a.path.compareTo(b.path);
      }); // oldest keeps the id
      final renames = <String>[];
      final redirectRows = <Decision>[];
      var decisionDevice = 'cli';
      if (apply) {
        try {
          final existing = (await storage.readText(
            '.anthorum/cli-device-id',
          )).trim();
          if (existing.isNotEmpty) decisionDevice = existing;
        } on FileSystemException {
          // This computer has no id yet: the rows go to `cli`.
        }
      }
      var counter = 2;
      for (final note in owners.skip(1)) {
        String candidate;
        do {
          candidate = '$id-${counter++}';
        } while (groups.containsKey(candidate));
        groups[candidate] = [note];
        if (apply) {
          final source = await storage.readText(note.path);
          final draft = NoteMetadataDraft.fromNote(note);
          await backup.keep(note.path, source);
          await replaceNoteIfUnchanged(
            storage,
            note.path,
            source,
            replaceNoteHeader(
              source,
              NoteMetadataDraft(
                id: candidate,
                title: draft.title,
                kind: draft.kind,
                project: draft.project,
                date: draft.date,
                tags: draft.tags,
                aliases: draft.aliases,
                properties: draft.properties,
              ),
            ),
          );
          redirectRows.add(
            Decision(
              at: DateTime.now().toIso8601String(),
              device: decisionDevice,
              item: id,
              source: redirectDecisionSource,
              action: 'accepted',
              target: candidate,
              context: 'dedupe-split:${note.path}',
            ),
          );
        }
        renames.add('${note.path} -> $candidate');
      }
      if (apply && redirectRows.isNotEmpty) {
        try {
          await storage.createDirectory(decisionsDir);
          await storage.appendBytes(
            '$decisionsDir/${redirectRows.first.device}.jsonl',
            utf8.encode(encodeDecisions(redirectRows)),
          );
        } catch (error) {
          failed++;
          stderr.writeln(
            '$id | the new ids are set, but not recorded, so links to $id all '
            'open ${owners.first.path}: $error',
          );
        }
      }
      reassigned += renames.length;
      stdout.writeln(
        '$id | ${apply ? 'applied' : 'dry-run'}: reassign ${renames.join('; ')}',
      );
      return;
    }

    final reason = owners.every((note) => note.path.startsWith('articles/'))
        ? 'identical titles with differing content — merge by hand'
        : canonical != null
        ? 'ambiguous daily layout'
        : 'duplicate layout is not safely deduplicatable';
    stdout.writeln('$id | skipped: $reason');
    skip(owners);
  }

  for (final group in duplicates) {
    try {
      await handle(group);
    } on Exception catch (error) {
      failed++;
      leftAlone.addAll(group.value.map((note) => note.path));
      stderr.writeln('${group.key} | failed: $error');
    }
  }
  if (apply && sharing.isNotEmpty) {
    try {
      await keepSharedIds(storage, await _cliDeviceId(), sharing);
    } on Exception catch (error) {
      failed++;
      stderr.writeln(
        'The pages left alone could not be recorded, so all but one of each '
        'group get a new id at the next index: $error',
      );
    }
  }
  stdout.writeln(
    'Summary: groups=${duplicates.length} deletions=$deletions merges=$merges reassigned=$reassigned skipped=$skipped'
    '${failed > 0 ? ' failed=$failed' : ''}',
  );
  final changed = await backup.folder.exists();
  if (changed) stdout.writeln('Backup: ${backup.folder.path}');
  if (changed) {
    // The index and this machine's donor now describe files that are gone or
    // ids that moved — and the donor *syncs*, so leaving them stale propagates
    // the lie to every phone. Every other mutating path in the app reindexes
    // after writing; this one returned straight to the shell.
    await _republishIndexArtifacts(
      storage,
      Directory(args.single).absolute,
      keepIds: leftAlone,
    );
  }
  return failed > 0 ? 1 : 0;
}

/// Rebuilds and republishes everything derived from the notes on disk.
///
/// Shared with [_index]'s tail so a command that mutates notes cannot forget
/// half of it: the index, the donor peers read, and the search index.
Future<int> _republishIndexArtifacts(
  LocalVaultStorage storage,
  Directory root, {
  bool announce = true,
  bool force = true,
  Set<String> stale = const {},
  Set<String> keepIds = const {},
}) async {
  final deviceId = await _cliDeviceId();
  var notes = 0;
  var broken = 0;
  await for (final event in VaultMaintenance(storage, publishDonor: true).run(
    inspector: CliTypstInspector(root),
    force: force,
    stale: stale,
    keepIds: keepIds,
    deviceId: deviceId,
    validate: false,
  )) {
    if (event case MaintenanceIndexed(:final index)) {
      notes = index.notes.length;
      broken = index.problems.where((p) => p.code == 'broken-link').length;
    }
  }
  if (announce) {
    stdout.writeln('Reindexed $notes notes; republished donor $deviceId');
  }
  return broken;
}

int _compareArticleOwners(
  NoteRef a,
  NoteRef b,
  Map<String, DateTime> modified,
) {
  final aStem = _stem(a.path);
  final bStem = _stem(b.path);
  final preferred = _preferredArticleStem(
    bStem,
  ).compareTo(_preferredArticleStem(aStem));
  if (preferred != 0) return preferred;
  final length = bStem.length.compareTo(aStem.length);
  if (length != 0) return length;
  final newer = modified[b.path]!.compareTo(modified[a.path]!);
  return newer != 0 ? newer : a.path.compareTo(b.path);
}

int _preferredArticleStem(String stem) {
  final lower = stem.toLowerCase();
  final generic =
      lower == 'home' ||
      lower == 'index' ||
      RegExp(
        r'^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]*[a-z0-9])?)+$',
        caseSensitive: false,
      ).hasMatch(stem);
  return !RegExp(r' \(\d+\)$').hasMatch(stem) && !generic ? 1 : 0;
}

String _stem(String path) =>
    path.split('/').last.replaceFirst(RegExp(r'\.typ$'), '');

String? _dailyCanonicalPath(String id) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(id)) return null;
  return 'daily/${id.substring(0, 4)}/${id.substring(5, 7)}/$id.typ';
}

/// What is written in [source] around the header of [note]: above it without
/// the helper's import line, below it without the heading that repeats the
/// title. Null when [source] has no header.
({String above, String below})? _textAroundHeader(NoteRef note, String source) {
  final String head;
  try {
    head = replaceNoteBody(source, '');
  } on StateError {
    return null;
  }
  final text = source.substring(head.length - 2);
  final title = RegExp(r'^= ([^\r\n]*)\r?$', multiLine: true).firstMatch(text);
  String clean(String part) => part.replaceAll('\r\n', '\n').trim();
  final header = source.indexOf(
    RegExp(r'#show\s*:\s*(?:tylog|anthorum)\.note\.with\s*\('),
  );
  return (
    above: clean(source.substring(0, header).replaceAll(helperImport, '')),
    below: clean(
      title != null && {note.title, note.id}.contains(title[1]!.trim())
          ? text.replaceRange(title.start, title.end, '')
          : text,
    ),
  );
}

/// [source], the page of [keep], with the tags, other names, project, date and
/// properties that only [copies] have. Where both say something else, [keep]
/// wins and the copy's word is in the backup.
String _withHeaderOf(NoteRef keep, String source, List<NoteRef> copies) {
  final own = NoteMetadataDraft.fromNote(scanNote(keep.path, source));
  final drafts = [for (final copy in copies) NoteMetadataDraft.fromNote(copy)];
  final merged = NoteMetadataDraft(
    id: own.id,
    title: own.title,
    kind: own.kind,
    project: [own, ...drafts].map((d) => d.project).nonNulls.firstOrNull,
    date: [own, ...drafts].map((d) => d.date).nonNulls.firstOrNull,
    tags: {...own.tags, for (final d in drafts) ...d.tags}.toList(),
    aliases: {...own.aliases, for (final d in drafts) ...d.aliases}.toList(),
    properties: {
      for (final d in drafts.reversed) ...d.properties,
      ...own.properties,
    },
  );
  return changeNoteHeader(source, own, merged);
}

Future<int> _export(List<String> args) async {
  if (args.isEmpty || args.length > 2) {
    throw _UsageException('export requires <file.typ> [output.pdf]');
  }
  final input = File(args.first).absolute;
  if (!await input.exists()) {
    throw StateError('Input does not exist: ${input.path}');
  }
  final output = File(
    args.length == 2
        ? args[1]
        : input.path.replaceFirst(RegExp(r'\.typ$'), '.pdf'),
  ).absolute;
  final root = await _vaultRoot(input.parent);
  // Mermaid fences print as drawings, like the app's preview and PDF: a
  // transformed copy beside the input (so relative paths still work) and the
  // anthorum-diagram package on a temporary package path.
  final source = await input.readAsString();
  // A family fence needs the vault's people; without an index it stays text.
  final index = source.contains('```family')
      ? await loadVaultIndex(LocalVaultStorage(root))
      : null;
  final drawn = withMermaidDrawings(source, notes: index?.notes);
  File? copy;
  Directory? packages;
  final extra = <String>[];
  if (drawn != source) {
    final name = input.uri.pathSegments.last;
    copy = File('${input.parent.path}/.$name.export.typ');
    await writeFileAtomic(copy, utf8.encode(drawn));
    packages = await Directory.systemTemp.createTemp('anthorum-packages');
    final target = Directory('${packages.path}/preview/anthorum-diagram/0.1.0');
    Directory? from;
    try {
      from = Directory(
        '${_findRepositoryRoot().path}/typst/packages/anthorum-diagram/0.1.0',
      );
    } catch (_) {}
    if (from == null || !await from.exists()) {
      from = Directory('${root.path}/_system/packages/anthorum-diagram/0.1.0');
    }
    if (await from.exists()) {
      await for (final entity in from.list(recursive: true)) {
        if (entity is! File) continue;
        final relative = entity.absolute.path.substring(
          from.absolute.path.length + 1,
        );
        final file = File('${target.path}/$relative');
        await file.parent.create(recursive: true);
        await entity.copy(file.path);
      }
    }
    extra.addAll(['--package-path', packages.path]);
  }
  final ProcessResult result;
  try {
    result = await runTypst([
      'compile',
      '--root',
      root.path,
      ...extra,
      (copy ?? input).path,
      output.path,
    ]);
  } on ProcessException catch (error) {
    throw StateError(
      'Typst executable not found; install Typst 0.15.0 or newer (${error.message})',
    );
  } finally {
    if (copy != null && await copy.exists()) await copy.delete();
    if (packages != null) await packages.delete(recursive: true);
  }
  if (result.exitCode != 0) {
    throw StateError(result.stderr.toString().trim());
  }
  stdout.writeln('Exported ${output.path}');
  return 0;
}

Future<void> _openVault(LocalVaultStorage storage) async {
  final assets = await _RepositoryAssets.load();
  await initializeVaultStorage(
    storage,
    managedFiles: assets.managedFiles,
    currentHelper: assets.currentHelper,
    legacyHelper: assets.legacyHelper,
    createIfMissing: false,
    onSyncExcludesFailed: _sayExcludesFailed,
  );
}

void _sayExcludesFailed(Object error) => stderr.writeln(
  'anthorum: .sync-exclude.lst could not be written, so a sync program may '
  'upload the caches in this vault, which hold note text: $error',
);

Future<int> _show(List<String> args) async {
  String? target, vaultDir;
  int? width;
  bool? color;
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    switch (arg) {
      case '--vault' || '--width':
        if (i + 1 >= args.length) throw _UsageException('Missing value: $arg');
        final value = args[++i];
        if (arg == '--vault') {
          vaultDir = value;
        } else {
          width =
              int.tryParse(value) ??
              (throw _UsageException('--width needs a number'));
        }
      case '--plain':
        color = false;
      case '--color':
        color = true;
      default:
        if (arg.startsWith('--')) throw _UsageException('Unknown option: $arg');
        if (target != null) throw _UsageException('show takes one note');
        target = arg;
    }
  }
  if (target == null) throw _UsageException('show requires a note');
  File? file = File(target);
  if (!await file.exists()) {
    final root = vaultDir != null
        ? Directory(vaultDir)
        : await _vaultRoot(Directory.current);
    file = await _findNote(root, target);
    if (file == null) {
      stderr.writeln('anthorum: no note "$target" in ${root.path}');
      return 1;
    }
  }
  final terminal = stdout.hasTerminal;
  final useColor =
      color ?? (terminal && !Platform.environment.containsKey('NO_COLOR'));
  final columns =
      width ??
      (terminal
          ? (stdout.terminalColumns < 100 ? stdout.terminalColumns : 100)
          : 80);
  stdout.write(
    renderNoteForTerminal(
      await file.readAsString(),
      path: file.path,
      color: useColor,
      width: columns,
    ),
  );
  return 0;
}

/// Finds a note by id (exact), then by title (case-insensitive).
Future<File?> _findNote(Directory root, String target) async {
  final byTitle = <File>[];
  final wanted = target.toLowerCase();
  final idPattern = 'id: "${target.replaceAll('"', r'\"')}"';
  await for (final entity in root.list(recursive: true, followLinks: false)) {
    if (entity is! File || !entity.path.endsWith('.typ')) continue;
    final rel = entity.path.substring(root.path.length);
    if (rel.contains('/.') || rel.contains('/_system/')) continue;
    final String source;
    try {
      source = await entity.readAsString();
    } on FileSystemException {
      continue;
    }
    if (!hasNoteHeader(source)) continue;
    if (source.contains(idPattern)) {
      if (scanNote(rel, source).id == target) return entity;
    }
    if (source.toLowerCase().contains(wanted) &&
        scanNote(rel, source).title.toLowerCase() == wanted) {
      byTitle.add(entity);
    }
  }
  if (byTitle.length > 1) {
    stderr.writeln('anthorum: ${byTitle.length} notes are titled "$target":');
    for (final f in byTitle) {
      stderr.writeln('  ${f.path}');
    }
  }
  return byTitle.firstOrNull;
}

Future<Directory> _vaultRoot(Directory start) async {
  var current = start.absolute;
  while (true) {
    if (await File('${current.path}/.anthorum/settings.json').exists() ||
        await File('${current.path}/.tylog/settings.json').exists()) {
      return current;
    }
    final parent = current.parent;
    if (parent.path == current.path) return start.absolute;
    current = parent;
  }
}

class _RepositoryAssets {
  const _RepositoryAssets({
    required this.managedFiles,
    required this.currentHelper,
    required this.legacyHelper,
  });

  final Map<String, List<int>> managedFiles;
  final String currentHelper;
  final String legacyHelper;

  static Future<_RepositoryAssets> load() async {
    final root = _findRepositoryRoot();
    final vaultAssets = Directory('${root.path}/typst/vault');
    final package = Directory('${root.path}/typst/tylog');
    final current = File('${vaultAssets.path}/tylog.typ');
    final renamed = File('${vaultAssets.path}/anthorum.typ');
    final legacy = File('${vaultAssets.path}/legacy-v5-tylog.typ');
    if (!await current.exists() || !await package.exists()) {
      throw StateError('Anthorum repository Typst assets are unavailable');
    }
    final files = <String, List<int>>{
      AnthorumVaultPaths.helper: await current.readAsBytes(),
      AnthorumVaultPaths.newHelper: await renamed.readAsBytes(),
      AnthorumVaultPaths.theme: await File(
        '${vaultAssets.path}/theme.typ',
      ).readAsBytes(),
      AnthorumVaultPaths.export: await File(
        '${vaultAssets.path}/export.typ',
      ).readAsBytes(),
    };
    final toml = await File('${package.path}/typst.toml').readAsString();
    final versionMatch = RegExp(
      r'^version\s*=\s*"(\d+\.\d+\.\d+)"',
      multiLine: true,
    ).firstMatch(toml);
    if (versionMatch == null) {
      throw StateError('typst/tylog/typst.toml has no version field');
    }
    final version = versionMatch[1]!;
    await for (final entity in package.list(recursive: true)) {
      if (entity is! File) continue;
      final relative = entity.absolute.path
          .substring(package.absolute.path.length + 1)
          .replaceAll(Platform.pathSeparator, '/');
      // The app bundles typst/tylog/ non-recursively, so vaults it manages
      // never hold examples/ or tests/. Match that or the two writers fight.
      if (relative.contains('/')) continue;
      files['_system/packages/tylog/$version/$relative'] = await entity
          .readAsBytes();
    }
    return _RepositoryAssets(
      managedFiles: files,
      currentHelper: await current.readAsString(),
      legacyHelper: await legacy.readAsString(),
    );
  }
}

Directory _findRepositoryRoot() {
  final configured = Platform.environment['ANTHORUM_REPOSITORY_ROOT'];
  if (configured != null && configured.isNotEmpty) {
    return Directory(configured).absolute;
  }
  for (final start in [
    Directory.current,
    File.fromUri(Platform.script).parent,
    File(Platform.resolvedExecutable).parent,
  ]) {
    var current = start.absolute;
    while (true) {
      if (Directory('${current.path}/typst/tylog').existsSync()) return current;
      final parent = current.parent;
      if (parent.path == current.path) break;
      current = parent;
    }
  }
  throw StateError(
    'Typst assets not found; place typst/ next to anthorum or set ANTHORUM_REPOSITORY_ROOT',
  );
}

String _toolText(Object result) {
  final content = (result as Map)['content'] as List;
  return (content.single as Map)['text'] as String;
}

/// `anthorum explore <vault> <what> [--depth 1|2] [--relation r] [--budget n]`:
/// [exploreGraph] as text; reads only.
Future<int> _explore(List<String> args) async {
  const usage =
      'Expected explore <vault> <what> [--depth 1|2] [--relation <r>] [--budget <tokens>] [--checkout [<owner/name>=]<dir>], or explore <vault> <what> --to <other> | --near [--budget <tokens>]';
  if (args.length < 2 || args[0].startsWith('-') || args[1].startsWith('-')) {
    throw _UsageException(usage);
  }
  var depth = 1, budget = 1500;
  String? relation, to;
  // The working directory counts as a checkout when it is one (GF.7b).
  final checkouts = [Directory.current.path];
  final near = args.contains('--near');
  final options = [...args.skip(2).where((arg) => arg != '--near')];
  for (var i = 0; i < options.length; i += 2) {
    if (i + 1 >= options.length) throw _UsageException(usage);
    final value = options[i + 1];
    switch (options[i]) {
      case '--to' when value.trim().isNotEmpty:
        to = value;
      case '--depth' when value == '1' || value == '2':
        depth = int.parse(value);
      case '--relation':
        relation = value;
      case '--budget' when int.tryParse(value) != null:
        budget = int.parse(value);
      case '--checkout':
        checkouts.add(value);
      default:
        throw _UsageException(usage);
    }
  }
  if ((to != null && near) ||
      ((to != null || near) && (depth != 1 || relation != null))) {
    throw _UsageException(usage);
  }
  final storage = LocalVaultStorage(Directory(args[0]).absolute);
  if ((await inspectVaultStorage(storage)).kind !=
      VaultStorageKind.validVault) {
    throw StateError('Anthorum vault marker is missing or invalid');
  }
  stdout.writeln(
    await exploreGraph(
      storage,
      what: args[1],
      depth: depth,
      relation: relation,
      budget: budget,
      to: to,
      near: near,
      checkoutDirs: checkouts,
    ),
  );
  return 0;
}

/// `anthorum graph check <vault> [--json]`: lists problems in the graph
/// claim files (docs/graph-format.md); exit 1 when any is an error.
/// `anthorum graph claims <vault>`: prints [allClaims], filtered; reads only.
Future<int> _graph(List<String> args) async {
  if (args.isNotEmpty && args[0] == 'export') return _graphExport(args);
  const usage =
      'Expected graph check <vault> [--json] or graph claims <vault> [--about <id>] [--relation <r>] [--limit <n>] [--json]';
  if (args.length < 2 ||
      !['check', 'claims'].contains(args[0]) ||
      args[1].startsWith('-')) {
    throw _UsageException(usage);
  }
  String? about, relation;
  int? limit;
  var json = false;
  for (var i = 2; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--json' && !json) {
      json = true;
    } else if (args[0] == 'claims' &&
        ['--about', '--relation', '--limit'].contains(arg) &&
        i + 1 < args.length &&
        !args[i + 1].startsWith('-')) {
      final value = args[++i];
      switch (arg) {
        case '--about':
          about = value;
        case '--relation':
          relation = value;
        case '--limit':
          limit = int.tryParse(value);
          if (limit == null || limit <= 0) throw _UsageException(usage);
      }
    } else {
      throw _UsageException(usage);
    }
  }
  final storage = LocalVaultStorage(Directory(args[1]).absolute);
  if ((await inspectVaultStorage(storage)).kind !=
      VaultStorageKind.validVault) {
    throw StateError('Anthorum vault marker is missing or invalid');
  }
  if (args[0] == 'claims') {
    final index = await loadVaultIndex(storage);
    if (index == null) {
      stderr.writeln('Run anthorum index first');
      return 1;
    }
    var claims = (await allClaims(storage, index))
        .where(
          (c) =>
              (about == null || c.s == about || c.o == about) &&
              (relation == null || c.r == relation),
        )
        .toList();
    if (limit != null) claims = claims.take(limit).toList();
    for (final c in claims) {
      stdout.writeln(
        json
            ? c.toLine()
            : '${c.s} -${c.r}-> ${c.o}  (${c.src.id}${c.src.line == null ? '' : ':${c.src.line}'}, ${c.by}, ${c.sure})',
      );
    }
    if (!json) stdout.writeln('${claims.length} claims');
    return 0;
  }
  final problems = await checkClaims(storage);
  final errors = problems.where((p) => !p.warning).length;
  final warnings = problems.length - errors;
  if (args.length == 3) {
    stdout.writeln(
      jsonEncode({
        'problems': problems.map((p) => p.toJson()).toList(),
        'errors': errors,
        'warnings': warnings,
      }),
    );
  } else {
    for (final p in problems) {
      stdout.writeln(
        '${p.warning ? 'warning' : 'error'} ${p.code} ${p.file}:${p.line} ${p.message}',
      );
    }
    stdout.writeln('$errors errors, $warnings warnings');
  }
  return errors == 0 ? 0 : 1;
}

/// `anthorum graph export <vault>`: the claims, or those around one node, as
/// Mermaid or GraphML (GF.6); reads only.
Future<int> _graphExport(List<String> args) async {
  const usage =
      'Expected graph export <vault> [--format mermaid|graphml] [--about <id>] [--depth 1|2] [--unsure] [--out <file>]';
  if (args.length < 2 || args[1].startsWith('-')) throw _UsageException(usage);
  var format = 'mermaid';
  String? about, out;
  var depth = 1;
  var unsure = false;
  for (var i = 2; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--unsure') {
      unsure = true;
    } else if (['--format', '--about', '--depth', '--out'].contains(arg) &&
        i + 1 < args.length) {
      final value = args[++i];
      switch (arg) {
        case '--format':
          if (!graphExportFormats.contains(value)) {
            throw _UsageException(usage);
          }
          format = value;
        case '--about':
          about = value;
        case '--depth':
          depth = int.tryParse(value) ?? 0;
          if (depth != 1 && depth != 2) throw _UsageException(usage);
        case '--out':
          out = value;
      }
    } else {
      throw _UsageException(usage);
    }
  }
  final storage = LocalVaultStorage(Directory(args[1]).absolute);
  if ((await inspectVaultStorage(storage)).kind !=
      VaultStorageKind.validVault) {
    throw StateError('Anthorum vault marker is missing or invalid');
  }
  final data = await loadExploreData(storage);
  var claims = data.claims;
  if (about != null) {
    final ids = exploreMatches(data, about);
    if (ids.length != 1) {
      stderr.write(exploreText(data, what: about));
      return 1;
    }
    claims = claimsAround(claims, ids.single, depth: depth);
  }
  final text = exportClaims(claims, format: format, unsure: unsure);
  if (out == null) {
    stdout.write(text);
  } else {
    await _writeOut(out, utf8.encode(text));
    stdout.writeln('Wrote $out');
  }
  return 0;
}

/// `anthorum proposals`: what agents suggest to change in notes, the user's
/// answers, and the rule that makes agents propose (SL.8). A person's command:
/// no MCP tool accepts a proposal or changes the rule.
Future<int> _proposals(List<String> args) async {
  if (args.isEmpty || args.first.startsWith('--')) {
    throw _UsageException('proposals requires <vault>');
  }
  final storage = LocalVaultStorage(Directory(args.first).absolute);
  if ((await inspectVaultStorage(storage)).kind !=
      VaultStorageKind.validVault) {
    throw StateError('Anthorum vault marker is missing or invalid');
  }
  switch (args.sublist(1)) {
    case []:
      final rule = await readAgentWrites(storage);
      stdout.writeln(
        rule.propose
            ? 'Agents propose changes. Write directly: '
                  '${rule.direct.isEmpty ? 'nobody' : (rule.direct.toList()..sort()).join(', ')}'
            : 'Agents write directly.',
      );
      for (final proposal in await waitingAgentProposals(storage)) {
        final open = await planAgentProposal(storage, proposal) != null;
        stdout.writeln(
          '${proposal.id}  ${proposal.title}  (${proposal.client}, '
          '${proposal.tool}${open ? '' : ', the note changed since'})',
        );
        for (final edit in proposal.edits) {
          stdout.writeln('  ${edit.kind} ${edit.path}');
          for (final line in const LineSplitter().convert(edit.before)) {
            stdout.writeln('  - $line');
          }
          for (final line in const LineSplitter().convert(edit.after)) {
            stdout.writeln('  + $line');
          }
        }
      }
      return 0;
    case [final action && ('accept' || 'reject'), final id]:
      final proposal = (await waitingAgentProposals(
        storage,
      )).where((p) => p.id == id).firstOrNull;
      if (proposal == null) {
        stderr.writeln('proposals: no waiting proposal $id');
        return 1;
      }
      if (action == 'reject') {
        await decideAgentProposal(storage, proposal, 'rejected', device: 'cli');
      } else {
        final bool accepted;
        try {
          accepted = await acceptAgentProposal(
            storage,
            proposal,
            device: 'cli',
          );
        } on FileSystemException catch (error) {
          stderr.writeln(
            'proposals: not finished, $id still waits. Accept it again: what '
            'is already in a note is not added twice. $error',
          );
          return 1;
        }
        if (!accepted) {
          stderr.writeln(
            'proposals: the note changed at that place since, nothing written',
          );
          return 1;
        }
      }
      stdout.writeln('${action}ed $id');
      return 0;
    case ['mode', final mode && ('propose' || 'direct'), ...final allow]:
      final rule = await readAgentWrites(storage);
      await writeAgentWrites(
        storage,
        AgentWrites(
          propose: mode == 'propose',
          direct: switch (allow) {
            [] => rule.direct,
            ['--allow', 'none'] => const {},
            ['--allow', final names] => {
              for (final name in names.split(','))
                if (name.trim().isNotEmpty) name.trim(),
            },
            _ => throw _UsageException('Invalid proposals option: $allow'),
          },
        ),
      );
      return 0;
    default:
      throw _UsageException(
        'proposals takes nothing, accept|reject <id>, or mode propose|direct',
      );
  }
}

/// `anthorum corrections check|clean <vault>`: what still rests on text the
/// person corrected or deleted (SL.9). Exit code 1 when something is left or
/// could not be read.
Future<int> _corrections(List<String> args) async {
  final json = args.contains('--json');
  final (action, vault) = switch (args.where((a) => a != '--json').toList()) {
    [final action && ('check' || 'clean'), final vault]
        when !vault.startsWith('--') =>
      (action, vault),
    _ => throw _UsageException('corrections requires check|clean <vault>'),
  };
  final storage = LocalVaultStorage(Directory(vault).absolute);
  if ((await inspectVaultStorage(storage)).kind !=
      VaultStorageKind.validVault) {
    throw StateError('Anthorum vault marker is missing or invalid');
  }
  if (action == 'clean') {
    final removed = await cleanLeftovers(storage);
    // Beside the JSON, not in it.
    (json ? stderr : stdout).writeln(
      '$removed suggestions of deleted notes removed',
    );
  }
  final unread = <String>[];
  final left = await correctionLeftovers(storage, onUnread: unread.add);
  if (json) {
    if (unread.isNotEmpty) stderr.writeln('Not read: ${unread.join(', ')}');
    stdout.writeln(jsonEncode([for (final item in left) item.toJson()]));
  } else {
    stdout.writeln(
      await correctionsReport(storage, leftovers: left, notRead: unread),
    );
  }
  return unread.isNotEmpty || left.any((item) => item.kind == 'use') ? 1 : 0;
}

/// `anthorum facts`: list agent memory decisions, add one (the user's own,
/// accepted at once), or accept, retract or supersede one. Every decision is
/// a row in `_system/decisions/facts.jsonl` holding the hash of the exact
/// text and citations it is about (ADR 0009).
Future<int> _facts(List<String> args) async {
  String? vault, action, target, reason, source, from, until, by, agent, repo;
  String? said;
  var status = 'proposed';
  final cites = <String>[];
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if ([
      '--status',
      '--reason',
      '--cite',
      '--source',
      '--said',
      '--from',
      '--until',
      '--by',
      '--agent',
      '--repo',
    ].contains(arg)) {
      if (i + 1 >= args.length) throw _UsageException('Missing value: $arg');
      final value = args[++i];
      switch (arg) {
        case '--status':
          status = value;
          if (![
            'all',
            'proposed',
            'edited',
            'held',
            ...factDecisions,
          ].contains(status)) {
            throw _UsageException('Unknown status: $status');
          }
        case '--reason':
          reason = value;
        case '--said':
          said = value;
        case '--cite':
          cites.add(value);
        case '--source':
          source = value;
        case '--from':
          from = value;
        case '--until':
          until = value;
        case '--by':
          by = value;
        case '--agent':
          agent = value;
        case '--repo':
          repo = value;
      }
    } else if (arg.startsWith('--')) {
      throw _UsageException('Invalid facts option: $arg');
    } else if (vault == null) {
      vault = arg;
    } else if (action == null) {
      action = arg;
    } else if (target == null) {
      target = arg;
    } else {
      throw _UsageException('Too many arguments');
    }
  }
  if (vault == null) throw _UsageException('facts requires <vault>');
  final root = Directory(vault).absolute;
  if ((await inspectVaultStorage(LocalVaultStorage(root))).kind !=
      VaultStorageKind.validVault) {
    throw StateError('Anthorum vault marker is missing or invalid');
  }
  Future<void> decide(AgentFact fact, String decision) =>
      recordFactDecision(LocalVaultStorage(root), fact, decision);

  if (action == 'add') {
    if (target == null) {
      throw _UsageException('facts add requires "<statement>"');
    }
    final String id;
    try {
      id = await writeFactRecord(
        root,
        statement: target,
        said: said,
        reason: reason,
        cites: cites,
        source: source,
        agent: 'user',
        validFrom: from,
        validUntil: until,
      );
    } on FormatException catch (error) {
      stderr.writeln('facts: ${error.message}');
      return 1;
    }
    final fact = (await readFactRecords(
      LocalVaultStorage(root),
    )).singleWhere((f) => f.id == id);
    await decide(fact, 'accepted');
    stdout.writeln('$id: accepted');
    for (final cite in fact.cites) {
      if (cite.isNote && fact.shas['$cite'] == null) {
        stderr.writeln(
          'facts: $cite has several paragraphs, so this decision is not held '
          'back when one changes. Name the one it rests on: '
          '--cite \'$cite "some exact words of it"\'',
        );
      }
    }
    return 0;
  }
  if (action == 'propose') {
    // `anthorum facts propose`, the shell door of MCP `remember`: a
    // proposal, no decision row.
    if (target == null) {
      throw _UsageException('facts propose requires "<statement>"');
    }
    try {
      final id = await proposeFact(
        root,
        statement: target,
        reason: reason,
        said: said,
        cites: cites,
        source: source ?? '',
        agent: agent ?? 'unknown',
        validFrom: from,
        validUntil: until,
      );
      stdout.writeln('$id: proposed');
      return 0;
    } on FormatException catch (error) {
      stderr.writeln('facts: ${error.message}');
      return 1;
    }
  }
  if (reason != null ||
      said != null ||
      cites.isNotEmpty ||
      source != null ||
      from != null ||
      until != null ||
      agent != null) {
    throw _UsageException(
      '--reason, --cite, --source, --from and --until go with facts add or '
      'propose',
    );
  }
  if (repo != null && action != 'export') {
    throw _UsageException('--repo goes with facts export');
  }
  if (action == 'export' || action == 'import') {
    // A folder that sessions without the vault read and propose into.
    if (target == null) {
      throw _UsageException('facts $action requires <folder>');
    }
    final folder = LocalVaultStorage(Directory(target).absolute);
    if (action == 'import') {
      final done = await importFactProposals(folder, LocalVaultStorage(root));
      done.added.forEach(stdout.writeln);
      stdout.writeln(
        '${done.added.length} proposals wait in Incoming'
        '${done.noRoom == 0 ? '' : '; ${done.noRoom} found no room'}',
      );
      return 0;
    }
    final about = repo == null ? null : parseGitHubRepo(repo);
    if (about == null) {
      throw _UsageException('facts export requires --repo owner/name');
    }
    final done = await exportFacts(
      LocalVaultStorage(root),
      folder,
      repo: about.slug.toLowerCase(),
      today: DateTime.now().toIso8601String().substring(0, 10),
    );
    done.copied.forEach(stdout.writeln);
    stdout.writeln(
      '${done.copied.length} decisions copied'
      '${done.private.isEmpty ? '' : '; ${done.private.length} private, kept'}',
    );
    return 0;
  }
  if (by != null && action != 'supersede') {
    throw _UsageException('--by goes with facts supersede');
  }
  final facts = await readFactRecords(LocalVaultStorage(root));
  final decisions = await readFactDecisions(LocalVaultStorage(root));
  final waiting = await waitingFacts(LocalVaultStorage(root));
  final heldNow = {
    for (final item in waiting)
      if (item.now.isNotEmpty) item.fact.id: item.now,
  };
  if (action == null) {
    final shown = facts.where(
      (f) =>
          status == 'all' ||
          (status == 'held'
              ? heldNow.containsKey(f.id)
              : factStatus(f, decisions) == status),
    );
    if (shown.isEmpty) {
      stdout.writeln('No $status facts.');
      return 0;
    }
    for (final f in shown) {
      stdout.writeln('${f.id} [${factStatus(f, decisions)}] ${f.statement}');
      if (f.reason != null) stdout.writeln('  why: ${f.reason}');
      for (final c in f.citeTexts) {
        stdout.writeln('  cites: $c');
      }
      for (final MapEntry(:key, :value)
          in (heldNow[f.id] ?? const {}).entries) {
        stdout.writeln(
          value == null
              ? '  held back: $key is gone, or its paragraph is'
              : '  held back: $key now says: ${value.text}',
        );
      }
      if (f.source != null) stdout.writeln('  source: ${f.source}');
      stdout.writeln('  by: ${f.agent ?? 'unknown'}');
    }
    return 0;
  }
  final next = switch (action) {
    'accept' => 'accepted',
    'retract' => 'retracted',
    'supersede' => 'superseded',
    _ => throw _UsageException('Unknown facts action: $action'),
  };
  if (target == null) {
    throw _UsageException('facts $action requires <fact-id>');
  }
  final match = facts.where((f) => f.id == target).toList();
  if (match.length != 1) {
    stderr.writeln('facts: no fact $target');
    return 1;
  }
  var old = match.single;
  if (by != null) {
    final replacement = facts.where((f) => f.id == by).toList();
    if (replacement.length != 1 || by == target) {
      stderr.writeln('facts: no fact $by');
      return 1;
    }
    await amendFactRecord(root, replacement.single, {'replaces': target});
    if (old.validUntil == null) {
      // The old decision held until today; its record and history stay.
      await amendFactRecord(root, old, {
        'valid_until': DateTime.now().toIso8601String().substring(0, 10),
      });
      old = (await readFactRecords(
        LocalVaultStorage(root),
      )).singleWhere((f) => f.id == target);
    }
  }
  final item = waiting.where((w) => w.fact.id == target).firstOrNull;
  if (next == 'accepted' && item != null && item.now.isNotEmpty) {
    // The decision still holds: tie it to what its note says now.
    if (!await acceptWaitingFact(LocalVaultStorage(root), item)) {
      stderr.writeln(
        'facts: the paragraph it rests on is gone; retract it, or add the '
        'decision again',
      );
      return 1;
    }
  } else {
    await decide(old, next);
  }
  stdout.writeln('$target: $next${by == null ? '' : ' by $by'}');
  return 0;
}

/// `anthorum recall`: the same answer as MCP `recall`.
Future<int> _recallCli(List<String> args) async {
  String? vault, repo, asOf;
  int? budget;
  final words = <String>[];
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--repo' || arg == '--budget' || arg == '--as-of') {
      if (i + 1 >= args.length) throw _UsageException('Missing value: $arg');
      final value = args[++i];
      if (arg == '--as-of') {
        asOf = value;
      } else if (arg == '--repo') {
        repo = value;
      } else {
        budget = int.tryParse(value);
        if (budget == null) throw _UsageException('Invalid budget: $value');
      }
    } else if (arg.startsWith('--')) {
      throw _UsageException('Invalid recall option: $arg');
    } else if (vault == null) {
      vault = arg;
    } else {
      words.add(arg);
    }
  }
  if (vault == null) throw _UsageException('recall requires <vault>');
  final root = Directory(vault).absolute;
  if ((await inspectVaultStorage(LocalVaultStorage(root))).kind !=
      VaultStorageKind.validVault) {
    throw StateError('Anthorum vault marker is missing or invalid');
  }
  final result = await callMcpTool(root, {
    'name': 'recall',
    'arguments': {
      if (words.isNotEmpty) 'query': words.join(' '),
      'repo': ?repo,
      'budget': ?budget,
      'as_of': ?asOf,
    },
  });
  final text = _toolText(result);
  if ((result as Map)['isError'] == true) {
    stderr.writeln('recall: $text');
    return 1;
  }
  stdout.writeln(text);
  return 0;
}

/// `anthorum tasks <vault> [words] ...`: MCP `list_tasks` as a table.
Future<int> _tasks(List<String> args) async {
  const texts = {'status', 'parent', 'sort', 'board', 'view', 'cursor'};
  String? vault;
  final words = <String>[];
  final call = <String, Object?>{};
  final filter = <Object>[];
  var json = false;
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--json') {
      json = true;
    } else if (arg.startsWith('--')) {
      if (i + 1 >= args.length) throw _UsageException('Missing value: $arg');
      final value = args[++i];
      final name = arg.substring(2);
      if (texts.contains(name)) {
        call[name] = value;
      } else if (name == 'columns') {
        call[name] = value.split(',');
      } else if (name == 'limit') {
        call[name] =
            int.tryParse(value) ??
            (throw _UsageException('Invalid limit: $value'));
      } else if (name == 'where') {
        final parts = value.split(':');
        if (parts.length < 2) {
          throw _UsageException('--where needs field:op:value');
        }
        final wanted = parts.skip(2).join(':');
        filter.add({
          'field': parts[0],
          'op': parts[1],
          if (parts.length > 2)
            'value': parts[1] == 'anyOf' ? wanted.split(',') : wanted,
        });
      } else {
        throw _UsageException('Invalid tasks option: $arg');
      }
    } else if (vault == null) {
      vault = arg;
    } else {
      words.add(arg);
    }
  }
  if (vault == null) throw _UsageException('tasks requires <vault>');
  if (!json) {
    call['columns'] ??= ['id', 'text', 'status', 'left', 'scheduled', 'due'];
  }
  final result = await _vaultTool(vault, 'tasks', 'list_tasks', {
    ...call,
    if (words.isNotEmpty) 'query': words.join(' '),
    if (filter.isNotEmpty) 'filter': filter,
  });
  if (result == null) return 1;
  final [page, ...more] = result;
  if (json) {
    stdout.writeln(page);
  } else {
    final columns = {'id', ...call['columns'] as List<String>};
    stdout.writeln(
      rowsToTsv(columns.toList(), [
        for (final task in jsonDecode(page) as List)
          [
            for (final column in columns)
              switch ((task as Map)[column]) {
                null => '',
                final List list => list.join(', '),
                final value => '$value',
              },
          ],
      ]),
    );
  }
  more.forEach(stderr.writeln);
  return 0;
}

/// `anthorum task <vault> <task id> ...`: MCP `update_task`.
Future<int> _task(List<String> args) async {
  if (args.length < 2 || args[0].startsWith('--') || args[1].startsWith('--')) {
    throw _UsageException('task requires <vault> <task id>');
  }
  const texts = {
    'note',
    'status',
    'left',
    'priority',
    'scheduled',
    'due',
    'parent',
  };
  final call = <String, Object?>{'id': args[1]};
  final people = <String>[];
  final fields = <String, String>{};
  for (var i = 2; i < args.length; i += 2) {
    final arg = args[i];
    if (arg == '--clock') {
      call['clock'] = true;
      i--;
      continue;
    }
    if (!arg.startsWith('--')) throw _UsageException('Unexpected: $arg');
    if (i + 1 >= args.length) throw _UsageException('Missing value: $arg');
    final value = args[i + 1];
    final name = arg.substring(2);
    if (texts.contains(name)) {
      call[name] = value == 'none' ? '' : value;
    } else if (name == 'person') {
      call['people'] = people;
      if (value != 'none') people.add(value);
    } else if (name == 'field' && value.contains('=')) {
      final at = value.indexOf('=');
      fields[value.substring(0, at)] = value.substring(at + 1);
      call['fields'] = fields;
    } else {
      throw _UsageException('Invalid task option: $arg $value');
    }
  }
  final result = await _vaultTool(args[0], 'task', 'update_task', call);
  result?.forEach(stdout.writeln);
  return result == null ? 1 : 0;
}

/// The text blocks of one MCP tool's answer, or null after printing its error
/// under the name of [command].
Future<List<String>?> _vaultTool(
  String vault,
  String command,
  String tool,
  Map<String, Object?> arguments,
) async {
  final root = Directory(vault).absolute;
  if ((await inspectVaultStorage(LocalVaultStorage(root))).kind !=
      VaultStorageKind.validVault) {
    throw StateError('Anthorum vault marker is missing or invalid');
  }
  final result =
      await callMcpTool(root, {'name': tool, 'arguments': arguments}) as Map;
  final blocks = [
    for (final block in result['content'] as List)
      (block as Map)['text'] as String,
  ];
  if (result['isError'] == true) {
    stderr.writeln('$command: ${blocks.join('\n')}');
    return null;
  }
  return blocks;
}

class _UsageException implements Exception {
  const _UsageException(this.message);
  final String message;
}

const _packageHint =
    'Notes use the anthorum Typst helper, vendored in _system/ so the vault '
    'compiles offline. Outside a vault: '
    '#import "@preview/anthorum:0.4.0" as anthorum '
    '(https://typst.app/universe/package/anthorum)';

Future<int> _learnReport(List<String> args) async {
  String? vault;
  int? weeks;
  var json = false;
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--json') {
      json = true;
    } else if (arg == '--weeks' && i + 1 < args.length) {
      weeks = int.tryParse(args[++i]);
      if (weeks == null || weeks < 1) throw _UsageException('Invalid weeks');
    } else if (!arg.startsWith('-') && vault == null) {
      vault = arg;
    } else {
      throw _UsageException(
        'learn-report requires <vault> [--json] [--weeks N]',
      );
    }
  }
  if (vault == null) throw _UsageException('learn-report requires <vault>');
  final storage = LocalVaultStorage(Directory(vault));
  if ((await inspectVaultStorage(storage)).kind !=
      VaultStorageKind.validVault) {
    throw StateError('Anthorum vault marker is missing or invalid');
  }
  final report = await learnReport(storage, weeks: weeks);
  final checks = await learnCheckWeeks(storage, weeks: weeks);
  final moved = await namesMovedByAnswers(storage);
  stdout.writeln(
    json
        ? jsonEncode({...learnReportJson(report, moved), 'checks': checks})
        : [
            learnReportText(report, moved),
            if (checks.isNotEmpty) learnCheckText(checks),
          ].join('\n\n'),
  );
  return 0;
}

/// Writes a file the caller named, whole or not at all. A link stays a link,
/// and `/dev/stdout` or a pipe gets the bytes directly.
Future<void> _writeOut(
  String path,
  List<int> bytes, {
  bool ownerOnly = false,
}) async {
  // The shell's `>> file` makes these a plain file, which must grow.
  final stream = RegExp(
    r'^(?:/dev/std(in|out|err)|(?:/dev|/proc/self)/fd/(\d+))$',
  ).firstMatch(path);
  if (stream != null) {
    final IOSink sink = switch (stream[1] ?? stream[2]) {
      'out' || '1' => stdout,
      'err' || '2' => stderr,
      _ => File(path).openWrite(mode: FileMode.append),
    };
    sink.add(bytes);
    await sink.flush();
    if (sink is! Stdout) await sink.close();
    return;
  }
  final file = File(path);
  final stat = await file.stat();
  if (stat.type == FileSystemEntityType.notFound) {
    return writeFileAtomic(file, bytes, ownerOnly: ownerOnly);
  }
  if (stat.mode & 0xF000 != 0x8000) {
    final sink = file.openWrite()..add(bytes);
    return sink.close();
  }
  await writeFileAtomic(
    File(await file.resolveSymbolicLinks()),
    bytes,
    ownerOnly: ownerOnly,
  );
}
