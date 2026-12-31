import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../safe_file_name.dart';
import 'daily_note.dart';
import 'heal_detect.dart';
import 'heal_record.dart';
import 'helper_name.dart';
import 'models.dart';
import 'scanner.dart';
import 'preview_server.dart';
import 'terminal_render.dart';
import 'typst_engine.dart';
import 'vault.dart' show reserveNoteId;
import 'values.dart';

/// `anthorum lsp`: a Language Server Protocol server for a Anthorum vault.
///
/// This layer knows the vault: which note a `#tylog.ref-note("…")` points
/// at, who links back, which links are dead. It parses source only (no Typst
/// compile), so it starts in a moment on a vault of thousands of notes.
/// Typst language features come from Anthorum's own engine (LSP.2 onward).
class AnthorumLanguageServer {
  AnthorumLanguageServer({
    required this.notify,
    this.requestClient,
    Future<TypstEngine?> Function(String root)? startEngine,
    this.checkDelay = const Duration(milliseconds: 250),
  }) : _startEngine = startEngine ?? TypstEngineProcess.start;

  /// Sends a server-to-client notification (`textDocument/publishDiagnostics`).
  final void Function(String method, Map<String, Object?> params) notify;

  /// Sends a server-to-client request (`window/showDocument`); its answer is
  /// not needed.
  final void Function(String method, Map<String, Object?> params)?
  requestClient;

  /// Live previews by vault-relative path (`anthorum.preview`).
  final _previews = <String, PreviewServer>{};

  Directory? _root;
  final _sources = <String, String>{}; // vault-relative path -> text
  final _notes = <String, NoteRef>{};

  /// Time and size of each file at the last look, so a look reads only changes.
  final _stamps = <String, (DateTime, int)>{};
  final _open = <String>{};

  /// Whether the editor can tell about files changed outside it.
  var _canWatch = false;
  LinkResolver? _resolver;
  final _links = <String, List<_Link>>{};

  /// Anthorum's Typst engine; null when `anthorum-engine` is not installed, and the
  /// server then offers the vault features only.
  TypstEngine? _engine;
  final Future<TypstEngine?> Function(String root) _startEngine;

  /// How long typing must pause before the engine compiles.
  final Duration checkDelay;
  final _checks = <String, Timer>{};
  final _typst = <String, List<Map<String, Object?>>>{};

  static const capabilities = <String, Object?>{
    'textDocumentSync': {'openClose': true, 'change': 1, 'save': true},
    'completionProvider': {
      'triggerCharacters': ['"', '[', '#', '.', '(', ':', '<', '@'],
    },
    'definitionProvider': true,
    'referencesProvider': true,
    'hoverProvider': true,
    'documentSymbolProvider': true,
    'workspaceSymbolProvider': true,
    'documentLinkProvider': {'resolveProvider': false},
    'codeActionProvider': {
      'codeActionKinds': ['quickfix'],
    },
    'executeCommandProvider': {
      'commands': [
        'anthorum.preview',
        'anthorum.export',
        'anthorum.today',
        'anthorum.newNote',
        'anthorum.heal',
      ],
    },
    'workspace': {
      'fileOperations': {
        'didCreate': _noteFiles,
        'didRename': _noteFiles,
        'didDelete': _noteFiles,
      },
    },
  };

  static const _noteFiles = {
    'filters': [
      {
        'scheme': 'file',
        'pattern': {'glob': '**/*.typ', 'matches': 'file'},
      },
      {
        'scheme': 'file',
        'pattern': {'glob': '**', 'matches': 'folder'},
      },
    ],
  };

  /// Handles one request or notification; returns the result for requests.
  Future<Object?> handle(String method, Map<String, Object?> params) async {
    switch (method) {
      case 'initialize':
        await _initialize(params);
        return {
          'capabilities': capabilities,
          'serverInfo': {'name': 'anthorum', 'version': '0.1.0'},
        };
      case 'textDocument/didOpen':
        final doc = params['textDocument'] as Map;
        final path = _pathOf(doc['uri'] as String);
        if (path == null) return null;
        _open.add(path);
        _update(path, doc['text'] as String);
        _publish(path);
        await _engineOpen(path);
      case 'textDocument/didChange':
        final path = _pathOf((params['textDocument'] as Map)['uri'] as String);
        final changes = params['contentChanges'] as List;
        if (path == null || changes.isEmpty) return null;
        _update(path, (changes.last as Map)['text'] as String);
        _publish(path);
        await _engineOpen(path);
      case 'initialized':
        if (_canWatch) {
          requestClient?.call('client/registerCapability', {
            'registrations': [
              {
                'id': 'anthorum-notes',
                'method': 'workspace/didChangeWatchedFiles',
                'registerOptions': {
                  'watchers': [
                    {'globPattern': '**/*.typ'},
                  ],
                },
              },
            ],
          });
        }
      case 'textDocument/didSave':
        // An editor that can't watch files: a save is the moment to look.
        if (!_canWatch) await _readFiles();
        // A rename or a new note elsewhere can heal links: re-check open notes.
        _publishOpen();
      case 'workspace/didChangeWatchedFiles':
        await _filesChanged([
          for (final change in (params['changes'] as List).cast<Map>())
            change['uri'] as String,
        ]);
      case 'workspace/didCreateFiles' || 'workspace/didDeleteFiles':
        await _filesChanged([
          for (final file in (params['files'] as List).cast<Map>())
            file['uri'] as String,
        ]);
      case 'workspace/didRenameFiles':
        await _filesChanged([
          for (final file in (params['files'] as List).cast<Map>()) ...[
            file['oldUri'] as String,
            file['newUri'] as String,
          ],
        ]);
      case 'textDocument/didClose':
        final path = _pathOf((params['textDocument'] as Map)['uri'] as String);
        if (path == null) return null;
        _open.remove(path);
        _checks.remove(path)?.cancel();
        _typst.remove(path);
        await _engineRequest({'op': 'close', 'path': _forEngine(path)});
        await _reread(path);
        notify('textDocument/publishDiagnostics', {
          'uri': _uriOf(path),
          'diagnostics': <Object?>[],
        });
      case 'textDocument/completion':
        final items = _completion(params);
        return items.isNotEmpty ? items : await _typstCompletion(params);
      case 'textDocument/definition':
        return _definition(params) ?? await _typstDefinition(params);
      case 'textDocument/references':
        return _references(params);
      case 'textDocument/hover':
        return _hover(params) ?? await _typstHover(params);
      case 'textDocument/documentSymbol':
        return _documentSymbols(params);
      case 'textDocument/documentLink':
        return _documentLinks(params);
      case 'textDocument/codeAction':
        return _codeActions(params);
      case 'workspace/executeCommand':
        return _executeCommand(params);
      case 'workspace/symbol':
        return _workspaceSymbols(params['query'] as String? ?? '');
    }
    return null;
  }

  Future<void> _initialize(Map<String, Object?> params) async {
    final folders = params['workspaceFolders'];
    final uri = folders is List && folders.isNotEmpty
        ? (folders.first as Map)['uri'] as String?
        : params['rootUri'] as String?;
    final start = uri != null
        ? Directory.fromUri(Uri.parse(uri))
        : Directory(params['rootPath'] as String? ?? Directory.current.path);
    // As the editor names it, also through a linked folder: it sends and
    // expects its own spelling of every path.
    final found = _vaultRootOf(start).path;
    _root = Directory(
      found.length > 1 ? found.replaceFirst(RegExp(r'[\\/]+$'), '') : found,
    );
    final workspace = switch (params['capabilities']) {
      {'workspace': final Map workspace} => workspace,
      _ => const {},
    };
    _canWatch = switch (workspace['didChangeWatchedFiles']) {
      {'dynamicRegistration': true} => true,
      _ => false,
    };
    await _readFiles();
    try {
      _realRoot = _root!.resolveSymbolicLinksSync();
    } on FileSystemException {
      _realRoot = _root!.path;
    }
    _engine = await _startEngine(_realRoot);
  }

  /// Reads every note of the vault that is not open in the editor, and
  /// forgets those that are gone.
  Future<void> _readFiles() async {
    final files = <String>{};
    await for (final entity in _root!.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is! File || !entity.path.endsWith('.typ')) continue;
      final path = _relative(entity.path);
      if (path == null || _skipped(path)) continue;
      files.add(path);
    }
    // Sorted, so answers come in the same order on every machine.
    for (final path in {...files, ..._sources.keys}.toList()..sort()) {
      if (_open.contains(path)) continue;
      final stat = await File(_absolute(path)).stat();
      final stamp = (stat.modified, stat.size);
      if (_stamps[path] == stamp) continue;
      await _reread(path);
      _stamps[path] = stamp;
    }
  }

  /// Files or folders the editor, or a program beside it, made, changed,
  /// moved or removed. A note open in the editor keeps the editor's text.
  Future<void> _filesChanged(List<String> uris) async {
    for (final uri in uris) {
      final path = _pathOf(uri);
      if (path == null || _skipped(path)) continue;
      if (!path.endsWith('.typ')) {
        // A folder: its notes are not named one by one.
        await _readFiles();
        break;
      }
      if (!_open.contains(path)) await _reread(path);
    }
    _publishOpen();
  }

  /// Takes the text of [path] from disk; a file that is gone is forgotten.
  Future<void> _reread(String path) async {
    final file = File(_absolute(path));
    try {
      final source = await file.readAsString();
      if (source != _sources[path]) _update(path, source);
    } on FileSystemException {
      if (await file.exists()) return;
      _sources.remove(path);
      _notes.remove(path);
      _links.remove(path);
      _resolver = null;
    }
  }

  /// Stops the engine.
  Future<void> dispose() async {
    for (final preview in _previews.values) {
      await preview.close();
    }
    _previews.clear();
    for (final timer in _checks.values) {
      timer.cancel();
    }
    await _engine?.close();
    _engine = null;
  }

  // ---- Typst engine -------------------------------------------------------

  String _absolute(String path) => '${_root!.path}/$path';

  /// The vault without links in its path, as the engine names files.
  String _realRoot = '';
  String _forEngine(String path) => '$_realRoot/$path';

  /// The editor's name of a file the engine speaks of.
  String _uriFromEngine(String file) => switch (_relative(file)) {
    final path? => _uriOf(path),
    null => Uri.file(file).toString(),
  };

  Future<Object?> _engineRequest(Map<String, Object?> request) async {
    final engine = _engine;
    if (engine == null) return null;
    try {
      return await engine.request(request);
    } on StateError {
      return null;
    }
  }

  Future<void> _engineOpen(String path) async {
    if (_engine == null) return;
    await _engineRequest({
      'op': 'open',
      'path': _forEngine(path),
      'text': _sources[path],
    });
    _checks.remove(path)?.cancel();
    _checks[path] = Timer(checkDelay, () => _check(path));
  }

  Future<void> _check(String path) async {
    _checks.remove(path);
    final result = await _engineRequest({
      'op': 'check',
      'path': _forEngine(path),
    });
    if (result is! Map || !_open.contains(path)) return;
    _typst[path] = [
      for (final d in (result['diagnostics'] as List? ?? const []).cast<Map>())
        if (_relative(d['path'] as String) == path)
          {
            'range': d['range'],
            'severity': d['severity'] == 'error' ? 1 : 2,
            'source': 'typst',
            'message': [
              d['message'],
              for (final hint in (d['hints'] as List? ?? const []))
                'hint: $hint',
            ].join('\n'),
          },
    ];
    _publish(path);
    for (final preview in _previews.values) {
      unawaited(preview.refresh());
    }
  }

  /// The editor commands, named like the app's short commands (LSP.20):
  /// `anthorum.preview [uri]`, `anthorum.export [uri]`, `anthorum.today`,
  /// `anthorum.newNote [title]`, `anthorum.heal [uri]`.
  Future<Object?> _executeCommand(Map<String, Object?> params) async {
    final arguments = params['arguments'] as List? ?? const [];
    final first = arguments.firstOrNull;
    String? target() => first is String && first.contains(':')
        ? _pathOf(first)
        : (_open.isEmpty ? null : _open.last);
    return switch (params['command']) {
      'anthorum.preview' => _preview(target()),
      'anthorum.export' => _exportPdf(target()),
      'anthorum.today' => _today(DateTime.now()),
      'anthorum.newNote' => _newNote(
        first is String && first.trim().isNotEmpty ? first.trim() : 'Untitled',
        DateTime.now(),
      ),
      'anthorum.heal' => _healFile(target()),
      final other => throw StateError('Unknown command $other'),
    };
  }

  /// `anthorum.export`: writes the PDF next to the Typst file.
  Future<Object?> _exportPdf(String? path) async {
    if (path == null) throw StateError('Open a Typst file to export');
    final out = '${_absolute(path).replaceFirst(RegExp(r'\.typ$'), '')}.pdf';
    final result = await _engineRequest({
      'op': 'export',
      'path': _forEngine(path),
      'out': out,
    });
    if (_engine == null) {
      throw StateError('Export needs anthorum-engine (docs/editors.md)');
    }
    if (result is! Map || result['written'] == null) {
      throw StateError('Fix the errors before export');
    }
    notify('window/showMessage', {'type': 3, 'message': 'Exported $out'});
    return {'path': out};
  }

  /// `anthorum.today`: opens today's daily page, starting it when it is new.
  Future<Object?> _today(DateTime now) async {
    String two(int n) => n.toString().padLeft(2, '0');
    final day = '${now.year}-${two(now.month)}-${two(now.day)}';
    final path = 'daily/${now.year}/${two(now.month)}/$day.typ';
    return _openOrStart(path, emptyDailyTemplate(path)!);
  }

  /// `anthorum.newNote [title]`: starts a note in `notes/` and opens it. The id
  /// is the app's: a time stamp and the title's slug.
  Future<Object?> _newNote(String title, DateTime now) async {
    String two(int n) => n.toString().padLeft(2, '0');
    final stamp =
        '${now.year}${two(now.month)}${two(now.day)}-'
        '${two(now.hour)}${two(now.minute)}${two(now.second)}';
    final slug = slugify(title);
    final id = reserveNoteId(slug.isEmpty ? stamp : '$stamp-$slug', {
      for (final note in _notes.values) note.id,
    });
    final base = safeNoteFileName(title);
    var path = 'notes/$base.typ';
    for (var n = 2; File(_absolute(path)).existsSync(); n++) {
      path = 'notes/$base ($n).typ';
    }
    return _openOrStart(path, starterNoteSource(id: id, title: title));
  }

  /// Opens [path] in the editor; a missing file is created with [starter]
  /// first. An existing file is never overwritten.
  Future<Object?> _openOrStart(String path, String starter) async {
    final file = File(_absolute(path));
    if (!file.existsSync()) {
      await file.parent.create(recursive: true);
      final raf = await file.open(mode: FileMode.writeOnlyAppend);
      try {
        if (await raf.length() == 0) await raf.writeString(starter);
      } finally {
        await raf.close();
      }
      if (!_sources.containsKey(path)) _update(path, await file.readAsString());
    }
    final uri = _uriOf(path);
    requestClient?.call('window/showDocument', {'uri': uri, 'takeFocus': true});
    return {'uri': uri};
  }

  /// `anthorum.heal [uri]`: applies every sure (tier 1) fix in the file at once,
  /// through the editor, so the buffer stays the only writer (HEAL.2).
  Future<Object?> _healFile(String? path) async {
    final source = path == null ? null : _sources[path];
    if (path == null || source == null) {
      throw StateError('Open a note to heal');
    }
    final records = [
      for (final record in await _healRecords(path, 0, source.length))
        if (record.tier == 1 && record.edits.every((e) => e.path == path))
          record,
    ];
    final edit = await _workspaceEdit([for (final r in records) ...r.edits]);
    if (records.isEmpty || edit == null) {
      notify('window/showMessage', {'type': 3, 'message': 'Nothing to heal'});
      return {'fixed': 0};
    }
    requestClient?.call('workspace/applyEdit', {
      'label': 'Anthorum heal',
      'edit': edit,
    });
    return {'fixed': records.length};
  }

  /// `anthorum.preview`: opens a live preview of the file in the browser.
  /// A click on a page moves the editor to that place in the source.
  Future<Object?> _preview(String? path) async {
    final engine = _engine;
    if (engine == null) {
      throw StateError('Preview needs anthorum-engine (docs/editors.md)');
    }
    if (path == null) throw StateError('Open a Typst file to preview');
    final preview = _previews[path] ??= await PreviewServer.start(
      engine,
      _forEngine(path),
      onJump: (jump) {
        final file = jump['path'];
        if (file is! String) return;
        final at = {'line': jump['line'], 'character': jump['character']};
        requestClient?.call('window/showDocument', {
          'uri': _uriFromEngine(file),
          'takeFocus': true,
          'selection': {'start': at, 'end': at},
        });
      },
    );
    requestClient?.call('window/showDocument', {
      'uri': preview.url.toString(),
      'external': true,
    });
    return {'url': preview.url.toString()};
  }

  Future<Object?> _typstCompletion(Map<String, Object?> params) async {
    final path = _pathOf((params['textDocument'] as Map)['uri'] as String);
    if (path == null) return const [];
    final position = params['position'] as Map;
    final context = params['context'] as Map?;
    final result = await _engineRequest({
      'op': 'complete',
      'path': _forEngine(path),
      'line': position['line'],
      'character': position['character'],
      'explicit': context?['triggerKind'] == 1,
    });
    if (result is! Map) return const [];
    final range = {'start': result['from'], 'end': result['to']};
    return [
      for (final item in (result['items'] as List).cast<Map>())
        {
          'label': item['label'],
          'kind': _completionKinds[item['kind']] ?? 1,
          'detail': ?item['detail'],
          'insertTextFormat': 2, // Snippet
          'textEdit': {'range': range, 'newText': item['snippet']},
        },
    ];
  }

  static const _completionKinds = {
    'syntax': 15, // Snippet
    'function': 3,
    'type': 7, // Class
    'param': 5, // Field
    'constant': 21,
    'path': 17, // File
    'package': 9, // Module
    'label': 18, // Reference
    'font': 1, // Text
    'symbol': 1,
  };

  Future<Object?> _typstHover(Map<String, Object?> params) async {
    final path = _pathOf((params['textDocument'] as Map)['uri'] as String);
    if (path == null) return null;
    final position = params['position'] as Map;
    final result = await _engineRequest({
      'op': 'hover',
      'path': _forEngine(path),
      'line': position['line'],
      'character': position['character'],
    });
    if (result is! Map) return null;
    final text = result['text'] as String;
    return {
      'contents': {
        'kind': 'markdown',
        'value': result['code'] == true ? '```typst\n$text\n```' : text,
      },
    };
  }

  Future<Object?> _typstDefinition(Map<String, Object?> params) async {
    final path = _pathOf((params['textDocument'] as Map)['uri'] as String);
    if (path == null) return null;
    final position = params['position'] as Map;
    final result = await _engineRequest({
      'op': 'definition',
      'path': _forEngine(path),
      'line': position['line'],
      'character': position['character'],
    });
    if (result is! Map || result['path'] == null) return null;
    return {
      'uri': _uriFromEngine(result['path'] as String),
      'range': result['range'],
    };
  }

  void _update(String path, String source) {
    _sources[path] = source;
    _notes[path] = scanNote(path, source);
    _links[path] = _refLinks(source);
    _resolver = null;
  }

  LinkResolver get _resolve => _resolver ??= LinkResolver(_notes.values);

  // ---- requests -----------------------------------------------------------

  List<Map<String, Object?>> _completion(Map<String, Object?> params) {
    final (path, source, offset) = _position(params);
    if (source == null) return const [];
    final lineStart = (offset == 0
        ? 0
        : source.lastIndexOf('\n', offset - 1) + 1);
    final before = source.substring(lineStart, offset);
    final refOpen = RegExp(r'ref-note\(\s*"([^"]*)$').firstMatch(before);
    final wiki = RegExp(r'\[\[([^\]]*)$').firstMatch(before);
    if (refOpen == null && wiki == null) return const [];
    final typed = (refOpen ?? wiki)![1]!;
    final replaceFrom = refOpen != null
        ? offset - typed.length
        : lineStart + wiki!.start;
    // An editor that closes brackets itself has put `]]` behind the cursor.
    final closed = refOpen == null && source.startsWith(']]', offset) ? 2 : 0;
    final range = _range(source, replaceFrom, offset + closed);
    final items = <Map<String, Object?>>[];
    for (final note in _notes.values) {
      if (note.path == path) continue;
      final text = refOpen != null
          ? note.id
          : '#${helperNameIn(source)}.ref-note(${typstString(note.id)})'
                '[${escapeMarkup(note.title)}]';
      items.add({
        'label': note.title,
        'kind': 18, // Reference
        'detail': '${note.kind} · ${note.path}',
        'filterText': refOpen != null
            ? '${note.title} ${note.id}'
            : '[[${note.title}',
        'sortText': note.title.toLowerCase(),
        'textEdit': {'range': range, 'newText': text},
      });
    }
    return items;
  }

  Object? _definition(Map<String, Object?> params) {
    final (path, source, offset) = _position(params);
    if (path == null || source == null) return null;
    final link = _linkAt(path, offset);
    if (link == null) return null;
    final target = _resolve.resolve(link.target);
    if (target.status == LinkResolutionStatus.resolved) {
      return _location(target.path!);
    }
    if (target.status == LinkResolutionStatus.ambiguous) {
      return [for (final candidate in target.candidates) _location(candidate)];
    }
    return null;
  }

  List<Map<String, Object?>> _references(Map<String, Object?> params) {
    final (path, source, offset) = _position(params);
    if (path == null || source == null) return const [];
    final link = _linkAt(path, offset);
    final String? target;
    if (link != null) {
      final resolved = _resolve.resolve(link.target);
      target = resolved.status == LinkResolutionStatus.resolved
          ? resolved.path
          : null;
    } else {
      target = path;
    }
    if (target == null) return const [];
    return [
      for (final entry in _links.entries)
        for (final other in entry.value)
          if (_resolve.resolve(other.target).path == target)
            {
              'uri': _uriOf(entry.key),
              'range': _range(_sources[entry.key]!, other.start, other.end),
            },
    ];
  }

  Object? _hover(Map<String, Object?> params) {
    final (path, source, offset) = _position(params);
    if (path == null || source == null) return null;
    final link = _linkAt(path, offset);
    if (link == null) return null;
    final resolved = _resolve.resolve(link.target);
    final String value;
    switch (resolved.status) {
      case LinkResolutionStatus.unresolved:
        value = 'No note **${link.target}** in this vault.';
      case LinkResolutionStatus.ambiguous:
        value =
            '**${link.target}** matches ${resolved.candidates.length} notes:\n'
            '${resolved.candidates.map((p) => '- $p').join('\n')}';
      case LinkResolutionStatus.resolved:
        final note = _notes[resolved.path]!;
        final backlinks = _backlinkCount(note.path);
        final preview = renderNoteForTerminal(
          _sources[note.path]!,
          path: note.path,
          color: false,
          width: 72,
        ).split('\n').take(14).join('\n').trimRight();
        value =
            '**${note.title}** · ${note.kind} · '
            '$backlinks backlink${backlinks == 1 ? '' : 's'}\n\n'
            '`${note.path}`\n\n```text\n$preview\n```';
    }
    return {
      'contents': {'kind': 'markdown', 'value': value},
      'range': _range(source, link.start, link.end),
    };
  }

  List<Map<String, Object?>> _documentSymbols(Map<String, Object?> params) {
    final path = _pathOf((params['textDocument'] as Map)['uri'] as String);
    final source = path == null ? null : _sources[path];
    if (source == null) return const [];
    final heading = RegExp(r'^(=+)\s+(.+)$', multiLine: true);
    final roots = <Map<String, Object?>>[];
    final stack = <(int, Map<String, Object?>)>[];
    for (final match in heading.allMatches(source)) {
      if (_inRawOrComment(source, match.start)) continue;
      final level = match[1]!.length;
      final symbol = <String, Object?>{
        'name': match[2]!.trim(),
        'kind': 15, // String: headings are text, not code symbols
        'range': _range(source, match.start, match.end),
        'selectionRange': _range(source, match.start, match.end),
        'children': <Map<String, Object?>>[],
      };
      while (stack.isNotEmpty && stack.last.$1 >= level) {
        stack.removeLast();
      }
      if (stack.isEmpty) {
        roots.add(symbol);
      } else {
        (stack.last.$2['children'] as List).add(symbol);
      }
      stack.add((level, symbol));
    }
    return roots;
  }

  List<Map<String, Object?>> _documentLinks(Map<String, Object?> params) {
    final path = _pathOf((params['textDocument'] as Map)['uri'] as String);
    final source = path == null ? null : _sources[path];
    if (path == null || source == null) return const [];
    return [
      for (final link in _links[path] ?? const <_Link>[])
        if (_resolve.resolve(link.target) case LinkResolution(
          status: LinkResolutionStatus.resolved,
          :final path?,
        ))
          {
            'range': _range(source, link.targetStart, link.targetEnd),
            'target': _uriOf(path),
            'tooltip': _notes[path]?.title,
          },
    ];
  }

  List<Map<String, Object?>> _workspaceSymbols(String query) {
    final wanted = query.toLowerCase();
    return [
      for (final note in _notes.values)
        if (wanted.isEmpty ||
            note.title.toLowerCase().contains(wanted) ||
            note.id.toLowerCase().contains(wanted) ||
            note.aliases.any((a) => a.toLowerCase().contains(wanted)))
          {
            'name': note.title,
            'kind': 1, // File
            'containerName': note.kind,
            'location': _location(note.path),
          },
    ];
  }

  // ---- self-healing as quick fixes ----------------------------------------

  /// The vault's heal detectors (the same ones as `anthorum heal` and the app's
  /// Fix button) offered as quick fixes for the dead links in [range].
  Future<List<Map<String, Object?>>> _codeActions(
    Map<String, Object?> params,
  ) async {
    final path = _pathOf((params['textDocument'] as Map)['uri'] as String);
    final source = path == null ? null : _sources[path];
    if (path == null || source == null) return const [];
    final range = params['range'] as Map;
    final from = _offset(
      source,
      (range['start'] as Map)['line'] as int,
      (range['start'] as Map)['character'] as int,
    );
    final to = _offset(
      source,
      (range['end'] as Map)['line'] as int,
      (range['end'] as Map)['character'] as int,
    );
    final actions = <Map<String, Object?>>[];
    for (final record in await _healRecords(path, from, to)) {
      final edit = await _workspaceEdit(record.edits);
      if (edit == null) continue;
      actions.add({
        'title': _healTitle(record),
        'kind': 'quickfix',
        'isPreferred': record.tier == 1,
        'edit': edit,
      });
    }
    return actions;
  }

  /// Heal records for the dead links of [path] between [from] and [to].
  Future<List<HealRecord>> _healRecords(String path, int from, int to) async {
    final broken = [
      for (final link in _links[path] ?? const <_Link>[])
        if (link.end >= from && link.start <= to)
          if (_resolve.resolve(link.target)
              case LinkResolution(status: final status)
              when status != LinkResolutionStatus.resolved &&
                  !link.target.contains('://') &&
                  !link.target.startsWith('olt-'))
            (link, status),
    ];
    if (broken.isEmpty) return const [];
    final index = VaultIndex(
      notesByPath: Map.of(_notes),
      backlinksByTarget: const {},
      problems: [
        for (final (link, status) in broken)
          PkmsProblem(
            code: status == LinkResolutionStatus.ambiguous
                ? 'ambiguous-link'
                : 'broken-link',
            severity: PkmsSeverity.warning,
            subject: path,
            message: '${status.name} link: ${link.target}',
          ),
      ],
    );
    final List<HealRecord> records;
    try {
      records = await detectHeal(
        index,
        _read,
        HealLedger(const []),
        device: 'anthorum-lsp',
        // Quick fixes sit on dead links; formatting checks read every day.
        only: {
          for (final name in healDetectors.keys)
            if (!formatDetectorTier.containsKey(name)) name,
        },
        // An editor request never waits on a compile (HEAL.1).
        levels: const {HealLevel.source, HealLevel.vault},
      );
    } on HealRefused {
      return const [];
    }
    final targets = {for (final (link, _) in broken) link.target};
    return [
      for (final record in records)
        if (record.subject == path)
          if (record.edits.where((e) => e.path == path) case final here
              when here.isNotEmpty
                  ? here.any(
                      (e) => e.start <= to && e.start + e.before.length >= from,
                    )
                  : targets.contains(record.evidence['target']))
            record,
    ];
  }

  Future<String> _read(String path) async =>
      _sources[path] ?? await File(_absolute(path)).readAsString();

  Future<Map<String, Object?>?> _workspaceEdit(List<HealEdit> edits) async {
    final changes = <Object?>[];
    final byPath = <String, List<HealEdit>>{};
    for (final edit in edits) {
      byPath.putIfAbsent(edit.path, () => []).add(edit);
    }
    for (final MapEntry(key: path, value: list) in byPath.entries) {
      final uri = _uriOf(path);
      final exists =
          _sources.containsKey(path) || File(_absolute(path)).existsSync();
      if (!exists) {
        if (list.length != 1 || list.single.before.isNotEmpty) return null;
        changes.add({
          'kind': 'create',
          'uri': uri,
          'options': {'ignoreIfExists': true},
        });
        changes.add({
          'textDocument': {'uri': uri, 'version': null},
          'edits': [
            {'range': _range('', 0, 0), 'newText': list.single.after},
          ],
        });
        continue;
      }
      final text = await _read(path);
      final textEdits = <Object?>[];
      for (final edit in list) {
        final end = edit.start + edit.before.length;
        if (end > text.length ||
            text.substring(edit.start, end) != edit.before) {
          return null; // the note changed since the detectors read it
        }
        textEdits.add({
          'range': _range(text, edit.start, end),
          'newText': edit.after,
        });
      }
      changes.add({
        'textDocument': {'uri': uri, 'version': null},
        'edits': textEdits,
      });
    }
    return {'documentChanges': changes};
  }

  static String _healTitle(HealRecord record) {
    final target = record.evidence['target'];
    return switch (record.detector) {
      'empty-target' => 'Heal: remove the empty link, keep its text',
      'journal-date' => 'Heal: make it a date link',
      'literal-code' => 'Heal: show it as code, not a link',
      'case-only' => 'Heal: fix the letter case of the link',
      'md-path' => 'Heal: link to the note, not the .md path',
      'anchor' => 'Heal: link to the note that has this heading',
      'redirect' => 'Heal: point to the renamed note',
      'raw-ref' => 'Heal: make it a note link',
      'same-name' => 'Heal: link to the note with the same name',
      'create-page' => 'Heal: create the note "$target"',
      'needs-import' => 'Heal: add the missing import',
      'drop-link' => 'Heal: remove the link, keep its text',
      'deleted-target' => 'Heal: unlink the deleted note',
      final other => 'Heal: $other',
    };
  }

  // ---- diagnostics --------------------------------------------------------

  void _publishOpen() {
    for (final path in _open) {
      _publish(path);
    }
  }

  void _publish(String path) {
    final source = _sources[path];
    if (source == null) return;
    final diagnostics = <Map<String, Object?>>[];
    for (final link in _links[path] ?? const <_Link>[]) {
      if (link.target.contains('://') || link.target.startsWith('olt-')) {
        continue;
      }
      final resolved = _resolve.resolve(link.target);
      if (resolved.status == LinkResolutionStatus.resolved) continue;
      final ambiguous = resolved.status == LinkResolutionStatus.ambiguous;
      diagnostics.add({
        'range': _range(source, link.targetStart, link.targetEnd),
        'severity': ambiguous ? 3 : 2, // Information : Warning
        'source': 'anthorum',
        'code': ambiguous ? 'ambiguous-link' : 'broken-link',
        'message': ambiguous
            ? '"${link.target}" matches ${resolved.candidates.length} notes: '
                  '${resolved.candidates.join(', ')}'
            : 'No note "${link.target}" in this vault',
      });
    }
    notify('textDocument/publishDiagnostics', {
      'uri': _uriOf(path),
      'diagnostics': [...?_typst[path], ...diagnostics],
    });
  }

  // ---- helpers ------------------------------------------------------------

  int _backlinkCount(String target) {
    var count = 0;
    for (final entry in _links.entries) {
      if (entry.key == target) continue;
      if (entry.value.any((l) => _resolve.resolve(l.target).path == target)) {
        count++;
      }
    }
    return count;
  }

  _Link? _linkAt(String path, int offset) {
    for (final link in _links[path] ?? const <_Link>[]) {
      if (offset >= link.start && offset <= link.end) return link;
    }
    return null;
  }

  (String?, String?, int) _position(Map<String, Object?> params) {
    final path = _pathOf((params['textDocument'] as Map)['uri'] as String);
    final source = path == null ? null : _sources[path];
    if (source == null) return (path, null, 0);
    final position = params['position'] as Map;
    return (
      path,
      source,
      _offset(source, position['line'] as int, position['character'] as int),
    );
  }

  Map<String, Object?> _location(String path) => {
    'uri': _uriOf(path),
    'range': {
      'start': {'line': 0, 'character': 0},
      'end': {'line': 0, 'character': 0},
    },
  };

  String? _pathOf(String uri) {
    final parsed = Uri.tryParse(uri);
    if (parsed == null || parsed.scheme != 'file' || _root == null) return null;
    return _relative(File.fromUri(parsed).absolute.path);
  }

  String? _relative(String absolute) {
    for (final root in {_root!.absolute.path, _realRoot}) {
      if (root.isEmpty) continue;
      final prefix = root.endsWith(Platform.pathSeparator)
          ? root
          : '$root${Platform.pathSeparator}';
      if (absolute.startsWith(prefix)) {
        return absolute.substring(prefix.length).replaceAll(r'\', '/');
      }
    }
    return null;
  }

  String _uriOf(String path) =>
      Uri.file('${_root!.absolute.path}/$path').toString();

  static bool _skipped(String path) =>
      path.startsWith('_system/') ||
      path.split('/').any((segment) => segment.startsWith('.'));

  static Directory _vaultRootOf(Directory start) {
    var current = start.absolute;
    while (true) {
      if (File('${current.path}/.anthorum/settings.json').existsSync() ||
          File('${current.path}/.tylog/settings.json').existsSync() ||
          File('${current.path}/_system/tylog.typ').existsSync()) {
        return current;
      }
      final parent = current.parent;
      if (parent.path == current.path) return start.absolute;
      current = parent;
    }
  }
}

class _Link {
  const _Link(
    this.target,
    this.start,
    this.end,
    this.targetStart,
    this.targetEnd,
  );

  final String target;

  /// The whole call, `#tylog.ref-note(...)[...]`.
  final int start, end;

  /// The quoted target string, quotes included.
  final int targetStart, targetEnd;
}

final _refTarget = RegExp(
  r'^#(?:tylog|anthorum)\.ref-note\(\s*"((?:\\.|[^"\\])*)"',
);

List<_Link> _refLinks(String source) => [
  for (final call in locateTypstCalls(source, names: const {'tylog.ref-note'}))
    if (_refTarget.firstMatch(call.source) case final match?)
      if (unescapeTypstString(match[1]!) case final target
          when target.isNotEmpty && target != '{self}')
        _Link(
          target,
          call.start,
          call.end,
          call.start + match.end - match[1]!.length - 2,
          call.start + match.end,
        ),
];

/// Whether [offset] sits in a raw block, inline raw or a comment, judged
/// line by line: good enough for the outline, which only needs to skip
/// `= headings` shown inside code samples.
bool _inRawOrComment(String source, int offset) {
  var fence = 0;
  for (final line in source.substring(0, offset).split('\n')) {
    fence = rawFenceAfter(line, fence);
  }
  return fence > 0;
}

int _lineOf(String source, int offset) =>
    '\n'.allMatches(source.substring(0, offset)).length;

int _offset(String source, int line, int character) {
  var start = 0;
  for (var i = 0; i < line; i++) {
    final next = source.indexOf('\n', start);
    if (next < 0) return source.length;
    start = next + 1;
  }
  final lineEnd = source.indexOf('\n', start);
  final end = lineEnd < 0 ? source.length : lineEnd;
  return (start + character).clamp(start, end);
}

Map<String, Object?> _range(String source, int start, int end) => {
  'start': _pos(source, start),
  'end': _pos(source, end),
};

Map<String, Object?> _pos(String source, int offset) {
  final lineStart = (offset == 0
      ? 0
      : source.lastIndexOf('\n', offset - 1) + 1);
  return {'line': _lineOf(source, offset), 'character': offset - lineStart};
}

/// Runs [server] over LSP base-protocol framing (`Content-Length` headers).
Future<void> serveLanguageServer(
  Stream<List<int>> input,
  IOSink output, {
  AnthorumLanguageServer Function(
    void Function(String, Map<String, Object?>) notify,
    void Function(String, Map<String, Object?>) request,
  )?
  create,
}) async {
  void send(Map<String, Object?> message) {
    final body = utf8.encode(jsonEncode(message));
    output.add(ascii.encode('Content-Length: ${body.length}\r\n\r\n'));
    output.add(body);
  }

  var requests = 0;
  final server =
      (create ?? (n, r) => AnthorumLanguageServer(notify: n, requestClient: r))(
        (method, params) =>
            send({'jsonrpc': '2.0', 'method': method, 'params': params}),
        (method, params) => send({
          'jsonrpc': '2.0',
          'id': 'tylog-${++requests}',
          'method': method,
          'params': params,
        }),
      );
  var buffer = <int>[];
  var shutdown = false;
  await for (final chunk in input) {
    buffer.addAll(chunk);
    while (true) {
      final headerEnd = _indexOfHeaderEnd(buffer);
      if (headerEnd < 0) break;
      final header = ascii.decode(buffer.sublist(0, headerEnd));
      final length = int.parse(
        RegExp(
          r'Content-Length:\s*(\d+)',
          caseSensitive: false,
        ).firstMatch(header)![1]!,
      );
      final bodyStart = headerEnd + 4;
      if (buffer.length < bodyStart + length) break;
      final message =
          jsonDecode(utf8.decode(buffer.sublist(bodyStart, bodyStart + length)))
              as Map<String, Object?>;
      buffer = buffer.sublist(bodyStart + length);
      final method = message['method'] as String?;
      final id = message['id'];
      if (method == 'exit') {
        await server.dispose();
        await output.flush();
        return;
      }
      if (method == null) continue; // a response to us; we send no requests
      if (method == 'shutdown') {
        shutdown = true;
        await server.dispose();
        send({'jsonrpc': '2.0', 'id': id, 'result': null});
        continue;
      }
      try {
        final result = shutdown
            ? null
            : await server.handle(
                method,
                (message['params'] as Map?)?.cast<String, Object?>() ?? {},
              );
        if (id != null) send({'jsonrpc': '2.0', 'id': id, 'result': result});
      } catch (error) {
        if (id != null) {
          send({
            'jsonrpc': '2.0',
            'id': id,
            'error': {'code': -32603, 'message': '$error'},
          });
        }
      }
    }
  }
}

int _indexOfHeaderEnd(List<int> buffer) {
  for (var i = 0; i + 3 < buffer.length; i++) {
    if (buffer[i] == 13 &&
        buffer[i + 1] == 10 &&
        buffer[i + 2] == 13 &&
        buffer[i + 3] == 10) {
      return i;
    }
  }
  return -1;
}
