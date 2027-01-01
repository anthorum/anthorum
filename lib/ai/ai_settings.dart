import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart' show readSettingsMap;
import 'package:anthorum_core/storage.dart';

import 'package:anthorum_ui/settings_path.dart';
import 'server_reach.dart';

class AiConnection {
  const AiConnection({
    this.id = '',
    this.kind = 'openai-compatible',
    this.label = '',
    this.url = '',
    bool cloud = false,
  }) : markedCloud = cloud;

  final String id;
  final String kind;
  final String label;
  final String url;

  /// Set by hand or by a preset; [cloud] is what counts.
  final bool markedCloud;

  /// Text sent here leaves the device's own networks: marked so, or the
  /// address is public, whatever the file says.
  bool get cloud => markedCloud || isPublicServer(url);

  AiConnection copyWith({
    String? id,
    String? kind,
    String? label,
    String? url,
    bool? cloud,
  }) => AiConnection(
    id: id ?? this.id,
    kind: kind ?? this.kind,
    label: label ?? this.label,
    url: url ?? this.url,
    cloud: cloud ?? markedCloud,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind,
    'label': label,
    'url': url,
    if (cloud) 'cloud': true,
  };

  factory AiConnection.fromJson(Object? json) {
    if (json is! Map) return const AiConnection();
    return AiConnection(
      id: json['id'] is String ? json['id'] as String : '',
      kind: json['kind'] is String
          ? json['kind'] as String
          : 'openai-compatible',
      label: json['label'] is String ? json['label'] as String : '',
      url: json['url'] is String ? json['url'] as String : '',
      cloud: json['cloud'] == true,
    );
  }
}

String? validateConnectionUrl(String value) {
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      !['http', 'https'].contains(uri.scheme) ||
      uri.host.isEmpty) {
    return 'Enter an http or https URL with a server host';
  }
  if (uri.scheme == 'http' && isPublicServer(value)) {
    return 'A server on the internet needs an https address';
  }
  return null;
}

String normalizeConnectionUrl(String value) {
  final trimmed = value.trim();
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return trimmed;
  return (uri.path.isEmpty || uri.path == '/')
      ? uri.replace(path: '/v1').toString()
      : trimmed.replaceFirst(RegExp(r'/+$'), '');
}

const _unset = Object();

class AiTask {
  const AiTask({this.quality = 'best', this.model, this.connection});

  final String quality;
  final String? model;
  final String? connection;

  AiTask copyWith({
    String? quality,
    Object? model = _unset,
    Object? connection = _unset,
  }) => AiTask(
    quality: quality ?? this.quality,
    model: identical(model, _unset) ? this.model : model as String?,
    connection: identical(connection, _unset)
        ? this.connection
        : connection as String?,
  );

  Map<String, Object?> toJson() => {
    'quality': quality,
    if (model != null) 'model': model,
    if (connection != null) 'connection': connection,
  };

  factory AiTask.fromJson(Object? json) {
    if (json is! Map) return const AiTask();
    final quality = json['quality'];
    return AiTask(
      quality: quality == 'fast' || quality == 'balanced' || quality == 'best'
          ? quality as String
          : 'best',
      model: json['model'] is String ? json['model'] as String : null,
      connection: json['connection'] is String
          ? json['connection'] as String
          : null,
    );
  }
}

class AiServerTask {
  const AiServerTask({
    this.connection,
    this.model,
    this.mode,
    this.time,
    this.host,
  });

  final String? connection;
  final String? model;

  /// Wanted run mode ('off' | 'watch' | 'schedule' | 'both') and daily time
  /// ('HH:MM'). Any device may set them; the Mac running the worker applies
  /// them. Null: never set (older vaults), the Mac keeps what it has.
  final String? mode;
  final String? time;

  /// Screenshots only: the device (its `aiDeviceName`) that pulls and
  /// processes uploads. Null: the Mac does, as before.
  final String? host;

  AiServerTask copyWith({
    Object? connection = _unset,
    Object? model = _unset,
    Object? mode = _unset,
    Object? time = _unset,
    Object? host = _unset,
  }) => AiServerTask(
    connection: identical(connection, _unset)
        ? this.connection
        : connection as String?,
    model: identical(model, _unset) ? this.model : model as String?,
    mode: identical(mode, _unset) ? this.mode : mode as String?,
    time: identical(time, _unset) ? this.time : time as String?,
    host: identical(host, _unset) ? this.host : host as String?,
  );

  Map<String, Object?> toJson() => {
    if (connection != null) 'connection': connection,
    if (model != null) 'model': model,
    if (mode != null) 'mode': mode,
    if (time != null) 'time': time,
    if (host != null) 'host': host,
  };

  factory AiServerTask.fromJson(Object? json) {
    if (json is! Map) return const AiServerTask();
    String? text(String key) =>
        json[key] is String ? json[key] as String : null;
    return AiServerTask(
      connection: text('connection'),
      model: text('model'),
      mode: text('mode'),
      time: text('time'),
      host: text('host'),
    );
  }
}

class SlmBinding {
  const SlmBinding({
    required this.connection,
    this.model,
    this.kept,
    this.checked,
  });

  final String connection;
  final String? model;
  final bool? kept;
  final String? checked;

  Map<String, Object?> toJson() => {
    'connection': connection,
    'model': ?model,
    'kept': ?kept,
    'checked': ?checked,
  };

  static SlmBinding? fromJson(Object? json) {
    if (json is! Map) return null;
    final connection = json['connection'];
    if (connection is! String || connection.trim().isEmpty) return null;
    return SlmBinding(
      connection: connection,
      // One odd value costs that value, not every server in the file.
      model: switch (json['model']) {
        final String model => model,
        _ => null,
      },
      kept: switch (json['kept']) {
        final bool kept => kept,
        _ => null,
      },
      checked: switch (json['checked']) {
        final String checked => checked,
        _ => null,
      },
    );
  }
}

String whisperModelFor(AiTask t) =>
    t.model ??
    switch (t.quality) {
      'fast' => 'small',
      'balanced' => 'large-v3-turbo',
      _ => 'large-v3',
    };

String translateModelFor(AiTask t) =>
    t.model ??
    (t.quality == 'fast' ? 'ollama/ornith-1.5:9b' : 'ollama/ornith-1.5:35b');

enum AiPreset { light, best }

/// Tasks whose `priority` list of connection ids the app edits.
const aiPriorityTasks = ['translate', 'enrich', 'phrases'];

class AiSettings {
  const AiSettings({
    this.connections = const [],
    this.transcribe = const AiTask(),
    this.translate = const AiTask(),
    this.articles = const AiServerTask(),
    this.screenshots = const AiServerTask(),
    this.enrich = const AiServerTask(),
    this.enrichFallback,
    this.priority = const {},
    this.slm = const {},
    this.slmRemoved = const {},
  });

  final List<AiConnection> connections;

  /// Connection order per task in [aiPriorityTasks]. A key with an empty list
  /// clears the list in the file on write; an absent key leaves the file as is.
  final Map<String, List<String>> priority;

  /// Small-model binding per entity class (`tasks.enrich.slm` in the file).
  final Map<String, SlmBinding> slm;

  /// Classes whose binding is deleted from the file on write; a class neither
  /// in [slm] nor here keeps whatever the file has.
  final Set<String> slmRemoved;
  final AiTask transcribe;
  final AiTask translate;
  final AiServerTask articles;
  final AiServerTask screenshots;

  /// Day-log enrichment: finds people, places and topics for linking
  /// (tool/enrich_worker.py). Mode 'schedule' runs at [AiServerTask.time],
  /// default 03:00.
  final AiServerTask enrich;

  /// Connection id tried when [enrich]'s server fails
  /// (`tasks.enrich.fallback_connection`); its model is auto-picked.
  final String? enrichFallback;

  /// Connection ids for [task] (`translate`, `enrich` or `phrases`) in the order
  /// the worker asks them; empty when none is set or the task is unknown.
  List<String> priorityFor(String task) => priority[task] ?? const [];

  AiSettings withSlm(String kind, SlmBinding binding) => copyWith(
    slm: {...slm, kind: binding},
    slmRemoved: slmRemoved.difference({kind}),
  );

  AiSettings withoutSlm(String kind) =>
      copyWith(slm: {...slm}..remove(kind), slmRemoved: {...slmRemoved, kind});

  /// A copy with [order] as the priority of [task] (duplicates dropped, first
  /// kept). An empty list clears it: the key is removed from `ai.json` on write.
  /// A task never given here keeps whatever list the file has.
  AiSettings withPriority(String task, List<String> order) => copyWith(
    priority: {
      ...priority,
      if (aiPriorityTasks.contains(task)) task: order.toSet().toList(),
    },
  );

  /// The connection a task uses when none is chosen: never a cloud one, so
  /// text leaves the device only when the user picks a cloud server.
  AiConnection? get defaultConnection =>
      connections.where((connection) => !connection.cloud).firstOrNull;

  AiPreset? get preset {
    if (transcribe.model != null || translate.model != null) return null;
    if (transcribe.quality == 'fast' && translate.quality == 'fast') {
      return AiPreset.light;
    }
    if (transcribe.quality == 'best' && translate.quality == 'best') {
      return AiPreset.best;
    }
    return null;
  }

  AiSettings withPreset(AiPreset p) {
    final quality = p == AiPreset.light ? 'fast' : 'best';
    return copyWith(
      transcribe: transcribe.copyWith(quality: quality, model: null),
      translate: translate.copyWith(quality: quality, model: null),
    );
  }

  AiSettings copyWith({
    List<AiConnection>? connections,
    AiTask? transcribe,
    AiTask? translate,
    AiServerTask? articles,
    AiServerTask? screenshots,
    AiServerTask? enrich,
    Object? enrichFallback = _unset,
    Map<String, List<String>>? priority,
    Map<String, SlmBinding>? slm,
    Set<String>? slmRemoved,
  }) => AiSettings(
    priority: priority ?? this.priority,
    slm: slm ?? this.slm,
    slmRemoved: slmRemoved ?? this.slmRemoved,
    connections: connections ?? this.connections,
    transcribe: transcribe ?? this.transcribe,
    translate: translate ?? this.translate,
    articles: articles ?? this.articles,
    screenshots: screenshots ?? this.screenshots,
    enrich: enrich ?? this.enrich,
    enrichFallback: identical(enrichFallback, _unset)
        ? this.enrichFallback
        : enrichFallback as String?,
  );

  AiSettings upsertConnection(AiConnection connection) => copyWith(
    connections: connections.any((c) => c.id == connection.id)
        ? [for (final c in connections) c.id == connection.id ? connection : c]
        : [...connections, connection],
  );

  // Removing a server clears its binding, never the run mode or time.
  static AiServerTask _detach(AiServerTask t, String id) =>
      t.connection == id ? t.copyWith(connection: null, model: null) : t;

  AiSettings removeConnection(String id) => copyWith(
    connections: connections.where((c) => c.id != id).toList(),
    transcribe: transcribe.connection == id
        ? transcribe.copyWith(connection: null, model: null)
        : transcribe,
    translate: translate.connection == id
        ? translate.copyWith(connection: null, model: null)
        : translate,
    articles: _detach(articles, id),
    screenshots: _detach(screenshots, id),
    enrich: _detach(enrich, id),
    enrichFallback: enrichFallback == id ? null : enrichFallback,
    priority: {
      for (final e in priority.entries)
        e.key: [
          for (final c in e.value)
            if (c != id) c,
        ],
    },
    slm: {
      for (final e in slm.entries)
        if (e.value.connection != id) e.key: e.value,
    },
    slmRemoved: {
      ...slmRemoved,
      for (final e in slm.entries)
        if (e.value.connection == id) e.key,
    },
  );

  /// What changed here since [was], made on [now]: another device's servers
  /// and choices that arrived meanwhile stay.
  AiSettings changedOn(AiSettings now, {required AiSettings was}) {
    bool same(Object? a, Object? b) => jsonEncode(a) == jsonEncode(b);
    Map<String, T> merge<T>(
      Map<String, T> was,
      Map<String, T> mine,
      Map<String, T> now,
      Object? Function(T) json,
    ) => {
      for (final key in {...now.keys, ...mine.keys})
        if (!was.containsKey(key) && mine.containsKey(key) ||
            mine.containsKey(key) &&
                !same(json(was[key] as T), json(mine[key] as T)))
          key: mine[key] as T
        else if (now.containsKey(key) &&
            (mine.containsKey(key) || !was.containsKey(key)))
          key: now[key] as T,
    };
    Map<String, Object?> fields(
      Map<String, Object?> was,
      Map<String, Object?> mine,
      Map<String, Object?> now,
    ) => merge<Object?>(was, mine, now, (value) => value);

    final kept = {for (final c in connections) c.id};
    var out = now;
    for (final c in was.connections) {
      if (!kept.contains(c.id)) out = out.removeConnection(c.id);
    }
    for (final c in connections) {
      final old = was.connections.where((o) => o.id == c.id).firstOrNull;
      if (same(old?.toJson(), c.toJson())) continue;
      final theirs = now.connections.where((o) => o.id == c.id).firstOrNull;
      // Field by field: a name given there stays beside an address given here.
      out = out.upsertConnection(
        old == null || theirs == null
            ? c
            : AiConnection.fromJson(
                fields(old.toJson(), c.toJson(), theirs.toJson()),
              ),
      );
    }
    AiTask task(AiTask was, AiTask mine, AiTask now) =>
        AiTask.fromJson(fields(was.toJson(), mine.toJson(), now.toJson()));
    AiServerTask server(
      AiServerTask was,
      AiServerTask mine,
      AiServerTask now,
    ) => AiServerTask.fromJson(
      fields(was.toJson(), mine.toJson(), now.toJson()),
    );
    return out.copyWith(
      transcribe: task(was.transcribe, transcribe, out.transcribe),
      translate: task(was.translate, translate, out.translate),
      articles: server(was.articles, articles, out.articles),
      screenshots: server(was.screenshots, screenshots, out.screenshots),
      enrich: server(was.enrich, enrich, out.enrich),
      enrichFallback: enrichFallback == was.enrichFallback
          ? out.enrichFallback
          : enrichFallback,
      priority: merge(was.priority, priority, out.priority, (order) => order),
      slm: merge(was.slm, slm, out.slm, (binding) => binding.toJson()),
      slmRemoved: {...out.slmRemoved, ...slmRemoved},
    );
  }

  Map<String, Object?> toJson() => {
    'schema': 1,
    'connections': [for (final connection in connections) connection.toJson()],
    'tasks': {
      'transcribe': transcribe.toJson(),
      'translate': {...translate.toJson(), ..._priorityJson('translate')},
      'articles': articles.toJson(),
      'screenshots': screenshots.toJson(),
      'enrich': {
        ...enrich.toJson(),
        'fallback_connection': ?enrichFallback,
        ..._priorityJson('enrich'),
        if (slm.isNotEmpty)
          'slm': {for (final e in slm.entries) e.key: e.value.toJson()},
      },
      if (priorityFor('phrases').isNotEmpty)
        'phrases': _priorityJson('phrases'),
    },
  };

  Map<String, Object?> _priorityJson(String task) => {
    if (priorityFor(task).isNotEmpty) 'priority': priorityFor(task),
  };

  factory AiSettings.fromJson(Object? json) {
    if (json is! Map) return const AiSettings();
    final connections = json['connections'];
    final tasks = json['tasks'];
    return AiSettings(
      connections: connections is List
          ? [
              for (final item in connections)
                if (AiConnection.fromJson(item) case final connection
                    when connection.id.trim().isNotEmpty &&
                        connection.url.trim().isNotEmpty)
                  connection,
            ]
          : const [],
      transcribe: AiTask.fromJson(tasks is Map ? tasks['transcribe'] : null),
      translate: AiTask.fromJson(tasks is Map ? tasks['translate'] : null),
      articles: AiServerTask.fromJson(tasks is Map ? tasks['articles'] : null),
      screenshots: AiServerTask.fromJson(
        tasks is Map ? tasks['screenshots'] : null,
      ),
      enrich: AiServerTask.fromJson(tasks is Map ? tasks['enrich'] : null),
      enrichFallback: switch (tasks is Map ? tasks['enrich'] : null) {
        {'fallback_connection': final String id} => id,
        _ => null,
      },
      slm: {
        if (tasks is Map && tasks['enrich'] is Map)
          if ((tasks['enrich'] as Map)['slm'] case final Map byKind)
            for (final e in byKind.entries)
              if (e.key is String)
                e.key as String: ?SlmBinding.fromJson(e.value),
      },
      priority: {
        for (final task in aiPriorityTasks)
          if (tasks is Map &&
              tasks[task] is Map &&
              tasks[task]['priority'] is List)
            task: [
              for (final c in tasks[task]['priority'] as List)
                if (c is String) c,
            ],
      },
    );
  }
}

const aiSettingsPath = '_system/settings/ai.json';

String aiDeviceName() {
  if (Platform.isAndroid) return 'Android phone';
  if (Platform.isIOS) return 'iPhone';
  return Platform.localHostname;
}

/// An absent file means defaults. A file that can't be read or used throws,
/// because defaults in its place would overwrite every server on the next
/// save.
Future<AiSettings> readAiSettings(VaultStorage storage) async {
  final path = await settingsPathFor(storage, aiSettingsPath);
  return AiSettings.fromJson(await readSettingsMap(storage, path, now: true));
}

/// Everything in the AI settings file, to cut a setup pack from. Throws when it
/// can't be read.
Future<Map<String, Object?>> readAiSettingsToShare(VaultStorage storage) async {
  final path = await settingsPathFor(storage, aiSettingsPath);
  return await readSettingsMap(storage, path) ?? {};
}

Future<({String device, String? name, DateTime at})?> readAiSettingsWriter(
  VaultStorage storage,
) async {
  try {
    final path = await settingsPathFor(storage, aiSettingsPath);
    final data = await readSettingsMap(storage, path, now: true);
    if (data == null || data['_written_by'] is! Map) return null;
    final writer = data['_written_by'] as Map;
    final device = writer['device'];
    final at = writer['at'];
    if (device is! String || at is! String) return null;
    final date = DateTime.tryParse(at);
    if (date == null) return null;
    final name = writer['name'];
    return (device: device, name: name is String ? name : null, at: date);
  } catch (_) {
    return null;
  }
}

/// Replaces known settings so other top-level keys and tasks survive.
Future<void> writeAiSettings(
  VaultStorage storage,
  AiSettings settings, {
  String? device,
  String? deviceName,
}) async {
  return inSettingsTurn(storage, aiSettingsPath, (path) async {
    final all = await readSettingsMap(storage, path) ?? {};
    final tasks = all['tasks'];
    // What this version does not know, or does not mention, stays in the file.
    Map<String, Object?> mergeTask(String name, AiTask task) => {
      if (tasks is Map)
        if (tasks[name] case final Map existing)
          for (final MapEntry(:key, :value) in existing.entries)
            if (!const {'quality', 'model', 'connection'}.contains(key))
              '$key': value,
      ...task.toJson(),
    };
    Map<String, Object?> mergeServerTask(String name, AiServerTask task) {
      final existing = tasks is Map ? tasks[name] : null;
      return {
        if (existing is Map) ...existing.cast<String, Object?>(),
        'connection': task.connection,
        'model': task.model,
        // A device that never saw a mode must not delete another device's;
        // only an explicit choice (non-null) writes mode and time.
        'mode': task.mode ?? (existing is Map ? existing['mode'] : null),
        'time': task.time ?? (existing is Map ? existing['time'] : null),
        'host': task.host ?? (existing is Map ? existing['host'] : null),
      }..removeWhere(
        (key, value) =>
            const {
              'connection',
              'model',
              'mode',
              'time',
              'host',
            }.contains(key) &&
            value == null,
      );
    }

    final servers = all['connections'];
    all.addAll(settings.toJson());
    // The workers read more of a server than this app knows, such as `model`.
    all['connections'] = [
      for (final connection in settings.connections)
        {
          if (servers is List)
            for (final old in servers)
              if (old is Map && old['id'] == connection.id)
                for (final MapEntry(:key, :value) in old.entries)
                  if (!const {
                    'id',
                    'kind',
                    'label',
                    'url',
                    'cloud',
                  }.contains(key))
                    '$key': value,
          ...connection.toJson(),
        },
    ];
    all['tasks'] = {
      if (tasks is Map) ...tasks.cast<String, Object?>(),
      'transcribe': mergeTask('transcribe', settings.transcribe),
      'translate': mergeTask('translate', settings.translate),
      'articles': mergeServerTask('articles', settings.articles),
      'screenshots': mergeServerTask('screenshots', settings.screenshots),
      'enrich':
          {
            ...mergeServerTask('enrich', settings.enrich),
            'fallback_connection': settings.enrichFallback,
          }..removeWhere(
            (key, value) => key == 'fallback_connection' && value == null,
          ),
    };
    final merged = all['tasks'] as Map<String, Object?>;
    for (final task in aiPriorityTasks) {
      final order = settings.priority[task];
      if (order == null) continue;
      final entry = <String, Object?>{
        if (merged[task] is Map)
          ...(merged[task] as Map).cast<String, Object?>(),
      };
      if (order.isEmpty) {
        entry.remove('priority');
      } else {
        entry['priority'] = order;
      }
      if (entry.isNotEmpty || merged.containsKey(task)) merged[task] = entry;
    }
    // Classes in the file that the settings do not mention keep their entry.
    final enrichEntry = merged['enrich'] as Map<String, Object?>;
    final slm = <String, Object?>{
      if (enrichEntry['slm'] case final Map existing)
        ...existing.cast<String, Object?>(),
    };
    slm.removeWhere((kind, _) => settings.slmRemoved.contains(kind));
    for (final e in settings.slm.entries) {
      final old = slm[e.key];
      slm[e.key] = {
        if (old is Map) ...old.cast<String, Object?>(),
        ...e.value.toJson(),
      };
    }
    if (slm.isEmpty) {
      enrichEntry.remove('slm');
    } else {
      enrichEntry['slm'] = slm;
    }
    all['_written_by'] = {
      'device': device ?? 'unknown',
      'name': ?deviceName,
      'at': DateTime.now().toUtc().toIso8601String(),
    };
    await storage.createDirectory('_system/settings');
    await storage.writeText(path, jsonEncode(all));
  });
}

class WorkerStatus {
  const WorkerStatus({
    this.host = '',
    this.lastSeen,
    this.whisperModels = const [],
    this.connections = const {},
  });

  final String host;
  final DateTime? lastSeen;
  final List<String> whisperModels;
  final Map<String, ({bool reachable, List<String> loaded})> connections;

  bool isOnline({
    Duration within = const Duration(minutes: 15),
    required DateTime now,
  }) {
    final seen = lastSeen;
    if (seen == null) return false;
    final age = now.difference(seen);
    return !age.isNegative && age <= within;
  }

  factory WorkerStatus.fromJson(Object? json) {
    if (json is! Map) return const WorkerStatus();
    final lastSeen = json['last_seen'];
    final whisperModels = json['whisper_models'];
    final connections = json['connections'];
    List<String> models(Map connection) {
      final available = connection['available'];
      final values = available is List ? available : connection['loaded'];
      return values is List ? values.whereType<String>().toList() : <String>[];
    }

    return WorkerStatus(
      host: json['host'] is String ? json['host'] as String : '',
      lastSeen: lastSeen is String ? DateTime.tryParse(lastSeen) : null,
      whisperModels: whisperModels is List
          ? [
              for (final model in whisperModels)
                if (model is String) model,
            ]
          : const [],
      connections: connections is Map
          ? {
              for (final entry in connections.entries)
                if (entry.key is String && entry.value is Map)
                  entry.key as String: (
                    reachable: entry.value['reachable'] == true,
                    loaded: models(entry.value),
                  ),
            }
          : const {},
    );
  }
}

Future<List<WorkerStatus>> readWorkers(VaultStorage storage) async {
  const directory = '_system/workers';
  if (!await storage.existsNow(directory)) return const [];
  final workers = <WorkerStatus>[];
  final cutoff = DateTime.now().subtract(const Duration(days: 7));
  for (final entry in await storage.listNow(path: directory)) {
    if (entry.isDirectory || !entry.path.endsWith('.json')) continue;
    try {
      final data = jsonDecode(
        utf8.decode(await storage.readBytesNow(entry.path)),
      );
      if (data is! Map) continue;
      final worker = WorkerStatus.fromJson(data);
      if (worker.lastSeen != null && worker.lastSeen!.isBefore(cutoff)) {
        continue;
      }
      workers.add(worker);
    } catch (_) {}
  }
  return workers;
}
