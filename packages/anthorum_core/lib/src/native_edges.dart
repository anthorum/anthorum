// Edges of the code that is not Dart's own: type names between Kotlin, Java and
// Swift files, and method calls over Flutter platform channels. Pure: texts in,
// records out.

import 'call_sites.dart';

const _langs = {
  'dart': 'dart',
  'kt': 'kotlin',
  'kts': 'kotlin',
  'java': 'java',
  'swift': 'swift',
  'cpp': 'cpp',
  'cc': 'cpp',
  'cxx': 'cpp',
};

String? _lang(String path) => _langs[path.substring(path.lastIndexOf('.') + 1)];

final _platform = RegExp(r'^(?:[^/]+/){0,3}?(?:android|ios|macos)/');

/// The language family and platform folder in which the file at [path] looks up
/// type names (without such a folder, its top folder); null for other files.
String? nativeScope(String path) {
  final family = switch (_lang(path)) {
    'kotlin' || 'java' => 'jvm',
    'swift' => 'swift',
    _ => null,
  };
  if (family == null) return null;
  final folder =
      _platform.firstMatch(path)?[0] ??
      path.substring(0, path.indexOf('/') + 1);
  return '$family\u0000$folder';
}

/// Whether a declaration of this repo map [kind] declares a type of its own.
bool isNativeType(String kind) =>
    kind != 'function' && kind != 'extension' && kind != 'heading';

final _typeOrBrace = RegExp(
  r'(?<![\w.:])(class|object|struct|enum|protocol|interface|record|actor|extension)'
  r'[ \t]+(?:class[ \t]+)?([A-Za-z_]\w*)|[{}]',
);
final _word = RegExp(r'(?<!\w)[A-Z]\w*');
final _importLine = RegExp(r'^\s*(?:import|package)\s');
final _topLine = RegExp(r'^[A-Za-z_@]');
final _callAfter = RegExp(r'\s*[(.]');
const _notNames = {'func', 'var', 'let', 'fun', 'val'};

/// The types [code] declares: simple name to the name with the types around it
/// (`Outer.Inner`). Types local to a function or an extension are left out.
Iterable<(String, String)> _types(String code) sync* {
  // The type each open brace belongs to; null for any other block.
  final open = <String?>[];
  String? pending;
  for (final m in _typeOrBrace.allMatches(code)) {
    if (m[0] == '{') {
      open.add(pending);
      pending = null;
    } else if (m[0] == '}') {
      if (open.isNotEmpty) open.removeLast();
    } else if (!_notNames.contains(m[2])) {
      // An extension declares no type, and what is in it is not looked up.
      if (m[1] == 'extension') continue;
      if (open.contains(null)) continue;
      pending = m[2]!;
      yield (m[2]!, [...open.cast<String>(), m[2]!].join('.'));
    }
  }
}

typedef NativeUses = ({List<CallSite> calls, List<CallSite> uses});

/// Per Kotlin, Java and Swift file of [texts], the types that other files of its
/// [nativeScope] declare and it names: `calls` when followed by `(` or `.`,
/// else `uses`, one per (declaration, name) at its first line. A nested type is
/// written `Outer.Inner`. [starts] gives, per path, the declaration that begins
/// at a line (from 1).
Map<String, NativeUses> nativeTypeUses(
  Map<String, String> texts,
  Map<String, Map<int, String>> starts,
) {
  final code = <String, String>{};
  final own = <String, Set<String>>{};
  // Scope to simple name to the qualified names it stands for.
  final declared = <String, Map<String, Set<String>>>{};
  for (final MapEntry(key: path, value: text) in texts.entries) {
    final scope = nativeScope(path);
    if (scope == null) continue;
    final masked = code[path] = maskCode(_lang(path)!, text, StringBuffer());
    for (final (name, full) in _types(masked)) {
      (own[path] ??= {}).add(name);
      ((declared[scope] ??= {})[name] ??= {}).add(full);
    }
  }
  final out = <String, NativeUses>{};
  for (final MapEntry(key: path, value: masked) in code.entries) {
    final names = declared[nativeScope(path)];
    if (names == null) continue;
    final NativeUses found = (calls: [], uses: []);
    final seen = <(String, String)>{};
    final lines = masked.split('\n');
    var from = '';
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final start = starts[path]?[i + 1];
      if (start != null) {
        from = start;
      } else if (_topLine.hasMatch(line)) {
        from = '';
      }
      if (_importLine.hasMatch(line)) continue;
      for (final m in _word.allMatches(line)) {
        final name = m[0]!;
        final all = names[name];
        if (all == null || (own[path]?.contains(name) ?? false)) continue;
        // A top-level type wins; a nested name of several types says nothing.
        final full = all.contains(name)
            ? name
            : all.length == 1
            ? all.single
            : null;
        if (full == null || !seen.add((from, full))) continue;
        (_callAfter.matchAsPrefix(line, m.end) != null
                ? found.calls
                : found.uses)
            .add((from: from, name: full, line: i + 1, path: const []));
      }
    }
    out[path] = found;
  }
  return out;
}

/// A method sent or handled over a platform channel; [channel] is null when not
/// known. [direction] is `toPlatform` (Dart to native) or `toDart`.
typedef ChannelCall = ({
  String? channel,
  String method,
  String path,
  int line,
  String direction,
});

typedef ChannelEdges = ({
  List<ChannelCall> sends,
  List<ChannelCall> handlers,
  List<ChannelCall> unsentHandlers,
  List<ChannelCall> unhandledSends,
});

/// Whether [send] can reach [handler].
bool _reaches(ChannelCall send, ChannelCall handler) =>
    send.method == handler.method &&
    send.direction == handler.direction &&
    (send.channel == null ||
        handler.channel == null ||
        send.channel == handler.channel);

// A string literal or the name of a constant.
const _value = r'''(?:'[^'\n]*'|"[^"\n]*"|(?:[A-Za-z_]\w*\.)*[A-Za-z_]\w*)''';

final _channel = RegExp(
  r'(?<!\w)(?:Flutter)?(Method|Event|BasicMessage)Channel(?:<[^()]*>)?\s*\(',
);
final _assigned = RegExp(
  r'([A-Za-z_]\w*)\s*(?::\s*[\w.]+\??\s*)?=\s*'
  r'(?:(?:const|new|std::make_unique<|flutter::)\s*)*$',
);
final _invoke = RegExp(
  r'(?<!\w)(?:invokeMethod|invokeListMethod|invokeMapMethod|InvokeMethod)'
  '(?:<[^()]*>)?\\s*\\(\\s*($_value)',
);
final _setHandler = RegExp(
  r'(?<!\w)(?:setMethodCallHandler|SetMethodCallHandler)\b',
);
final _receiver = RegExp(r'([A-Za-z_]\w*)\s*(?:[?!]*\.|->)\s*$');
final _switch = RegExp(
  r'(?<!\w)(?:switch|when)\s*\(?\s*(?:(?:val\s+\w+\s*=\s*)?\w+\.method)\s*\)?\s*\{',
);
final _compared = [
  RegExp('\\.method\\s*(?:==|!=)\\s*($_value)'),
  RegExp('\\.method\\.equals\\(\\s*($_value)'),
  RegExp('($_value)(?=\\s*(?:==|!=)\\s*\\w+\\.method(?![\\w(]))'),
];
final _case = RegExp(
  '(?<!\\w)case\\s+((?:$_value\\s*,\\s*)*$_value)\\s*(?::|->)',
);
final _arrow = RegExp('((?:$_value\\s*,\\s*)*$_value)\\s*(?:->|=>)');
final _values = RegExp(_value);

/// The value of [written]: its text, or that of the constant of [text] it names.
String? _resolve(String written, String text) {
  if (written.startsWith('"') || written.startsWith("'")) {
    final value = written.substring(1, written.length - 1);
    return value.contains(r'$') || value.contains(r'\(') ? null : value;
  }
  final name = RegExp.escape(written.split('.').last);
  return RegExp(
    '(?<![\\w.])$name(?:\\[\\])?\\s*(?::\\s*String\\s*)?=\\s*["\']([^"\'\\n\$]*)["\']',
  ).firstMatch(text)?[1];
}

/// The end of the bracket opened just before [from] in the masked [code].
int _closing(String code, int from) {
  var depth = 0;
  for (var i = from; i < code.length; i++) {
    if ('([{'.contains(code[i])) depth++;
    if (')]}'.contains(code[i]) && depth-- == 0) return i;
  }
  return code.length;
}

/// The channel methods the Dart, Kotlin, Java, Swift and C++ sources of [texts]
/// (path to text) send and handle, and those without the other side.
ChannelEdges channelEdges(Map<String, String> texts) {
  final sends = <ChannelCall>[], handlers = <ChannelCall>[];
  for (final path in texts.keys.toList()..sort()) {
    final lang = _lang(path), text = texts[path]!;
    if (lang == null ||
        !(text.contains('invokeMethod') ||
            text.contains('MethodChannel') ||
            text.contains('.method') ||
            text.contains('method_name') ||
            text.contains('invokeListMethod') ||
            text.contains('invokeMapMethod'))) {
      continue;
    }
    final code = maskCode(lang, text, StringBuffer());
    // Outside comments and strings.
    bool live(int at) => code[at] == text[at];
    int lineOf(int at) => '\n'.allMatches(text.substring(0, at)).length + 1;

    // Method channels of this file: by variable, and by place.
    final variables = <String, String?>{};
    final places = <(int, int, String?)>[];
    for (final m in _channel.allMatches(text)) {
      if (m[1] != 'Method' || !live(m.start)) continue;
      final end = _closing(code, m.end);
      final args = <String>[];
      var start = m.end, depth = 0;
      for (var i = m.end; i <= end && i < text.length; i++) {
        if ('([{<'.contains(code[i])) depth++;
        if (')]}>'.contains(code[i]) && i < end) depth--;
        if (i == end || (code[i] == ',' && depth <= 0)) {
          args.add(text.substring(start, i).trim());
          start = i + 1;
        }
      }
      final named = args.where((a) => a.startsWith('name:')).firstOrNull;
      final at = lang == 'dart' ? 0 : 1;
      final written =
          named?.substring(5).trim() ?? (at < args.length ? args[at] : null);
      final name = written == null || written.isEmpty
          ? null
          : _resolve(written, text);
      places.add((m.start, end, name));
      final before = text.substring(m.start < 120 ? 0 : m.start - 120, m.start);
      final variable = _assigned.firstMatch(before)?[1];
      if (variable != null) variables[variable] = name;
    }
    final only = {for (final p in places) p.$3};
    String? fallback() => only.length == 1 ? only.single : null;

    // The channel of the `x.` or `MethodChannel(...).` that ends before [at].
    String? channelAt(int at) {
      final before = text.substring(at < 120 ? 0 : at - 120, at);
      final variable = _receiver.firstMatch(before)?[1];
      if (variables.containsKey(variable)) return variables[variable];
      for (final (_, end, name) in places) {
        if (end < at &&
            RegExp(r'^\)\s*[?!]?\.\s*$').hasMatch(text.substring(end, at))) {
          return name;
        }
      }
      return fallback();
    }

    final dart = lang == 'dart';
    for (final m in _invoke.allMatches(text)) {
      if (!live(m.start)) continue;
      final method = _resolve(m[1]!, text);
      if (method == null) continue;
      sends.add((
        channel: channelAt(m.start),
        method: method,
        path: path,
        line: lineOf(m.start),
        direction: dart ? 'toPlatform' : 'toDart',
      ));
    }

    final set = [
      for (final m in _setHandler.allMatches(text))
        if (live(m.start)) m,
    ];
    if (dart && set.isEmpty) continue;
    // The handler set last before the place; one set elsewhere when there is
    // only one channel.
    String? handled(int at) {
      final before =
          set.where((m) => m.start < at).lastOrNull ?? set.firstOrNull;
      return before == null ? fallback() : channelAt(before.start);
    }

    final seen = <(String?, String)>{};
    void handle(String written, int at) {
      final method = _resolve(written, text);
      if (method == null) return;
      final channel = handled(at);
      if (!seen.add((channel, method))) return;
      handlers.add((
        channel: channel,
        method: method,
        path: path,
        line: lineOf(at),
        direction: dart ? 'toDart' : 'toPlatform',
      ));
    }

    if (lang == 'cpp') {
      final names = [
        r'method_name\(\)',
        for (final m in RegExp(
          r'(\w+)\s*=\s*[\w.]+(?:->|\.)method_name\(\)',
        ).allMatches(code))
          '(?<![\\w.])${m[1]}',
      ].join('|');
      for (final pattern in [
        '(?:$names)\\s*(?:==|!=|\\.compare\\()\\s*($_value)',
        '("[^"\\n]*")(?=\\s*(?:==|!=)\\s*(?:\\w+(?:\\.|->))?(?:$names))',
      ]) {
        for (final m in RegExp(pattern).allMatches(text)) {
          if (live(m.end - (m[0]!.startsWith('"') ? 0 : m[0]!.length))) {
            handle(m[1]!, m.start);
          }
        }
      }
      continue;
    }
    for (final pattern in _compared) {
      for (final m in pattern.allMatches(text)) {
        // A match may start with a string, which the mask blanks.
        final at = m[0]!.startsWith('.') ? m.start : m.end;
        if (at >= text.length || live(at)) handle(m[1]!, m.start);
      }
    }
    for (final s in _switch.allMatches(code)) {
      final end = _closing(code, s.end);
      // Only the switch's own branches, not those of a switch inside one.
      var depth = 0, done = s.end;
      final labels = [
        ..._case.allMatches(text.substring(0, end), s.end),
        if (lang == 'kotlin' || dart)
          ..._arrow.allMatches(text.substring(0, end), s.end),
      ]..sort((a, b) => a.start.compareTo(b.start));
      for (final m in labels) {
        for (; done < m.start; done++) {
          if (code[done] == '{') depth++;
          if (code[done] == '}') depth--;
        }
        if (depth != 0 || !live(m.end - 1)) continue;
        for (final v in _values.allMatches(m[1]!)) {
          if (v[0] != 'else' && v[0] != '_') handle(v[0]!, m.start);
        }
      }
    }
  }
  return (
    sends: sends,
    handlers: handlers,
    unsentHandlers: [
      for (final h in handlers)
        // One file often handles several channels, and a send may go through a
        // helper (`_list('listNow')`): the name in quotes on the other side
        // counts as sent.
        if (!sends.any(
              (s) => s.method == h.method && s.direction == h.direction,
            ) &&
            !_quoted(texts, h))
          h,
    ],
    unhandledSends: [
      for (final s in sends)
        if (!handlers.any((h) => _reaches(s, h))) s,
    ],
  );
}

bool _quoted(Map<String, String> texts, ChannelCall handler) =>
    texts.entries.any(
      (e) =>
          _lang(e.key) != null &&
          (_lang(e.key) == 'dart') == (handler.direction == 'toPlatform') &&
          (e.value.contains("'${handler.method}'") ||
              e.value.contains('"${handler.method}"')),
    );

/// What the claims say about [edges]: per sending file, the handling file, why,
/// and the line of the send.
Map<String, List<CallSite>> channelLinks(ChannelEdges edges) {
  final out = <String, List<CallSite>>{};
  for (final s in edges.sends) {
    for (final h in edges.handlers) {
      if (h.path == s.path || !_reaches(s, h)) continue;
      (out[s.path] ??= []).add((
        from: h.path,
        name:
            'platform channel ${s.channel ?? h.channel ?? '(unknown)'}, '
            'method ${s.method}',
        line: s.line,
        path: const [],
      ));
    }
  }
  return out;
}

/// The section `dead-code` ends with; empty when every handled method is sent.
/// [under] keeps only what is at or below one of these paths.
String unsentChannelText(
  Map<String, String> texts, {
  Iterable<String> under = const [],
}) {
  final clean = [for (final p in under) p.replaceAll(RegExp(r'^\./|/+$'), '')];
  final found = [
    for (final h in channelEdges(texts).unsentHandlers)
      if (clean.isEmpty ||
          clean.any(
            (c) =>
                c.isEmpty ||
                c == '.' ||
                h.path == c ||
                h.path.startsWith('$c/'),
          ))
        '${h.path}:${h.line} ${h.method}'
            '${h.channel == null ? '' : ' on ${h.channel}'}',
  ];
  return found.isEmpty
      ? ''
      : 'Channel methods nobody sends\n${found.join('\n')}';
}
