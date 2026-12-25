import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/values.dart' show typstString, escapeMarkup;
import 'package:anthorum_core/src/task_tools.dart';
import 'package:anthorum_core/src/learn_report.dart';
import 'package:anthorum_core/safe_file_name.dart' show safeNoteFileName;

import 'anthorum.dart' show generateHealthReport;

const _cursorArg = {'type': 'string', 'description': 'From a previous page'};
const _limitArg = {'type': 'integer', 'minimum': 1, 'maximum': 100};

/// What `add_task` and `update_task` can set.
const _taskArgs = {
  'status': {
    'type': 'string',
    'description':
        'todo, doing, done, cancelled or a board column such as backlog. '
        'done moves a repeating task on',
  },
  'clock': {
    'type': 'boolean',
    'description':
        'With status doing: start the user\'s time clock on it, which stops '
        'the task that is running. Only when the user asks',
  },
  'priority': {
    'type': 'string',
    'enum': ['urgent', 'high', 'normal', 'low'],
  },
  'scheduled': {
    'type': 'string',
    'description': 'Start day, YYYY-MM-DD; empty clears it',
  },
  'due': {'type': 'string', 'description': 'YYYY-MM-DD; empty clears it'},
  'parent': {'type': 'string', 'description': 'Task ID; empty for none'},
  'people': {
    'type': 'array',
    'items': {'type': 'string'},
    'description': 'IDs of person notes; replaces the people it has',
  },
  'fields': {
    'type': 'object',
    'description': 'Own fields, name: value; an empty value removes one',
  },
};

const _tools = [
  {
    'name': 'upsert_record',
    'description':
        'Create or update an owned record. On an update, leave out body to '
        'keep the text of the page; a body replaces all of it.',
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
        ..._taskArgs,
      },
      'required': ['id', 'text'],
    },
  },
  {
    'name': 'update_task',
    'description':
        'Change a task by its ID (from list_tasks): only what is given changes.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'id': {'type': 'string', 'minLength': 1},
        'note': {
          'type': 'string',
          'description': 'Note ID, when two notes have a task with this ID',
        },
        ..._taskArgs,
      },
      'required': ['id'],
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
        'Save an agent conversation as a note linked from its day\'s daily page (today unless date; the page is created if missing). project: project note ID. Use mode summary to log work.',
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
        'prs': {
          'type': 'array',
          'items': {'type': 'string'},
          'description': 'Pull request or commit links (https)',
        },
        'transcript': {
          'type': 'string',
          'description': 'Path of the agent session transcript',
        },
      },
      'required': ['title', 'agent', 'mode'],
    },
  },
  {
    'name': 'incoming_list',
    'description': 'List vault notes with new attention, 25 a page.',
    'inputSchema': {
      'type': 'object',
      'properties': {'cursor': _cursorArg, 'limit': _limitArg},
    },
  },
  {
    'name': 'learn_report',
    'description': 'Read weekly learning and repair counts.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'weeks': {'type': 'integer', 'minimum': 1},
      },
    },
  },
  {
    'name': 'corrections',
    'description':
        'Read only: what the user corrected that something still rests on. Decisions held back because their paragraph changed or is gone, and files that still name a deleted note or hold a paragraph of it (none is the goal).',
    'inputSchema': {'type': 'object', 'properties': <String, Object>{}},
  },
  {
    'name': 'health_report',
    'description':
        'Read the latest saved health report or generate a fresh one.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'refresh': {'type': 'boolean'},
        'cursor': _cursorArg,
      },
    },
  },
  {
    'name': 'backlinks',
    'description': 'List notes linking to a note, 25 a page.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'id': {'type': 'string', 'minLength': 1},
        'cursor': _cursorArg,
        'limit': _limitArg,
      },
      'required': ['id'],
    },
  },
  {
    'name': 'list_tasks',
    'description':
        'List tasks, 25 a page, with the filters of the app\'s boards. Give '
        'columns for a short answer.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'query': {'type': 'string', 'description': 'Words, all must match'},
        'status': {
          'type': 'string',
          'description':
              'todo, doing, done, cancelled or a board column such as backlog',
        },
        'parent': {
          'type': 'string',
          'description': 'ID or text of the task they are under',
        },
        'filter': {
          'type': 'array',
          'description':
              'Conditions that must all hold. field: status, parent, priority, '
              'scheduled, due, tags, assignees, text or an own field',
          'items': {
            'type': 'object',
            'properties': {
              'field': {'type': 'string'},
              'op': {
                'type': 'string',
                'enum': [
                  'equals',
                  'anyOf',
                  'contains',
                  'isEmpty',
                  'isNotEmpty',
                  'before',
                  'after',
                  'on',
                  'withinDays',
                  'gt',
                  'gte',
                  'lt',
                  'lte',
                  'isTrue',
                  'isFalse',
                ],
              },
              'value': {
                'description':
                    'anyOf: a list; before, after, on: YYYY-MM-DD; '
                    'withinDays: days from today, negative for the past',
              },
            },
            'required': ['field', 'op'],
          },
        },
        'sort': {
          'type': 'string',
          'description': 'For example priority,-due (- is last first)',
        },
        'board': {
          'type': 'string',
          'description': 'ID or title: only the tasks of this board',
        },
        'view': {'type': 'string', 'description': 'Name of a saved board view'},
        'columns': {
          'type': 'array',
          'items': {'type': 'string'},
          'description':
              'Filter fields, or note, project, recurrence, dependencies. '
              'Default: whole tasks',
        },
        'cursor': _cursorArg,
        'limit': _limitArg,
      },
    },
  },
  {
    'name': 'search',
    'description': 'Search note source text, ignoring case, 25 a page.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'query': {'type': 'string', 'minLength': 1},
        'cursor': _cursorArg,
        'limit': _limitArg,
      },
      'required': ['query'],
    },
  },
  {
    'name': 'repo_map',
    'description':
        'Map of a GitHub repository mapped in Anthorum: areas and what each '
        'uses, most imported files and their declarations, outside packages. '
        'area: that area\'s files. Without repo: the mapped repositories.',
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
        'Short commands Anthorum extensions offer in the slash menu, with the '
        'text each writes. To use one, write that text into a line (for '
        'example with daily_append).',
    'inputSchema': {'type': 'object', 'properties': {}},
  },
  {
    'name': 'get_note',
    'description': 'Read a note by its Anthorum ID, 8000 characters a page.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'id': {'type': 'string', 'minLength': 1},
        'cursor': _cursorArg,
      },
      'required': ['id'],
    },
  },
  {
    'name': 'recall',
    'description':
        'Agent memory, read only: accepted decisions matching the query, with reason and citations checked against the repo map (same, changed: re-check against the code, missing, unchecked), then the repository\'s decision records, matching notes and its overview. Call it before working on a repository.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'query': {'type': 'string'},
        'repo': {'type': 'string', 'description': 'owner/name'},
        'budget': {
          'type': 'integer',
          'minimum': 500,
          'maximum': 40000,
          'description': 'Characters, default 6000',
        },
        'as_of': {
          'type': 'string',
          'description': 'YYYY-MM-DD: what was memory on that day',
        },
      },
    },
  },
  {
    'name': 'remember',
    'description':
        'Propose a decision for the user to review in Incoming; it is not memory until the user accepts it. Needs a source and at least one citation that exists now (owner/name:path[#declaration] in a mapped repository, or note:<id> "exact words of the paragraph it rests on"). When the user changes that paragraph, the decision is held back.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'statement': {'type': 'string', 'minLength': 1},
        'reason': {'type': 'string'},
        'cites': {
          'type': 'array',
          'items': {'type': 'string'},
          'minItems': 1,
        },
        'source': {
          'type': 'string',
          'minLength': 1,
          'description': 'Work-log note id, PR link or transcript',
        },
        'valid_from': {'type': 'string', 'description': 'YYYY-MM-DD'},
        'valid_until': {'type': 'string', 'description': 'YYYY-MM-DD'},
      },
      'required': ['statement', 'cites', 'source'],
    },
  },
  {
    'name': 'explore',
    'description':
        'Read only: a node of the vault or code graph (note, repository, file, declaration) with its claims grouped by relation, proof markers and accepted decisions, in a token budget. Several matches list ids to choose from.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'what': {
          'type': 'string',
          'minLength': 1,
          'description': 'Id, title, declaration or file name',
        },
        'depth': {'type': 'integer', 'minimum': 1, 'maximum': 2},
        'relation': {'type': 'string'},
        'budget': {
          'type': 'integer',
          'minimum': 200,
          'maximum': 10000,
          'description': 'Tokens, default 1500',
        },
        'format': {
          'type': 'string',
          'enum': ['text', 'mermaid', 'graphml'],
          'description':
              'text (default), or the node and its claims within depth as a Mermaid or GraphML graph to draw',
        },
        'unsure': {
          'type': 'boolean',
          'description':
              'With mermaid or graphml: also ambiguous and held claims, dashed',
        },
      },
      'required': ['what'],
    },
  },
];

/// The tools `tools/list` offers; `anthorum call` lists them too.
List<Map<String, Object>> get mcpTools => _tools;

/// Protocol versions served statelessly: each request names its version in
/// `_meta` (MCP 2026-07-28, no `initialize`).
const mcpModernVersions = ['2026-07-28'];

/// Handshake versions, still served to clients that open with `initialize`.
const mcpLegacyVersions = [
  '2025-11-25',
  '2025-06-18',
  '2025-03-26',
  '2024-11-05',
];

final _serverInfo = {'name': 'anthorum', 'version': cliVersion()};
const _metaVersion = 'io.modelcontextprotocol/protocolVersion';
const _metaCapabilities = 'io.modelcontextprotocol/clientCapabilities';
const _metaClientInfo = 'io.modelcontextprotocol/clientInfo';

/// The client's name from a stateless request's `_meta`, when it gives one.
String? _clientName(Object? meta) {
  final info = meta is Map ? meta[_metaClientInfo] : null;
  final name = info is Map ? info['name'] : null;
  return name is String && name.trim().isNotEmpty ? name.trim() : null;
}

/// Server instructions: clients that support them add them to the agent's
/// context, so logging does not depend on an agent or a prompt remembering
/// it. Modern clients read them from `server/discover`, older ones from the
/// `initialize` reply.
const mcpInstructions = '''Anthorum is the user's journal and thesis work log.

Work log: when you finish a piece of work (a change, fix, decision, or opened or merged pull request), call save_conversation once with mode "summary", unasked, before the session ends. title: a few words. summary: at most 6 short lines (what, why, decision, link). Also prs, date (YYYY-MM-DD), project (project note ID, found with search), agent and model. Never write personal or family names or other private details.

Memory: before working on a repository, call recall with the task and the repository. A decision marked changed or missing must be checked against the code before you rely on it. One held back rests on text the user changed: read the note as it is now. remember only proposes a decision; the user accepts it. To see what a note, file or function connects to, call explore.

Long results come in pages; call again with the cursor given.''';

/// [mcpInstructions], with a line for vaults where agents only propose.
Future<String> _instructions(Directory root) async =>
    (await readAgentWrites(LocalVaultStorage(root))).propose
    ? '$mcpInstructions\n\nIn this vault you only propose changes to notes: a '
          'write tool answers with "proposed", and the user accepts or rejects '
          'it in Incoming. Go on without the change and do not repeat the call.'
    : mcpInstructions;

Map<String, Object> _discoverResult(String instructions) => {
  'supportedVersions': [...mcpModernVersions, ...mcpLegacyVersions],
  'capabilities': {'tools': <String, Object>{}},
  'instructions': instructions,
  'ttlMs': 3600000,
  'cacheScope': 'private',
};

Future<void> serveMcp(
  Directory root,
  Stream<List<int>> input,
  IOSink output,
) async {
  if ((await inspectVaultStorage(LocalVaultStorage(root))).kind !=
      VaultStorageKind.validVault) {
    throw StateError('Anthorum vault marker is missing or invalid');
  }
  final cache = ExploreCache();
  final session = SessionReads(LocalVaultStorage(root));
  String? clientName;
  void error(Object? id, int code, String message, [Object? data]) =>
      output.writeln(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': id,
          'error': {'code': code, 'message': message, 'data': ?data},
        }),
      );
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
      final meta = params is Map ? params['_meta'] : null;
      final version = meta is Map ? meta[_metaVersion] : null;
      // A request that names its version in _meta is served statelessly
      // (2026-07-28); anything else keeps the handshake behaviour.
      final modern = version != null && method != 'initialize';
      if (modern) {
        if (version is! String || !mcpModernVersions.contains(version)) {
          error(id, -32022, 'Unsupported protocol version', {
            'supported': [...mcpModernVersions, ...mcpLegacyVersions],
            'requested': version,
          });
          continue;
        }
        if (meta[_metaCapabilities] is! Map) {
          error(id, -32602, 'Missing $_metaCapabilities in _meta');
          continue;
        }
      }
      final Map<String, Object> result;
      switch (method) {
        case 'server/discover':
          result = _discoverResult(await _instructions(root));
        case 'initialize':
          final asked = params is Map ? params['protocolVersion'] : null;
          final info = params is Map ? params['clientInfo'] : null;
          if (info is Map && info['name'] is String) {
            clientName = info['name'] as String;
          }
          result = {
            'protocolVersion': mcpLegacyVersions.contains(asked)
                ? asked as String
                : mcpLegacyVersions.first,
            'capabilities': {'tools': <String, Object>{}},
            'serverInfo': _serverInfo,
            'instructions': await _instructions(root),
          };
        case 'ping':
          result = <String, Object>{};
        case 'tools/list':
          result = {
            'tools': _tools,
            if (modern) ...{'ttlMs': 3600000, 'cacheScope': 'private'},
          };
        case 'tools/call':
          // The vault can be converted while this server runs.
          await LocalVaultStorage(root).checkVaultFormat(fresh: true);
          await loadHelperName(LocalVaultStorage(root));
          final corrected = await session.corrected();
          result = Map.of(
            await callMcpTool(
                  root,
                  params,
                  cache: cache,
                  session: session,
                  client: _clientName(meta) ?? clientName,
                )
                as Map<String, Object>,
          );
          if (params is Map && _noteTools.contains(params['name'])) {
            // The agent's own change is no news to it.
            await session.refresh();
          }
          if (corrected != null) {
            result['content'] = [
              {'type': 'text', 'text': corrected},
              ...result['content'] as List,
            ];
          }
        default:
          error(id, -32601, 'Method not found');
          continue;
      }
      if (modern || method == 'server/discover') {
        result['resultType'] = 'complete';
        result['_meta'] = {'io.modelcontextprotocol/serverInfo': _serverInfo};
      }
      output.writeln(
        jsonEncode({'jsonrpc': '2.0', 'id': id, 'result': result}),
      );
    } catch (_) {
      error(id, -32600, 'Invalid request');
    }
  }
  await output.flush();
}

/// Items in one page of a list result, unless the call gives `limit`.
const _pageItems = 25;

/// Characters in one page of a note or report.
const _pageChars = 8000;

String _cursor(int offset) => base64Url.encode(utf8.encode('tylog:$offset'));

/// The offset a cursor stands for: 0 without one, null when it is invalid.
int? _offset(Object? cursor) {
  if (cursor == null) return 0;
  if (cursor is! String) return null;
  try {
    final text = utf8.decode(base64Url.decode(cursor));
    final offset = text.startsWith('tylog:')
        ? int.tryParse(text.substring(6))
        : null;
    return offset != null && offset >= 0 ? offset : null;
  } on FormatException {
    return null;
  }
}

/// [json] without null, empty list and empty map values: fewer tokens, the
/// same meaning.
Map<String, Object?> _compact(Map<String, Object?> json) => {
  for (final MapEntry(:key, :value) in json.entries)
    if (value != null &&
        !(value is List && value.isEmpty) &&
        !(value is Map && value.isEmpty))
      key: value,
};

Map<String, Object> _listPage(List<Object?> items, int offset, int limit) {
  final end = min(offset + limit, items.length);
  return {
    'content': [
      {
        'type': 'text',
        'text': jsonEncode(
          offset >= items.length ? const [] : items.sublist(offset, end),
        ),
      },
      if (end < items.length)
        {
          'type': 'text',
          'text':
              'Showing ${offset + 1}-$end of ${items.length}. '
              'Next page: cursor "${_cursor(end)}".',
        },
    ],
  };
}

Map<String, Object> _textPage(String text, int offset, String what) {
  final start = min(offset, text.length);
  var end = min(start + _pageChars, text.length);
  if (end < text.length) {
    final newline = text.lastIndexOf('\n', end - 1);
    if (newline >= start + _pageChars ~/ 2) end = newline + 1;
    final unit = text.codeUnitAt(end - 1);
    if (unit >= 0xD800 && unit <= 0xDBFF) end--;
  }
  return {
    'content': [
      {'type': 'text', 'text': text.substring(start, end)},
      if (end < text.length)
        {
          'type': 'text',
          'text':
              '$what continues: characters ${start + 1}-$end of '
              '${text.length}. Next page: cursor "${_cursor(end)}".',
        },
    ],
  };
}

/// Runs one `tools/call` request; `params` holds `name` and `arguments`.
/// [cache] keeps explore's data between calls of one server (MCP.7);
/// [client] is the MCP client's name, recorded as a proposal's agent.
Future<Object> callMcpTool(
  Directory root,
  Object? params, {
  ExploreCache? cache,
  SessionReads? session,
  String? client,
}) async {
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
  // A decision record written by the user's own command is no agent edit.
  final trusted = identical(params['trusted'], _factWrite);
  final writes = _NoteWrites(
    LocalVaultStorage(root),
    '$name',
    client: _clientLabel(client),
    propose:
        !trusted &&
        _noteTools.contains(name) &&
        (await readAgentWrites(LocalVaultStorage(root))).proposes(
          name as String,
          owner: args['owner'] is String ? args['owner'] as String : null,
        ),
  );
  if (name == 'save_conversation' && writes.propose) {
    return reply(
      'Not saved: in this vault agents only propose changes, and the work log '
      'is not allowed to write. The user can allow save_conversation.',
      error: true,
    );
  }
  if (name == 'remember') {
    // A proposal only (ADR 0009 Revision 2026-12-21): a record with no
    // decision row; the user accepts it in Incoming or with anthorum facts.
    final statement = args['statement'], reason = args['reason'];
    final cites = args['cites'], source = args['source'];
    final from = args['valid_from'], until = args['valid_until'];
    if (statement is! String ||
        (reason != null && reason is! String) ||
        cites is! List ||
        cites.any((c) => c is! String) ||
        source is! String ||
        (from != null && from is! String) ||
        (until != null && until is! String)) {
      return reply('Invalid arguments', error: true);
    }
    try {
      final id = await proposeFact(
        root,
        statement: statement,
        reason: reason as String?,
        cites: cites.cast<String>(),
        source: source,
        agent: _clientLabel(client),
        validFrom: from as String?,
        validUntil: until as String?,
      );
      return reply(
        'Proposed $id. It is not memory until the user accepts it in '
        'Incoming.',
      );
    } on FormatException catch (error) {
      return reply(error.message, error: true);
    }
  }
  if (name == 'recall') return _recall(root, args, reply, session: session);
  if (name == 'explore') {
    final what = args['what'], depth = args['depth'];
    final relation = args['relation'], budget = args['budget'];
    final format = args['format'] ?? 'text', unsure = args['unsure'];
    if (what is! String ||
        !['text', ...graphExportFormats].contains(format) ||
        (unsure != null && unsure is! bool) ||
        what.trim().isEmpty ||
        (depth != null && (depth is! int || depth < 1 || depth > 2)) ||
        (relation != null && relation is! String) ||
        (budget != null &&
            (budget is! int || budget < 200 || budget > 10000))) {
      return reply('Invalid arguments', error: true);
    }
    if (format != 'text') {
      final storage = LocalVaultStorage(root);
      final data = cache == null
          ? await loadExploreData(storage)
          : await cache.load(storage);
      final ids = exploreMatches(data, what);
      if (ids.length == 1) {
        return reply(
          exportClaims(
            claimsAround(data.claims, ids.single, depth: depth as int? ?? 1),
            format: format as String,
            unsure: unsure == true,
          ),
        );
      }
    }
    return reply(
      await exploreGraph(
        LocalVaultStorage(root),
        what: what,
        depth: depth as int? ?? 1,
        relation: relation as String?,
        budget: budget as int? ?? 1500,
        cache: cache,
        checkoutDirs: [Directory.current.path],
      ),
    );
  }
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
            ? 'No repositories are mapped yet. In Anthorum, open a note about a '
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
    // Maps saved before GF.2a carry no date: the file's own date stands in.
    final date =
        map.at ??
        (await file.lastModified()).toIso8601String().substring(0, 10);
    return reply(
      '${repoMapFreshness(map, date: date)}\n'
      '${repoMapSummary(map, area: area as String?, budget: budget as int? ?? 6000)}',
    );
  }
  if (name == 'upsert_record') {
    final kind = args['kind'], id = args['id'], title = args['title'];
    if (kind == factKind && !trusted) {
      return reply(
        'Fact records are written only by the user (anthorum facts add).',
        error: true,
      );
    }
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
          if (!writes.propose) await directory.create();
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
      String? before;
      if (existing) {
        before = await file.readAsString();
        guardNoteWrite(path, utf8.encode(before));
        final note = scanNote(path, before);
        if (note.id != id || note.properties['owner'] != owner) {
          throw const FormatException('Record owner or ID does not match');
        }
        merged.addAll(note.properties);
      }
      merged.addAll(Map<String, Object?>.from(properties));
      merged['owner'] = owner;
      final text = body as String?;
      final String source;
      if (before == null) {
        final header = serializeNoteHeader(
          NoteMetadataDraft(
            id: id,
            title: title,
            kind: kind,
            properties: merged,
          ),
        );
        source =
            '#import "/_system/$helperName.typ" as $helperName\n\n$header\n\n${escapeMarkup(text ?? '')}\n';
      } else {
        // Tags, other names, project and date are the user's; without a body
        // the text of the page is too.
        final now = NoteMetadataDraft.fromNote(scanNote(path, before));
        final changed = replaceNoteHeader(
          before,
          NoteMetadataDraft(
            id: id,
            title: title,
            kind: kind,
            project: now.project,
            date: now.date,
            tags: now.tags,
            aliases: now.aliases,
            properties: merged,
          ),
        );
        source = text == null
            ? changed
            : replaceNoteBody(changed, '${escapeMarkup(text)}\n');
      }
      guardNoteWrite(path, utf8.encode(source));
      if (writes.propose) {
        await writes.note(path, before, source);
        return reply(await writes.send(title));
      }
      if (existing) {
        await writes.note(path, before, source);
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
            r'^\s*#show\s*:\s*(?:tylog|anthorum)\.note\.with\s*\([\s\S]*?\)',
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
        r'^\s*#show\s*:\s*(?:tylog|anthorum)\.note\.with\s*\([\s\S]*?\)',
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
      await writes.note(path, source, updated);
      if (writes.propose) return reply(await writes.send(before.title));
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
      final path = await _uniqueNotePath(root, id);
      await _checkDecisionLedger(root);
      final storage = LocalVaultStorage(root);
      final source = await storage.readText(path);
      guardNoteWrite(path, utf8.encode(source));
      if (!RegExp(
            r'^\s*#show\s*:\s*(?:tylog|anthorum)\.note\.with\s*\([\s\S]*?\)',
            multiLine: true,
          ).hasMatch(source) ||
          scanNote(path, source).id != id) {
        throw const FormatException('Target is not a note');
      }
      final random = Random.secure();
      final taskId =
          'mcp-${List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
      // The page can still use the helper's other name.
      var updated = appendAboveAutoBlock(
        source,
        '#${helperNameIn(source)}.task(id: ${typstString(taskId)}, text: ${typstString(text)})',
      );
      var stopped = const <String>[];
      if (args.keys.any(TaskChange.names.contains)) {
        final index = await scanVaultStorage(ReadOnlyVaultStorage(storage));
        final change = TaskChange.read(args, index, await readBoards(storage));
        final now = DateTime.now().toUtc();
        updated = change.apply(updated, taskId, now);
        if (change.startsClock) {
          stopped = [
            ..._runningIn(index, path, taskId),
            ...await _stopRunningTasks(root, index, now, path, writes),
          ];
        }
      }
      await writes.note(path, source, updated);
      if (writes.propose) {
        return reply(await writes.send(scanNote(path, source).title));
      }
      await _logTask(storage, taskId, 'added-task', path);
      return reply(
        jsonEncode({
          'path': path,
          'id': taskId,
          if (stopped.isNotEmpty) 'stopped': stopped,
        }),
      );
    } catch (error) {
      return reply('Unable to add task: $error', error: true);
    }
  }
  if (name == 'update_task') {
    final id = args['id'], noteId = args['note'];
    if (id is! String ||
        id.trim().isEmpty ||
        (noteId != null && noteId is! String)) {
      return reply('Invalid arguments', error: true);
    }
    try {
      final storage = LocalVaultStorage(root);
      final index = await scanVaultStorage(ReadOnlyVaultStorage(storage));
      final found = [
        for (final task in index.tasks)
          if (task.id == id &&
              (noteId == null ||
                  index.notesByPath[task.notePath]?.id == noteId))
            task,
      ];
      if (found.length != 1) {
        final notes = {
          for (final task in found)
            index.notesByPath[task.notePath]?.id ?? task.notePath,
        };
        throw FormatException(
          found.isEmpty
              ? 'Task not found'
              : notes.length == 1
              ? 'The note ${notes.single} has this task ID more than once'
              : 'More than one note has this task; give note: '
                    '${notes.join(', ')}',
        );
      }
      final task = found.single;
      final change = TaskChange.read(
        args,
        index,
        await readBoards(storage),
        task: task,
      );
      if (change.isEmpty) {
        throw FormatException('Give one of ${TaskChange.names.join(', ')}');
      }
      await _checkNotePath(root, task.notePath);
      await _checkDecisionLedger(root);
      final source = await storage.readText(task.notePath);
      guardNoteWrite(task.notePath, utf8.encode(source));
      final now = DateTime.now().toUtc();
      final updated = change.apply(source, id, now);
      // As in the app, a loan has no clock.
      final stopped = change.startsClock && task.properties['loan'] != true
          ? [
              ..._runningIn(index, task.notePath, id),
              ...await _stopRunningTasks(
                root,
                index,
                now,
                task.notePath,
                writes,
              ),
            ]
          : const <String>[];
      if (updated != source) {
        await writes.note(task.notePath, source, updated);
      }
      if (writes.propose && writes.edits.isNotEmpty) {
        return reply(await writes.send(scanNote(task.notePath, source).title));
      }
      if (updated != source) {
        await _logTask(storage, id, 'changed-task', task.notePath);
      }
      return reply(
        jsonEncode({
          'path': task.notePath,
          'id': id,
          if (updated == source) 'unchanged': true,
          if (stopped.isNotEmpty) 'stopped': stopped,
        }),
      );
    } on FormatException catch (error) {
      return reply('Unable to change task: ${error.message}', error: true);
    } catch (error) {
      return reply('Unable to change task: $error', error: true);
    }
  }
  if (name == 'save_conversation') {
    final title = args['title'], agent = args['agent'], model = args['model'];
    final mode = args['mode'],
        messages = args['messages'],
        summary = args['summary'],
        tags = args['tags'],
        day = args['date'],
        project = args['project'],
        prs = args['prs'],
        transcript = args['transcript'];
    if (title is! String ||
        (prs != null &&
            (prs is! List ||
                prs.length > 50 ||
                prs.any(
                  (link) =>
                      link is! String ||
                      !RegExp(r'^https://[^\s"\\]+$').hasMatch(link),
                ))) ||
        (transcript != null &&
            (transcript is! String ||
                transcript.trim().isEmpty ||
                transcript.length > 1024 ||
                RegExp(r'[\x00-\x1f\x7f]').hasMatch(transcript))) ||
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
              r'^\s*#show\s*:\s*(?:tylog|anthorum)\.note\.with\s*\([\s\S]*?\)',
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
          properties: {
            'agent': agent,
            'model': ?model,
            'saved_as': mode,
            if (prs is List && prs.isNotEmpty) 'prs': prs.toSet().toList(),
            'transcript': ?transcript,
          },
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
          '#import "/_system/$helperName.typ" as $helperName\n\n$header\n\n$body';
      guardNoteWrite(path, utf8.encode(source));
      // Exclusive creation avoids replacing a file created after the collision check.
      final file = File('${root.path}/$path');
      await file.create(exclusive: true);
      await file.writeAsString(source);
      final dailyLine =
          // A past day gets no clock time: the time of saving is not when the work happened.
          '- ${date == today ? '${two(now.hour)}:${two(now.minute)} ' : ''}#${helperNameIn(dailySource ?? '')}.ref-note(${typstString(id)})[${escapeMarkup(title)}]';
      if (dailySource != null) {
        // The day may have changed since it was checked above.
        final current = await storage.readText(dailyPath);
        await writes.note(
          dailyPath,
          current,
          appendAboveAutoBlock(current, dailyLine),
        );
      } else {
        for (final part in missing) {
          if (part != dailyPath) await Directory('${root.path}/$part').create();
        }
        // The app's own starter page, so the day reads as if Anthorum opened it.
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
            r'^\s*#show\s*:\s*(?:tylog|anthorum)\.note\.with\s*\([\s\S]*?\)',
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
      await writes.note(path, source, updated);
      if (writes.propose) return reply(await writes.send(note.title));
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
  final offset = _offset(args['cursor']);
  final limit = args['limit'] ?? _pageItems;
  if (offset == null) return reply('Invalid cursor', error: true);
  if (limit is! int || limit < 1 || limit > 100) {
    return reply('Invalid arguments', error: true);
  }
  if (name == 'learn_report') {
    final weeks = args['weeks'];
    if (weeks != null && (weeks is! int || weeks < 1)) {
      return reply('Invalid arguments', error: true);
    }
    final storage = LocalVaultStorage(root);
    return reply(
      jsonEncode({
        ...learnReportJson(
          await learnReport(storage, weeks: weeks as int?),
          recheck: await learnRecheck(storage),
        ),
        'checks': await learnCheckWeeks(LocalVaultStorage(root), weeks: weeks),
      }),
    );
  }
  if (name == 'corrections') {
    try {
      return reply(await correctionsReport(LocalVaultStorage(root)));
    } catch (error) {
      return reply('Unable to check corrections: $error', error: true);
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
        return _textPage(await generateHealthReport(root), offset, 'Report');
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
          'No health report found; run anthorum vault-health first',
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
          'No health report found; run anthorum vault-health first',
          error: true,
        );
      }
      reports.sort((a, b) => b.path.compareTo(a.path));
      final source = await reports.first.readAsString();
      if (jsonDecode(source) is! Map) {
        throw const FormatException('Invalid report');
      }
      return _textPage(source, offset, 'Report');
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
        return _listPage(
          [
            for (final note in notes)
              {
                'id': note.id,
                'title': note.title,
                'path': note.path,
                'kind': note.kind,
                'date': ?note.date,
              },
          ],
          offset,
          limit,
        );
      }
      if (name == 'list_tasks') {
        return _listPage(
          [
            for (final task in listTasks(
              index,
              await readBoards(ReadOnlyVaultStorage(LocalVaultStorage(root))),
              args,
            ))
              _compact(task),
          ],
          offset,
          limit,
        );
      }
      final targets = index.notes.where((note) => note.id == value).toList();
      if (targets.length != 1) {
        return reply(
          targets.isEmpty ? 'Note not found' : 'Note ID is ambiguous',
          error: true,
        );
      }
      return _listPage(
        [
          for (final path
              in index.backlinksByTarget[targets.single.path] ?? <String>[])
            if (index.notesByPath[path] case final note?)
              {'id': note.id, 'title': note.title, 'path': note.path},
        ],
        offset,
        limit,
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
      session?.read(matches.single.note.id, matches.single.source);
      return _textPage(matches.single.source, offset, 'Note');
    }
    matches.sort((a, b) => a.note.path.compareTo(b.note.path));
    return _listPage(
      [
        for (final match in matches)
          {
            'id': match.note.id,
            'title': match.note.title,
            'path': match.note.path,
          },
      ],
      offset,
      limit,
    );
  } catch (error) {
    return reply('Unable to read vault: $error', error: true);
  }
}

/// The tools that write notes; which of them propose is the vault's rule.
const _noteTools = {
  'upsert_record',
  'add_task',
  'update_task',
  'edit_note',
  'daily_append',
  'save_conversation',
};

/// The client names itself: one short line, never trusted further.
String _clientLabel(String? client) => switch (client
    ?.replaceAll(RegExp(r'\s+'), ' ')
    .trim()) {
  final String c when c.isNotEmpty => c.length > 60 ? c.substring(0, 60) : c,
  _ => 'unknown',
};

/// Where a tool's note changes go: into the notes, or, when agents only
/// propose here (SL.8), into one proposal for the user.
class _NoteWrites {
  _NoteWrites(
    this.storage,
    this.tool, {
    required this.client,
    required this.propose,
  });

  final LocalVaultStorage storage;
  final String tool, client;
  final bool propose;
  final edits = <AgentEdit>[];

  /// Changes the note at [path] from [before] (null: new) to [after]. Throws
  /// when the note no longer holds [before]: the app or a sync wrote it.
  Future<void> note(String path, String? before, String after) async {
    if (propose) {
      edits.add(AgentEdit.between(path, before, after));
    } else {
      await replaceNoteIfUnchanged(storage, path, before, after);
    }
  }

  /// Saves the collected changes as one proposal; returns the tool's answer.
  Future<String> send(String title) async {
    final proposal = await saveAgentProposal(
      storage,
      tool: tool,
      client: client,
      title: title,
      edits: edits,
    );
    return jsonEncode({
      'proposed': proposal.id,
      'path': proposal.path,
      'state':
          'Waiting for the user in Incoming. Nothing has changed yet, so do '
          'not send it again.',
    });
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
  await _checkNotePath(root, matches.single);
  return matches.single;
}

/// Refuses [path] when a part of it is a link.
Future<void> _checkNotePath(Directory root, String path) async {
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
}

/// The tasks of one note that stop when the task [id] of it starts: the change
/// to that note does it.
List<String> _runningIn(VaultIndex index, String path, String id) => [
  for (final other in index.tasks)
    if (other.notePath == path &&
        other.id != id &&
        other.runningClock != null &&
        other.properties['loan'] != true)
      other.id,
];

/// Stops the tasks whose clock runs in notes other than [except], as the app
/// does when another task starts, and returns their ids.
Future<List<String>> _stopRunningTasks(
  Directory root,
  VaultIndex index,
  DateTime now,
  String except,
  _NoteWrites writes,
) async {
  final storage = LocalVaultStorage(root);
  final stopped = <String>[];
  for (final task in index.tasks) {
    if (task.notePath == except ||
        task.runningClock == null ||
        task.properties['loan'] == true) {
      continue;
    }
    await _checkNotePath(root, task.notePath);
    final source = await storage.readText(task.notePath);
    await writes.note(
      task.notePath,
      source,
      applyTaskStatus(source, task.id, 'todo', now),
    );
    if (!writes.propose) {
      await _logTask(storage, task.id, 'changed-task', task.notePath);
    }
    stopped.add(task.id);
  }
  return stopped;
}

Future<void> _logTask(
  LocalVaultStorage storage,
  String id,
  String action,
  String path,
) => storage.appendBytes(
  '_system/decisions/mcp.jsonl',
  utf8.encode(
    encodeDecisions([
      Decision(
        at: DateTime.now().toUtc().toIso8601String(),
        device: 'mcp',
        item: id,
        source: 'mcp',
        action: action,
        target: path,
      ),
    ]),
  ),
);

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

typedef _Reply = Map<String, Object> Function(String text, {bool error});

/// Saved repo maps by lower-case `owner/name`, for the repositories in
/// [repos] (all maps when null).
Future<Map<String, RepoMap>> _loadRepoMaps(
  Directory root, [
  Set<String>? repos,
]) => loadRepoMaps(LocalVaultStorage(root), repos);

/// Every fact record in the vault.
Future<List<AgentFact>> _loadFacts(Directory root) =>
    readFactRecords(LocalVaultStorage(root));

/// Lets [writeFactRecord] through `upsert_record`'s refusal of fact
/// records; JSON from a client can never be this object.
final _factWrite = Object();

/// Writes a new fact record (ADR 0009) and returns its id, or throws a
/// [FormatException] with a reason a person can act on. Code citations are
/// pinned to the saved map's commit and the cited file's content hash, note
/// citations to the fingerprint of their passage; a citation that the map or
/// the vault does not know is refused.
Future<String> writeFactRecord(
  Directory root, {
  required String statement,
  String? reason,
  List<String> cites = const [],
  String? source,
  required String agent,
  String? validFrom,
  String? validUntil,
}) async {
  final controls = RegExp(r'[\x00-\x1f\x7f-\x9f]');
  _checkDates(validFrom, validUntil);
  bool line(String? v, {int max = 2000}) =>
      v != null &&
      v.trim().isNotEmpty &&
      v.length <= max &&
      !controls.hasMatch(v);
  if (!line(statement, max: 500) ||
      !line(agent, max: 80) ||
      (reason != null && !line(reason)) ||
      (source != null && !line(source)) ||
      cites.length > 20 ||
      cites.any((c) => !line(c, max: 400))) {
    throw const FormatException('Invalid statement, reason, source or cite');
  }
  final parsed = <FactCitation>[];
  for (final text in cites) {
    final cite = FactCitation.parse(text);
    if (cite == null) {
      throw FormatException(
        'Cannot read citation "$text". Use owner/name:path, '
        'owner/name:path#declaration or note:<id>.',
      );
    }
    parsed.add(cite);
  }
  final maps = await _loadRepoMaps(root, {
    for (final c in parsed)
      if (!c.isNote) c.repo!.toLowerCase(),
  });
  final pinned = <String>[], shas = <String>[], places = <String>[];
  for (final cite in parsed) {
    if (cite.isNote) {
      pinned.add('$cite');
      final passage = await citedPassage(LocalVaultStorage(root), cite);
      shas.add(passage?.sha ?? '');
      places.add(passage?.place ?? '');
      continue;
    }
    final map = maps[cite.repo!.toLowerCase()];
    final full = cite.pinned(map?.commit);
    if (map != null && checkCodeCitation(full, map) == FactCheck.missing) {
      throw FormatException(
        '$cite is not in the repo map of ${cite.repo}'
        '${map.commit == null ? '' : ' at ${map.commit}'}: '
        'check the path and declaration name.',
      );
    }
    pinned.add('$full');
    places.add('');
    shas.add(
      map?.files.where((f) => f.path == cite.path).firstOrNull?.sha ?? '',
    );
  }
  final now = DateTime.now().toUtc();
  var id = newFactId(statement, now);
  // Never reuse a record path: two writes in one second with one slug.
  for (
    var n = 2;
    await File('${root.path}/$factRecordsFolder/$id.typ').exists();
    n++
  ) {
    id = '${newFactId(statement, now)}-$n';
  }
  final title = statement.trim().length <= 120
      ? statement.trim()
      : '${statement.trim().substring(0, 119)}…';
  final result = await callMcpTool(root, {
    'name': 'upsert_record',
    'trusted': _factWrite,
    'arguments': {
      'kind': factKind,
      'id': id,
      'title': title,
      'owner': agent.trim(),
      'properties': {
        'statement': statement.trim(),
        'reason': ?reason?.trim(),
        if (pinned.isNotEmpty) 'cites': pinned,
        if (shas.any((s) => s.isNotEmpty)) 'cite_shas': shas,
        if (places.any((p) => p.isNotEmpty)) 'cite_places': places,
        'source': ?source?.trim(),
        'agent': agent.trim(),
        'valid_from': ?validFrom,
        'valid_until': ?validUntil,
        'recorded_at': now.toIso8601String(),
      },
    },
  });
  if (result is Map && result['isError'] == true) {
    throw FormatException(
      ((result['content'] as List).single as Map)['text'] as String,
    );
  }
  return id;
}

void _checkDates(String? from, String? until) {
  for (final v in [?from, ?until]) {
    if (!isFactDay(v)) throw FormatException('Not a date (YYYY-MM-DD): $v');
  }
  if (from != null && until != null && from.compareTo(until) >= 0) {
    throw const FormatException('valid_from must be before valid_until');
  }
}

/// Writes a proposed fact (no decision row: status `proposed`) for the user
/// to accept or retract, or throws a [FormatException] the agent can act
/// on. Used by MCP `remember` and `anthorum facts propose`.
Future<String> proposeFact(
  Directory root, {
  required String statement,
  String? reason,
  required List<String> cites,
  required String source,
  required String agent,
  String? validFrom,
  String? validUntil,
}) async {
  await checkFactProposal(
    LocalVaultStorage(root),
    statement: statement,
    cites: cites,
    source: source,
  );
  return writeFactRecord(
    root,
    statement: statement,
    reason: reason,
    cites: cites,
    source: source,
    agent: agent,
    validFrom: validFrom,
    validUntil: validUntil,
  );
}

/// Adds [properties] to an existing fact record (its owner and title kept):
/// `replaces` on a new fact, `valid_until` on a superseded one.
Future<void> amendFactRecord(
  Directory root,
  AgentFact fact,
  Map<String, Object> properties,
) async {
  final note = scanNote(
    fact.path,
    await File('${root.path}/${fact.path}').readAsString(),
  );
  final owner = note.properties['owner'];
  final result = await callMcpTool(root, {
    'name': 'upsert_record',
    'trusted': _factWrite,
    'arguments': {
      'kind': factKind,
      'id': fact.id,
      'title': note.title,
      'owner': owner is String ? owner : 'user',
      'properties': properties,
    },
  });
  if (result is Map && result['isError'] == true) {
    throw FormatException(
      ((result['content'] as List).single as Map)['text'] as String,
    );
  }
}

/// Human decisions on facts, oldest first.
Future<List<FactDecision>> loadFactDecisions(Directory root) =>
    readFactDecisions(LocalVaultStorage(root));

/// Every fact record in the vault.
Future<List<AgentFact>> loadFactRecords(Directory root) => _loadFacts(root);

Future<Object> _recall(
  Directory root,
  Map args,
  _Reply reply, {
  SessionReads? session,
}) async {
  final query = args['query'], repo = args['repo'], budget = args['budget'];
  final asOf = args['as_of'];
  if ((asOf != null && (asOf is! String || !isFactDay(asOf))) ||
      (query != null && query is! String) ||
      (repo != null && (repo is! String || parseGitHubRepo(repo) == null)) ||
      (budget != null && (budget is! int || budget < 500 || budget > 40000))) {
    return reply('Invalid arguments', error: true);
  }
  final text = (query as String? ?? '').trim();
  final limit = budget as int? ?? 6000;
  final ref = repo == null ? null : parseGitHubRepo(repo as String)!;
  final repoKey = ref == null ? null : '${ref.owner}/${ref.name}'.toLowerCase();
  try {
    final facts = await _loadFacts(root);
    final decisions = await loadFactDecisions(root);
    final maps = await _loadRepoMaps(root);
    final status = {for (final f in facts) f.id: factStatus(f, decisions)};
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final day = asOf as String? ?? today;
    final accepted = facts
        .where((f) => factIsMemoryOn(f, decisions, day, asOf: asOf != null))
        .where((f) => repoKey == null || f.concerns(repoKey))
        .where((f) => f.matches(text))
        .toList();
    final waiting = facts
        .where((f) => status[f.id] == 'proposed' || status[f.id] == 'edited')
        .length;
    // Decided facts whose valid time has ended: history, not memory now.
    final earlier = asOf != null
        ? 0
        : facts
              .where(
                (f) =>
                    (status[f.id] == 'accepted' ||
                        status[f.id] == 'superseded') &&
                    f.validUntil != null &&
                    f.validUntil!.compareTo(today) <= 0,
              )
              .where((f) => repoKey == null || f.concerns(repoKey))
              .where((f) => f.matches(text))
              .length;
    // One pass over the notes: ids (for note citations) and query matches.
    final ids = <String>{};
    final hits = <({String id, String title, String path})>[];
    final words = text
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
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
        final source = await entry.readAsString();
        final note = scanNote(path, source);
        ids.add(note.id);
        if (words.isEmpty || path.startsWith('notes/records/$factKind/')) {
          continue;
        }
        final lower = source.toLowerCase();
        if (words.every(lower.contains)) {
          hits.add((id: note.id, title: note.title, path: path));
        }
      }
    }
    // An exported copy (`facts export`) holds no notes, so it can't say that
    // a cited one is gone.
    final factIds = {for (final f in facts) f.id};
    final onlyFacts = ids.every(factIds.contains);
    final passages = onlyFacts
        ? null
        : await readPassageShas(LocalVaultStorage(root), citedNotes(accepted));
    final verdicts = {
      for (final f in accepted)
        f.id: verifyFact(f, maps: maps, passages: onlyFacts ? null : passages),
    };
    final held = accepted.where((f) => verdicts[f.id]!.held).toList();
    accepted.removeWhere(held.contains);
    final copied = File('${root.path}/$factsCopyDatePath');
    final copyDay = onlyFacts && await copied.exists()
        ? (await copied.readAsString()).trim()
        : null;
    // Best match first (most query words), then the newest decision; with
    // no query words, sources-checked order as before.
    final score = {for (final f in accepted) f.id: f.matchScore(text)};
    // Between equal scores a whole word beats a part ("new" in "News").
    final whole = {for (final f in accepted) f.id: f.wholeWordScore(text)};
    accepted.sort((a, b) {
      var r = score[b.id]!.compareTo(score[a.id]!);
      if (r == 0) r = whole[b.id]!.compareTo(whole[a.id]!);
      if (r == 0 && score[a.id]! > 0) r = b.since.compareTo(a.since);
      if (r == 0) r = verdicts[a.id]!.rank.compareTo(verdicts[b.id]!.rank);
      return r != 0 ? r : a.id.compareTo(b.id);
    });
    final out = StringBuffer();
    var full = false;
    void add(String line) {
      if (full) return;
      if (out.length + line.length + 1 > limit) {
        out.writeln('… (budget reached)');
        full = true;
        return;
      }
      out.writeln(line);
    }

    add(
      'Memory${asOf == null ? '' : ' as of $asOf'}'
      '${text.isEmpty ? '' : ' for "$text"'}'
      '${repo == null ? '' : ' in $repo'}:',
    );
    if (accepted.isEmpty) {
      add('No accepted decisions match.');
    } else {
      add(
        asOf == null
            ? 'Decisions the user accepted (sources checked against the repo map):'
            : 'Decisions accepted and valid on $asOf (labels: sources checked '
                  'against the repo map today, not as of $asOf):',
      );
      for (final f in accepted) {
        final v = verdicts[f.id]!;
        session?.gave(f);
        add('- [${v.label}] ${f.statement} · ${f.id}');
        if (f.reason != null) add('  why: ${f.reason}');
        for (final entry in v.checks.entries) {
          add('  ${entry.value.name}: ${entry.key}');
        }
        switch (v.label) {
          case 'changed':
            add(
              '  The cited code changed since this was decided: check that '
              'the decision still holds (read the code or run a test).',
            );
          case 'missing':
            add(
              '  A cited source is gone: do not apply this until the code '
              'or the user confirms it.',
            );
          case 'unchecked':
            add(
              onlyFacts
                  ? '  Its sources are in the vault, not here'
                        '${copyDay == null ? '' : ' (copy of $copyDay)'}.'
                  : '  No repo map to check against.',
            );
        }
      }
    }
    if (held.isNotEmpty) {
      // Without its statement: the old text must not come back this way.
      add(
        '${heldBackLine(held.length)} Read the note as it is now; the user '
        'decides in Incoming whether the decision still holds:',
      );
      for (final f in held) {
        final v = verdicts[f.id]!;
        add(
          '- ${f.id}: ${[for (final id in v.heldBy) 'note:$id ${v.checks['note:$id'] == FactCheck.missing ? 'is not here' : 'changed'}'].join(', ')}',
        );
      }
    }
    if (earlier > 0) add('$earlier earlier decisions (ask with as_of)');
    if (waiting > 0) {
      add('Not yet decided by the user: $waiting (not returned as memory).');
    }
    final map = repoKey == null ? null : maps[repoKey];
    if (map != null) {
      final records = [
        for (final f in map.files)
          if (RegExp(
            r'^docs/(adr|decisions)/[^/]+\.(md|typ)$',
          ).hasMatch(f.path))
            (
              path: f.path,
              title:
                  f.defs.where((d) => d.kind == 'heading').firstOrNull?.name ??
                  f.path,
            ),
      ]..sort((a, b) => a.path.compareTo(b.path));
      final shown = words.isEmpty
          ? records
          : records
                .where(
                  (r) =>
                      words.any(r.title.toLowerCase().contains) ||
                      words.any(r.path.toLowerCase().contains),
                )
                .toList();
      if (shown.isNotEmpty) {
        add(
          'Decision records in ${map.repo} @ ${(map.commit ?? '').padRight(7).substring(0, 7).trim()} '
          '(read before changing related code):',
        );
        for (final r in shown.take(30)) {
          add('- ${r.path}: ${r.title}');
        }
        if (shown.length > 30) add('- … ${shown.length - 30} more');
      }
    }
    if (hits.isNotEmpty) {
      hits.sort((a, b) => b.path.compareTo(a.path));
      add('Notes:');
      for (final h in hits.take(20)) {
        add('- ${h.title} (${h.id})');
      }
      if (hits.length > 20) add('- … ${hits.length - 20} more (use search)');
    }
    if (repoKey != null && !full) {
      if (map == null) {
        add('No repo map for $repo.');
      } else {
        final room = limit - out.length - 20;
        if (room >= 200) {
          add('Repo map:');
          add(repoMapSummary(map, budget: room).trimRight());
        }
      }
    }
    return reply(out.toString().trimRight());
  } catch (error) {
    return reply('Unable to recall: $error', error: true);
  }
}
