// The members of Dart classes, mixins, enums and extensions, and the uses of a
// declaration that are not plain calls (FAST.50, FAST.51). Names, not types:
// `x.save()` can mean every `save` in reach. Reads code as dart format writes
// it: members start two spaces in.

import 'repo_file.dart';

/// A member of a top-level declaration. [def] is named `Type.member`, of kind
/// `method`, `getter`, `setter`, `field` or `constructor`.
typedef DartMember = ({
  RepoDef def,
  int lines,
  bool isStatic,
  bool isOverride,

  /// `@visibleForTesting`.
  bool forTests,
});

final _ident = RegExp(r'[A-Za-z_$][\w$]*');
final _modifier = RegExp(
  r'^(?:static|external|late|final|const|covariant|abstract|factory|var)\s+',
);
final _getSet = RegExp(
  r'(?:^|\s)(get|set)\s+([A-Za-z_$][\w$]*)\s*(?:=>|\{|\(|$)',
);
final _annotation = RegExp(r'^@[\w$.]+(?:\([^()]*\))?\s*');

/// Members of [defs] (the declarations of one file) in [code], the file's
/// source with comments and string contents blanked.
List<DartMember> dartMembers(String code, List<RepoDef> defs) {
  final lines = code.split('\n');
  final out = <DartMember>[];
  final seen = <String>{};
  // The last member ends where the next one or the type does.
  void end(int line) {
    if (out.isEmpty || out.last.lines > 0) return;
    while (lines[line - 1].trim().isEmpty) {
      line--;
    }
    final m = out.removeLast();
    out.add((
      def: m.def,
      lines: line - m.def.line + 1,
      isStatic: m.isStatic,
      isOverride: m.isOverride,
      forTests: m.forTests,
    ));
  }

  for (final type in defs) {
    if (!const {'class', 'enum', 'extension'}.contains(type.kind)) continue;
    var depth = 0, opened = false, override = false;
    var forTests = false;
    // The values of an enum come first, up to a `;`.
    var values = type.kind == 'enum';
    for (var i = type.line - 1; i < lines.length; i++) {
      final line = lines[i];
      if (i > type.line - 1 && line.isNotEmpty && line[0] == '}') {
        end(i);
        break;
      }
      if (opened && depth == 1 && !values && _startsMember(line)) {
        var text = line.trimLeft();
        end(i);
        if (text.startsWith('@override')) override = true;
        if (text.startsWith('@visibleForTesting')) forTests = true;
        while (_annotation.hasMatch(text)) {
          text = text.replaceFirst(_annotation, '');
        }
        if (text.isNotEmpty) {
          final isStatic = RegExp(r'^(?:external\s+)?static\s').hasMatch(text);
          final member = _member(text, type.name, lines, i);
          if (member != null) {
            final name = '${type.name}.${member.$2}';
            if (seen.add('${member.$1} $name')) {
              out.add((
                def: RepoDef(member.$1, name, i + 1),
                lines: 0,
                isStatic: isStatic || member.$1 == 'constructor',
                isOverride: override,
                forTests: forTests,
              ));
            }
          }
          override = forTests = false;
        }
      }
      for (var j = 0; j < line.length; j++) {
        final c = line[j];
        if (c == '{' || c == '(' || c == '[') {
          depth++;
          if (c == '{') opened = true;
        } else if (c == '}' || c == ')' || c == ']') {
          depth--;
        } else if (c == ';' && depth == 1) {
          values = false;
        }
      }
      if (opened && depth <= 0) {
        end(i + 1);
        break;
      }
    }
  }
  return out;
}

final _memberStart = RegExp(r'^  [A-Za-z_$@(]');
bool _startsMember(String line) => _memberStart.hasMatch(line);

/// Kind and name of the member that starts with [text] on line [at], or null
/// for an operator or something this does not read.
(String, String)? _member(
  String text,
  String type,
  List<String> lines,
  int at,
) {
  // A long signature goes on: up to six lines, as far as its end.
  final whole = StringBuffer(text);
  for (var i = at + 1; i < lines.length && i < at + 6; i++) {
    if (RegExp(r'[;{]|=>').hasMatch('$whole')) break;
    if (lines[i].startsWith('  }')) break;
    whole.write(' ${lines[i].trim()}');
  }
  var rest = '$whole';
  while (_modifier.hasMatch(rest)) {
    rest = rest.replaceFirst(_modifier, '');
  }
  if (RegExp(r'(?:^|\s)operator\s*[^\w\s]').hasMatch(rest)) return null;
  final body = rest.indexOf(RegExp(r'=(?!=)|;|\{'));
  final head = body < 0 ? rest : rest.substring(0, body);
  final ctor = RegExp(
    '^${RegExp.escape(type)}(?:\\.([\\w\$]+))?\\s*\\(',
  ).firstMatch(rest);
  if (ctor != null) {
    // The unnamed constructor is the type itself.
    return ctor[1] == null ? null : ('constructor', ctor[1]!);
  }
  if (_getSet.firstMatch(rest) case final m? when m.start <= head.length) {
    return (m[1] == 'get' ? 'getter' : 'setter', m[2]!);
  }
  // The first `(` after a name, outside `<>` and `()`, opens the parameters.
  var angle = 0, paren = 0;
  String? last;
  for (var i = 0; i < rest.length; i++) {
    final c = rest[i];
    if (paren == 0 && angle == 0 && (c == ';' || c == '=' || c == '{')) break;
    if (c == '<') {
      angle++;
    } else if (c == '>') {
      angle--;
    } else if (c == '(') {
      if (paren == 0 && angle == 0 && last != null && last != 'Function') {
        return ('method', last);
      }
      paren++;
      last = null;
    } else if (c == ')') {
      paren--;
    } else if (angle == 0 && paren == 0) {
      final m = _ident.matchAsPrefix(rest, i);
      if (m != null) {
        last = m[0];
        i = m.end - 1;
      }
    }
  }
  return last == null || last == 'Function' ? null : ('field', last);
}

/// The names of the members of [file]'s extensions: code of the same library,
/// or on an object of the type, uses them without naming the extension.
Set<String> extensionMembers(RepoFile file) {
  final extensions = {
    for (final d in file.defs)
      if (d.kind == 'extension') d.name,
  };
  return {
    for (final m in file.members)
      if (m.name.split('.') case [
        final type,
        final name,
      ] when extensions.contains(type))
        name,
  };
}

/// Members that nearly every object of Dart or Flutter has: `x.add(` says
/// nothing about an `add` of this repository.
const commonMembers = {
  'add', 'addAll', 'addListener', 'any', 'build', 'builder', 'call', //
  'cancel', 'clear', 'close', 'code', 'compareTo', 'complete', 'contains',
  'containsKey',
  'copyWith',
  'createState',
  'data',
  'delete',
  'dispose',
  'end',
  'entries',
  'every', 'first', 'fold', 'forEach', 'fromJson', 'hashCode', 'height', 'id',
  'index', 'indexOf', 'initState', 'insert', 'isEmpty', 'isNotEmpty', 'join',
  'key',
  'keys',
  'kind',
  'last',
  'length',
  'list',
  'listen',
  'map',
  'message',
  'name',
  'notifyListeners', 'offset', 'path', 'read', 'remove', 'removeListener',
  'removeWhere', 'replaceAll', 'run', 'runtimeType', 'setState', 'single',
  'size', 'sort', 'split', 'start', 'state', 'stop', 'sublist', 'substring',
  'take', 'text', 'then', 'title', 'toJson', 'toList', 'toSet', 'toString',
  'trim', 'type', 'update', 'value', 'values', 'where', 'width', 'write',
};

final _itemStart = RegExp(r'^[A-Za-z_$(]');
final _outsideType = RegExp(r'^[A-Z]\w*[a-z]\w*$');
final _memberCall = RegExp(r'\.\w+\s*(?:<[^<>()]*>)?\(');
final _calls = RegExp(r'\s*(?:<[^<>()]*>)?\(');

/// The word that ends at [end], `?` and `!` left out, or null.
String? _wordBefore(String line, int end) {
  if (end > 0 && '?!'.contains(line[end - 1])) end--;
  var start = end;
  while (start > 0 && _isWord(line.codeUnitAt(start - 1))) {
    start--;
  }
  return start == end ? null : line.substring(start, end);
}

bool _isWord(int c) =>
    c >= 0x30 && c <= 0x39 ||
    c >= 0x41 && c <= 0x5A ||
    c >= 0x61 && c <= 0x7A ||
    c == 0x5F ||
    c == 0x24;

final _reserved = {
  'return', 'await', 'in', 'else', 'case', 'throw', 'yield', 'when', 'is', //
  'as', 'do', 'new', 'const', 'and', 'or',
};

/// Uses in one file that are neither a call of a top-level name nor a type:
/// a function passed on, a constant or a variable read, `Type.member`, a
/// member of an object. One per (declaration, name) at its first line. A
/// member is named `.member`, or `Type.member` where the type is written.
///
/// A call through an import prefix (`p.f(`) goes to [calls]. [bare] are the
/// extension members of the library: written without an object, still uses.
///
/// [code] as in [dartMembers]; [values] are top-level functions, constants and
/// variables, [types] top-level types, [members] the names of all members and
/// [prefixes] the `as` names of the file's imports.
List<RepoCall> dartReads(
  String code,
  List<RepoDef> defs,
  List<RepoDef> own, {
  required Set<String> values,
  required Set<String> types,
  required Set<String> members,
  required Set<String> prefixes,
  Set<String> bare = const {},
  List<RepoCall>? calls,
}) {
  final lines = code.split('\n');
  final starts = {
    for (final d in defs.reversed)
      if (d.kind != 'heading') d.line: d,
  };
  final memberLines = {for (final m in own) m.line: m.name.split('.').last};
  final ownMembers = <String, Set<String>>{};
  for (final m in own) {
    final [type, name] = m.name.split('.');
    (ownMembers[type] ??= {}).add(name);
  }
  final out = <RepoCall>[];
  var from = const RepoDef('', '', 0);
  var chunk = <(String, int)>[];

  void flush() {
    if (from.name.isEmpty) return;
    final text = chunk.map((l) => l.$1).join('\n');
    final seen = <String>{}, called = <String>{};
    Set<String>? local;
    void use(String name, int line) {
      if (seen.add(name)) out.add(RepoCall(from.name, name, line));
    }

    for (final (line, number) in chunk) {
      for (final m in _ident.allMatches(line)) {
        final name = m[0]!;
        final before = m.start == 0 ? '' : line[m.start - 1];
        final next = m.end < line.length ? line[m.end] : '';
        if (before == '.') {
          final spread = m.start > 2 && line.startsWith('...', m.start - 3);
          if (!spread) {
            final left = _wordBefore(line, m.start - 1);
            if (left != null && prefixes.contains(left)) {
              if (values.contains(name) || types.contains(name)) {
                if (_calls.matchAsPrefix(line, m.end) == null) {
                  use(name, number);
                } else if (called.add(name)) {
                  calls?.add(RepoCall(from.name, name, number));
                }
              }
            } else if (left != null && types.contains(left)) {
              if (members.contains(name)) use('$left.$name', number);
            } else if (left != null && _outsideType.hasMatch(left)) {
              // `Platform.isWindows`: a type that is not of this repository.
            } else if (members.contains(name) &&
                !commonMembers.contains(name)) {
              use('.$name', number);
            }
            continue;
          }
        }
        if (before == '@') continue;
        if (types.contains(name)) {
          // `Type.member(` is in the calls already.
          if (next == '.' &&
              name != from.name &&
              _memberCall.matchAsPrefix(line, m.end) == null) {
            use(name, number);
          }
          continue;
        }
        if (next == ':' &&
            !line.substring(0, m.start).trimRight().endsWith('?')) {
          continue; // a named argument
        }
        if (memberLines[number] == name) continue; // its declaration
        if (ownMembers[from.name]?.contains(name) ?? false) {
          use('${from.name}.$name', number);
          continue;
        }
        if (bare.contains(name) && !commonMembers.contains(name)) {
          if (!(local ??= _localNames(text)).contains(name)) {
            use('.$name', number);
          }
          continue;
        }
        if (name == from.name || !values.contains(name)) continue;
        if (_calls.matchAsPrefix(line, m.end) != null) continue;
        if (!(local ??= _localNames(text)).contains(name)) use(name, number);
      }
    }
  }

  for (var i = 0; i < lines.length; i++) {
    if (_itemStart.hasMatch(lines[i])) {
      flush();
      from = starts[i + 1] ?? const RepoDef('', '', 0);
      chunk = [];
    }
    if (from.name.isNotEmpty) chunk.add((lines[i], i + 1));
  }
  flush();
  return out;
}

final _declares = RegExp(
  r'(?<![\w$])([\w$]+[>?\]]*)[ \n]+([A-Za-z_$][\w$]*) *(?=[=,;)}\]]|in\b)',
);
final _formal = RegExp(r'\b(?:this|super)\.([A-Za-z_$][\w$]*)');
final _closure = RegExp(r'\(([^()]*)\)\s*(?:async\s*)?(?:=>|\{)');

/// Parameters and variables of [text]: such a name stands before a top-level
/// one of the same name.
Set<String> _localNames(String text) => {
  for (final m in _declares.allMatches(text))
    if (!_reserved.contains(m[1])) m[2]!,
  for (final m in _formal.allMatches(text)) m[1]!,
  for (final m in _closure.allMatches(text))
    for (final part in m[1]!.split(','))
      ?_ident.allMatches(part.split('=').first).lastOrNull?[0],
};

final _prefix = RegExp(r'\bas\s+(\w+)\s*(?:show|hide|;)');

/// The `as` names of the imports in [text].
Set<String> dartPrefixes(String text) => {
  for (final line in text.split('\n'))
    if (line.startsWith('import ') || line.startsWith('    as '))
      if (_prefix.firstMatch(line) case final m?) m[1]!,
};
