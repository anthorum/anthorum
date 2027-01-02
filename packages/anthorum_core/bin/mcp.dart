import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/values.dart'
    show escapeMarkup, slugify, typstString;
import 'package:anthorum_core/src/task_tools.dart';
import 'package:anthorum_core/src/fact_write.dart';
import 'package:anthorum_core/src/heal_report.dart';
import 'package:anthorum_core/src/learn_report.dart';
import 'package:anthorum_core/src/record_write.dart';
import 'package:anthorum_core/safe_file_name.dart' show safeNoteFileName;

import 'mcp_online.dart';
import 'page_commands.dart';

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
  'left': {
    'type': 'string',
    'description':
        'What remains when the rest is built, for example "built; left: a try '
        'on a phone"; empty clears it',
  },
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
        'keep the text of the page; a body replaces all of it. A property set '
        'to null is removed.',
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
        'Edit an existing note by its ID: append text at the end, or replace the body of one section (found by its heading; added at the end when missing). text is Markdown; a line `name:: value` (email:: …, born:: 1990-02-01) is a detail of the page. The note header is never changed.',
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
    'name': 'rename_page',
    'description':
        'Give a page a new title; its file and the links to it follow. Only '
        'when the user asks. Anthorum must be open on this vault: it makes the '
        'change.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'id': {'type': 'string', 'minLength': 1},
        'title': {'type': 'string', 'minLength': 1},
      },
      'required': ['id', 'title'],
    },
  },
  {
    'name': 'daily_append',
    'description':
        'Append literal text, and a link to a note, to an existing daily note.',
    'inputSchema': {
      'type': 'object',
      'properties': {
        'date': {'type': 'string', 'description': 'Day in YYYY-MM-DD format'},
        'text': {'type': 'string', 'minLength': 1},
        'link': {
          'type': 'string',
          'minLength': 1,
          'description': 'ID of a note to link after the text',
        },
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
        'List what the repair engine finds in the vault. It repairs nothing.',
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
        'columns for a short answer. left on an open task: it is built already, '
        'only this remains; do not build it again.',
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
              'scheduled, due, tags, assignees, text, left or an own field',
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
    'description':
        'Search the vault as the app does, best page first, 25 a page. Words '
        'match with or without accents; a whole question works too. A page '
        'marked `some_words` lacks a part of the query: read it before you '
        'rely on it. Put the query in "quotes" for that exact text (code, a '
        'phrase), ignoring case.',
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
        'said': {
          'type': 'string',
          'description':
              'The exact words of the user that this decision comes from, shown while they decide. Words of a note belong in the citation',
        },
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
        'to': {
          'type': 'string',
          'minLength': 1,
          'description':
              'A second node: how the two connect, step by step, instead of the claims',
        },
        'near': {
          'type': 'boolean',
          'description':
              'What shares the most with the node and is not linked to it, with open tasks and last change, instead of the claims',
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
const mcpInstructions = '''Anthorum is the user's journal and notes.

Work log: when you finish a piece of work (a change, fix, decision, or opened or merged pull request), call save_conversation once with mode "summary", unasked, before the session ends. title: a few words. summary: at most 6 short lines (what, why, decision, link). Also prs, date (YYYY-MM-DD), project (project note ID, found with search), agent and model. Never write personal or family names or other private details.

Memory: before working on a repository, call recall with the task and the repository. A decision marked changed or missing must be checked against the code before you rely on it. One held back rests on text the user changed: read the note as it is now. remember only proposes a decision; the user accepts it. To see what a note, file or function connects to, call explore.

Tasks: when you built a task and only a check or a part of it remains, don't mark it done: set left with update_task, so the next agent does not build it again.

Long results come in pages; call again with the cursor given.''';

/// [mcpInstructions], with a line for vaults where agents only propose.
/// Over the [online] door they always do, and it has no work log.
Future<String> _instructions(Directory root, {bool online = false}) async {
  final text = online
      ? mcpInstructions.replaceFirst(RegExp(r'Work log: .*\n\n'), '')
      : mcpInstructions;
  return online || (await readAgentWrites(LocalVaultStorage(root))).propose
      ? '$text\n\nIn this vault you only propose changes to notes: a '
            'write tool answers with "proposed", and the user accepts or rejects '
            'it in Incoming. Go on without the change and do not repeat the call.'
      : text;
}

Map<String, Object> _discoverResult(String instructions) => {
  'supportedVersions': [...mcpModernVersions, ...mcpLegacyVersions],
  'capabilities': {'tools': <String, Object>{}},
  'instructions': instructions,
  'ttlMs': 3600000,
  'cacheScope': 'private',
};

Map<String, Object?> mcpError(
  Object? id,
  int code,
  String message, [
  Object? data,
]) => {
  'jsonrpc': '2.0',
  'id': id,
  'error': {'code': code, 'message': message, 'data': ?data},
};

/// Answers the requests of agents, whatever way they come in: standard input
/// ([serveMcp]) or the web ([online], `mcp_http.dart`).
class McpRequests {
  McpRequests(this.root, {this.online});

  final Directory root;

  /// The rules of the online door; null for the agents on this computer.
  final OnlineDoor? online;

  final _cache = ExploreCache();
  late final _session = SessionReads(LocalVaultStorage(root));
  late final _lookup = NoteLookup(root);
  String? _client;

  /// The answer to one decoded JSON-RPC [request], or null when it asks for
  /// none. [client] is who sent it, when the request does not say.
  Future<Map<String, Object?>?> answer(
    Object? request, {
    String? client,
  }) async {
    if (request is! Map ||
        request['jsonrpc'] != '2.0' ||
        request['method'] is! String) {
      return mcpError(
        request is Map ? request['id'] : null,
        -32600,
        'Invalid request',
      );
    }
    final id = request['id'];
    final online = this.online;
    try {
      if (!request.containsKey('id')) return null;
      final method = request['method'];
      final params = request['params'];
      final meta = params is Map ? params['_meta'] : null;
      final version = meta is Map ? meta[_metaVersion] : null;
      // A request that names its version in _meta is served statelessly
      // (2026-07-28); anything else keeps the handshake behaviour.
      final modern = version != null && method != 'initialize';
      if (modern) {
        if (version is! String || !mcpModernVersions.contains(version)) {
          return mcpError(id, -32022, 'Unsupported protocol version', {
            'supported': [...mcpModernVersions, ...mcpLegacyVersions],
            'requested': version,
          });
        }
        if (meta[_metaCapabilities] is! Map) {
          return mcpError(id, -32602, 'Missing $_metaCapabilities in _meta');
        }
      }
      final Map<String, Object> result;
      switch (method) {
        case 'server/discover':
          result = _discoverResult(
            await _instructions(root, online: online != null),
          );
        case 'initialize':
          final asked = params is Map ? params['protocolVersion'] : null;
          final info = params is Map ? params['clientInfo'] : null;
          // Online the next request can be another client's.
          if (online == null && info is Map && info['name'] is String) {
            _client = info['name'] as String;
          }
          result = {
            'protocolVersion': mcpLegacyVersions.contains(asked)
                ? asked as String
                : mcpLegacyVersions.first,
            'capabilities': {'tools': <String, Object>{}},
            'serverInfo': _serverInfo,
            'instructions': await _instructions(root, online: online != null),
          };
        case 'ping':
          result = <String, Object>{};
        case 'tools/list':
          result = {
            'tools': online == null ? _tools : _onlineTools,
            if (modern) ...{'ttlMs': 3600000, 'cacheScope': 'private'},
          };
        case 'tools/call':
          // The vault can be converted while this server runs.
          await LocalVaultStorage(root).checkVaultFormat(fresh: true);
          await loadHelperName(LocalVaultStorage(root));
          // What one client read is no news for another.
          final session = online == null ? _session : null;
          final corrected = await session?.corrected();
          result = Map.of(
            await callMcpTool(
                  root,
                  params,
                  cache: _cache,
                  session: session,
                  lookup: _lookup,
                  client: _clientName(meta) ?? client ?? _client,
                  online: online,
                )
                as Map<String, Object>,
          );
          if (params is Map && _noteTools.contains(params['name'])) {
            // The agent's own change is no news to it.
            await session?.refresh();
          }
          if (corrected != null) {
            result['content'] = [
              {'type': 'text', 'text': corrected},
              ...result['content'] as List,
            ];
          }
        default:
          return mcpError(id, -32601, 'Method not found');
      }
      if (modern || method == 'server/discover') {
        result['resultType'] = 'complete';
        result['_meta'] = {'io.modelcontextprotocol/serverInfo': _serverInfo};
      }
      return {'jsonrpc': '2.0', 'id': id, 'result': result};
    } catch (failure, stack) {
      // stdout is the protocol; the client shows or logs stderr.
      stderr.writeln('anthorum mcp: ${request['method']}: $failure\n$stack');
      return mcpError(
        id,
        -32603,
        online == null ? 'Internal error: $failure' : 'Internal error',
      );
    }
  }
}

/// Refuses a folder that is not a vault.
Future<void> checkMcpVault(Directory root) async {
  if ((await inspectVaultStorage(LocalVaultStorage(root))).kind !=
      VaultStorageKind.validVault) {
    throw StateError('Anthorum vault marker is missing or invalid');
  }
}

Future<void> serveMcp(
  Directory root,
  Stream<List<int>> input,
  IOSink output,
) async {
  await checkMcpVault(root);
  final requests = McpRequests(root);
  await for (final line
      in input.transform(utf8.decoder).transform(const LineSplitter())) {
    final Object? request;
    try {
      request = jsonDecode(line);
    } on FormatException {
      output.writeln(jsonEncode(mcpError(null, -32700, 'Parse error')));
      continue;
    }
    final answer = await requests.answer(request);
    if (answer != null) output.writeln(jsonEncode(answer));
  }
  await output.flush();
}

/// Items in one page of a list result, unless the call gives `limit`.
const _pageItems = 25;

/// Characters in one page of a note or report.
const _pageChars = 8000;

String _cursor(int offset) => base64Url.encode(utf8.encode('anthorum:$offset'));

/// The offset a cursor stands for: 0 without one, null when it is invalid.
int? _offset(Object? cursor) {
  if (cursor == null) return 0;
  if (cursor is! String) return null;
  try {
    final text = utf8.decode(base64Url.decode(cursor));
    final offset = text.startsWith('anthorum:')
        ? int.tryParse(text.substring('anthorum:'.length))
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

/// The last health report by vault folder: a cursor fits only that text.
/// shortcut: `anthorum call` is a new process each time and builds it anew;
/// keep it in a file if someone pages with that.
final _reports = <String, String>{};

/// Runs one `tools/call` request; `params` holds `name` and `arguments`.
/// [cache] keeps explore's data between calls of one server (MCP.7);
/// [lookup] keeps the ids of the notes;
/// [client] is the MCP client's name, recorded as a proposal's agent;
/// [online] is set only by the HTTP server: the call follows the rules of that
/// door and sees only what the door shows.
Future<Object> callMcpTool(
  Directory root,
  Object? params, {
  ExploreCache? cache,
  SessionReads? session,
  NoteLookup? lookup,
  String? client,
  OnlineDoor? online,
}) => online == null
    ? _callTool(
        root,
        params,
        cache: cache,
        session: session,
        lookup: lookup,
        client: client,
      )
    : online.call(
        params,
        client: _clientLabel(client),
        tool: () => _callTool(
          root,
          params,
          cache: online.explore,
          lookup: online.notes,
          client: client,
          online: online,
        ),
      );

Future<Object> _callTool(
  Directory root,
  Object? params, {
  ExploreCache? cache,
  SessionReads? session,
  NoteLookup? lookup,
  String? client,
  OnlineDoor? online,
}) async {
  final notes = lookup ?? NoteLookup(root);
  // What a tool shows comes from here; what it writes goes to the files.
  final reader = online?.storage ?? LocalVaultStorage(root);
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
  final rule = _noteTools.contains(name)
      ? await readAgentWrites(LocalVaultStorage(root))
      : null;
  final writes = NoteWrites(
    LocalVaultStorage(root),
    '$name',
    client: _clientLabel(client),
    propose:
        rule != null &&
        (online != null ||
            rule.proposes(
              name as String,
              owner: args['owner'] is String ? args['owner'] as String : null,
            ) ||
            // A coding session suggests page edits unless the vault says.
            !rule.stated &&
                const {'edit_note', 'daily_append'}.contains(name) &&
                _isCodingClient(client)),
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
    final said = args['said'];
    final from = args['valid_from'], until = args['valid_until'];
    if (statement is! String ||
        (reason != null && reason is! String) ||
        (said != null && said is! String) ||
        cites is! List ||
        cites.any((c) => c is! String) ||
        source is! String ||
        (from != null && from is! String) ||
        (until != null && until is! String)) {
      return reply('Invalid arguments', error: true);
    }
    try {
      if (online != null) {
        // A closed note and no note give the same answer.
        for (final cite in cites.cast<String>()) {
          final note = RegExp(r'^\s*note:\s*([^\s"]+)').firstMatch(cite)?[1];
          if (note != null) await notes.single(note);
        }
      }
      final id = await proposeFact(
        root,
        statement: statement,
        reason: reason as String?,
        said: said as String?,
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
  if (name == 'recall') {
    return _recall(root, args, reply, notes, reader, session: session);
  }
  if (name == 'explore') {
    final what = args['what'], depth = args['depth'];
    final relation = args['relation'], budget = args['budget'];
    final format = args['format'] ?? 'text', unsure = args['unsure'];
    final to = args['to'], near = args['near'];
    if (what is! String ||
        (to != null && (to is! String || to.trim().isEmpty)) ||
        (near != null && near is! bool) ||
        (to != null && near == true) ||
        ((to != null || near == true) &&
            (format != 'text' || (depth ?? 1) != 1 || relation != null)) ||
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
      final data = cache == null
          ? await loadExploreData(reader)
          : await cache.load(reader);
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
        reader,
        what: what,
        depth: depth as int? ?? 1,
        relation: relation as String?,
        budget: budget as int? ?? 1500,
        to: to as String?,
        near: near == true,
        cache: cache,
        checkoutDirs: [if (online == null) Directory.current.path],
      ),
    );
  }
  if (name == 'short_commands') {
    final commands = await loadShortCommands(reader);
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
    if (kind == factKind) {
      return reply(
        'Fact records are written only by the user (anthorum facts add).',
        error: true,
      );
    }
    final owner = args['owner'], properties = args['properties'];
    final body = args['body'];
    if (kind is! String ||
        id is! String ||
        title is! String ||
        owner is! String ||
        properties is! Map ||
        (body != null && body is! String)) {
      return reply('Invalid arguments', error: true);
    }
    final record = VaultRecord(
      kind: kind,
      id: id,
      title: title,
      owner: owner,
      properties: properties,
      body: body as String?,
    );
    if (!record.isValid) return reply('Invalid arguments', error: true);
    try {
      final there = 'notes/records/$kind/$id.typ';
      if (online != null &&
          !online.sees(there) &&
          await LocalVaultStorage(root).exists(there)) {
        return reply('Unable to upsert record: take another id', error: true);
      }
      final path = await writeRecord(root, record, writes, notes: notes);
      if (writes.propose) return reply(await writes.send(title));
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
      final index = await notes.index();
      final matches = index.notes.where((note) => note.id == id).toList();
      if (matches.length != 1) {
        throw const FormatException('Note not found or ID is ambiguous');
      }
      final note = matches.single;
      if (!note.path.startsWith('daily/') || note.kind != 'daily') {
        throw const FormatException('Target is not a daily note');
      }
      final sidecar = enrichMentionsPath(note.path);
      await checkVaultPath(root, note.path);
      await checkVaultPath(root, sidecar, mayBeMissing: true);
      await checkAgentLog(root);
      final source = await storage.readText(note.path);
      guardNoteWrite(note.path, utf8.encode(source));
      if (!noteHeaderCall.hasMatch(source) ||
          scanNote(note.path, source).id != id ||
          scanNote(note.path, source).kind != 'daily') {
        throw const FormatException('Target is not a note');
      }
      final lines = (await reader.readText(note.path)).split('\n');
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
      await logAgentWrite(
        storage,
        item: note.path,
        action: 'sent',
        target: sidecar,
        context: surface,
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
    // The chat saw `[closed]` where the page names a closed note: its text
    // would put that mark in place of the real name.
    if (online != null && text.contains(closedMark)) {
      return reply(
        'Unable to edit note: leave out $closedMark, it stands for a note '
        'that is closed here; add your text without it',
        error: true,
      );
    }
    // A new section would take the place of one whose closed names the chat
    // never saw: they would be gone from the page.
    if (online != null && mode == 'replace_section') {
      try {
        final (:path, source: _) = await notes.single(id);
        if (online.namesClosed(await LocalVaultStorage(root).readText(path))) {
          return reply(
            'Unable to edit note: this page names a note that is closed '
            'here, so its sections can not be replaced; use mode append',
            error: true,
          );
        }
      } catch (error) {
        return reply('Unable to edit note: $error', error: true);
      }
    }
    try {
      final (:path, :title) = await editNoteText(
        root,
        id,
        text,
        writes,
        notes: notes,
        heading: heading as String?,
      );
      if (writes.propose) return reply(await writes.send(title));
      return reply(jsonEncode({'path': path, 'id': id}));
    } catch (error) {
      return reply('Unable to edit note: $error', error: true);
    }
  }
  if (name == 'rename_page') {
    final id = args['id'], title = args['title'];
    if (id is! String ||
        id.trim().isEmpty ||
        id.startsWith('--') ||
        title is! String ||
        title.trim().isEmpty ||
        title.trim() == '--later' ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(title)) {
      return reply('Invalid arguments', error: true);
    }
    if (writes.propose) {
      return reply(
        'Not renamed: in this vault agents only propose changes, and a rename '
        'can\'t wait in Incoming. Ask the user to rename the page.',
        error: true,
      );
    }
    try {
      // The command also takes a title; a tool changes only what an ID names.
      final (:path, source: _) = await notes.single(id);
      await checkAgentLog(root);
      final said = <Object>[], failed = <Object>[];
      final code = await runPageCommand(
        'rename-page',
        [root.path, path, title.trim()],
        environment: {
          'ANTHORUM_PAGE_ANSWER_MS': '60000',
          ...Platform.environment,
        },
        say: said.add,
        complain: failed.add,
      );
      final waits = code == pageStillWorking;
      if (code != 0 && !waits) {
        return reply(
          failed.isEmpty ? 'Invalid arguments' : failed.join('\n'),
          error: true,
        );
      }
      await logAgentWrite(
        LocalVaultStorage(root),
        item: id,
        action: waits ? 'asked-to-rename-page' : 'renamed-page',
        target: path,
        context: title.trim(),
      );
      if (waits) {
        return reply(
          'Asked, not finished yet: Anthorum is still working on it. Do not '
          'ask again; look at the page later.',
        );
      }
      return reply(jsonEncode({'path': said.join('\n'), 'id': id}));
    } catch (error) {
      return reply('Unable to rename page: $error', error: true);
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
      final (:path, :source) = await notes.single(id);
      await checkAgentLog(root);
      final storage = LocalVaultStorage(root);
      guardNoteWrite(path, utf8.encode(source));
      if (!noteHeaderCall.hasMatch(source) || scanNote(path, source).id != id) {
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
      VaultIndex? clock;
      final now = DateTime.now().toUtc();
      if (args.keys.any(TaskChange.names.contains)) {
        final index = await notes.index();
        final change = TaskChange.read(args, index, await readBoards(storage));
        updated = change.apply(updated, taskId, now);
        if (change.startsClock) clock = index;
      }
      await writes.note(path, source, updated);
      final others = clock == null
          ? _noneStopped
          : await _stopRunningTasks(root, clock, now, path, taskId, writes);
      if (writes.propose) {
        return reply(await writes.send(scanNote(path, source).title));
      }
      await logAgentWrite(
        storage,
        item: taskId,
        action: 'added-task',
        target: path,
      );
      return reply(
        jsonEncode({
          'path': path,
          'id': taskId,
          if (others.stopped.isNotEmpty) 'stopped': others.stopped,
          if (others.failed.isNotEmpty) 'still_running': others.failed,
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
      final index = await notes.index();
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
      if (online != null &&
          task.runningClock != null &&
          args.containsKey('status')) {
        throw const FormatException(
          'its clock is running, and the online door does not stop it',
        );
      }
      final change = TaskChange.read(
        args,
        index,
        await readBoards(storage),
        task: task,
      );
      if (change.isEmpty) {
        throw FormatException('Give one of ${TaskChange.names.join(', ')}');
      }
      await checkVaultPath(root, task.notePath);
      await checkAgentLog(root);
      final source = await storage.readText(task.notePath);
      guardNoteWrite(task.notePath, utf8.encode(source));
      final now = DateTime.now().toUtc();
      final updated = change.apply(source, id, now);
      if (updated != source) {
        await writes.note(task.notePath, source, updated);
      }
      // As in the app, a loan has no clock.
      final others = change.startsClock && task.properties['loan'] != true
          ? await _stopRunningTasks(root, index, now, task.notePath, id, writes)
          : _noneStopped;
      if (writes.propose && writes.edits.isNotEmpty) {
        return reply(await writes.send(scanNote(task.notePath, source).title));
      }
      if (updated != source) {
        await logAgentWrite(
          storage,
          item: id,
          action: 'changed-task',
          target: task.notePath,
        );
      }
      return reply(
        jsonEncode({
          'path': task.notePath,
          'id': id,
          if (updated == source) 'unchanged': true,
          if (others.stopped.isNotEmpty) 'stopped': others.stopped,
          if (others.failed.isNotEmpty) 'still_running': others.failed,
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
      await checkAgentLog(root);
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
        if (!noteHeaderCall.hasMatch(dailySource) ||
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
      final slug = slugify(title);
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
      await createNote(root, path, source);
      final dailyLine =
          // A past day gets no clock time: the time of saving is not when the work happened.
          '- ${date == today ? '${two(now.hour)}:${two(now.minute)} ' : ''}#${helperNameIn(dailySource ?? '')}.ref-note(${typstString(id)})[${escapeMarkup(title)}]';
      if (dailySource != null) {
        // The day may have changed since it was checked above, and again before
        // the line is in: another agent or a sync writes it too.
        for (var again = 9; ; again--) {
          final current = await storage.readText(dailyPath);
          try {
            await writes.note(
              dailyPath,
              current,
              appendAboveAutoBlock(current, dailyLine),
            );
            break;
          } on FormatException {
            if (again == 0) rethrow;
          }
        }
      } else {
        for (final part in missing) {
          if (part != dailyPath) await Directory('${root.path}/$part').create();
        }
        // The app's own starter page, so the day reads as if Anthorum opened it.
        final created = '${emptyDailyTemplate(dailyPath)!}$dailyLine\n';
        guardNoteWrite(dailyPath, utf8.encode(created));
        await createNote(root, dailyPath, created);
      }
      await logAgentWrite(
        storage,
        item: id,
        action: 'saved-conversation',
        target: path,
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
    final link = args['link'];
    if (date is! String ||
        !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) ||
        DateTime.tryParse(date)?.toIso8601String().substring(0, 10) != date ||
        (link != null && (link is! String || link.isEmpty)) ||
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
              FileSystemEntityType.file ||
          online != null && !online.sees(path)) {
        throw const FileSystemException('Daily note not found');
      }
      await checkAgentLog(root);
      final storage = LocalVaultStorage(root);
      final source = await storage.readText(path);
      guardNoteWrite(path, utf8.encode(source));
      final note = scanNote(path, source);
      if (!noteHeaderCall.hasMatch(source) ||
          note.kind != 'daily' ||
          note.id != date ||
          dailyDayOf(note) != date) {
        throw const FormatException('Target is not the requested daily note');
      }
      var line = '#text(${typstString(text)})';
      if (link is String) {
        final target = await notes.single(link);
        final title = scanNote(target.path, target.source).title;
        line +=
            ' #${helperNameIn(source)}.ref-note(${typstString(link)})[${escapeMarkup(title)}]';
      }
      final updated = appendAboveAutoBlock(source, line);
      await writes.note(path, source, updated);
      if (writes.propose) return reply(await writes.send(note.title));
      await logAgentWrite(
        storage,
        item: date,
        action: 'added-to-today',
        target: path,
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
    return reply(
      jsonEncode({
        ...learnReportJson(
          await learnReport(reader, weeks: weeks as int?),
          await namesMovedByAnswers(reader),
        ),
        'checks': await learnCheckWeeks(reader, weeks: weeks),
      }),
    );
  }
  if (name == 'corrections') {
    try {
      return reply(await correctionsReport(reader));
    } catch (error) {
      return reply('Unable to check corrections: $error', error: true);
    }
  }
  if (name == 'health_report') {
    if (args.containsKey('refresh') && args['refresh'] is! bool) {
      return reply('Invalid arguments', error: true);
    }
    final key = online == null ? root.path : 'online:${root.path}';
    try {
      if (_reports[key] case final kept? when offset > 0) {
        return _textPage(kept, offset, 'Report');
      }
      final refresh = args['refresh'] == true;
      if (refresh) {
        for (final (path, expected) in [
          ('_system', FileSystemEntityType.directory),
          (healDir, FileSystemEntityType.directory),
          ('$healDir/typst-cursor.json', FileSystemEntityType.file),
          ('$healDir/${healHost()}.jsonl', FileSystemEntityType.file),
        ]) {
          final type = await FileSystemEntity.type(
            '${root.path}/$path',
            followLinks: false,
          );
          if (type != FileSystemEntityType.notFound && type != expected) {
            throw const FileSystemException('Unsafe repair folder');
          }
        }
      }
      final report = await healReport(
        root,
        checkPages: refresh,
        budget: const Duration(minutes: 1),
        view: online?.storage,
      );
      final text = _reports[key] =
          '${const JsonEncoder.withIndent('  ').convert(report)}\n';
      return _textPage(text, offset, 'Report');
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
      final index = await notes.index();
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
              await readBoards(ReadOnlyVaultStorage(reader)),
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
    if (name == 'get_note') {
      final note = await notes.single(value);
      final source = online == null
          ? note.source
          : await reader.readText(note.path);
      session?.read(value, source);
      return _textPage(source, offset, 'Note');
    }
    final matches = <NoteRef>[], someWords = <NoteRef>[];
    final unreadable = <String>[];
    final query = value.trim();
    final quoted =
        query.length > 2 && query.startsWith('"') && query.endsWith('"');
    if (!quoted) {
      final found = await notes.search(query);
      matches.addAll(found.pages);
      someWords.addAll(found.someWords);
      unreadable.addAll(found.unreadable);
    }
    // Signs and parts of words are not in the word index, only in the files.
    if (matches.isEmpty) {
      unreadable.clear();
      final wanted = (quoted ? query.substring(1, query.length - 1) : value)
          .toLowerCase();
      await for (final (:path, :source)
          in online?.pages() ?? readNoteFiles(root, unreadable: unreadable)) {
        if (source.toLowerCase().contains(wanted)) {
          matches.add(scanNote(path, source));
        }
      }
      matches.sort((a, b) => a.path.compareTo(b.path));
    }
    final whole = {for (final match in matches) match.path};
    final leftOut = unreadableNotesLine(unreadable);
    final page = _listPage(
      [
        for (final match in matches)
          {'id': match.id, 'title': match.title, 'path': match.path},
        for (final match in someWords)
          if (!whole.contains(match.path))
            {
              'id': match.id,
              'title': match.title,
              'path': match.path,
              'some_words': true,
            },
      ],
      offset,
      limit,
    );
    if (leftOut != null) {
      (page['content'] as List).add({'type': 'text', 'text': leftOut});
    }
    return page;
  } on FormatException catch (error) {
    return reply(error.message, error: true);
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
  'rename_page',
  'daily_append',
  'save_conversation',
};

/// The tools that change nothing. A new tool counts as writing until it is
/// named here.
const _readTools = {
  'incoming_list',
  'learn_report',
  'corrections',
  'health_report',
  'backlinks',
  'list_tasks',
  'search',
  'repo_map',
  'short_commands',
  'get_note',
  'recall',
  'explore',
};

/// [_tools] as the online door lists them: ChatGPT takes a tool without the
/// hint for one that writes.
final _onlineTools = [
  for (final tool in _tools)
    {
      ...tool,
      if (_readTools.contains(tool['name']))
        'annotations': {'readOnlyHint': true},
    },
];

/// Claude Code and Codex (`codex-mcp-client`), by the name they give.
bool _isCodingClient(String? client) {
  final name = _clientLabel(client).toLowerCase();
  return name == 'claude-code' || name.startsWith('codex');
}

/// The client names itself: one short line, never trusted further.
String _clientLabel(String? client) => switch (client
    ?.replaceAll(RegExp(r'\s+'), ' ')
    .trim()) {
  final String c when c.isNotEmpty => c.length > 60 ? c.substring(0, 60) : c,
  _ => 'unknown',
};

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

const _noneStopped = (stopped: <String>[], failed: <String>[]);

/// Stops every other task whose clock runs, as the app does when the task
/// [id] of the note at [path] starts, and returns their ids. Called after
/// that note is written, which also stopped the tasks in it: when the write
/// fails, no clock has changed. A task that can't be stopped is in `failed`:
/// the new clock is saved by then, so it is no reason to fail the call.
Future<({List<String> stopped, List<String> failed})> _stopRunningTasks(
  Directory root,
  VaultIndex index,
  DateTime now,
  String path,
  String id,
  NoteWrites writes,
) async {
  final storage = LocalVaultStorage(root);
  final stopped = _runningIn(index, path, id), failed = <String>[];
  for (final task in index.tasks) {
    if (task.notePath == path ||
        task.runningClock == null ||
        task.properties['loan'] == true) {
      continue;
    }
    try {
      await checkVaultPath(root, task.notePath);
      final source = await storage.readText(task.notePath);
      await writes.note(
        task.notePath,
        source,
        applyTaskStatus(source, task.id, 'todo', now),
      );
    } catch (error) {
      if (writes.propose) rethrow;
      stderr.writeln('anthorum: could not stop ${task.id}: $error');
      failed.add(task.id);
      continue;
    }
    if (!writes.propose) {
      await logAgentWrite(
        storage,
        item: task.id,
        action: 'changed-task',
        target: task.notePath,
      );
    }
    stopped.add(task.id);
  }
  return (stopped: stopped, failed: failed);
}

typedef _Reply = Map<String, Object> Function(String text, {bool error});

/// Saved repo maps by lower-case `owner/name`, for the repositories in
/// [repos] (all maps when null).
Future<Map<String, RepoMap>> _loadRepoMaps(
  Directory root, [
  Set<String>? repos,
]) => loadRepoMaps(LocalVaultStorage(root), repos);

Future<Object> _recall(
  Directory root,
  Map args,
  _Reply reply,
  NoteLookup notes,
  VaultStorage reader, {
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
    final facts = await readFactRecords(reader);
    final decisions = await readFactDecisions(reader);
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
    final ids = {...(await notes.ids()).values};
    final words = text
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    final hits = [
      for (final hit in await notes.containing(words))
        if (!hit.path.startsWith('notes/records/$factKind/')) hit,
    ];
    final unreadable = notes.unreadable;
    // An exported copy (`facts export`) holds no notes, so it can't say that
    // a cited one is gone.
    final factIds = {for (final f in facts) f.id};
    final onlyFacts = ids.every(factIds.contains);
    final passages = onlyFacts
        ? null
        : await readPassageShas(reader, citedNotes(accepted));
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
    if (unreadableNotesLine(unreadable) case final line?) add(line);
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
