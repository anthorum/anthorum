import 'class.dart';
import 'flowchart.dart';

/// A UML state diagram (`stateDiagram-v2`, `stateDiagram`).
///
/// Node shapes: `round` (a state), `start`, `end`, `diamond` (choice),
/// `fork`, `join`, `note`. A composite state is a group with the state's id,
/// and lines to or from it keep that id. Concurrent parts are untitled groups
/// `id#1`, `id#2` inside it.
MermaidDiagram parseMermaidState(String text) {
  const name = r'(?:\[\*\]|[\p{L}\p{N}_]+(?:[-.][\p{L}\p{N}_]+)*)';
  RegExp re(String source) => RegExp(source, unicode: true);
  final transition = re(
    '^($name)'
    r'\s*-->\s*'
    '($name)'
    r'(?:\s*:\s*(.*))?$',
  );
  final declaration = re(
    r'^state\s+(?:"([^"]*)"\s+as\s+)?'
    '($name)'
    r'(?:\s*(?:<<|\[\[)\s*(choice|fork|join)\s*(?:>>|\]\]))?\s*(\{)?\s*(\})?$',
  );
  final described = re(
    '^($name)'
    r'\s*:\s*(.*)$',
  );
  final bare = re('^$name\$');
  final noteStart = re(
    r'^note\s+(left|right)\s+of\s+'
    '($name)'
    r'(?:\s*:\s*(.*))?$',
  );
  final floating = re(
    r'^note\s+"([^"]*)"\s+as\s+'
    '($name)\$',
  );

  final order = <String>[];
  final shapes = <String, String>{};
  final named = <String, String>{};
  final descriptions = <String, List<String>>{};
  final notes = <String, String>{};
  final groupOf = <String, String>{};
  final groupParent = <String, String?>{};
  // Open composite states: id, the group members go to, line, its text.
  final open = <(String, String, int, String)>[];
  final edges = <MermaidEdge>[];
  final edgeLines = <(int, String)>[];
  final noteEdges = <(String, String, bool, int, String)>[];
  var direction = 'TD';
  String? title;
  (String, String)? note; // side and state of an open note block
  final noteText = <String>[];
  var noteLine = 0;
  var noteSource = '';

  String? scope() => open.isEmpty ? null : open.last.$2;

  String state(String written, {bool source = true}) {
    var id = written;
    if (written == '[*]') {
      id = '[*]${source ? 'start' : 'end'}:${scope() ?? ''}';
      shapes[id] = source ? 'start' : 'end';
    }
    if (!order.contains(id)) order.add(id);
    final group = scope();
    // The first composite a state is written in keeps it.
    if (group != null && !groupParent.containsKey(id)) {
      groupOf.putIfAbsent(id, () => group);
    }
    return id;
  }

  void addNote(String side, String target, String text, int line, String from) {
    final id = 'note:${notes.length}';
    notes[id] = mermaidText(text);
    order.add(id);
    noteEdges.add((id, target, side == 'left', line, from));
  }

  for (final (number, original, line) in mermaidLines(
    text,
    RegExp(r'^stateDiagram(?:-v2)?$'),
  )) {
    Never refuse() => throw MermaidParseError(number, original);

    if (note != null) {
      if (line == 'end note') {
        addNote(note.$1, note.$2, noteText.join('\n'), noteLine, noteSource);
        note = null;
        noteText.clear();
      } else {
        noteText.add(original);
      }
      continue;
    }
    if (RegExp(
      r'^(?:style|classDef|class|click|linkStyle|scale)\s|^hide empty description$',
    ).hasMatch(line)) {
      continue;
    }
    final turn = RegExp(r'^direction\s+(TD|TB|LR|RL|BT)$').firstMatch(line);
    if (turn != null) {
      // The board lays composite states out in the diagram's direction.
      if (open.isEmpty) {
        direction = turn.group(1) == 'TB' ? 'TD' : turn.group(1)!;
      }
      continue;
    }
    if (line.startsWith('title ')) {
      title = mermaidText(line.substring(6), oneLine: true);
      continue;
    }
    if (line == '}') {
      if (open.isEmpty) refuse();
      open.removeLast();
      continue;
    }
    if (line == '--') {
      if (open.isEmpty) refuse();
      final (id, current, at, source) = open.removeLast();
      var part = 2;
      if (current == id) {
        // What was written so far is the first part.
        final first = '$id#1';
        for (final key in groupOf.keys.toList()) {
          if (groupOf[key] == id) groupOf[key] = first;
        }
        for (final key in groupParent.keys.toList()) {
          if (groupParent[key] == id) groupParent[key] = first;
        }
        groupParent[first] = id;
      } else {
        part = int.parse(current.substring(id.length + 1)) + 1;
      }
      groupParent['$id#$part'] = id;
      open.add((id, '$id#$part', at, source));
      continue;
    }
    final declared = declaration.firstMatch(line);
    if (declared != null && declared.group(2) != '[*]') {
      final id = state(declared.group(2)!);
      if (declared.group(1) case final label?) named[id] = mermaidText(label);
      if (declared.group(3) case final kind?) {
        shapes[id] = kind == 'choice' ? 'diamond' : kind;
      }
      if (declared.group(4) != null) {
        if (groupParent.containsKey(id)) refuse();
        groupParent[id] = scope();
        groupOf.remove(id);
        if (declared.group(5) == null) open.add((id, id, number, original));
      } else if (declared.group(5) != null) {
        refuse();
      }
      continue;
    }
    final moved = transition.firstMatch(line);
    if (moved != null) {
      final from = state(moved.group(1)!);
      final to = state(moved.group(2)!, source: false);
      edges.add(
        MermaidEdge(
          from: from,
          to: to,
          label: mermaidText(moved.group(3) ?? '', oneLine: true),
        ),
      );
      edgeLines.add((number, original));
      continue;
    }
    final noted = noteStart.firstMatch(line);
    if (noted != null && noted.group(2) != '[*]') {
      final target = state(noted.group(2)!);
      if (noted.group(3) case final body?) {
        addNote(noted.group(1)!, target, body, number, original);
      } else {
        note = (noted.group(1)!, target);
        noteLine = number;
        noteSource = original;
      }
      continue;
    }
    final loose = floating.firstMatch(line);
    if (loose != null) {
      final id = 'note:${notes.length}';
      notes[id] = mermaidText(loose.group(1)!);
      order.add(id);
      if (scope() case final group?) groupOf[id] = group;
      continue;
    }
    final detail = described.firstMatch(line);
    if (detail != null && detail.group(1) != '[*]') {
      final id = state(detail.group(1)!);
      (descriptions[id] ??= []).add(mermaidText(detail.group(2)!));
      continue;
    }
    if (bare.hasMatch(line) && line != '[*]' && line != 'end') {
      state(line);
      continue;
    }
    refuse();
  }
  if (note != null) throw MermaidParseError(noteLine, noteSource);
  if (open.isNotEmpty) {
    throw MermaidParseError(open.last.$3, open.last.$4);
  }

  String label(String id) => [
    ?named[id],
    ...?descriptions[id],
    if (named[id] == null && descriptions[id] == null) id,
  ].join('\n');

  // A composite with nothing inside is drawn as a plain state.
  bool hasStates(String group) =>
      order.any((id) => groupOf[id] == group && !groupParent.containsKey(id)) ||
      groupParent.entries.any((e) => e.value == group && hasStates(e.key));
  for (final group in groupParent.keys.toList().reversed) {
    if (hasStates(group)) continue;
    final parent = groupParent.remove(group);
    if (order.contains(group) && parent != null) groupOf[group] = parent;
  }

  bool inside(String id, String group) {
    var at = groupParent.containsKey(id) ? groupParent[id] : groupOf[id];
    while (at != null) {
      if (at == group) return true;
      at = groupParent[at];
    }
    return false;
  }

  // A line between a composite state and something inside it can't be drawn.
  void check(String from, String to, int line, String source) {
    if ((groupParent.containsKey(to) && inside(from, to)) ||
        (groupParent.containsKey(from) && inside(to, from))) {
      throw MermaidParseError(line, source);
    }
  }

  for (var i = 0; i < edges.length; i++) {
    check(edges[i].from, edges[i].to, edgeLines[i].$1, edgeLines[i].$2);
  }
  for (final (id, target, before, line, source) in noteEdges) {
    final group = groupParent.containsKey(target)
        ? groupParent[target]
        : groupOf[target];
    if (group != null) groupOf[id] = group;
    check(id, target, line, source);
    edges.add(
      MermaidEdge(
        from: before ? id : target,
        to: before ? target : id,
        head: 'none',
        style: 'dotted',
      ),
    );
  }

  return MermaidDiagram(
    kind: 'state',
    direction: direction,
    title: title,
    nodes: [
      for (final id in order)
        if (notes.containsKey(id))
          MermaidNode(id, notes[id]!, shape: 'note')
        else if (!groupParent.containsKey(id))
          MermaidNode(
            id,
            const {null, 'round'}.contains(shapes[id]) ? label(id) : '',
            shape: shapes[id] ?? 'round',
          ),
    ],
    edges: edges,
    groups: [
      // Parents before the groups nested in them.
      for (final id in _parentsFirst(groupParent))
        MermaidGroup(
          id,
          RegExp(r'#\d+$').hasMatch(id) ? '' : label(id).replaceAll('\n', ' '),
          parent: groupParent[id],
          nodes: [
            for (final node in order)
              if (groupOf[node] == id && !groupParent.containsKey(node)) node,
          ],
        ),
    ],
  );
}

List<String> _parentsFirst(Map<String, String?> parent) {
  final out = <String>[];
  void add(String? of) {
    for (final MapEntry(:key, :value) in parent.entries) {
      if (value != of) continue;
      out.add(key);
      add(key);
    }
  }

  add(null);
  return out;
}
