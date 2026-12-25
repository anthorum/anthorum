import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

import 'module_pack.dart' show ModulePack;
import 'settings_file.dart';
import 'storage.dart';

/// AI setup packs (decision 0058): a `.anthorumpack` may carry
/// `settings/ai.json`, a piece of the vault's AI settings
/// (`_system/settings/ai.json`). Installing merges it in and records each
/// value it replaced; removing the pack puts those values back where they
/// still hold what the pack set, so a hand-made change always wins.
///
/// A piece names servers by address only. Keys, tokens and passwords never
/// travel in a pack: [validateAiSettingsPiece] refuses them, and each device
/// keeps its own keys (lib/ai/api_keys.dart).
const aiSettingsPiecePath = 'settings/ai.json';

/// The vault file a piece merges into, and its device-only twin, used when
/// it exists (lib/settings_path.dart).
const aiSettingsFile = '_system/settings/ai.json';
const aiSettingsLocalFile = '_system/settings/ai.local.json';

/// Tasks a piece may set, and the fields each one takes. Everything else in
/// `ai.json` (heartbeats, `_written_by`, worker state) is the device's own.
const aiPieceTaskFields = <String, Set<String>>{
  'transcribe': {'quality', 'model', 'connection'},
  'translate': {'quality', 'model', 'connection', 'priority'},
  'articles': {'connection', 'model', 'mode', 'time'},
  'screenshots': {'connection', 'model', 'mode', 'time', 'host'},
  'enrich': {
    'connection',
    'model',
    'mode',
    'time',
    'priority',
    'fallback_connection',
    'slm',
  },
  'phrases': {'priority'},
};

const _connectionFields = {'id', 'kind', 'label', 'url', 'cloud'};

final _secretName = RegExp(
  r'(api[_-]?key|apikey|token|secret|password|passphrase|bearer|auth|cookie|credential)',
  caseSensitive: false,
);
final _secretValue = RegExp(
  r'^(sk-|sk_|hf_|ghp_|gho_|github_pat_|xox[abp]-|AKIA|Bearer\s)',
);

/// Checks a piece and returns it as a plain map. Throws [FormatException]
/// naming the first problem: an unknown task or field, a connection without
/// an id or a plain http(s) address, or anything that looks like a secret.
Map<String, Object?> validateAiSettingsPiece(Object? json) {
  if (json is! Map) {
    throw const FormatException('settings/ai.json must be an object');
  }
  _refuseSecrets(json, 'settings/ai.json');
  for (final key in json.keys) {
    if (key != 'connections' && key != 'tasks') {
      throw FormatException('settings/ai.json: unknown key $key');
    }
  }
  final ids = <String>{};
  final connections = json['connections'] ?? const [];
  if (connections is! List) {
    throw const FormatException('settings/ai.json: connections must be a list');
  }
  for (final c in connections) {
    if (c is! Map) {
      throw const FormatException(
        'settings/ai.json: a connection must be an object',
      );
    }
    for (final key in c.keys) {
      if (!_connectionFields.contains(key)) {
        throw FormatException(
          'settings/ai.json: unknown connection field $key',
        );
      }
    }
    final id = c['id'];
    if (id is! String || id.trim().isEmpty) {
      throw const FormatException(
        'settings/ai.json: each connection needs an id',
      );
    }
    if (!ids.add(id)) {
      throw FormatException('settings/ai.json: connection $id is listed twice');
    }
    final url = c['url'];
    final uri = url is String ? Uri.tryParse(url.trim()) : null;
    if (uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        uri.host.isEmpty) {
      throw FormatException(
        'settings/ai.json: connection $id needs an http(s) url',
      );
    }
    if (uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment) {
      throw FormatException(
        'settings/ai.json: connection $id url must not carry a login or query',
      );
    }
    for (final key in const ['kind', 'label']) {
      if (c[key] != null && c[key] is! String) {
        throw FormatException('settings/ai.json: connection $key must be text');
      }
    }
    if (c['cloud'] != null && c['cloud'] is! bool) {
      throw const FormatException(
        'settings/ai.json: cloud must be true or false',
      );
    }
  }
  final tasks = json['tasks'] ?? const {};
  if (tasks is! Map) {
    throw const FormatException('settings/ai.json: tasks must be an object');
  }
  for (final entry in tasks.entries) {
    final fields = aiPieceTaskFields[entry.key];
    if (fields == null) {
      throw FormatException('settings/ai.json: unknown task ${entry.key}');
    }
    final task = entry.value;
    if (task is! Map) {
      throw FormatException(
        'settings/ai.json: task ${entry.key} must be an object',
      );
    }
    for (final field in task.keys) {
      if (!fields.contains(field)) {
        throw FormatException(
          'settings/ai.json: task ${entry.key} has no field $field',
        );
      }
      final value = task[field];
      final ok = switch (field) {
        'priority' => value is List && value.every((v) => v is String),
        'slm' => value is Map && value.values.every((v) => v is Map),
        _ => value is String,
      };
      if (!ok) {
        throw FormatException(
          'settings/ai.json: ${entry.key}.$field has the wrong type',
        );
      }
    }
  }
  return jsonDecode(jsonEncode(json)) as Map<String, Object?>;
}

void _refuseSecrets(Object? value, String where) {
  if (value is Map) {
    for (final e in value.entries) {
      final key = '${e.key}';
      if (_secretName.hasMatch(key)) {
        throw FormatException(
          '$where: $key looks like a secret; packs never carry keys',
        );
      }
      _refuseSecrets(e.value, '$where.$key');
    }
  } else if (value is List) {
    for (final v in value) {
      _refuseSecrets(v, where);
    }
  } else if (value is String && _secretValue.hasMatch(value.trim())) {
    throw FormatException('$where looks like a secret; packs never carry keys');
  }
}

/// One value a piece set: where, what it set, and what was there before
/// (absent when [hadPrevious] is false).
class AiPieceChange {
  const AiPieceChange(
    this.path,
    this.value, {
    this.previous,
    this.hadPrevious = false,
  });

  /// `['connections', id]` or `['tasks', task, field]`; for `slm`,
  /// `['tasks', 'enrich', 'slm', kind]`.
  final List<String> path;
  final Object? value;
  final Object? previous;
  final bool hadPrevious;

  Map<String, Object?> toJson() => {
    'path': path,
    'value': value,
    if (hadPrevious) 'previous': previous,
  };

  static AiPieceChange? fromJson(Object? json) {
    if (json is! Map || json['path'] is! List) return null;
    return AiPieceChange(
      [for (final p in json['path'] as List) '$p'],
      json['value'],
      previous: json['previous'],
      hadPrevious: json.containsKey('previous'),
    );
  }
}

/// Merges [piece] into [settings] (the whole `ai.json`, changed in place)
/// and returns what changed. A connection is matched by id and replaced
/// whole; a task field is set; an `slm` entry is set per class.
List<AiPieceChange> applyAiSettingsPiece(
  Map<String, Object?> settings,
  Map<String, Object?> piece,
) {
  final changes = <AiPieceChange>[];
  final connections = [
    if (settings['connections'] case final List list) ...list,
  ];
  for (final c in (piece['connections'] as List?) ?? const []) {
    final value = Map<String, Object?>.from(c as Map);
    final id = value['id'] as String;
    final at = connections.indexWhere((e) => e is Map && e['id'] == id);
    final previous = at < 0 ? null : connections[at];
    if (at >= 0 && _same(previous, value)) continue;
    changes.add(
      AiPieceChange(
        ['connections', id],
        value,
        previous: previous,
        hadPrevious: at >= 0,
      ),
    );
    if (at < 0) {
      connections.add(value);
    } else {
      connections[at] = value;
    }
  }
  if (connections.isNotEmpty || settings.containsKey('connections')) {
    settings['connections'] = connections;
  }
  final tasks = Map<String, Object?>.from(
    settings['tasks'] is Map ? settings['tasks'] as Map : const {},
  );
  final pieceTasks = (piece['tasks'] as Map?) ?? const {};
  for (final entry in pieceTasks.entries) {
    final name = entry.key as String;
    final task = Map<String, Object?>.from(
      tasks[name] is Map ? tasks[name] as Map : const {},
    );
    for (final field in (entry.value as Map).entries) {
      final key = field.key as String;
      if (key == 'slm') {
        final slm = Map<String, Object?>.from(
          task['slm'] is Map ? task['slm'] as Map : const {},
        );
        for (final kind in (field.value as Map).entries) {
          final k = kind.key as String;
          if (_same(slm[k], kind.value)) continue;
          changes.add(
            AiPieceChange(
              ['tasks', name, 'slm', k],
              kind.value,
              previous: slm[k],
              hadPrevious: slm.containsKey(k),
            ),
          );
          slm[k] = kind.value;
        }
        task['slm'] = slm;
        continue;
      }
      if (_same(task[key], field.value)) continue;
      changes.add(
        AiPieceChange(
          ['tasks', name, key],
          field.value,
          previous: task[key],
          hadPrevious: task.containsKey(key),
        ),
      );
      task[key] = field.value;
    }
    tasks[name] = task;
  }
  if (tasks.isNotEmpty || settings.containsKey('tasks')) {
    settings['tasks'] = tasks;
  }
  return changes;
}

/// Undoes [changes] in [settings], newest first. A value someone changed
/// after the install stays; returns the paths left that way.
List<List<String>> revertAiSettingsPiece(
  Map<String, Object?> settings,
  List<AiPieceChange> changes,
) {
  final kept = <List<String>>[];
  for (final change in changes.reversed) {
    final path = change.path;
    if (path.first == 'connections') {
      final list = [if (settings['connections'] case final List l) ...l];
      final at = list.indexWhere((e) => e is Map && e['id'] == path[1]);
      if (at < 0 || !_same(list[at], change.value)) {
        kept.add(path);
        continue;
      }
      if (change.hadPrevious) {
        list[at] = change.previous;
      } else {
        list.removeAt(at);
      }
      settings['connections'] = list;
      continue;
    }
    // tasks/<task>/<field>[/<kind>]
    final tasks = settings['tasks'];
    if (tasks is! Map) {
      kept.add(path);
      continue;
    }
    var holder = tasks[path[1]];
    if (path.length == 4) holder = holder is Map ? holder['slm'] : null;
    final key = path.last;
    if (holder is! Map || !_same(holder[key], change.value)) {
      kept.add(path);
      continue;
    }
    if (change.hadPrevious) {
      holder[key] = change.previous;
    } else {
      holder.remove(key);
    }
  }
  return kept;
}

bool _same(Object? a, Object? b) => jsonEncode(a) == jsonEncode(b);

Future<String> _settingsFile(VaultStorage storage) async =>
    await storage.exists(aiSettingsLocalFile)
    ? aiSettingsLocalFile
    : aiSettingsFile;

Future<Map<String, Object?>> _readSettings(
  VaultStorage storage,
  String path,
) async {
  return await readSettingsMap(storage, path) ?? {'schema': 1};
}

/// Throws [UnreadableSettings] when the AI settings can't be changed, for a
/// caller that has more to write than this piece.
Future<void> checkAiSettingsReadable(VaultStorage storage) async =>
    _readSettings(storage, await _settingsFile(storage));

Future<void> _writeSettings(
  VaultStorage storage,
  String path,
  Map<String, Object?> settings,
  String packId,
) async {
  settings['_written_by'] = {
    'device': 'pack:$packId',
    'at': DateTime.now().toUtc().toIso8601String(),
  };
  await storage.createDirectory('_system/settings');
  await storage.writeText(path, jsonEncode(settings));
}

/// Where `ai.json` keeps `{id: url}` of servers that left with a pack: a
/// device may still hold a key under that id.
const _goneServers = '_gone_servers';

void _rememberGone(Map<String, Object?> settings, Object? before) {
  final left = {
    if (settings['connections'] case final List list)
      for (final server in list)
        if (server is Map) server['id'],
  };
  final gone = {
    if (settings[_goneServers] case final Map known) ...known,
    if (before is List)
      for (final server in before)
        if (server is Map && !left.contains(server['id']))
          '${server['id']}': '${server['url']}',
  };
  if (gone.isNotEmpty) settings[_goneServers] = gone;
}

/// [piece] with a new id for each server whose id is taken in [known] by
/// another address. Each device keeps its API key under the server's id, so
/// the id never moves to another address.
Map<String, Object?> _withOwnServerIds(
  Map<String, Object?> piece,
  List<Object?> known,
) {
  final urls = <String, Set<String>>{};
  for (final server in known) {
    if (server is! Map || server['id'] is! String) continue;
    urls.putIfAbsent(server['id'] as String, () => {}).add('${server['url']}');
  }
  final servers = [
    for (final server in (piece['connections'] as List?) ?? const [])
      server as Map,
  ];
  final ids = {for (final server in servers) server['id'] as String};
  final renamed = <String, String>{};
  for (final server in servers) {
    final id = server['id'] as String;
    bool free(String id) =>
        urls[id]?.every((url) => url == '${server['url']}') ?? true;
    if (free(id)) continue;
    var n = 2;
    while (!free('$id-$n') || ids.contains('$id-$n')) {
      n++;
    }
    ids.add(renamed[id] = '$id-$n');
  }
  if (renamed.isEmpty) return piece;
  Object? own(Object? id) => renamed[id] ?? id;
  Object? task(String field, Object? value) => switch ((field, value)) {
    ('connection' || 'fallback_connection', _) => own(value),
    ('priority', final List order) => [for (final id in order) own(id)],
    ('slm', final Map kinds) => {
      for (final kind in kinds.entries)
        kind.key: kind.value is Map
            ? {
                ...kind.value as Map,
                'connection': own((kind.value as Map)['connection']),
              }
            : kind.value,
    },
    _ => value,
  };
  return {
    ...piece,
    'connections': [
      for (final server in servers) {...server, 'id': own(server['id'])},
    ],
    if (piece['tasks'] case final Map tasks)
      'tasks': {
        for (final MapEntry(:key, :value) in tasks.entries)
          key: {
            for (final field in (value as Map).entries)
              field.key: task(field.key as String, field.value),
          },
      },
  };
}

/// Applies [piece] for pack [packId], first undoing [earlier] (the changes
/// an older version of the pack made). Returns the changes to record.
Future<List<AiPieceChange>> installAiSettingsPiece(
  VaultStorage storage,
  String packId,
  Map<String, Object?> piece, {
  List<AiPieceChange> earlier = const [],
}) async {
  final path = await _settingsFile(storage);
  final settings = await _readSettings(storage, path);
  final before = settings['connections'];
  revertAiSettingsPiece(settings, earlier);
  _rememberGone(settings, before);
  final changes = applyAiSettingsPiece(
    settings,
    _withOwnServerIds(piece, [
      if (before is List) ...before,
      if (settings['connections'] case final List list) ...list,
      if (settings[_goneServers] case final Map gone)
        for (final e in gone.entries) {'id': e.key, 'url': e.value},
    ]),
  );
  if (changes.isNotEmpty || earlier.isNotEmpty) {
    await _writeSettings(storage, path, settings, packId);
  }
  return changes;
}

/// Undoes what pack [packId] set. Returns the paths kept because they were
/// changed after the install.
Future<List<List<String>>> uninstallAiSettingsPiece(
  VaultStorage storage,
  String packId,
  List<AiPieceChange> changes,
) async {
  if (changes.isEmpty) return const [];
  final path = await _settingsFile(storage);
  final settings = await _readSettings(storage, path);
  final before = settings['connections'];
  final kept = revertAiSettingsPiece(settings, changes);
  _rememberGone(settings, before);
  await _writeSettings(storage, path, settings, packId);
  return kept;
}

/// A piece cut from [settings] (a whole `ai.json`): the connections in
/// [connections] (all when null) and the task fields of [tasks] (all known
/// tasks when null). Unknown or device-only keys are left out, so the
/// result always passes [validateAiSettingsPiece].
Map<String, Object?> aiSettingsPieceFrom(
  Map<String, Object?> settings, {
  Set<String>? connections,
  Set<String>? tasks,
}) {
  final out = <String, Object?>{};
  final picked = [
    for (final c in (settings['connections'] as List?) ?? const [])
      if (c is Map &&
          c['id'] is String &&
          (connections == null || connections.contains(c['id'])))
        {
          for (final key in _connectionFields)
            if (c[key] != null) key: c[key],
        },
  ];
  if (picked.isNotEmpty) out['connections'] = picked;
  final allTasks = settings['tasks'] is Map
      ? settings['tasks'] as Map
      : const {};
  final taskOut = <String, Object?>{};
  for (final name in aiPieceTaskFields.keys) {
    if (tasks != null && !tasks.contains(name)) continue;
    final task = allTasks[name];
    if (task is! Map) continue;
    final fields = <String, Object?>{
      for (final field in aiPieceTaskFields[name]!)
        if (task[field] != null) field: task[field],
    };
    if (fields['slm'] case final Map slm) {
      fields['slm'] = {
        for (final e in slm.entries)
          if (e.value is Map)
            e.key: {
              for (final f in (e.value as Map).entries)
                if (f.key == 'connection' || f.key == 'model') f.key: f.value,
            },
      };
    }
    if (fields.isNotEmpty) taskOut[name] = fields;
  }
  if (taskOut.isNotEmpty) out['tasks'] = taskOut;
  return validateAiSettingsPiece(out);
}

/// A `.anthorumpack` holding only [piece] as `settings/ai.json`; it needs the
/// AI helpers extension. [piece] is validated first.
Uint8List buildAiSettingsPack({
  required String id,
  required String name,
  required Map<String, Object?> piece,
  String version = '1.0.0',
  String? description,
  DateTime? builtAt,
}) {
  final bytes = Uint8List.fromList(
    utf8.encode(
      const JsonEncoder.withIndent(
        '  ',
      ).convert(validateAiSettingsPiece(piece)),
    ),
  );
  final manifest = {
    'schema': 1,
    'id': id,
    'name': name,
    'version': version,
    'unit': 'settings',
    'description': ?description,
    'requires': {
      'builtin': ['ai'],
    },
    'files': [
      {'path': aiSettingsPiecePath, 'sha256': sha256.convert(bytes).toString()},
    ],
  };
  final manifestBytes = utf8.encode(
    const JsonEncoder.withIndent('  ').convert(manifest),
  );
  final archive = Archive()
    ..addFile(ArchiveFile('manifest.json', manifestBytes.length, manifestBytes))
    ..addFile(ArchiveFile(aiSettingsPiecePath, bytes.length, bytes));
  return Uint8List.fromList(
    ZipEncoder().encodeBytes(
      archive,
      modified: (builtAt ?? DateTime.now()).toUtc(),
    ),
  );
}

/// A `kind: vault` `.anthorumpack` holding [files] (vault path -> bytes) as they
/// are. The same input gives the same bytes. Throws [FormatException] for
/// anything [ModulePack.parse] refuses.
Uint8List buildVaultPack({
  required String id,
  required String name,
  required String version,
  required Map<String, Uint8List> files,
  String? description,
  String? requiresApp,
}) {
  final entries = {
    for (final path in files.keys.toList()..sort()) 'vault/$path': files[path]!,
  };
  final manifest = {
    'schema': 1,
    'kind': 'vault',
    'id': id,
    'name': name,
    'version': version,
    'description': ?description,
    if (requiresApp != null) 'requires': {'app': requiresApp},
    'files': [
      for (final e in entries.entries)
        {'path': e.key, 'sha256': sha256.convert(e.value).toString()},
    ],
  };
  final all = {
    'manifest.json': Uint8List.fromList(
      utf8.encode(const JsonEncoder.withIndent('  ').convert(manifest)),
    ),
    ...entries,
  };
  ModulePack.parse(all);
  final archive = Archive();
  for (final e in all.entries) {
    archive.addFile(ArchiveFile(e.key, e.value.length, e.value));
  }
  return Uint8List.fromList(
    ZipEncoder().encodeBytes(archive, modified: DateTime.utc(1980, 1, 1)),
  );
}
