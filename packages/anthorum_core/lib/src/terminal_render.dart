/// Renders a Anthorum note's Typst source for a terminal, the way `glow` shows
/// Markdown: a title block, styled headings, lists, code, links and tasks,
/// wrapped to the terminal width. It reads the source text only (no Typst
/// compile), so it is instant and works without the typst binary.
library;

import 'scanner.dart' show noteHeaderEnd, scanNote;

/// Turns note [source] into terminal text. [color] adds ANSI styles; without
/// it the output is plain text. [width] is the wrap column.
String renderNoteForTerminal(
  String source, {
  String path = 'note.typ',
  bool color = true,
  int width = 80,
}) {
  final s = _Style(color);
  final out = StringBuffer();
  final width0 = width < 20 ? 20 : width;

  final headerEnd = noteHeaderEnd(source);
  var body = source;
  if (headerEnd != null) {
    final note = scanNote(path, source);
    body = source.substring(headerEnd);
    out.writeln(s.title(note.title));
    final meta = [
      if (note.kind != 'note') note.kind,
      ?note.date,
      if (note.tags.isNotEmpty) note.tags.map((t) => '#$t').join(' '),
    ];
    if (meta.isNotEmpty) out.writeln(s.dim(meta.join(' · ')));
    out.writeln();
  }

  final blocks = _blocks(body);
  for (final block in blocks) {
    final text = block.render(s, width0);
    if (text == null) continue;
    out.writeln(text);
  }
  return '${out.toString().replaceAll(RegExp(r'\n{3,}'), '\n\n').trimRight()}\n';
}

// ---------------------------------------------------------------------------
// Styles

class _Style {
  _Style(this.on);
  final bool on;

  String _w(String code, String text) =>
      on && text.isNotEmpty ? '\x1B[${code}m$text\x1B[0m' : text;

  String title(String t) => _w('1;4;35', t);
  String heading(int level, String t) =>
      _w(level == 1 ? '1;35' : (level == 2 ? '1;36' : '1;34'), t);
  String bold(String t) => _w('1', t);
  String italic(String t) => _w('3', t);
  String dim(String t) => _w('2', t);
  String code(String t) => _w('33', t);
  String link(String t) => _w('4;34', t);
  String noteLink(String t) => _w('4;36', t);
  String tag(String t) => _w('35', t);
  String date(String t) => _w('33', t);
  String done(String t) => _w('32', t);
}

final _ansi = RegExp('\x1B\\[[0-9;]*m');
int _visible(String s) => s.replaceAll(_ansi, '').runes.length;

/// Wraps styled [text] to [width], prefixing the first line with [first]
/// and the rest with [rest].
String _wrap(String text, int width, {String first = '', String rest = ''}) {
  final words = text.split(RegExp(r'[ \t]+')).where((w) => w.isNotEmpty);
  final lines = <String>[];
  var line = StringBuffer(first);
  var len = _visible(first);
  var empty = true;
  for (final word in words) {
    final wl = _visible(word);
    if (!empty && len + 1 + wl > width) {
      lines.add(line.toString());
      line = StringBuffer(rest);
      len = _visible(rest);
      empty = true;
    }
    if (!empty) {
      line.write(' ');
      len++;
    }
    line.write(word);
    len += wl;
    empty = false;
  }
  lines.add(line.toString());
  return lines.join('\n');
}

// ---------------------------------------------------------------------------
// Blocks

abstract class _Block {
  String? render(_Style s, int width);
}

class _TitleBlock extends _Block {
  _TitleBlock(this.title, this.meta);
  final String title;
  final List<String> meta;
  @override
  String render(_Style s, int width) =>
      '${s.title(title)}${meta.isEmpty ? '' : '\n${s.dim(meta.join(' · '))}'}';
}

bool _hasAnthorumHeader(List<_Block> blocks) =>
    blocks.any((b) => b is _TitleBlock);

/// `"a"`, `("a", "b")` or `[a]` as plain text.
String _plainList(String raw) {
  final r = raw.trim();
  if (r.startsWith('(') && r.endsWith(')')) {
    return _splitArgs(r.substring(1, r.length - 1)).map(_value).join(', ');
  }
  return _value(r);
}

class _Blank extends _Block {
  @override
  String render(_Style s, int width) => '';
}

class _Heading extends _Block {
  _Heading(this.level, this.text);
  final int level;
  final String text;
  @override
  String render(_Style s, int width) =>
      '${s.heading(level, '${'#' * level} ${_inline(text, s, plainStyle: true)}')}\n';
}

class _Paragraph extends _Block {
  _Paragraph(this.lines);
  final List<String> lines;
  @override
  String render(_Style s, int width) =>
      _wrap(_inline(lines.join(' '), s), width);
}

class _ListItem extends _Block {
  _ListItem(this.indent, this.marker, this.text);
  final int indent;
  final String marker;
  String text;
  @override
  String render(_Style s, int width) {
    final pad = '  ' * indent;
    final bullet = '$pad  ${s.dim(marker)} ';
    return _wrap(
      _inline(text, s),
      width,
      first: bullet,
      rest: ' ' * _visible(bullet),
    );
  }
}

class _Term extends _Block {
  _Term(this.term, this.text);
  final String term;
  final String text;
  @override
  String render(_Style s, int width) =>
      '${s.bold(_inline(term, s, plainStyle: true))}\n'
      '${_wrap(_inline(text, s), width, first: '    ', rest: '    ')}';
}

class _Code extends _Block {
  _Code(this.lang, this.lines);
  final String lang;
  final List<String> lines;
  @override
  String render(_Style s, int width) {
    final b = StringBuffer();
    if (lang.isNotEmpty) b.writeln('  ${s.dim(lang)}');
    for (final l in lines) {
      b.writeln('  ${s.dim('│')} ${s.code(l)}');
    }
    return b.toString().trimRight();
  }
}

class _Call extends _Block {
  _Call(this.call);
  final _Parsed call;
  @override
  String? render(_Style s, int width) {
    if (call.name == 'table') return _table(call, s, width);
    if (!_blockCalls.contains(call.name) && call.content != null) {
      // A writer's own block: its string arguments as a heading-like line,
      // then its content rendered as markup.
      final lead = [
        for (final a in call.args)
          if (_textArg(a) case final t?) t.trim(),
      ].where((t) => t.isNotEmpty).join(' · ');
      final inner = _blocks(
        _dedent(call.content!),
      ).map((b) => b.render(s, width)).whereType<String>().join('\n');
      return [if (lead.isNotEmpty) s.bold(lead), inner].join('\n');
    }
    final text = _renderCall(call, s);
    if (text.isEmpty) return null;
    return _wrap(text, width);
  }
}

final _headingRe = RegExp(r'^(=+)\s+(.*)$');
final _listRe = RegExp(r'^(\s*)([-+])\s+(.*)$');
final _termRe = RegExp(r'^/\s+([^:]+):\s*(.*)$');
final _fenceRe = RegExp(r'^\s*(`{3,})\s*([\w-]*)');
final _skipRe = RegExp(r'^\s*#(import|show|set|let)\b');

List<_Block> _blocks(String body) {
  final blocks = <_Block>[];
  final lines = body.split('\n');
  _Paragraph? para;
  _ListItem? item;
  final counters = <int, int>{};
  void close() {
    para = null;
    item = null;
  }

  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final trimmed = line.trim();
    if (trimmed.isEmpty) {
      close();
      if (blocks.isNotEmpty && blocks.last is! _Blank) blocks.add(_Blank());
      continue;
    }
    if (trimmed.startsWith('//')) continue;

    final fence = _fenceRe.firstMatch(line);
    if (fence != null) {
      close();
      final ticks = fence.group(1)!;
      final code = <String>[];
      i++;
      while (i < lines.length && !lines[i].trim().startsWith(ticks)) {
        code.add(lines[i]);
        i++;
      }
      blocks.add(_Code(fence.group(2)!, code));
      continue;
    }

    if (_skipRe.hasMatch(line)) {
      // Skip the whole statement, also when it spans lines; a document
      // title (`#set document(title: ..)`, `#show: template.with(title: ..)`)
      // shows as the title.
      final rest = lines.sublist(i).join('\n');
      final firstLine = rest.split('\n').first;
      final open = firstLine.indexOf('(');
      final end = open < 0 ? null : _balanced(rest, open, '(', ')');
      if (end != null) {
        final args = _splitArgs(rest.substring(open + 1, end));
        final head = rest.substring(0, open);
        final isTitle =
            RegExp(r'#set\s+document$').hasMatch(head.trimRight()) ||
            (head.contains('#show') && head.trimRight().endsWith('.with'));
        if (isTitle && !_hasAnthorumHeader(blocks)) {
          final call = _Parsed('title', args, null, end + 1);
          final title = _value(call.named('title'));
          if (title.isNotEmpty) {
            final meta = [
              for (final k in ['date', 'author', 'authors'])
                if (call.named(k) != null) _plainList(call.named(k)!),
            ].where((m) => m.isNotEmpty && m != 'none').toList();
            blocks.add(_TitleBlock(title, meta));
            blocks.add(_Blank());
          }
        }
        // `#let f(x) = { .. }` / `= [ .. ]` / `.with(..)[..]`: the body too.
        var stop = end;
        while (true) {
          final tail = rest.substring(stop + 1).split('\n').first;
          final at = tail.indexOf(RegExp(r'[{\[(]'));
          if (at < 0) break;
          final o = tail[at];
          final c = o == '{' ? '}' : (o == '[' ? ']' : ')');
          final next = _balanced(rest, stop + 1 + at, o, c);
          if (next == null) break;
          stop = next;
        }
        i += '\n'.allMatches(rest.substring(0, stop)).length;
      }
      close();
      continue;
    }

    // A line that is only a call (`#tylog.task(...)`, `#image(...)`, a
    // table) is a block of its own; it may span several lines.
    if (trimmed.startsWith('#')) {
      final rest = lines.sublist(i).join('\n');
      final start = rest.indexOf('#');
      final call = _parseCall(rest, start);
      // A known block call alone on its line, or any call whose brackets
      // span several lines (a writer's own `#section[ .. ]` with blank lines
      // inside) is one block.
      final spans = call != null && rest.substring(0, call.end).contains('\n');
      if (call != null && (_blockCalls.contains(call.name) || spans)) {
        final after = rest.substring(call.end).split('\n').first.trim();
        if (after.isEmpty) {
          close();
          blocks.add(_Call(call));
          i += '\n'.allMatches(rest.substring(0, call.end)).length;
          continue;
        }
      }
    }

    final h = _headingRe.firstMatch(trimmed);
    if (h != null) {
      close();
      counters.clear();
      if (blocks.isNotEmpty && blocks.last is! _Blank) blocks.add(_Blank());
      blocks.add(_Heading(h.group(1)!.length, h.group(2)!));
      continue;
    }
    final l = _listRe.firstMatch(line);
    if (l != null) {
      close();
      final indent = l.group(1)!.replaceAll('\t', '  ').length ~/ 2;
      final numbered = l.group(2) == '+';
      final n = numbered ? (counters[indent] = (counters[indent] ?? 0) + 1) : 0;
      counters.removeWhere((k, _) => k > indent);
      final it = _ListItem(indent, numbered ? '$n.' : '•', l.group(3)!);
      blocks.add(it);
      item = it;
      continue;
    }
    final t = _termRe.firstMatch(trimmed);
    if (t != null) {
      close();
      blocks.add(_Term(t.group(1)!, t.group(2)!));
      continue;
    }
    final currentItem = item;
    if (currentItem != null && line.startsWith(RegExp(r'\s'))) {
      currentItem.text = '${currentItem.text} $trimmed';
      continue;
    }
    item = null;
    counters.clear();
    final p = para;
    if (p != null) {
      p.lines.add(trimmed);
    } else {
      final np = _Paragraph([trimmed]);
      blocks.add(np);
      para = np;
    }
  }
  while (blocks.isNotEmpty && blocks.last is _Blank) {
    blocks.removeLast();
  }
  return blocks;
}

const _blockCalls = {
  'task',
  'image',
  'figure',
  'table',
  'quote',
  'passage',
  'attachment',
  'outline',
  'bibliography',
  'pagebreak',
  'heading',
  'line',
};

// ---------------------------------------------------------------------------
// Calls: `#name(args)[body]`, with an optional `tylog.` prefix.

class _Parsed {
  _Parsed(this.name, this.args, this.content, this.end);
  final String name;
  final List<String> args; // top-level arguments, raw
  final String? content; // trailing [content], without brackets
  final int end;

  String? positional(int n) {
    var k = 0;
    for (final a in args) {
      if (_named.hasMatch(a)) continue;
      if (k++ == n) return a;
    }
    return null;
  }

  String? named(String key) {
    for (final a in args) {
      final m = _named.firstMatch(a);
      if (m != null && m.group(1) == key) return a.substring(m.end).trim();
    }
    return null;
  }
}

final _named = RegExp(r'^\s*([a-z][\w-]*)\s*:');
final _callName = RegExp(r'#((?:(?:tylog|anthorum)\.)?[a-z][\w-]*)');

/// Parses a call starting at the `#` at [start], or returns null when the
/// text there is not a call with balanced brackets.
_Parsed? _parseCall(String text, int start) {
  final m = _callName.matchAsPrefix(text, start);
  if (m == null) return null;
  final name = m.group(1)!.replaceFirst(RegExp(r'^(?:tylog|anthorum)\.'), '');
  var i = m.end;
  var args = <String>[];
  if (i < text.length && text[i] == '(') {
    final close = _balanced(text, i, '(', ')');
    if (close == null) return null;
    args = _splitArgs(text.substring(i + 1, close));
    i = close + 1;
  }
  String? content;
  if (i < text.length && text[i] == '[') {
    final close = _balanced(text, i, '[', ']');
    if (close == null) return null;
    content = text.substring(i + 1, close);
    i = close + 1;
  }
  if (i == m.end) {
    // A bare `#name` is a variable, not a call.
    return _Parsed(name, const [], null, i);
  }
  return _Parsed(name, args, content, i);
}

/// Index of the bracket closing the one at [open]. In code (`(`) strings
/// are skipped and nested `[content]` is matched by brackets only; inside
/// content only `[`/`]` count, so prose like "a (b" doesn't break it.
int? _balanced(String text, int open, String o, String c) {
  var depth = 0;
  var inString = false;
  final code = o != '[';
  for (var i = open; i < text.length; i++) {
    final ch = text[i];
    if (inString) {
      if (ch == r'\') {
        i++;
      } else if (ch == '"') {
        inString = false;
      }
      continue;
    }
    if (!code && ch == r'\') {
      i++;
      continue;
    }
    if (code && ch == '"') {
      inString = true;
    } else if (code && ch == '[') {
      final inner = _balanced(text, i, '[', ']');
      if (inner == null) return null;
      i = inner;
    } else if (ch == o) {
      depth++;
    } else if (ch == c) {
      depth--;
      if (depth == 0) return i;
    }
  }
  return null;
}

List<String> _splitArgs(String inner) {
  final args = <String>[];
  var depth = 0;
  var inString = false;
  var start = 0;
  for (var i = 0; i < inner.length; i++) {
    final ch = inner[i];
    if (inString) {
      if (ch == r'\') {
        i++;
      } else if (ch == '"') {
        inString = false;
      }
      continue;
    }
    switch (ch) {
      case '"':
        inString = true;
      case '(' || '[' || '{':
        depth++;
      case ')' || ']' || '}':
        depth--;
      case ',' when depth == 0:
        args.add(inner.substring(start, i).trim());
        start = i + 1;
    }
  }
  final last = inner.substring(start).trim();
  if (last.isNotEmpty) args.add(last);
  return args;
}

/// The text of a Typst string literal, or of `[content]`, or the raw value.
String _value(String? raw) {
  if (raw == null) return '';
  final r = raw.trim();
  if (r.length >= 2 && r.startsWith('"') && r.endsWith('"')) {
    return r
        .substring(1, r.length - 1)
        .replaceAllMapped(RegExp(r'\\(.)'), (m) => m.group(1)!);
  }
  if (r.length >= 2 && r.startsWith('[') && r.endsWith(']')) {
    return r.substring(1, r.length - 1);
  }
  return r;
}

String _renderCall(_Parsed c, _Style s) {
  String body(String fallback) =>
      c.content != null ? _inline(c.content!, s) : fallback;
  switch (c.name) {
    case 'ref-note':
      final target = _value(c.positional(0));
      final heading = _value(c.named('heading'));
      final label = c.content != null && c.content!.trim().isNotEmpty
          ? _inline(c.content!, s, plainStyle: true)
          : (heading.isEmpty ? target : '$target › $heading');
      return s.noteLink(label);
    case 'tag':
      return s.tag('#${_value(c.positional(0))}');
    case 'date-ref':
      return s.date(body(_value(c.positional(0))));
    case 'link':
      final url = _value(c.positional(0));
      if (c.content == null) return s.link(url);
      return '${s.link(_inline(c.content!, s, plainStyle: true))} ${s.dim('($url)')}';
    case 'attachment':
      final p = _value(c.positional(0));
      return '${s.dim('📎')} ${s.link(c.content != null ? _inline(c.content!, s, plainStyle: true) : p)}';
    case 'image':
      return s.dim('[image: ${_value(c.positional(0))}]');
    case 'figure':
      final cap = c.named('caption');
      final inner = c.positional(0);
      final img = inner == null ? null : _parseCall(inner, 0);
      final what = img != null ? _renderCall(img, s) : s.dim('[figure]');
      return cap == null ? what : '$what ${s.italic(_inline(_value(cap), s))}';
    case 'task':
      final status = _value(c.named('status'));
      final text = _value(c.named('text'));
      final shown = text.isNotEmpty ? text : (c.content ?? '');
      final done = status == 'done';
      final box = done
          ? s.done('[x]')
          : (status == 'cancelled' ? s.dim('[-]') : '[ ]');
      final extra = [
        if (_value(c.named('scheduled')).isNotEmpty)
          'scheduled ${_value(c.named('scheduled'))}',
        // `deadline` is the old name of the field.
        for (final due in [
          _value(c.named('due')),
          _value(c.named('deadline')),
        ].where((due) => due.isNotEmpty).take(1))
          'due $due',
      ];
      final line = _inline(shown, s);
      return '$box ${done ? s.dim(line) : line}'
          '${extra.isEmpty ? '' : ' ${s.dim(extra.join(', '))}'}';
    case 'quote' || 'passage-quote':
      final text = c.content ?? _value(c.positional(0));
      return '${s.dim('│')} ${s.italic(_inline(text, s))}';
    case 'passage':
      final q = _value(c.named('quote'));
      final comment = c.named('comment');
      return '${s.dim('│')} ${s.italic(_inline(q, s))}'
          '${comment == null || comment == 'none' ? '' : '\n${_inline(_value(comment), s)}'}';
    case 'strong':
      return s.bold(body(''));
    case 'emph':
      return s.italic(body(''));
    case 'highlight':
      return s.code(body(''));
    case 'raw':
      return s.code(_value(c.positional(0)));
    case 'linebreak':
      return '\n';
    case 'heading':
      final level =
          (int.tryParse(c.named('level') ?? c.named('depth') ?? '') ?? 1).clamp(
            1,
            6,
          );
      final text = c.content != null
          ? _inline(c.content!, s, plainStyle: true)
          : _value(c.positional(0));
      return s.heading(level, '${'#' * level} ${text.trim()}');
    case 'pagebreak' || 'line':
      return s.dim('─' * 20);
    case 'outline' || 'bibliography' || 'metadata' || 'v' || 'h':
      return '';
    case 'text' || 'block' || 'box' || 'align' || 'underline' || 'smallcaps':
      return body('');
    default:
      // An unknown (often the writer's own) function: the text it was given,
      // strings and content, in order.
      final parts = [
        for (final a in c.args) ?_textArg(a),
        if (c.content case final content?) _inline(content, s),
      ].map((t) => t.trim()).where((t) => t.isNotEmpty).toList();
      if (parts.isNotEmpty) return parts.join(' · ');
      return s.dim('#${c.name}${c.args.isEmpty ? '' : '(…)'}');
  }
}

/// [text] without the indentation its non-blank lines share.
String _dedent(String text) {
  final lines = text.split('\n');
  final indents = lines
      .where((l) => l.trim().isNotEmpty)
      .map((l) => l.length - l.trimLeft().length);
  if (indents.isEmpty) return text;
  final cut = indents.reduce((a, b) => a < b ? a : b);
  return lines
      .map((l) => l.length >= cut ? l.substring(cut) : l.trimLeft())
      .join('\n');
}

/// A string or content argument's text (named or not), else null.
String? _textArg(String arg) {
  final m = _named.firstMatch(arg);
  final v = (m == null ? arg : arg.substring(m.end)).trim();
  if (v.startsWith('"') || v.startsWith('[')) {
    return _inline(_value(v), _Style(false), plainStyle: true);
  }
  return null;
}

/// The few `sym.*` names that show up in prose.
const _symbols = {
  'bullet': '•',
  'dot': '·',
  'dot.c': '·',
  'dot.op': '·',
  'dash.em': '—',
  'dash.en': '–',
  'arrow.r': '→',
  'arrow.l': '←',
  'arrow.r.double': '⇒',
  'times': '×',
  'copyright': '©',
  'degree': '°',
  'ellipsis': '…',
  'dots.h': '…',
  'star': '★',
  'space': ' ',
  'space.nobreak': ' ',
  'amp': '&',
  'hash': '#',
  'at': '@',
  'plus': '+',
  'minus': '−',
  'checkmark': '✓',
  'section': '§',
  'pilcrow': '¶',
};
final _symRe = RegExp(r'#sym\.([a-z][\w.]*[a-z])');

String? _table(_Parsed c, _Style s, int width) {
  final colsRaw = c.named('columns') ?? '1';
  final cols =
      int.tryParse(colsRaw) ??
      (colsRaw.startsWith('(')
          ? _splitArgs(colsRaw.substring(1, colsRaw.length - 1)).length
          : 1);
  final cells = <String>[];
  for (final a in c.args) {
    if (_named.hasMatch(a)) continue;
    var v = a.trim();
    if (v.startsWith('table.header(')) {
      final inner = _splitArgs(v.substring(13, v.length - 1));
      cells.addAll(inner.map((x) => _inline(_value(x), s, plainStyle: true)));
      continue;
    }
    cells.add(_inline(_value(v), s, plainStyle: true).replaceAll('\n', ' '));
  }
  if (cells.isEmpty || cols < 1) return null;
  final rows = <List<String>>[];
  for (var i = 0; i < cells.length; i += cols) {
    rows.add([
      for (var j = 0; j < cols; j++) i + j < cells.length ? cells[i + j] : '',
    ]);
  }
  final maxCol = ((width - 3 * cols) ~/ cols).clamp(4, 200);
  final w = [
    for (var j = 0; j < cols; j++)
      rows
          .map((r) => _visible(r[j]))
          .fold(0, (a, b) => a > b ? a : b)
          .clamp(0, maxCol),
  ];
  String cut(String v, int n) {
    final plain = v.replaceAll(_ansi, '');
    if (plain.runes.length <= n) return v + ' ' * (n - plain.runes.length);
    return '${String.fromCharCodes(plain.runes.take(n - 1))}…';
  }

  final b = StringBuffer();
  for (var r = 0; r < rows.length; r++) {
    final cellsOut = [
      for (var j = 0; j < cols; j++)
        r == 0 ? s.bold(cut(rows[r][j], w[j])) : cut(rows[r][j], w[j]),
    ];
    b.writeln(cellsOut.join(s.dim(' │ ')).replaceFirst(RegExp(r' +$'), ''));
    if (r == 0 && rows.length > 1) {
      b.writeln(s.dim(w.map((n) => '─' * n).join('─┼─')));
    }
  }
  return b.toString().trimRight();
}

// ---------------------------------------------------------------------------
// Inline markup

/// Renders inline Typst markup. [plainStyle] skips `*`/`_` styling inside
/// text that is already styled as a whole (headings, link labels).
String _inline(String text, _Style s, {bool plainStyle = false}) {
  final out = StringBuffer();
  var i = 0;
  bool boundary(int at) =>
      at < 0 ||
      at >= text.length ||
      RegExp(r'[\s\p{P}]', unicode: true).hasMatch(text[at]);
  while (i < text.length) {
    final ch = text[i];
    if (ch == r'\' && i + 1 < text.length) {
      final next = text[i + 1];
      out.write(next == ' ' || next == '\n' ? '\n' : next);
      i += 2;
      continue;
    }
    if (ch == '`') {
      final end = text.indexOf('`', i + 1);
      if (end > i) {
        out.write(s.code(text.substring(i + 1, end)));
        i = end + 1;
        continue;
      }
    }
    if (ch == '#') {
      final sym = _symRe.matchAsPrefix(text, i);
      if (sym != null) {
        out.write(_symbols[sym.group(1)] ?? s.dim(sym.group(0)!));
        i = sym.end;
        continue;
      }
      final call = _parseCall(text, i);
      if (call != null) {
        out.write(_renderCall(call, s));
        i = call.end;
        // `#name;` ends an expression explicitly.
        if (i < text.length && text[i] == ';') i++;
        continue;
      }
    }
    if ((ch == '*' || ch == '_') && boundary(i - 1)) {
      final end = text.indexOf(ch, i + 1);
      if (end > i + 1 && boundary(end + 1)) {
        final inner = _inline(
          text.substring(i + 1, end),
          s,
          plainStyle: plainStyle,
        );
        out.write(
          plainStyle ? inner : (ch == '*' ? s.bold(inner) : s.italic(inner)),
        );
        i = end + 1;
        continue;
      }
    }
    if (ch == '<') {
      final m = RegExp(r'<[\w:.-]+>').matchAsPrefix(text, i);
      if (m != null) {
        i = m.end;
        continue;
      }
    }
    out.write(ch);
    i++;
  }
  return out.toString();
}
