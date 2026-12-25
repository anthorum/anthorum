import 'flowchart.dart';
import 'text.dart';

/// A UML class diagram (`classDiagram`).
///
/// A class is a node (shape `class`) whose [MermaidDiagram.members] are its
/// fields, then its methods; [MermaidDiagram.scores] holds the number of
/// fields. A note is a node with shape `note`. The left operand of a relation
/// is the edge's `from`, so `tail` is the left end and `head` the right one.
MermaidDiagram parseMermaidClass(String text) {
  const word = r'[\p{L}\p{N}_]+(?:[-.][\p{L}\p{N}_]+)*';
  const name =
      '(?:`[^`]+`|$word)'
      r'(?:~[^\s"{}:\[\]]+~)?';
  RegExp re(String source) => RegExp(source, unicode: true);
  final relation = re(
    '^($name)'
    r'\s*(?:"([^"]*)")?\s*'
    r'(<\||\(\)|\*|<|(?<![\p{L}\p{N}_])o)?(--|\.\.)'
    r'(\|>|\(\)|\*|>|o(?![\p{L}\p{N}_]))?'
    r'\s*(?:"([^"]*)")?\s*'
    '($name)'
    r'(?:\s*:\s*(.*))?$',
  );
  final declaration = re(
    r'^class\s+'
    '($name)'
    r'(?:\s*\[\s*"([^"]*)"\s*\])?(?:\s*<<\s*([^<>]+?)\s*>>)?'
    r'\s*(?:(\{)\s*(.*?)\s*(\})?)?$',
  );
  final styled = re(
    r'^class\s+("[^"]*"|'
    '$name'
    r')\s+[\p{L}_][\p{L}\p{N}_-]*$',
  );
  final member = re(
    '^($name)'
    r'\s*:\s*(.+)$',
  );
  final annotation = re(
    r'^<<\s*([^<>]+?)\s*>>\s*'
    '($name)\$',
  );
  final inlineAnnotation = RegExp(r'^<<\s*([^<>]+?)\s*>>$');
  final namespace = re(
    r'^namespace\s+'
    '($name)'
    r'(?:\s*\[\s*"([^"]*)"\s*\])?\s*\{\s*(\})?$',
  );
  final note = re(
    r'^note(?:\s+for\s+'
    '($name)'
    r')?\s+"(.*)"$',
  );

  const ends = {
    '<|': 'inherit',
    '|>': 'inherit',
    '*': 'compose',
    'o': 'aggregate',
    '<': 'arrow',
    '>': 'arrow',
    // A board has no lollipop end; the circle of `zero-one` is the closest.
    '()': 'zero-one',
  };

  final order = <String>[];
  final labels = <String, String>{};
  final kinds = <String, String>{};
  final rows = <String, List<String>>{};
  final notes = <String, String>{};
  final groupOf = <String, String>{};
  final groups = <(String, String, String?)>[];
  final open = <(String, int, String)>[];
  final edges = <MermaidEdge>[];
  var direction = 'TD';
  String? title;
  String? body;
  var bodyLine = 0;
  var bodyText = '';

  String classId(String written) {
    var plain = written;
    var generic = '';
    final quoted = written.startsWith('`');
    final tilde = written.indexOf('~', quoted ? written.lastIndexOf('`') : 0);
    if (tilde >= 0) {
      plain = written.substring(0, tilde);
      generic = mermaidGenerics(written.substring(tilde));
    }
    if (quoted) plain = plain.substring(1, plain.length - 1);
    if (!rows.containsKey(plain)) {
      order.add(plain);
      rows[plain] = [];
      labels[plain] = plain;
    }
    if (generic.isNotEmpty && labels[plain] == plain) {
      labels[plain] = '$plain$generic';
    }
    if (open.isNotEmpty) groupOf[plain] = open.last.$1;
    return plain;
  }

  void addMember(String id, String written) {
    final found = inlineAnnotation.firstMatch(written);
    if (found != null) {
      kinds[id] = found.group(1)!;
      return;
    }
    var row = mermaidText(written, oneLine: true);
    // `$` static and `*` abstract: a mark after `)` or at the end.
    row = row.replaceFirst(RegExp(r'(?<=\))\s*[$*]+'), '');
    row = row.replaceFirst(RegExp(r'[$*]$'), '').trim();
    // A leading `~` is the package visibility, not a generic.
    final visibility = row.startsWith('~') ? '~' : '';
    row = visibility + mermaidGenerics(row.substring(visibility.length));
    if (row.isNotEmpty) rows[id]!.add(row);
  }

  String addNote(String text) {
    final id = 'note:${notes.length}';
    notes[id] = mermaidText(text);
    order.add(id);
    if (open.isNotEmpty) groupOf[id] = open.last.$1;
    return id;
  }

  for (final (number, original, line) in mermaidLines(
    text,
    RegExp(r'^classDiagram(?:-v2)?$'),
  )) {
    Never refuse() => throw MermaidParseError(number, original);

    if (body != null) {
      if (line == '}') {
        body = null;
      } else if (line.endsWith('{') || line.startsWith('class ')) {
        refuse();
      } else {
        addMember(body, line);
      }
      continue;
    }
    if (RegExp(
      r'^(?:style|classDef|cssClass|click|link|callback|linkStyle)(?:\s|$)',
    ).hasMatch(line)) {
      continue;
    }
    final turn = RegExp(r'^direction\s+(TD|TB|LR|RL|BT)$').firstMatch(line);
    if (turn != null) {
      direction = turn.group(1) == 'TB' ? 'TD' : turn.group(1)!;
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
    final space = namespace.firstMatch(line);
    if (space != null) {
      final base = space.group(1)!;
      final id = open.isEmpty ? base : '${open.last.$1}.$base';
      if (!groups.any((g) => g.$1 == id)) {
        groups.add((
          id,
          mermaidText(space.group(2) ?? base, oneLine: true),
          open.isEmpty ? null : open.last.$1,
        ));
      }
      if (space.group(3) == null) open.add((id, number, original));
      continue;
    }
    final noted = note.firstMatch(line);
    if (noted != null) {
      final target = noted.group(1) == null ? null : classId(noted.group(1)!);
      final id = addNote(noted.group(2)!);
      if (target != null) {
        if (groupOf[target] case final g?) groupOf[id] = g;
        edges.add(
          MermaidEdge(from: id, to: target, head: 'none', style: 'dotted'),
        );
      }
      continue;
    }
    final declared = declaration.firstMatch(line);
    if (declared != null) {
      final id = classId(declared.group(1)!);
      if (declared.group(2) case final label?) {
        labels[id] = mermaidText(label, oneLine: true);
      }
      if (declared.group(3) case final kind?) kinds[id] = kind;
      if (declared.group(4) != null) {
        final inside = declared.group(5)!;
        if (inside.isNotEmpty) addMember(id, inside);
        if (declared.group(6) == null) {
          body = id;
          bodyLine = number;
          bodyText = original;
        }
      }
      continue;
    }
    final css = styled.firstMatch(line);
    if (css != null) {
      final target = css.group(1)!;
      if (!target.startsWith('"')) classId(target);
      continue;
    }
    final marked = annotation.firstMatch(line);
    if (marked != null) {
      kinds[classId(marked.group(2)!)] = marked.group(1)!;
      continue;
    }
    final linked = relation.firstMatch(line);
    if (linked != null) {
      final from = classId(linked.group(1)!);
      final to = classId(linked.group(7)!);
      edges.add(
        MermaidEdge(
          from: from,
          to: to,
          // Multiplicities in reading order: `1 has 0..*`.
          label: [linked.group(2), linked.group(8), linked.group(6)]
              .map((t) => mermaidText(t ?? '', oneLine: true))
              .where((t) => t.isNotEmpty)
              .join(' '),
          tail: ends[linked.group(3)] ?? 'none',
          head: ends[linked.group(5)] ?? 'none',
          style: linked.group(4) == '..' ? 'dashed' : 'solid',
        ),
      );
      continue;
    }
    final added = member.firstMatch(line);
    if (added != null) {
      addMember(classId(added.group(1)!), added.group(2)!);
      continue;
    }
    refuse();
  }
  if (body != null) throw MermaidParseError(bodyLine, bodyText);
  if (open.isNotEmpty) {
    throw MermaidParseError(open.last.$2, open.last.$3);
  }

  bool isMethod(String row) => row.contains('(');
  return MermaidDiagram(
    kind: 'class',
    direction: direction,
    title: title,
    nodes: [
      for (final id in order)
        notes.containsKey(id)
            ? MermaidNode(id, notes[id]!, shape: 'note')
            : MermaidNode(
                id,
                kinds[id] == null ? labels[id]! : '«${kinds[id]}» ${labels[id]}',
                shape: 'class',
              ),
    ],
    edges: edges,
    members: {
      for (final MapEntry(key: id, value: all) in rows.entries)
        id: [...all.where((r) => !isMethod(r)), ...all.where(isMethod)],
    },
    scores: {
      for (final MapEntry(key: id, value: all) in rows.entries)
        id: all.where((r) => !isMethod(r)).length,
    },
    groups: [
      for (final (id, label, parent) in groups)
        MermaidGroup(
          id,
          label,
          parent: parent,
          nodes: [
            for (final node in order)
              if (groupOf[node] == id) node,
          ],
        ),
    ],
  );
}

/// The statements of a class or state diagram: line number, the trimmed line
/// (for errors), and the line without `;` and `:::cssClass`. Comments, the
/// header and accessibility texts are left out.
Iterable<(int, String, String)> mermaidLines(String text, RegExp header) sync* {
  final lines = text.split('\n');
  var first = true;
  var described = false;
  var members = false; // inside `class X {`, where all is member text
  for (var index = 0; index < lines.length; index++) {
    final original = lines[index].trim();
    if (described) {
      described = !original.contains('}');
      continue;
    }
    if (original.isEmpty || original.startsWith('%%')) continue;
    var line = original.replaceFirst(RegExp(r'(?<!#\w{1,8});$'), '');
    if (!members) line = mermaidDropClasses(line);
    line = line.trim();
    if (line.isEmpty) continue;
    if (members) {
      members = line != '}'; // only a lone brace closes the block
    } else {
      members = RegExp(r'^class\s.*\{$').hasMatch(line);
    }
    if (first) {
      first = false;
      if (header.hasMatch(line)) continue;
    }
    if (RegExp(r'^accDescr\s*\{').hasMatch(line)) {
      described = !line.contains('}');
      continue;
    }
    if (RegExp(r'^(?:accTitle|accDescr)\s*:').hasMatch(line)) continue;
    yield (index + 1, original, line);
  }
}

/// A label as drawn: no quotes, breaks and `#...;` entities resolved.
String mermaidText(String text, {bool oneLine = false}) {
  var out = text.trim();
  if (out.length >= 2 && out.startsWith('"') && out.endsWith('"')) {
    out = out.substring(1, out.length - 1).trim();
  }
  out = mermaidDecode(out, br: oneLine ? ' ' : '\n', tight: true);
  return oneLine ? out.replaceAll('\n', ' ') : out;
}

/// `List~List~int~~` as `List<List<int>>`.
String mermaidGenerics(String text) {
  final opens = RegExp(r'[\p{L}\p{N}_?]', unicode: true);
  final out = StringBuffer();
  var depth = 0;
  for (var i = 0; i < text.length; i++) {
    if (text[i] != '~') {
      out.write(text[i]);
    } else if (i + 1 < text.length && opens.hasMatch(text[i + 1])) {
      depth++;
      out.write('<');
    } else if (depth > 0) {
      depth--;
      out.write('>');
    } else {
      out.write('~');
    }
  }
  return out.toString();
}
