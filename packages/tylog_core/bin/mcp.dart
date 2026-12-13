import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:tylog_core/tylog_core.dart';
import 'package:tylog_core/values.dart' show typstString, escapeMarkup;
import 'package:tylog_core/safe_file_name.dart' show safeNoteFileName;

import 'tylog.dart' show generateHealthReport;

const _tools = [
  {
    'name': 'upsert_record',
    'description': 'Create or update an owned record.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'kind': {'type': 'string'},
        'id': {'type': 'string'},
        'title': {'type': 'string'},
        'properties': {'type': 'object'},
        'body': {'type': 'string'},
        'owner': {'type': 'string'},
      },
      'required': ['kind', 'id', 'title', 'properties', 'owner'],
    },
  },
  {
    'name': 'propose_mention',
    'description': 'Queue a mention from a daily note for Incoming review.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'id': {'type': 'string', 'minLength': 1},
        'surface': {'type': 'string', 'minLength': 1},
        'type': {
          'type': 'string',
          'enum': ['person', 'place', 'organization', 'project', 'event'],
        },
        'line': {'type': 'integer', 'minimum': 1},
      },
      'required': ['id', 'surface', 'type', 'line'],
    },
  },
  {
    'name': 'add_task',
    'description': 'Add a task to an existing note by its unique ID.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'id': {'type': 'string', 'minLength': 1},
        'text': {'type': 'string', 'minLength': 1},
      },
      'required': ['id', 'text'],
    },
  },
  {
    'name': 'edit_note',
    'description':
        'Edit an existing note by its ID: append text at the end, or replace the body of one section (found by its heading; added at the end when missing). text is Markdown. The note header is never changed.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'id': {'type': 'string', 'minLength': 1},
        'mode': {
          'type': 'string',
          'enum': ['append', 'replace_section'],
        },
        'text': {'type': 'string'},
        'heading': {
          'type': 'string',
          'description': 'Section heading text, for replace_section',
        },
      },
      'required': ['id', 'mode', 'text'],
    },
  },
  {
    'name': 'daily_append',
    'description': 'Append literal text to an existing daily note.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'date': {'type': 'string', 'description': 'Day in YYYY-MM-DD format'},
        'text': {'type': 'string', 'minLength': 1},
      },
      'required': ['date', 'text'],
    },
  },
  {
    'name': 'save_conversation',
    'description':
        'Save a conversation with an agent as a TyLog note and link it from its day\'s daily page (today unless date is given; the daily page is created when it does not exist yet). project links it to a project note by ID. Use mode summary to log work.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'title': {'type': 'string'},
        'agent': {'type': 'string'},
        'model': {'type': 'string'},
        'mode': {
          'type': 'string',
          'enum': ['dialog', 'summary'],
        },
        'messages': {
          'type': 'array',
          'items': {
            'type': 'object',
            'properties': {
              'role': {
                'type': 'string',
                'enum': ['user', 'assistant'],
              },
              'text': {'type': 'string'},
            },
            'required': ['role', 'text'],
          },
        },
        'summary': {'type': 'string'},
        'date': {'type': 'string', 'description': 'Day in YYYY-MM-DD format'},
        'project': {'type': 'string', 'description': 'Project note ID'},
        'tags': {
          'type': 'array',
          'items': {'type': 'string'},
        },
      },
      'required': ['title', 'agent', 'mode'],
    },
  },
  {
    'name': 'incoming_list',
    'description': 'List vault notes with new attention.',
    'inputSchema': {'type': 'object', 'properties': {}},
  },
  {
    'name': 'health_report',
    'description':
        'Read the latest saved health report or generate a fresh one.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'refresh': {'type': 'boolean'},
      },
    },
  },
  {
    'name': 'backlinks',
    'description': 'List notes linking to a uniquely identified note.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'id': {'type': 'string', 'minLength': 1},
      },
      'required': ['id'],
    },
  },
  {
    'name': 'list_tasks',
    'description': 'List tasks in the vault.',
    'inputSchema': {'type': 'object', 'properties': {}},
  },
  {
    'name': 'search',
    'description':
        'Search note source text, ignoring case; returns up to 50 matches.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'query': {'type': 'string', 'minLength': 1},
      },
      'required': ['query'],
    },
  },
  {
    'name': 'repo_map',
    'description':
        'Map of a GitHub repository mapped in TyLog: areas (folders) and '
        'what each uses, the most imported files with their declarations, '
        'outside packages. Give area for that area\'s files. Without repo, '
        'lists the mapped repositories.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'repo': {'type': 'string', 'description': 'owner/name'},
        'area': {'type': 'string'},
        'budget': {'type': 'integer', 'minimum': 200, 'maximum': 40000},
      },
    },
  },
  {
    'name': 'short_commands',
    'description':
        'Short commands TyLog extensions offer in the slash menu: name, help, '
        'the text each writes into a note, an example. To use one, write that '
        'text into a line (for example with daily_append); TyLog reads it like '
        'anything typed.',
    'inputSchema': {'type': 'object', 'properties': {}},
  },
  {
    'name': 'get_note',
    'description': 'Read a note by its unique TyLog ID.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'id': {'type': 'string', 'minLength': 1},
      },
      'required': ['id'],
    },
  },
];

/// Sent to every MCP client on `initialize`: clients that support server
/// instructions add it to the agent's context, so logging does not depend on
/// an agent or a prompt remembering it.
const mcpInstructions =
    '''TyLog is the user's journal. It keeps a work log for a thesis.

Log your work: when you finish a piece of work (a change, a fix, a decision, a merged or opened pull request), call save_conversation once with mode "summary". Do it before you end the session, without being asked.
- title: what was done, a few words.
- summary: at most 6 short lines: what was done, why, the decision taken, and the pull request or commit link.
- date: the day the work happened (YYYY-MM-DD).
- project: the project note ID when the work belongs to a project (search for the project note to find it).
- agent and model: your own names.
Keep it short and factual. Never write personal or family names, or other private details, in a log entry.
The entry is linked from that day's daily page; the page is created if it does not exist.''';

Future<void> serveMcp(
  Directory root,
  Stream<List<int>> input,
  IOSink output,
) async {
  if ((await inspectVaultStorage(LocalVaultStorage(root))).kind !=
      VaultStorageKind.validVault) {
    throw StateError('TyLog vault marker is missing or invalid');
  }
  await for (final line
      in input.transform(utf8.decoder).transform(const LineSplitter())) {
    Object? id;
    try {
      final request = jsonDecode(line);
      if (request is! Map ||
          request['jsonrpc'] != '2.0' ||
          request['method'] is! String) {
        throw const FormatException('Invalid request');
      }
      id = request['id'];
      if (!request.containsKey('id')) continue;
      final method = request['method'];
      final params = request['params'];
      Object result;
      switch (method) {
        case 'initialize':
          final version = params is Map ? params['protocolVersion'] : null;
          result = {
            'protocolVersion':
                const ['2024-11-05', '2025-03-26'].contains(version)
                ? version
                : '2025-03-26',
            'capabilities': {'tools': {}},
            'serverInfo': {'name': 'tylog', 'version': '0.1.0'},
            'instructions': mcpInstructions,
          };
        case 'ping':
          result = <String, Object>{};
        case 'tools/list':
          result = {'tools': _tools};
        case 'tools/call':
          result = await callMcpTool(root, params);
        default:
          output.writeln(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': id,
              'error': {'code': -32601, 'message': 'Method not found'},
            }),
          );
          continue;
      }
      output.writeln(
        jsonEncode({'jsonrpc': '2.0', 'id': id, 'result': result}),
      );
    } catch (_) {
      output.writeln(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': id,
          'error': {'code': -32600, 'message': 'Invalid request'},
        }),
      );
    }
  }
  await output.flush();
}

/// Runs one `tools/call` request; `params` holds `name` and `arguments`.
Future<Object> callMcpTool(Directory root, Object? params) async {
  Map<String, Object> reply(String text, {bool error = false}) => {
    'content': [
      {'type': 'text', 'text': text},
    ],
    if (error) 'isError': true,
  };
  if (params is! Map || params['arguments'] is! Map) {
    return reply('Invalid arguments', error: true);
  }
  final name = params['name'];
  final args = params['arguments'] as Map;
  if (name == 'short_commands') {
    final commands = await loadShortCommands(LocalVaultStorage(root));
    return reply(
      jsonEncode([for (final command in commands) command.toJson()]),
    );
  }
  if (name == 'repo_map') {
    final repo = args['repo'], area = args['area'], budget = args['budget'];
    if ((repo != null && repo is! String) ||
        (area != null && area is! String) ||
        (budget != null &&
            (budget is! int || budget < 200 || budget > 40000))) {
      return reply('Invalid arguments', error: true);
    }
    final folder = Directory('${root.path}/$repoMapDir');
    if (repo == null) {
      final names = !await folder.exists()
          ? <String>[]
          : [
              await for (final f in folder.list())
                if (f is File && f.path.endsWith('.json'))
                  f.uri.pathSegments.last
                      .replaceFirst(RegExp(r'\.json$'), '')
                      .replaceFirst('__', '/'),
            ];
      names.sort();
      return reply(
        names.isEmpty
            ? 'No repositories are mapped yet. In TyLog, open a note about a '
                  'GitHub repository and choose Repo map.'
            : 'Mapped repositories:\n${names.map((n) => '- $n').join('\n')}',
      );
    }
    final ref = parseGitHubRepo(repo as String);
    final file = ref == null ? null : File('${root.path}/${repoMapPath(ref)}');
    if (file == null || !await file.exists()) {
      return reply(
        'No map for $repo. Call repo_map without repo to list maps.',
        error: true,
      );
    }
    final map = RepoMap.decode(await file.readAsString());
    return reply(
      repoMapSummary(
        map,
        area: area as String?,
        budget: budget as int? ?? 6000,
      ),
    );
  }
  if (name == 'upsert_record') {
    final kind = args['kind'], id = args['id'], title = args['title'];
    final owner = args['owner'], properties = args['properties'];
    final body = args['body'];
    final identifier = RegExp(r'^[a-z0-9][a-z0-9._-]{0,79}$');
    final controls = RegExp(r'[\x00-\x1f\x7f-\x9f]');
    bool validValue(Object? value) =>
        value is String && !controls.hasMatch(value);
    if (kind is! String ||
        !identifier.hasMatch(kind) ||
        id is! String ||
        !identifier.hasMatch(id) ||
        title is! String ||
        title.trim().isEmpty ||
        controls.hasMatch(title) ||
        owner is! String ||
        owner.trim().isEmpty ||
        controls.hasMatch(owner) ||
        properties is! Map ||
        (body != null && (body is! String || body.contains('\x00')))) {
      return reply('Invalid arguments', error: true);
    }
    for (final entry in properties.entries) {
      if (entry.key is! String ||
          !RegExp(r'^[a-z][a-z0-9_]{0,63}$').hasMatch(entry.key as String) ||
          !(validValue(entry.value) ||
              (entry.value is List &&
                  (entry.value as List).every(validValue)))) {
        return reply('Invalid arguments', error: true);
      }
    }
    try {
      final path = 'notes/records/$kind/$id.typ';
      for (final part in [
        'notes',
        '_system',
        '_system/decisions',
        '_system/decisions/mcp.jsonl',
      ]) {
        final type = await FileSystemEntity.type(
          '${root.path}/$part',
          followLinks: false,
        );
        if (part == 'notes'
            ? type != FileSystemEntityType.directory
            : type != FileSystemEntityType.notFound &&
                  type !=
                      (part.endsWith('.jsonl')
                          ? FileSystemEntityType.file
                          : FileSystemEntityType.directory)) {
          throw const FileSystemException('Unsafe path');
        }
      }
      for (final dir in [
        'daily',
        'notes',
        'projects',
        'articles',
        'screenshots',
        'ext',
      ]) {
        final folder = Directory('${root.path}/$dir');
        if (await FileSystemEntity.type(folder.path, followLinks: false) !=
            FileSystemEntityType.directory) {
          continue;
        }
        await for (final entry in folder.list(
          recursive: true,
          followLinks: false,
        )) {
          if (entry is! File || !entry.path.endsWith('.typ')) continue;
          final otherPath = entry.path
              .substring(root.path.length + 1)
              .replaceAll(Platform.pathSeparator, '/');
          if (otherPath != path &&
              scanNote(otherPath, await entry.readAsString()).id == id) {
            throw const FormatException('Note ID already exists');
          }
        }
      }
      for (final part in ['notes/records', 'notes/records/$kind']) {
        final directory = Directory('${root.path}/$part');
        final type = await FileSystemEntity.type(
          directory.path,
          followLinks: false,
        );
        if (type == FileSystemEntityType.notFound) {
          await directory.create();
        } else if (type != FileSystemEntityType.directory) {
          throw const FileSystemException('Unsafe record directory');
        }
      }
      final file = File('${root.path}/$path');
      final type = await FileSystemEntity.type(file.path, followLinks: false);
      if (type != FileSystemEntityType.notFound &&
          type != FileSystemEntityType.file) {
        throw const FileSystemException('Unsafe record path');
      }
      final existing = type == FileSystemEntityType.file;
      final merged = <String, Object?>{};
      if (existing) {
        final source = await file.readAsString();
        guardNoteWrite(path, utf8.encode(source));
        final note = scanNote(path, source);
        if (note.id != id || note.properties['owner'] != owner) {
          throw const FormatException('Record owner or ID does not match');
        }
        merged.addAll(note.properties);
      }
      merged.addAll(Map<String, Object?>.from(properties));
      merged['owner'] = owner;
      final header = serializeNoteHeader(
        NoteMetadataDraft(id: id, title: title, kind: kind, properties: merged),
      );
      final source =
          '#import "/_system/tylog.typ" as tylog\n\n$header\n\n${escapeMarkup(body as String? ?? '')}\n';
      guardNoteWrite(path, utf8.encode(source));
      if (existing) {
        final random = Random.secure();
        final suffix = List.generate(
          16,
          (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
        ).join();
        final replacement = File('${file.parent.path}/.mcp-$suffix.tmp');
        await replacement.create(exclusive: true);
        try {
          await replacement.writeAsString(source);
          await replacement.rename(file.path);
        } finally {
          if (await replacement.exists()) await replacement.delete();
        }
      } else {
        await file.create(exclusive: true);
        await file.writeAsString(source);
      }
      await LocalVaultStorage(root).appendBytes(
        '_system/decisions/mcp.jsonl',
        utf8.encode(
          '${jsonEncode({'tool': 'upsert_record', 'id': id, 'kind': kind, 'owner': owner, 'action': existing ? 'update' : 'create'})}\n',
        ),
      );
      return reply(jsonEncode({'path': path, 'id': id}));
    } catch (error) {
      return reply('Unable to upsert record: $error', error: true);
    }
  }
  if (name == 'propose_mention') {
    final id = args['id'],
        surface = args['surface'],
        type = args['type'],
        line = args['line'];
    if (id is! String ||
        id.trim().isEmpty ||
        surface is! String ||
        surface.trim().isEmpty ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(surface) ||
        ![
          'person',
          'place',
          'organization',
          'project',
          'event',
        ].contains(type) ||
        line is! int ||
        line < 1) {
      return reply('Invalid arguments', error: true);
    }
    try {
      final storage = LocalVaultStorage(root);
      final index = await scanVaultStorage(ReadOnlyVaultStorage(storage));
      final matches = index.notes.where((note) => note.id == id).toList();
      if (matches.length != 1) {
        throw const FormatException('Note not found or ID is ambiguous');
      }
      final note = matches.single;
      if (!note.path.startsWith('daily/') || note.kind != 'daily') {
        throw const FormatException('Target is not a daily note');
      }
      final sidecar = enrichMentionsPath(note.path);
      for (final path in [note.path, sidecar, '_system/decisions/mcp.jsonl']) {
        final parts = path.split('/');
        for (var i = 1; i <= parts.length; i++) {
          final actual = await FileSystemEntity.type(
            '${root.path}/${parts.take(i).join('/')}',
            followLinks: false,
          );
          final expected = i == parts.length
              ? FileSystemEntityType.file
              : FileSystemEntityType.directory;
          if (actual != expected &&
              (path == note.path || actual != FileSystemEntityType.notFound)) {
            throw const FileSystemException('Unsafe path');
          }
        }
      }
      final source = await storage.readText(note.path);
      guardNoteWrite(note.path, utf8.encode(source));
      if (!RegExp(
            r'^\s*#show\s*:\s*tylog\.note\.with\s*\([\s\S]*?\)',
            multiLine: true,
          ).hasMatch(source) ||
          scanNote(note.path, source).id != id ||
          scanNote(note.path, source).kind != 'daily') {
        throw const FormatException('Target is not a note');
      }
      final lines = source.split('\n');
      if (line > lines.length || !lines[line - 1].contains(surface)) {
        throw const FormatException('Mention is not on the specified line');
      }
      final sha = enrichContentSha(source);
      Map<String, dynamic> data;
      if (await storage.exists(sidecar)) {
        final decoded = jsonDecode(await storage.readText(sidecar));
        final parsed = EnrichMentions.tryParse(decoded);
        if (parsed == null ||
            parsed.note != note.path ||
            parsed.contentSha != sha ||
            decoded['mentions'] is! List) {
          throw const FormatException(
            'Existing suggestions are invalid or stale',
          );
        }
        data = Map<String, dynamic>.from(decoded);
      } else {
        data = {
          'schema': 1,
          'note': note.path,
          'content_sha': sha,
          'mentions': <Object>[],
        };
      }
      (data['mentions'] as List).add({
        'surface': surface,
        'type': type,
        'line': line,
      });
      await storage.writeText(sidecar, '${jsonEncode(data)}\n');
      await storage.appendBytes(
        '_system/decisions/mcp.jsonl',
        utf8.encode(
          encodeDecisions([
            Decision(
              at: DateTime.now().toUtc().toIso8601String(),
              device: 'mcp',
              item: note.path,
              source: 'mcp',
              action: 'sent',
              target: sidecar,
              context: surface,
            ),
          ]),
        ),
      );
      return reply(jsonEncode({'path': note.path, 'proposal': sidecar}));
    } catch (error) {
      return reply('Unable to propose mention: $error', error: true);
    }
  }
  if (name == 'edit_note') {
    final id = args['id'],
        mode = args['mode'],
        text = args['text'],
        heading = args['heading'];
    if (id is! String ||
        id.trim().isEmpty ||
        text is! String ||
        text.length > 400000 ||
        (mode != 'append' && mode != 'replace_section') ||
        (mode == 'append' && text.trim().isEmpty) ||
        (mode == 'replace_section' &&
            (heading is! String ||
                heading.trim().isEmpty ||
                RegExp(r'[\x00-\x1f\x7f]').hasMatch(heading))) ||
        (mode == 'append' && heading != null)) {
      return reply('Invalid arguments', error: true);
    }
    try {
      final path = await _uniqueNotePath(root, id);
      await _checkDecisionLedger(root);
      final storage = LocalVaultStorage(root);
      final source = await storage.readText(path);
      guardNoteWrite(path, utf8.encode(source));
      final header = RegExp(
        r'^\s*#show\s*:\s*tylog\.note\.with\s*\([\s\S]*?\)',
        multiLine: true,
      ).firstMatch(source);
      final before = scanNote(path, source);
      if (header == null || before.id != id) {
        throw const FormatException('Target is not a note');
      }
      final String updated;
      if (mode == 'append') {
        updated = appendAboveAutoBlock(
          source,
          '\n${markdownToTypst(text, headingOffset: 1)}',
        );
      } else {
        final level = noteSectionLevel(source, heading as String) ?? 2;
        updated = replaceNoteSection(
          source,
          heading,
          markdownToTypst(text, headingOffset: level),
          headerEnd: header.end,
        );
      }
      final after = scanNote(path, updated);
      if (!updated.startsWith(source.substring(0, header.end)) ||
          after.id != before.id ||
          after.kind != before.kind ||
          after.title != before.title) {
        throw const FormatException('The edit would change the note header');
      }
      guardNoteWrite(path, utf8.encode(updated));
      await storage.writeText(path, updated);
      await storage.appendBytes(
        '_system/decisions/mcp.jsonl',
        utf8.encode(
          encodeDecisions([
            Decision(
              at: DateTime.now().toUtc().toIso8601String(),
              device: 'mcp',
              item: id,
              source: 'mcp',
              action: mode == 'append'
                  ? 'appended-to-note'
                  : 'replaced-section',
              target: path,
            ),
          ]),
        ),
      );
      return reply(jsonEncode({'path': path, 'id': id}));
    } catch (error) {
      return reply('Unable to edit note: $error', error: true);
    }
  }
  if (name == 'add_task') {
    final id = args['id'];
    final text = args['text'];
    if (id is! String ||
        id.trim().isEmpty ||
        text is! String ||
        text.trim().isEmpty ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(text)) {
      return reply('Invalid arguments', error: true);
    }
    try {
      final matches = <String>[];
      for (final dir in [
        'daily',
        'notes',
        'projects',
        'articles',
        'screenshots',
        'ext',
      ]) {
        final folder = Directory('${root.path}/$dir');
        if (await FileSystemEntity.type(folder.path, followLinks: false) !=
            FileSystemEntityType.directory) {
          continue;
        }
        await for (final entry in folder.list(
          recursive: true,
          followLinks: false,
        )) {
          if (entry is! File || !entry.path.endsWith('.typ')) continue;
          final path = entry.path
              .substring(root.path.length + 1)
              .replaceAll(Platform.pathSeparator, '/');
          if (scanNote(path, await entry.readAsString()).id == id) {
            matches.add(path);
          }
        }
      }
      if (matches.length != 1) {
        throw FormatException(
          matches.isEmpty ? 'Note not found' : 'Note ID is ambiguous',
        );
      }
      final path = matches.single;
      final parts = path.split('/');
      for (var i = 1; i <= parts.length; i++) {
        final type = await FileSystemEntity.type(
          '${root.path}/${parts.take(i).join('/')}',
          followLinks: false,
        );
        if (type !=
            (i == parts.length
                ? FileSystemEntityType.file
                : FileSystemEntityType.directory)) {
          throw const FileSystemException('Unsafe note path');
        }
      }
      for (final part in [
        '_system',
        '_system/decisions',
        '_system/decisions/mcp.jsonl',
      ]) {
        final type = await FileSystemEntity.type(
          '${root.path}/$part',
          followLinks: false,
        );
        if (type != FileSystemEntityType.notFound &&
            type !=
                (part.endsWith('.jsonl')
                    ? FileSystemEntityType.file
                    : FileSystemEntityType.directory)) {
          throw const FileSystemException('Unsafe decision ledger');
        }
      }
      final storage = LocalVaultStorage(root);
      final source = await storage.readText(path);
      guardNoteWrite(path, utf8.encode(source));
      if (!RegExp(
            r'^\s*#show\s*:\s*tylog\.note\.with\s*\([\s\S]*?\)',
            multiLine: true,
          ).hasMatch(source) ||
          scanNote(path, source).id != id) {
        throw const FormatException('Target is not a note');
      }
      final random = Random.secure();
      final taskId =
          'mcp-${List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
      final updated = appendAboveAutoBlock(
        source,
        '#tylog.task(id: ${typstString(taskId)}, text: ${typstString(text)})',
      );
      await storage.writeText(path, updated);
      await storage.appendBytes(
        '_system/decisions/mcp.jsonl',
        utf8.encode(
          encodeDecisions([
            Decision(
              at: DateTime.now().toUtc().toIso8601String(),
              device: 'mcp',
              item: taskId,
              source: 'mcp',
              action: 'accepted',
              target: path,
            ),
          ]),
        ),
      );
      return reply(jsonEncode({'path': path, 'id': taskId}));
    } catch (error) {
      return reply('Unable to add task: $error', error: true);
    }
  }
  if (name == 'save_conversation') {
    final title = args['title'], agent = args['agent'], model = args['model'];
    final mode = args['mode'],
        messages = args['messages'],
        summary = args['summary'],
        tags = args['tags'],
        day = args['date'],
        project = args['project'];
    if (title is! String ||
        (day != null &&
            (day is! String ||
                DateTime.tryParse(day)?.toIso8601String().substring(0, 10) !=
                    day)) ||
        (project != null &&
            (project is! String ||
                project.trim().isEmpty ||
                RegExp(r'[\x00-\x1f\x7f]').hasMatch(project))) ||
        title.trim().isEmpty ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(title) ||
        agent is! String ||
        agent.trim().isEmpty ||
        (model != null && model is! String) ||
        (tags != null &&
            (tags is! List || tags.any((tag) => tag is! String))) ||
        (mode != 'dialog' && mode != 'summary')) {
      return reply('Invalid arguments', error: true);
    }
    var length = 0;
    if (mode == 'dialog') {
      if (messages is! List || messages.isEmpty) {
        return reply('Invalid arguments', error: true);
      }
      for (final message in messages) {
        if (message is! Map ||
            !['user', 'assistant'].contains(message['role']) ||
            message['text'] is! String ||
            (message['text'] as String).trim().isEmpty) {
          return reply('Invalid arguments', error: true);
        }
        length += (message['text'] as String).length;
      }
    } else {
      if (summary is! String || summary.trim().isEmpty) {
        return reply('Invalid arguments', error: true);
      }
      length = summary.length;
    }
    if (length > 400000) return reply('Invalid arguments', error: true);
    try {
      if (await FileSystemEntity.type(
            '${root.path}/notes',
            followLinks: false,
          ) !=
          FileSystemEntityType.directory) {
        throw const FileSystemException('Unsafe notes directory');
      }
      for (final part in [
        '_system',
        '_system/decisions',
        '_system/decisions/mcp.jsonl',
      ]) {
        final type = await FileSystemEntity.type(
          '${root.path}/$part',
          followLinks: false,
        );
        if (type != FileSystemEntityType.notFound &&
            type !=
                (part.endsWith('.jsonl')
                    ? FileSystemEntityType.file
                    : FileSystemEntityType.directory)) {
          throw const FileSystemException('Unsafe decision ledger');
        }
      }
      final now = DateTime.now();
      String two(int value) => value.toString().padLeft(2, '0');
      final today =
          '${now.year.toString().padLeft(4, '0')}-${two(now.month)}-${two(now.day)}';
      final date = day as String? ?? today;
      final dailyPath =
          'daily/${date.substring(0, 4)}/${date.substring(5, 7)}/$date.typ';
      String? dailySource;
      // Parts of the daily path that do not exist yet, created in order once
      // the note is saved: an agent can log before the app opens the day.
      final missing = <String>[];
      for (final part in [
        'daily',
        'daily/${date.substring(0, 4)}',
        'daily/${date.substring(0, 4)}/${date.substring(5, 7)}',
        dailyPath,
      ]) {
        final type = await FileSystemEntity.type(
          '${root.path}/$part',
          followLinks: false,
        );
        if (type == FileSystemEntityType.notFound) {
          missing.add(part);
          continue;
        }
        if (missing.isNotEmpty) {
          throw const FileSystemException('Unsafe daily path');
        }
        if (type !=
            (part == dailyPath
                ? FileSystemEntityType.file
                : FileSystemEntityType.directory)) {
          throw const FileSystemException('Unsafe daily path');
        }
      }
      final storage = LocalVaultStorage(root);
      if (missing.isEmpty) {
        dailySource = await storage.readText(dailyPath);
        guardNoteWrite(dailyPath, utf8.encode(dailySource));
        final note = scanNote(dailyPath, dailySource);
        if (!RegExp(
              r'^\s*#show\s*:\s*tylog\.note\.with\s*\([\s\S]*?\)',
              multiLine: true,
            ).hasMatch(dailySource) ||
            note.kind != 'daily' ||
            note.id != date ||
            dailyDayOf(note) != date) {
          throw const FormatException('Target is not the requested daily note');
        }
      }
      final base = safeNoteFileName(title);
      var number = 1;
      var path = 'notes/$base.typ';
      while (await FileSystemEntity.type(
            '${root.path}/$path',
            followLinks: false,
          ) !=
          FileSystemEntityType.notFound) {
        number++;
        path = 'notes/$base $number.typ';
      }
      final stampTime = now.add(Duration(seconds: number - 1));
      final stamp =
          '${stampTime.year.toString().padLeft(4, '0')}${two(stampTime.month)}${two(stampTime.day)}-${two(stampTime.hour)}${two(stampTime.minute)}${two(stampTime.second)}';
      final slug = title
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
          .replaceAll(RegExp(r'^-+|-+$'), '');
      final id = slug.isEmpty ? stamp : '$stamp-$slug';
      final header = serializeNoteHeader(
        NoteMetadataDraft(
          id: id,
          title: title,
          date: date,
          project: project as String?,
          tags: {
            'chat',
            ...?((tags as List?)?.map((tag) => normalizeTag(tag as String))),
          }.where((tag) => tag.isNotEmpty).toList(),
          properties: {'agent': agent, 'model': ?model, 'saved_as': mode},
        ),
      );
      final body = mode == 'summary'
          ? markdownToTypst(summary as String, headingOffset: 1)
          : (messages as List)
                .map(
                  (message) =>
                      '== ${message['role'] == 'user' ? 'You' : escapeMarkup(agent)}\n\n${markdownToTypst(message['text'] as String, headingOffset: 2)}',
                )
                .join('\n\n');
      final source =
          '#import "/_system/tylog.typ" as tylog\n\n$header\n\n$body';
      guardNoteWrite(path, utf8.encode(source));
      // Exclusive creation avoids replacing a file created after the collision check.
      final file = File('${root.path}/$path');
      await file.create(exclusive: true);
      await file.writeAsString(source);
      final dailyLine =
          // A past day gets no clock time: the time of saving is not when the work happened.
          '- ${date == today ? '${two(now.hour)}:${two(now.minute)} ' : ''}#tylog.ref-note(${typstString(id)})[${escapeMarkup(title)}]';
      if (dailySource != null) {
        await storage.writeText(
          dailyPath,
          appendAboveAutoBlock(dailySource, dailyLine),
        );
      } else {
        for (final part in missing) {
          if (part != dailyPath) await Directory('${root.path}/$part').create();
        }
        // The app's own starter page, so the day reads as if TyLog opened it.
        final created = '${emptyDailyTemplate(dailyPath)!}$dailyLine\n';
        guardNoteWrite(dailyPath, utf8.encode(created));
        final daily = File('${root.path}/$dailyPath');
        await daily.create(exclusive: true);
        await daily.writeAsString(created);
      }
      await storage.appendBytes(
        '_system/decisions/mcp.jsonl',
        utf8.encode(
          encodeDecisions([
            Decision(
              at: now.toUtc().toIso8601String(),
              device: 'mcp',
              item: id,
              source: 'mcp',
              action: 'saved-conversation',
              target: path,
            ),
          ]),
        ),
      );
      return reply(
        jsonEncode({
          'path': path,
          'id': id,
          'daily': dailyPath,
          if (missing.isNotEmpty) 'daily_created': true,
        }),
      );
    } catch (error) {
      return reply('Unable to save conversation: $error', error: true);
    }
  }
  if (name == 'daily_append') {
    final date = args['date'];
    final text = args['text'];
    if (date is! String ||
        !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) ||
        DateTime.tryParse(date)?.toIso8601String().substring(0, 10) != date ||
        text is! String ||
        text.trim().isEmpty ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(text)) {
      return reply('Invalid arguments', error: true);
    }
    final path =
        'daily/${date.substring(0, 4)}/${date.substring(5, 7)}/$date.typ';
    try {
      for (final part in [
        'daily',
        'daily/${date.substring(0, 4)}',
        'daily/${date.substring(0, 4)}/${date.substring(5, 7)}',
      ]) {
        if (await FileSystemEntity.type(
              '${root.path}/$part',
              followLinks: false,
            ) !=
            FileSystemEntityType.directory) {
          throw const FileSystemException('Unsafe or missing daily directory');
        }
      }
      if (await FileSystemEntity.type(
            '${root.path}/$path',
            followLinks: false,
          ) !=
          FileSystemEntityType.file) {
        throw const FileSystemException('Daily note not found');
      }
      for (final part in [
        '_system',
        '_system/decisions',
        '_system/decisions/mcp.jsonl',
      ]) {
        final type = await FileSystemEntity.type(
          '${root.path}/$part',
          followLinks: false,
        );
        if (type != FileSystemEntityType.notFound &&
            type !=
                (part.endsWith('.jsonl')
                    ? FileSystemEntityType.file
                    : FileSystemEntityType.directory)) {
          throw const FileSystemException('Unsafe decision ledger');
        }
      }
      final storage = LocalVaultStorage(root);
      final source = await storage.readText(path);
      guardNoteWrite(path, utf8.encode(source));
      final note = scanNote(path, source);
      if (!RegExp(
            r'^\s*#show\s*:\s*tylog\.note\.with\s*\([\s\S]*?\)',
            multiLine: true,
          ).hasMatch(source) ||
          note.kind != 'daily' ||
          note.id != date ||
          dailyDayOf(note) != date) {
        throw const FormatException('Target is not the requested daily note');
      }
      final updated = appendAboveAutoBlock(
        source,
        '#text(${typstString(text)})',
      );
      await storage.writeText(path, updated);
      await storage.appendBytes(
        '_system/decisions/mcp.jsonl',
        utf8.encode(
          encodeDecisions([
            Decision(
              at: DateTime.now().toUtc().toIso8601String(),
              device: 'mcp',
              item: date,
              source: 'mcp',
              action: 'added-to-today',
              target: path,
            ),
          ]),
        ),
      );
      return reply(jsonEncode({'path': path}));
    } catch (error) {
      return reply('Unable to append daily note: $error', error: true);
    }
  }
  if (name == 'health_report') {
    if (args.containsKey('refresh') && args['refresh'] is! bool) {
      return reply('Invalid arguments', error: true);
    }
    try {
      if (args['refresh'] == true) {
        final now = DateTime.now();
        final date =
            '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
        for (final path in ['_system', '_system/health']) {
          final type = await FileSystemEntity.type(
            '${root.path}/$path',
            followLinks: false,
          );
          if (type != FileSystemEntityType.notFound &&
              type != FileSystemEntityType.directory) {
            throw const FileSystemException('Unsafe health directory');
          }
        }
        for (final path in [
          'typst-cursor.json',
          '$date.json',
          '$date.json.tmp',
        ]) {
          if (await FileSystemEntity.type(
                '${root.path}/_system/health/$path',
                followLinks: false,
              ) ==
              FileSystemEntityType.link) {
            throw const FileSystemException('Unsafe health file');
          }
        }
        return reply(await generateHealthReport(root));
      }
      final directory = Directory('${root.path}/_system/health');
      if (await FileSystemEntity.type(
                '${root.path}/_system',
                followLinks: false,
              ) !=
              FileSystemEntityType.directory ||
          await FileSystemEntity.type(directory.path, followLinks: false) !=
              FileSystemEntityType.directory) {
        return reply(
          'No health report found; run tylog vault-health first',
          error: true,
        );
      }
      final reports = <File>[];
      await for (final entry in directory.list(followLinks: false)) {
        if (entry is File &&
            RegExp(
              r'^\d{4}-\d{2}-\d{2}\.json$',
            ).hasMatch(entry.uri.pathSegments.last)) {
          reports.add(entry);
        }
      }
      if (reports.isEmpty) {
        return reply(
          'No health report found; run tylog vault-health first',
          error: true,
        );
      }
      reports.sort((a, b) => b.path.compareTo(a.path));
      final source = await reports.first.readAsString();
      if (jsonDecode(source) is! Map) {
        throw const FormatException('Invalid report');
      }
      return reply(source);
    } catch (error) {
      return reply('Unable to read health report: $error', error: true);
    }
  }
  final value = args[name == 'search' ? 'query' : 'id'];
  if (name == 'list_tasks' || name == 'backlinks' || name == 'incoming_list') {
    if (name == 'backlinks' && (value is! String || value.trim().isEmpty)) {
      return reply('Invalid arguments', error: true);
    }
    try {
      final index = await scanVaultStorage(
        ReadOnlyVaultStorage(LocalVaultStorage(root)),
      );
      if (name == 'incoming_list') {
        final notes =
            index.notes.where((note) => attentionOf(note) == 'new').toList()
              ..sort((a, b) => a.path.compareTo(b.path));
        return reply(
          jsonEncode([
            for (final note in notes)
              {
                'id': note.id,
                'title': note.title,
                'path': note.path,
                'kind': note.kind,
                'date': note.date,
              },
          ]),
        );
      }
      if (name == 'list_tasks') {
        return reply(
          jsonEncode([for (final task in index.tasks) task.toJson()]),
        );
      }
      final targets = index.notes.where((note) => note.id == value).toList();
      if (targets.length != 1) {
        return reply(
          targets.isEmpty ? 'Note not found' : 'Note ID is ambiguous',
          error: true,
        );
      }
      return reply(
        jsonEncode([
          for (final path
              in index.backlinksByTarget[targets.single.path] ?? <String>[])
            if (index.notesByPath[path] case final note?)
              {'id': note.id, 'title': note.title, 'path': note.path},
        ]),
      );
    } catch (error) {
      return reply('Unable to read vault: $error', error: true);
    }
  }
  if ((name != 'search' && name != 'get_note') ||
      value is! String ||
      value.trim().isEmpty) {
    return reply('Unknown tool or invalid arguments', error: true);
  }
  try {
    final matches = <({NoteRef note, String source})>[];
    for (final dir in [
      'daily',
      'notes',
      'projects',
      'articles',
      'screenshots',
      'ext',
    ]) {
      final folder = Directory('${root.path}/$dir');
      if (!await folder.exists() ||
          await FileSystemEntity.type(folder.path, followLinks: false) !=
              FileSystemEntityType.directory) {
        continue;
      }
      await for (final entry in folder.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entry is! File || !entry.path.endsWith('.typ')) continue;
        final source = await entry.readAsString();
        final path = entry.path
            .substring(root.path.length + 1)
            .replaceAll(Platform.pathSeparator, '/');
        final note = scanNote(path, source);
        if (name == 'search'
            ? source.toLowerCase().contains(value.toLowerCase())
            : note.id == value) {
          matches.add((note: note, source: source));
        }
      }
    }
    if (name == 'get_note') {
      if (matches.length != 1) {
        return reply(
          matches.isEmpty ? 'Note not found' : 'Note ID is ambiguous',
          error: true,
        );
      }
      return reply(matches.single.source);
    }
    matches.sort((a, b) => a.note.path.compareTo(b.note.path));
    return reply(
      jsonEncode([
        for (final match in matches.take(50))
          {
            'id': match.note.id,
            'title': match.note.title,
            'path': match.note.path,
          },
      ]),
    );
  } catch (error) {
    return reply('Unable to read vault: $error', error: true);
  }
}

/// The vault path of the one note whose ID is [id], checked for links on
/// every part of the path.
Future<String> _uniqueNotePath(Directory root, String id) async {
  final matches = <String>[];
  for (final dir in [
    'daily',
    'notes',
    'projects',
    'articles',
    'screenshots',
    'ext',
  ]) {
    final folder = Directory('${root.path}/$dir');
    if (await FileSystemEntity.type(folder.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      continue;
    }
    await for (final entry in folder.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entry is! File || !entry.path.endsWith('.typ')) continue;
      final path = entry.path
          .substring(root.path.length + 1)
          .replaceAll(Platform.pathSeparator, '/');
      if (scanNote(path, await entry.readAsString()).id == id) {
        matches.add(path);
      }
    }
  }
  if (matches.length != 1) {
    throw FormatException(
      matches.isEmpty ? 'Note not found' : 'Note ID is ambiguous',
    );
  }
  final path = matches.single;
  final parts = path.split('/');
  for (var i = 1; i <= parts.length; i++) {
    final type = await FileSystemEntity.type(
      '${root.path}/${parts.take(i).join('/')}',
      followLinks: false,
    );
    if (type !=
        (i == parts.length
            ? FileSystemEntityType.file
            : FileSystemEntityType.directory)) {
      throw const FileSystemException('Unsafe note path');
    }
  }
  return path;
}

Future<void> _checkDecisionLedger(Directory root) async {
  for (final part in [
    '_system',
    '_system/decisions',
    '_system/decisions/mcp.jsonl',
  ]) {
    final type = await FileSystemEntity.type(
      '${root.path}/$part',
      followLinks: false,
    );
    if (type != FileSystemEntityType.notFound &&
        type !=
            (part.endsWith('.jsonl')
                ? FileSystemEntityType.file
                : FileSystemEntityType.directory)) {
      throw const FileSystemException('Unsafe decision ledger');
    }
  }
}
