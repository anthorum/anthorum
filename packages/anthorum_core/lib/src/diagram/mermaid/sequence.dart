import 'dart:math' as math;

import '../../board.dart';
import '../../tree_layout.dart';
import '../edge_style.dart';
import 'flowchart.dart';

/// Label text as Mermaid shows it: without its quotes, with `<br>` and `\n` as
/// line breaks and `#quot;`-style codes as their characters.
String sequenceMermaidText(String raw) {
  var text = raw.trim();
  if (text.length >= 2 && text.startsWith('"') && text.endsWith('"')) {
    text = text.substring(1, text.length - 1);
  }
  return text
      .replaceAll(RegExp(r'<br\s*/?>|\\n', caseSensitive: false), '\n')
      .replaceAllMapped(RegExp(r'#(quot|lt|gt|amp|\d{1,6});'), (m) {
        final code = m.group(1)!;
        final number = int.tryParse(code);
        if (number != null) {
          return number <= 0x10ffff ? String.fromCharCode(number) : m.group(0)!;
        }
        return const {'quot': '"', 'lt': '<', 'gt': '>', 'amp': '&'}[code]!;
      })
      .split('\n')
      .map((line) => line.trim())
      .join('\n');
}

/// A trailing `;`, but not the one that closes a `#59;` code.
final sequenceTrailingSemicolon = RegExp(r'(?<!#\w{1,8});$');

int _longest(String text) =>
    text.split('\n').fold(0, (n, line) => math.max(n, line.length));

int _rows(String text) => '\n'.allMatches(text).length + 1;

double _labelWidth(String text) => text.isEmpty ? 0 : 8.0 * _longest(text) + 16;

double _noteHeight(String text) => 18 + 18.0 * _rows(text);

class _Participant {
  _Participant(this.name, this.index) : label = name;

  final String name;
  int index;
  String label;
  String? kind;
  int? box;
  bool declared = false;
  bool created = false;
  double w = 120, h = 56;

  String get text =>
      (kind == null ? label : '«$kind» $label').replaceAll('\n', ' ');
}

sealed class _Item {}

class _Message extends _Item {
  _Message(this.from, this.to, this.text, this.head, this.tail, this.style);

  final _Participant from, to;
  final String text, head, tail, style;
  final creates = <_Participant>{};
  final destroys = <_Participant>{};
}

class _Note extends _Item {
  _Note(this.side, this.a, this.b, this.text);

  final String side; // left, right, over
  final _Participant a, b;
  final String text;
}

class _Open extends _Item {
  _Open(this.title, this.kind, this.line, this.source, [this.color]);

  final String title, kind, source;
  final int line;
  final String? color;
}

class _Else extends _Item {
  _Else(this.text);

  final String text;
}

class _Close extends _Item {}

class _Sequence {
  final participants = <String, _Participant>{};
  final boxes = <({String title, String? color})>[];
  final items = <_Item>[];
  String? title;
}

const _colorNames = {
  'transparent', 'aqua', 'black', 'blue', 'fuchsia', 'gray', 'grey', 'green', //
  'lime', 'maroon', 'navy', 'olive', 'orange', 'purple', 'red', 'silver',
  'teal', 'white', 'yellow', 'pink', 'brown', 'cyan', 'magenta', 'violet',
  'indigo', 'gold', 'beige', 'coral', 'salmon', 'khaki', 'lavender',
  'lightblue', 'lightgreen', 'lightgray', 'lightgrey', 'lightyellow',
  'lightpink', 'lightcyan', 'darkblue', 'darkgreen', 'darkred', 'darkgray',
  'darkgrey', 'skyblue', 'steelblue', 'ivory', 'azure', 'plum', 'orchid',
  'tan', 'turquoise', 'crimson', 'tomato', 'wheat', 'mintcream', 'aliceblue',
};

(String?, String) _colorAndTitle(String rest) {
  final function = RegExp(
    r'^((?:rgb|rgba|hsl|hsla)\([^)]*\)|#[0-9a-fA-F]{3,8}(?!\w|;))\s*(.*)$',
  ).firstMatch(rest);
  if (function != null) return (function.group(1), function.group(2)!);
  final space = rest.indexOf(RegExp(r'\s'));
  final first = space < 0 ? rest : rest.substring(0, space);
  if (_colorNames.contains(first.toLowerCase())) {
    return (first, space < 0 ? '' : rest.substring(space).trim());
  }
  return (null, rest);
}

final _arrowsWithHead = RegExp(r'<<-->>|<<->>|-->>|->>|-->|->');
final _otherArrows = RegExp(r'--x|-x|--\)|-\)');

_Sequence _parse(String text) {
  final out = _Sequence();
  final lines = text.split('\n');
  final blocks = <_Open>[];
  int? box;
  (int, String)? boxAt;
  var header = false;
  var description = false;
  double? number;
  var step = 1.0;
  (_Participant, int, String)? creating;
  final destroying = <_Participant, (int, String)>{};
  final destroyed = <_Participant>{};
  final active = <_Participant>{};

  for (var index = 0; index < lines.length; index++) {
    final original = lines[index].trim();
    Never fail() => throw MermaidParseError(index + 1, original);
    if (description) {
      if (original.contains('}')) description = false;
      continue;
    }
    if (original.isEmpty || original.startsWith('%%')) continue;
    final line = original.replaceFirst(sequenceTrailingSemicolon, '').trim();
    if (line.isEmpty) continue;
    if (!header) {
      if (line != 'sequenceDiagram') fail();
      header = true;
      continue;
    }
    if (RegExp(r'^accDescr\s*\{').hasMatch(line)) {
      description = !line.contains('}');
      continue;
    }
    if (RegExp(
      r'^(?:accTitle|accDescr)\s*:|^(?:style|classDef|class|click|linkStyle|links|link|properties|details)\s+(?![-<])',
    ).hasMatch(line)) {
      continue;
    }

    final space = line.indexOf(RegExp(r'\s'));
    final word = space < 0 ? line : line.substring(0, space);
    final rest = space < 0 ? '' : line.substring(space).trim();
    // `loop->>B: x` is a message from a participant called `loop`.
    final keyword = rest.startsWith('-') || rest.startsWith('<<') ? '' : word;

    _Participant participant(String name) {
      final key = name.trim();
      if (key.isEmpty) fail();
      final p = out.participants.putIfAbsent(
        key,
        () =>
            _Participant(key, out.participants.length)
              ..label = sequenceMermaidText(key),
      );
      return p;
    }

    _Participant declare(String kind, String spec) {
      final match = RegExp(
        r'^(.+?)\s*(@\{.*?\})?(?:\s+as\s+(.+))?$',
      ).firstMatch(spec);
      if (match == null) fail();
      final p = participant(match.group(1)!);
      p.declared = true;
      final settings = match.group(2);
      String? setting(String key) => settings == null
          ? null
          : RegExp(
              '["\']?$key["\']?\\s*:\\s*["\']([^"\']*)["\']',
            ).firstMatch(settings)?.group(1);
      final alias = match.group(3) ?? setting('alias');
      if (alias != null) p.label = sequenceMermaidText(alias);
      p.kind = kind == 'actor' ? 'actor' : setting('type');
      if (p.kind == 'participant') p.kind = null;
      if (box != null) p.box = box;
      return p;
    }

    switch (keyword) {
      case 'title' || 'title:':
        out.title = sequenceMermaidText(
          rest.replaceFirst(RegExp(r'^:\s*'), ''),
        ).replaceAll('\n', ' ');
        continue;
      case 'participant' || 'actor':
        declare(word, rest);
        continue;
      case 'create':
        final match = RegExp(
          r'^(?:(participant|actor)\s+)?(.+)$',
        ).firstMatch(rest);
        if (match == null || creating != null) fail();
        final before = out.participants.length;
        final p = declare(match.group(1) ?? 'participant', match.group(2)!);
        if (out.participants.length == before) fail();
        p.created = true;
        creating = (p, index + 1, original);
        continue;
      case 'destroy':
        final p = out.participants[rest];
        if (p == null || destroyed.contains(p)) fail();
        destroying[p] = (index + 1, original);
        continue;
      case 'box':
        if (box != null || blocks.isNotEmpty) fail();
        final (color, title) = _colorAndTitle(rest);
        box = out.boxes.length;
        boxAt = (index + 1, original);
        out.boxes.add((
          title: sequenceMermaidText(title).replaceAll('\n', ' '),
          color: color,
        ));
        continue;
      case 'autonumber':
        if (rest == 'off') {
          number = null;
          continue;
        }
        final parts = rest.isEmpty ? <String>[] : rest.split(RegExp(r'\s+'));
        final values = [for (final part in parts) double.tryParse(part)];
        if (values.length > 2 || values.contains(null)) fail();
        number = values.isEmpty ? 1 : values[0];
        step = values.length < 2 ? 1 : values[1]!;
        continue;
      case 'activate' || 'deactivate':
        // Accepted; no bar is drawn (it would sit across the message lines).
        if (rest.isEmpty) fail();
        final p = participant(rest);
        if (word == 'activate') {
          active.add(p);
        } else {
          active.remove(p);
        }
        continue;
      case 'loop' || 'alt' || 'opt' || 'par' || 'critical' || 'break' || 'rect':
        final label = word == 'rect'
            ? ''
            : sequenceMermaidText(rest).replaceAll('\n', ' ');
        final open = _Open(
          word == 'rect' ? '' : '$word $label'.trim(),
          word,
          index + 1,
          original,
          word == 'rect' ? rest : null,
        );
        blocks.add(open);
        out.items.add(open);
        continue;
      case 'else' || 'and' || 'option':
        final owner = const {
          'else': 'alt',
          'and': 'par',
          'option': 'critical',
        }[word];
        if (blocks.isEmpty || blocks.last.kind != owner) fail();
        final label = sequenceMermaidText(rest).replaceAll('\n', ' ');
        out.items.add(_Else(label.isEmpty ? word : label));
        continue;
      case 'end':
        if (rest.isNotEmpty) fail();
        if (blocks.isNotEmpty) {
          blocks.removeLast();
          out.items.add(_Close());
        } else if (box != null) {
          box = null;
        } else {
          fail();
        }
        continue;
    }

    final note = RegExp(
      r'^note\s+(left of|right of|over)\s+([^:]+):(.*)$',
      caseSensitive: false,
    ).firstMatch(line);
    if (note != null) {
      final side = note.group(1)!.toLowerCase().split(' ').first;
      final names = note.group(2)!.split(',');
      if (names.length > (side == 'over' ? 2 : 1)) fail();
      var a = participant(names.first);
      var b = participant(names.last);
      if (a.index > b.index) (a, b) = (b, a);
      if (destroyed.contains(a) || destroyed.contains(b)) fail();
      out.items.add(_Note(side, a, b, sequenceMermaidText(note.group(3)!)));
      continue;
    }

    final colon = line.indexOf(':');
    if (colon < 0) fail();
    final head = line.substring(0, colon);
    final match =
        _arrowsWithHead.firstMatch(head) ?? _otherArrows.firstMatch(head);
    if (match == null) fail();
    final arrow = match.group(0)!;
    var target = head.substring(match.end).trim();
    var mark = '';
    if (target.startsWith('+') || target.startsWith('-')) {
      mark = target[0];
      target = target.substring(1).trim();
    }
    // Half arrows and central connections are not drawn.
    final source = head.substring(0, match.start).trim();
    final odd = RegExp(r'^[<>()|\\/]|[<>()|\\/]$');
    if (odd.hasMatch(source) || odd.hasMatch(target)) fail();
    final from = participant(source);
    final to = participant(target);
    if (destroyed.contains(from) || destroyed.contains(to)) fail();
    if (mark == '+') active.add(to);
    if (mark == '-') active.remove(from);

    var label = sequenceMermaidText(line.substring(colon + 1));
    if (arrow.endsWith('x')) label = label.isEmpty ? '✕' : '$label ✕';
    if (number != null) {
      final n = number == number.roundToDouble()
          ? '${number.round()}'
          : '$number';
      label = label.isEmpty ? '$n.' : '$n. $label';
      number += step;
    }
    final message = _Message(
      from,
      to,
      label,
      arrow.endsWith('>>')
          ? 'arrow'
          : arrow.endsWith(')')
          ? 'open'
          : 'none',
      arrow.startsWith('<<') ? 'arrow' : 'none',
      arrow.startsWith('--') || arrow.startsWith('<<--') ? 'dashed' : 'solid',
    );
    if (creating case (final p, _, _)) {
      if (to != p || from == p) fail();
      message.creates.add(p);
      creating = null;
    }
    for (final p in [from, to]) {
      if (destroying.remove(p) != null) {
        message.destroys.add(p);
        destroyed.add(p);
      }
    }
    out.items.add(message);
  }

  if (!header) throw const MermaidParseError(1, '', 'empty');
  if (creating case (_, final line, final source)) {
    throw MermaidParseError(line, source);
  }
  if (destroying.values.firstOrNull case (final line, final source)) {
    throw MermaidParseError(line, source);
  }
  if (blocks.isNotEmpty) {
    throw MermaidParseError(blocks.last.line, blocks.last.source);
  }
  if (box != null) throw MermaidParseError(boxAt!.$1, boxAt.$2);
  return out;
}

/// A frame whose size is known once its last row is placed.
class _Block {
  _Block(this.id, this.open, this.y);

  final int id;
  final _Open open;
  final double y;
  double left = double.infinity, right = double.negativeInfinity;
  double minWidth = 0;
  final dividers = <(double, String)>[];

  void cover(double from, double to) {
    left = math.min(left, from);
    right = math.max(right, to);
  }
}

/// A UML sequence diagram (`sequenceDiagram`) as a board.
///
/// Every message, note and divider has a row of its own, and a life line is
/// interrupted where a note lies across it, so no line runs through a card.
Board mermaidSequenceBoard(
  String text, {
  String id = 'mermaid',
  String title = 'Mermaid',
}) {
  final diagram = _parse(text);
  // Members of a box sit next to each other, where the first one was.
  final order = <_Participant>[];
  for (final p in diagram.participants.values) {
    if (order.contains(p)) continue;
    order.addAll(
      p.box == null
          ? [p]
          : diagram.participants.values.where((q) => q.box == p.box),
    );
  }
  for (var i = 0; i < order.length; i++) {
    final p = order[i];
    p.index = i;
    p.w = math.max(120, 9.0 * _longest(p.text) + 24);
    p.h = 28;
  }
  for (var b = 0; b < diagram.boxes.length; b++) {
    final members = order.where((p) => p.box == b).toList();
    if (members.isEmpty) continue;
    final each = (8.0 * diagram.boxes[b].title.length + 8) / members.length;
    for (final p in members) {
      p.w = math.max(p.w, each.ceilToDouble());
    }
  }

  // Column centres: far enough apart for what is written between them.
  final needs = List.generate(order.length, (_) => <(int, double)>[]);
  void need(int a, int b, double distance) {
    if (a < 0 || b >= order.length || a == b) return;
    needs[math.max(a, b)].add((math.min(a, b), distance));
  }

  for (var i = 1; i < order.length; i++) {
    need(i - 1, i, (order[i - 1].w + order[i].w) / 2 + 40);
  }
  double loopWidth(_Message m) => math.max(
    math.max(48, _labelWidth(m.text) + 16),
    math.max(24, 9.0 * _rows(m.text) + 12) + 8,
  );
  for (final item in diagram.items) {
    switch (item) {
      case _Message m when m.from == m.to:
        need(m.from.index, m.from.index + 1, loopWidth(m) + 24);
      case _Message m:
        need(
          m.from.index,
          m.to.index,
          _labelWidth(m.text) +
              24 +
              (m.creates.contains(m.to) ? m.to.w / 2 : 0),
        );
      case _Note n:
        final w = math.max(80.0, 9.0 * _longest(n.text) + 24);
        if (n.side == 'left') {
          need(n.a.index - 1, n.a.index, w + 24);
        } else if (n.side == 'right') {
          need(n.a.index, n.a.index + 1, w + 24);
        } else if (n.a == n.b) {
          need(n.a.index - 1, n.a.index, w / 2 + 16);
          need(n.a.index, n.a.index + 1, w / 2 + 16);
        } else {
          need(n.a.index, n.b.index, w - 40);
          // The note reaches past its two life lines.
          need(n.a.index - 1, n.a.index, 40);
          need(n.b.index, n.b.index + 1, 40);
        }
      default:
    }
  }
  final x = List<double>.filled(order.length, 0);
  for (var i = 0; i < order.length; i++) {
    for (final (other, distance) in needs[i]) {
      x[i] = math.max(x[i], x[other] + distance);
    }
    x[i] = x[i].ceilToDouble();
  }

  final cards = <BoardCard>[];
  final frames = <BoardFrame?>[];
  final edges = <BoardEdge>[];
  final loops = <String, List<(double, double)>>{};
  final anchors = <_Participant, List<(String, double)>>{};
  final ended = <_Participant>{};

  String point(double px, double py, [String? frame]) {
    final pointId = 'pt${cards.length}';
    cards.add(
      BoardCard(
        id: pointId,
        type: 'point',
        x: px,
        y: py,
        w: 0,
        h: 0,
        frame: frame,
      ),
    );
    return pointId;
  }

  void head(_Participant p, double top, [String? frame]) {
    final cardId = 'p${p.index}';
    cards.add(
      BoardCard(
        id: cardId,
        type: 'record',
        text: p.text,
        x: x[p.index] - p.w / 2,
        y: top,
        w: p.w,
        h: p.h,
        frame: frame,
        extra: const {'rows': <String>[], 'sections': <int>[]},
      ),
    );
    anchors[p] = [(cardId, top + p.h)];
  }

  var headBottom = 0.0;
  for (final p in order) {
    if (p.created) continue;
    head(p, 0, p.box == null ? null : 'box${p.box}');
    headBottom = math.max(headBottom, p.h);
  }
  final boxFrames = <BoardFrame>[];
  for (var b = 0; b < diagram.boxes.length; b++) {
    final members = order.where((p) => p.box == b && !p.created).toList();
    if (members.isEmpty) continue;
    final left = x[members.first.index] - members.first.w / 2 - 12;
    final right = x[members.last.index] + members.last.w / 2 + 12;
    boxFrames.add(
      BoardFrame(
        id: 'box$b',
        title: diagram.boxes[b].title,
        x: left,
        y: -32,
        w: right - left,
        h: headBottom + 44,
        extra: {
          if (diagram.boxes[b].color != null) 'color': diagram.boxes[b].color,
        },
      ),
    );
  }

  var y = headBottom + 24;
  final open = <_Block>[];
  var messages = 0;
  for (final item in diagram.items) {
    final block = open.isEmpty ? null : open.last;
    final frame = block == null ? null : 'block${block.id}';
    switch (item) {
      case _Open o:
        open.add(_Block(frames.length, o, y));
        open.last.minWidth = 8.0 * o.title.length + 32;
        frames.add(null);
        y += 32;
      case _Else e:
        block!.dividers.add((y + 12, e.text));
        block.minWidth = math.max(block.minWidth, _labelWidth(e.text) + 32);
        y += 32;
      case _Close():
        final b = open.removeLast();
        if (b.left > b.right) {
          b.cover(x.isEmpty ? 0 : x.first, x.isEmpty ? 0 : x.first);
        }
        final left = b.left - 16;
        final right = math.max(b.right + 16, left + b.minWidth);
        frames[b.id] = BoardFrame(
          id: 'block${b.id}',
          title: b.open.title,
          x: left,
          y: b.y,
          w: right - left,
          h: y - b.y,
          extra: {if (b.open.color != null) 'color': b.open.color},
        );
        for (var i = 0; i < b.dividers.length; i++) {
          final (at, label) = b.dividers[i];
          edges.add(
            BoardEdge(
              id: 'd${b.id}.$i',
              from: point(left + 8, at, 'block${b.id}'),
              to: point(right - 8, at, 'block${b.id}'),
              label: label,
              extra: const {'head': 'none', 'style': 'dashed'},
            ),
          );
        }
        if (open.isNotEmpty) open.last.cover(left, right);
        y += 16;
      case _Note n:
        var w = math.max(80.0, 9.0 * _longest(n.text) + 24);
        final h = _noteHeight(n.text);
        final double left;
        if (n.side == 'left') {
          left = x[n.a.index] - 12 - w;
        } else if (n.side == 'right') {
          left = x[n.a.index] + 12;
        } else {
          if (n.a != n.b) w = math.max(w, x[n.b.index] - x[n.a.index] + 40);
          left = (x[n.a.index] + x[n.b.index] - w) / 2;
        }
        cards.add(
          BoardCard(
            id: 'note${cards.length}',
            type: 'note',
            text: n.text,
            x: left,
            y: y + 4,
            w: w,
            h: h,
            color: '#fff3b0',
            frame: frame,
          ),
        );
        block?.cover(left, left + w);
        y += h + 36;
      case _Message m:
        final self = m.from == m.to;
        final created = m.creates.contains(m.to);
        final half = math.max(
          math.max(9.0, 9.0 * _rows(m.text)),
          created ? m.to.h / 2 : 0.0,
        );
        final at = y + half + 4;
        final a = point(x[m.from.index], at, frame);
        anchors[m.from]!.add((a, at));
        final double drop = self ? math.max(24, 9.0 * _rows(m.text) + 12) : 0;
        final String b;
        if (created) {
          head(m.to, at - m.to.h / 2, frame);
          b = 'p${m.to.index}';
          block?.cover(x[m.to.index] - m.to.w / 2, x[m.to.index] + m.to.w / 2);
        } else {
          b = point(x[m.to.index], at + drop, frame);
          anchors[m.to]!.add((b, at + drop));
        }
        final edgeId = 'm${messages++}';
        edges.add(
          BoardEdge(
            id: edgeId,
            from: a,
            to: b,
            label: m.text,
            extra: {'head': m.head, 'tail': m.tail, 'style': m.style},
          ),
        );
        final from = x[m.from.index], to = x[m.to.index];
        if (self) {
          final width = loopWidth(m);
          loops[edgeId] = [(from + width, at), (from + width, at + drop)];
          block?.cover(from, from + width);
        } else {
          final middle = (from + to) / 2, label = _labelWidth(m.text) / 2;
          block?.cover(
            math.min(math.min(from, to), middle - label),
            math.max(math.max(from, to), middle + label),
          );
        }
        var bottom = at + math.max(half, drop);
        for (final p in m.destroys) {
          final last = at + (p == m.to ? drop : 0);
          final cross = 'end${p.index}';
          cards.add(
            BoardCard(
              id: cross,
              type: 'text',
              text: '✕',
              x: x[p.index] - 10,
              y: last + 12,
              w: 20,
              h: 20,
              frame: frame,
            ),
          );
          anchors[p]!.add((cross, last + 12));
          ended.add(p);
          block?.cover(x[p.index] - 10, x[p.index] + 10);
          bottom = math.max(bottom, last + 32);
        }
        y = bottom + 16;
    }
  }

  // Life lines, interrupted where a note or a card lies across them.
  final solid = [
    for (final card in cards)
      if (card.type == 'note' || card.type == 'record') card,
    // The words of a frame (`alt ok`) stand clear of the lines too.
    for (final f in frames.nonNulls)
      BoardCard(
        id: '',
        type: 'text',
        x: f.x,
        y: f.y + 10,
        w: 6.5 * f.title.length + 12,
        h: 4,
      ),
  ];
  for (final p in order) {
    final line = anchors[p];
    if (line == null) continue;
    if (!ended.contains(p)) line.add((point(x[p.index], y + 8), y + 8));
    var n = 0;
    void draw(String from, String to) => edges.add(
      BoardEdge(
        id: 'l${p.index}.${n++}',
        from: from,
        to: to,
        extra: const {'head': 'none', 'style': 'dashed'},
      ),
    );
    for (var i = 1; i < line.length; i++) {
      var from = line[i - 1].$1;
      final (to, end) = line[i];
      final start = line[i - 1].$2;
      final across = [
        for (final card in solid)
          if (card.id != from &&
              card.id != to &&
              card.x - 4 < x[p.index] &&
              card.x + card.w + 4 > x[p.index] &&
              card.y >= start &&
              card.y + card.h <= end)
            card,
      ]..sort((a, b) => a.y.compareTo(b.y));
      for (final card in across) {
        draw(from, point(x[p.index], card.y - 10.0));
        from = point(x[p.index], card.y + card.h + 10.0);
      }
      draw(from, to);
    }
  }

  final allFrames = [...boxFrames, ...frames.nonNulls];
  var shift = 0.0;
  for (final card in cards) {
    shift = math.max(shift, -card.x.toDouble());
  }
  for (final frame in allFrames) {
    shift = math.max(shift, -frame.x.toDouble());
  }
  final moved = [for (final card in cards) card.copyWith(x: card.x + shift)];
  final byId = {for (final card in moved) card.id: card};
  final ownTitle = diagram.title;
  return Board(
    id: id,
    title: title == 'Mermaid' && ownTitle != null ? ownTitle : title,
    layout: 'free',
    cards: moved,
    frames: [for (final f in allFrames) f.moveTo(f.x + shift, f.y)],
    edges: [
      for (final edge in edges)
        if (loops[edge.id] case final via?)
          BoardEdge(
            id: edge.id,
            from: edge.from,
            to: edge.to,
            label: edge.label,
            extra: {
              ...edge.extra,
              ...edgeVia(
                [for (final (vx, vy) in via) (vx + shift, vy)],
                _position(byId[edge.from]!),
                _position(byId[edge.to]!),
              ),
            },
          )
        else
          edge,
    ],
  );
}

TreePosition _position(BoardCard card) =>
    TreePosition(card.x.toDouble(), card.y.toDouble());
