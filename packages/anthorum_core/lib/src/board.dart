import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'board_stroke.dart';
import 'models.dart';
import 'storage.dart';

class BoardColumns {
  const BoardColumns({
    this.field = 'status',
    this.values = const ['backlog', 'todo', 'doing', 'review', 'done'],
    this.showCancelled = false,
    this.extra = const {},
  });

  final String field;
  final List<String> values;
  final bool showCancelled;
  final Map<String, Object?> extra;

  factory BoardColumns.fromJson(Map<String, Object?> json) => BoardColumns(
    field: _text(json['field']) ?? 'status',
    values: json['values'] is List
        ? _texts(json['values'])
        : const ['todo', 'doing', 'done'],
    showCancelled: json['showCancelled'] == true,
    extra: Map.of(json)
      ..removeWhere(
        (key, _) => const {'field', 'values', 'showCancelled'}.contains(key),
      ),
  );

  Map<String, Object?> toJson() => {
    ...extra,
    'field': field,
    'values': values,
    'showCancelled': showCancelled,
  };
}

class BoardCard {
  const BoardCard({
    required this.id,
    required this.type,
    this.ref,
    this.text,
    this.x = 0,
    this.y = 0,
    this.w = 240,
    this.h = 120,
    this.color,
    this.frame,
    this.group,
    this.locked = false,
    this.extra = const {},
  });
  final String id, type;
  final String? ref, text, color, frame;

  /// Things with the same group belong together.
  final String? group;
  final bool locked;
  final num x, y, w, h;
  final Map<String, Object?> extra;

  // A value of the wrong type reads as the field's default: one damaged card
  // must not hide the whole board.
  factory BoardCard.fromJson(Map<String, Object?> json) => BoardCard(
    id: _text(json['id']) ?? '',
    type: _text(json['type']) ?? 'text',
    ref: _text(json['ref']),
    text: _text(json['text']),
    x: _number(json['x']) ?? 0,
    y: _number(json['y']) ?? 0,
    w: _number(json['w']) ?? 240,
    h: _number(json['h']) ?? 120,
    color: _text(json['color']),
    frame: _text(json['frame']),
    group: _text(json['group']),
    locked: json['locked'] == true,
    extra: _extra(json, {
      // A value of another shape stays in [extra], to be written back.
      for (final key in const ['ref', 'text', 'color', 'frame', 'group'])
        if (json[key] is String || json[key] == null) key,
      if (json['locked'] == true) 'locked',
      'id',
      'type',
      'x',
      'y',
      'w',
      'h',
    }),
  );
  Map<String, Object?> toJson() => {
    ...extra,
    'id': id,
    'type': type,
    if (ref != null) 'ref': ref,
    if (text != null) 'text': text,
    'x': x,
    'y': y,
    'w': w,
    'h': h,
    if (color != null || !extra.containsKey('color')) 'color': color,
    if (frame != null || !extra.containsKey('frame')) 'frame': frame,
    if (group != null) 'group': group,
    if (locked) 'locked': true,
  };
  BoardCard copyWith({num? x, num? y, num? w, num? h}) =>
      _with(x: x, y: y, w: w, h: h, group: group, locked: locked);
  BoardCard withGroup(String? group) => _with(group: group, locked: locked);
  BoardCard withLocked(bool locked) => _with(group: group, locked: locked);

  BoardCard _with({
    num? x,
    num? y,
    num? w,
    num? h,
    required String? group,
    required bool locked,
  }) => BoardCard(
    id: id,
    type: type,
    ref: ref,
    text: text,
    x: x ?? this.x,
    y: y ?? this.y,
    w: w ?? this.w,
    h: h ?? this.h,
    color: color,
    frame: frame,
    group: group,
    locked: locked,
    extra: extra,
  );
}

class BoardFrame {
  const BoardFrame({
    required this.id,
    required this.title,
    required this.x,
    required this.y,
    required this.w,
    required this.h,
    this.extra = const {},
  });
  final String id, title;
  final num x, y, w, h;
  final Map<String, Object?> extra;
  factory BoardFrame.fromJson(Map<String, Object?> json) => BoardFrame(
    id: _text(json['id']) ?? '',
    title: _text(json['title']) ?? '',
    x: _number(json['x']) ?? 0,
    y: _number(json['y']) ?? 0,
    w: _number(json['w']) ?? 0,
    h: _number(json['h']) ?? 0,
    extra: _extra(json, {'id', 'title', 'x', 'y', 'w', 'h'}),
  );
  Map<String, Object?> toJson() => {
    ...extra,
    'id': id,
    'title': title,
    'x': x,
    'y': y,
    'w': w,
    'h': h,
  };
  BoardFrame moveTo(num x, num y) =>
      BoardFrame(id: id, title: title, x: x, y: y, w: w, h: h, extra: extra);
}

class BoardEdge {
  const BoardEdge({
    required this.id,
    required this.from,
    required this.to,
    this.label = '',
    this.extra = const {},
  });
  final String id, from, to, label;
  final Map<String, Object?> extra;
  factory BoardEdge.fromJson(Map<String, Object?> json) => BoardEdge(
    id: _text(json['id']) ?? '',
    from: _text(json['from']) ?? '',
    to: _text(json['to']) ?? '',
    label: _text(json['label']) ?? '',
    extra: _extra(json, {'id', 'from', 'to', 'label'}),
  );
  Map<String, Object?> toJson() => {
    ...extra,
    'id': id,
    'from': from,
    'to': to,
    'label': label,
  };
}

class BoardViewport {
  const BoardViewport({
    this.x = 0,
    this.y = 0,
    this.zoom = 1,
    this.extra = const {},
  });
  final num x, y, zoom;
  final Map<String, Object?> extra;
  factory BoardViewport.fromJson(Map<String, Object?> json) => BoardViewport(
    x: _number(json['x']) ?? 0,
    y: _number(json['y']) ?? 0,
    zoom: _number(json['zoom']) ?? 1,
    extra: _extra(json, {'x', 'y', 'zoom'}),
  );
  Map<String, Object?> toJson() => {...extra, 'x': x, 'y': y, 'zoom': zoom};
}

String? _text(Object? value) => value is String ? value : null;

num? _number(Object? value) => value is num ? value : null;

/// The texts of a list; anything else in it, or no list at all, is left out.
List<String> _texts(Object? value) =>
    value is List ? value.whereType<String>().toList() : [];

/// The maps of a list, each read by [read]; the rest is left out.
List<T> _each<T>(Object? value, T Function(Map<String, Object?>) read) => [
  if (value is List)
    for (final item in value)
      if (item is Map) read(_stringKeys(item)),
];

Map<String, Object?> _extra(Map<String, Object?> json, Set<String> known) =>
    Map.of(json)..removeWhere((key, _) => known.contains(key));

class Board {
  const Board({
    required this.id,
    required this.title,
    this.layout = 'columns',
    this.scopeEntity,
    this.scopeExtra = const {},
    this.columns = const BoardColumns(),
    this.order = const {},
    this.extra = const {},
    int? schema,
    this.cards = const [],
    this.frames = const [],
    this.edges = const [],
    this.viewport = const BoardViewport(),
    this.strokes = const [],
  }) : schema = schema ?? (layout == 'free' ? 2 : 1);

  final List<BoardStroke> strokes;

  final int schema;
  final List<BoardCard> cards;
  final List<BoardFrame> frames;
  final List<BoardEdge> edges;
  final BoardViewport viewport;
  final String id;
  final String title;
  final String layout;
  final String? scopeEntity;
  final Map<String, Object?> scopeExtra;
  final BoardColumns columns;
  final Map<String, List<String>> order;
  final Map<String, Object?> extra;

  factory Board.fromJson(Map<String, Object?> json) {
    const known = {
      'schema',
      'id',
      'title',
      'layout',
      'scope',
      'columns',
      'order',
      'cards',
      'frames',
      'edges',
      'viewport',
    };
    final scope = json['scope'];
    final columns = json['columns'];
    final order = json['order'];
    final ink = json['strokes'];
    // An empty or foreign value stays in [extra], so it is written back as is.
    final hasInk = ink is List && ink.isNotEmpty && ink.every((v) => v is Map);
    return Board(
      // A stroke left with no point (all of them damaged) is not kept.
      strokes: hasInk
          ? [
              for (final v in ink)
                if (BoardStroke.fromJson(_stringKeys(v as Map))
                    case final stroke when stroke.points.isNotEmpty)
                  stroke,
            ]
          : const [],
      // An unreadable schema must not stop cards from being written back.
      schema: switch (json['schema']) {
        final int schema => schema,
        null => 1,
        _ =>
          [
                json['cards'],
                json['frames'],
                json['edges'],
              ].any((v) => v is List && v.isNotEmpty)
              ? 2
              : 1,
      },
      cards: _each(json['cards'], BoardCard.fromJson),
      frames: _each(json['frames'], BoardFrame.fromJson),
      edges: _each(json['edges'], BoardEdge.fromJson),
      viewport: json['viewport'] is Map
          ? BoardViewport.fromJson(_stringKeys(json['viewport'] as Map))
          : const BoardViewport(),
      id: _text(json['id']) ?? '',
      title: _text(json['title']) ?? '',
      layout: _text(json['layout']) ?? 'columns',
      scopeEntity: scope is Map ? _text(scope['entity']) : null,
      // An entity of another shape stays here, to be written back.
      scopeExtra: scope is Map<String, Object?>
          ? (Map.of(scope)..removeWhere(
              (key, value) =>
                  key == 'entity' && (value is String || value == null),
            ))
          : const {},
      columns: columns is Map<String, Object?>
          ? BoardColumns.fromJson(columns)
          : const BoardColumns(values: ['todo', 'doing', 'done']),
      order: order is Map<String, Object?>
          ? {for (final entry in order.entries) entry.key: _texts(entry.value)}
          : {},
      extra: {
        for (final entry in json.entries)
          if (!known.contains(entry.key) && !(hasInk && entry.key == 'strokes'))
            entry.key: entry.value,
      },
    );
  }

  Map<String, Object?> toJson() => {
    ...extra,
    'schema': schema,
    'id': id,
    'title': title,
    'layout': layout,
    if (scopeEntity != null || scopeExtra.isNotEmpty)
      'scope': {...scopeExtra, if (scopeEntity != null) 'entity': scopeEntity},
    'columns': columns.toJson(),
    'order': order,
    if (schema >= 2 || layout == 'free') ...{
      'cards': cards.map((c) => c.toJson()).toList(),
      'frames': frames.map((f) => f.toJson()).toList(),
      'edges': edges.map((e) => e.toJson()).toList(),
      'viewport': viewport.toJson(),
    },
    if (strokes.isNotEmpty) 'strokes': [for (final s in strokes) s.toJson()],
  };

  Board moveCardToColumn(String cardId, String toColumn, {int? index}) {
    final next = <String, List<String>>{
      for (final entry in order.entries)
        entry.key: entry.value.where((id) => id != cardId).toList(),
    };
    final target = next.putIfAbsent(toColumn, () => []);
    target.insert(index?.clamp(0, target.length) ?? target.length, cardId);
    return _copy(order: next);
  }

  /// The same board with other cards or strokes; everything else is kept.
  Board copyWith({
    List<BoardCard>? cards,
    List<BoardStroke>? strokes,
    int? schema,
    BoardViewport? viewport,
  }) =>
      _copy(cards: cards, strokes: strokes, schema: schema, viewport: viewport);

  Board _copy({
    List<BoardStroke>? strokes,
    List<BoardCard>? cards,
    List<BoardFrame>? frames,
    List<BoardEdge>? edges,
    Map<String, List<String>>? order,
    int? schema,
    BoardViewport? viewport,
  }) => Board(
    id: id,
    title: title,
    layout: layout,
    scopeEntity: scopeEntity,
    scopeExtra: scopeExtra,
    columns: columns,
    order: order ?? this.order,
    extra: extra,
    schema: schema ?? this.schema,
    cards: cards ?? this.cards,
    frames: frames ?? this.frames,
    edges: edges ?? this.edges,
    viewport: viewport ?? this.viewport,
    strokes: strokes ?? this.strokes,
  );

  Board addCard(BoardCard card) => _copy(cards: [...cards, card], schema: 2);
  Board moveCard(String id, num x, num y) => _copy(
    cards: [
      for (final card in cards)
        if (card.id == id)
          card.copyWith(x: (x / 8).round() * 8, y: (y / 8).round() * 8)
        else
          card,
    ],
  );
  Board resizeCard(String id, num w, num h) => _copy(
    cards: [
      for (final card in cards)
        if (card.id == id) card.copyWith(w: w, h: h) else card,
    ],
  );
  Board removeCard(String id) => _copy(
    cards: cards.where((card) => card.id != id).toList(),
    edges: edges.where((edge) => edge.from != id && edge.to != id).toList(),
  );
  Board addEdge(BoardEdge edge) =>
      edge.from == edge.to ||
          edges.any(
            (e) => e.id == edge.id || (e.from == edge.from && e.to == edge.to),
          )
      ? this
      : _copy(edges: [...edges, edge], schema: 2);
  List<BoardCard> cardsInRect(num x, num y, num w, num h) => cards
      .where(
        (c) => c.x < x + w && c.x + c.w > x && c.y < y + h && c.y + c.h > y,
      )
      .toList();
  Board moveFrame(String id, num x, num y, {Set<String>? cardIds}) {
    final matches = frames.where((f) => f.id == id);
    if (matches.isEmpty) return this;
    final frame = matches.first;
    final dx = x - frame.x, dy = y - frame.y;
    return _copy(
      frames: [
        for (final f in frames)
          if (f.id == id) f.moveTo(x, y) else f,
      ],
      cards: [
        for (final c in cards)
          if (cardIds?.contains(c.id) ??
              (c.x + c.w / 2 >= frame.x &&
                  c.x + c.w / 2 <= frame.x + frame.w &&
                  c.y + c.h / 2 >= frame.y &&
                  c.y + c.h / 2 <= frame.y + frame.h))
            c.copyWith(x: c.x + dx, y: c.y + dy)
          else
            c,
      ],
    );
  }

  List<String> orderCards(String column, Iterable<String> cardIds) {
    final given = cardIds.toList();
    final available = given.toSet();
    final seen = <String>{};
    return [
      for (final id in [...?order[column], ...given])
        if (available.contains(id) && seen.add(id)) id,
    ];
  }
}

/// [map] with its keys as text; a key that is no text is left out.
Map<String, Object?> _stringKeys(Map<Object?, Object?> map) => {
  for (final MapEntry(:key, :value) in map.entries)
    if (key is String) key: value,
};

String boardPath(String id) => 'boards/$id.board.json';

Board parseBoard(String text) {
  final decoded = jsonDecode(text);
  if (decoded is! Map<String, Object?>) {
    throw FormatException('Board must be a JSON object', text);
  }
  return Board.fromJson(decoded);
}

/// Indented JSON, but the points of a pen stroke on one line: a line for each
/// number makes a drawn board many times larger.
String encodeBoard(Board b) {
  final json = b.toJson();
  if (b.strokes.isNotEmpty) {
    // A marker holds the place of each stroke's points until the rest is laid out.
    json['strokes'] = [
      for (final (i, stroke) in b.strokes.indexed)
        {...stroke.toJson(), 'points': '\u0000$i'},
    ];
  }
  final text = const JsonEncoder.withIndent('  ').convert(json);
  return b.strokes.isEmpty
      ? text
      : text.replaceAllMapped(
          RegExp(r'"points": "\\u0000(\d+)"'),
          (m) => '"points": ${jsonEncode([
            for (final p in b.strokes[int.parse(m[1]!)].points) p.toJson(),
          ])}',
        );
}

Future<Board?> readBoard(VaultStorage storage, String id) async {
  final path = boardPath(id);
  return await storage.exists(path)
      ? parseBoard(await storage.readText(path))
      : null;
}

Future<void> writeBoard(VaultStorage storage, Board board) async {
  await storage.createDirectory('boards');
  await storage.writeText(boardPath(board.id), encodeBoard(board));
}

/// Writes an image card's file to
/// `assets/boards/<boardId>/<hash>.<ext>` (hash: the first 8 hex of
/// sha256(bytes); ext: [extension] lowercased) and returns that path. The same
/// bytes give the same path and are written once. Throws [ArgumentError] (and
/// writes nothing) when the lowercased [extension] is not `[a-z0-9]+` or
/// [boardId] is empty or contains `/`, `\\` or `..`.
Future<String> storeBoardAsset(
  VaultStorage storage,
  String boardId,
  List<int> bytes,
  String extension,
) async {
  if (boardId.isEmpty ||
      boardId.contains('/') ||
      boardId.contains('\\') ||
      boardId.contains('..')) {
    throw ArgumentError.value(boardId, 'boardId');
  }
  return storeAsset(storage, 'assets/boards/$boardId', bytes, extension);
}

/// Stores [bytes] in [directory] under their hash, as [storeBoardAsset] does.
Future<String> storeAsset(
  VaultStorage storage,
  String directory,
  List<int> bytes,
  String extension,
) async {
  final ext = extension.toLowerCase();
  if (!RegExp(r'^[a-z0-9]+$').hasMatch(ext)) {
    throw ArgumentError.value(extension, 'extension');
  }
  final path =
      '$directory/${sha256.convert(bytes).toString().substring(0, 8)}.$ext';
  if (await storage.exists(path)) return path;
  await storage.createDirectory(directory);
  await storage.writeBytes(path, bytes);
  return path;
}

/// [entityId] and everything under it.
Set<String> _withDescendants(String entityId, VaultIndex index) {
  final children = childrenByParent(index.notes);
  final ids = <String>{entityId};
  final pending = <String>[entityId];
  while (pending.isNotEmpty) {
    for (final child in children[pending.removeLast()] ?? <NoteRef>[]) {
      if (ids.add(child.id)) pending.add(child.id);
    }
  }
  return ids;
}

Map<String, Set<String>> _parentsByChild(Map<String, List<NoteRef>> children) {
  final parents = <String, Set<String>>{};
  for (final entry in children.entries) {
    for (final child in entry.value) {
      (parents[child.id] ??= {}).add(entry.key);
    }
  }
  return parents;
}

/// Adds to [ids] everything above them.
void _addAncestors(Set<String> ids, Map<String, Set<String>> parents) {
  final pending = ids.toList();
  while (pending.isNotEmpty) {
    for (final parent in parents[pending.removeLast()] ?? <String>{}) {
      if (ids.add(parent)) pending.add(parent);
    }
  }
}

/// The note each title or alias (in lower case) names; the first one wins.
Map<String, String> _idsByName(Iterable<NoteRef> notes) {
  final names = <String, String>{};
  for (final note in notes) {
    for (final name in [note.title, ...note.aliases]) {
      names.putIfAbsent(name.toLowerCase(), () => note.id);
    }
  }
  return names;
}

/// A task's project as an id: written as one, or as a title or alias.
String _projectId(String project, Set<String> ids, Map<String, String> names) =>
    ids.contains(project) ? project : names[project.toLowerCase()] ?? project;

List<TaskRef> tasksForEntity(String entityId, VaultIndex index) {
  final ids = _withDescendants(entityId, index);
  final paths = index.notes
      .where((note) => ids.contains(note.id))
      .map((note) => note.path)
      .toSet();
  final names = _idsByName(index.notes);
  final noteIds = {for (final note in index.notes) note.id};
  return index.tasks.where((task) {
    final project = task.project;
    return (project != null &&
            ids.contains(_projectId(project, noteIds, names))) ||
        paths.contains(task.notePath);
  }).toList();
}

List<IssueRef> issuesForEntity(String entityId, VaultIndex index) {
  final ids = _withDescendants(entityId, index);
  final seen = <String>{};
  return index.issues.where((issue) {
    if (!ids.contains(issue.projectId)) return false;
    return seen.add('${issue.notePath}:${issue.line}');
  }).toList();
}

Map<String, ({int tasks, int issues, int children})> boardCounts(
  VaultIndex index,
) {
  final children = childrenByParent(index.notes);
  final parents = _parentsByChild(children);
  final ids = {for (final note in index.notes) note.id};
  final names = _idsByName(index.notes);
  final paths = <String, Set<String>>{};
  for (final note in index.notes) {
    (paths[note.path] ??= {}).add(note.id);
  }
  final tasks = <String, int>{};
  final issueKeys = <String, Set<String>>{};
  void countOwners(Set<String> owners, void Function(String owner) count) {
    _addAncestors(owners, parents);
    for (final owner in owners) {
      count(owner);
    }
  }

  for (final task in index.tasks) {
    final project = task.project;
    countOwners({
      if (project != null) _projectId(project, ids, names),
      ...?paths[task.notePath],
    }, (owner) => tasks[owner] = (tasks[owner] ?? 0) + 1);
  }
  for (final issue in index.issues) {
    final key = '${issue.notePath}:${issue.line}';
    countOwners({issue.projectId}, (owner) {
      (issueKeys[owner] ??= <String>{}).add(key);
    });
  }
  return {
    for (final id in ids)
      id: (
        tasks: tasks[id] ?? 0,
        issues: issueKeys[id]?.length ?? 0,
        children: children[id]?.length ?? 0,
      ),
  };
}

Set<String> boardEntityIds(VaultIndex index) {
  final notes = index.notes;
  final ids = {for (final note in notes) note.id};
  final names = _idsByName(notes);
  final paths = <String, Set<String>>{};
  for (final note in notes) {
    (paths[note.path] ??= {}).add(note.id);
  }

  final owners = <String>{};
  for (final task in index.tasks) {
    final project = task.project;
    if (project != null) owners.add(_projectId(project, ids, names));
    owners.addAll(paths[task.notePath] ?? <String>{});
  }
  owners.addAll(index.issues.map((issue) => issue.projectId));
  _addAncestors(owners, _parentsByChild(childrenByParent(notes)));
  return owners;
}

/// Display label of a board column id.
String boardColumnLabel(String id) => switch (id) {
  'backlog' => 'Backlog',
  'todo' => 'Todo',
  'doing' => 'In progress',
  'review' => 'Review',
  'done' => 'Done',
  'cancelled' => 'Cancelled',
  _ => id.isEmpty ? id : '${id[0].toUpperCase()}${id.substring(1)}',
};
