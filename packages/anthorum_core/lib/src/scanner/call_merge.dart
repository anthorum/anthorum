part of '../scanner.dart';

/// A call that exists once per page or per id: the note header, a task, a
/// passage. Two copies of a page hold the same call when [key] is equal.
typedef IdentifiedCall = ({String key, TypstCall call});

/// [IdentifiedCall.key] of the note header.
const noteHeaderKey = 'note';

/// The calls that hold an id of their own.
const identifiedCallNames = {'tylog.task', 'task', 'tylog.passage', 'passage'};

/// The [IdentifiedCall]s of [source] in document order. A key that occurs more
/// than once is left out: which copy belongs to which is unknown.
List<IdentifiedCall> identifiedCalls(String source) {
  final header = _noteHeader(source);
  final calls = <IdentifiedCall>[
    if (header != null) (key: noteHeaderKey, call: header),
    for (final call in locateTypstCalls(source, names: identifiedCallNames))
      if (taskField(call.source, 'id') case final id?)
        (key: '${call.name.split('.').last} $id', call: call),
  ];
  final count = <String, int>{};
  for (final item in calls) {
    count[item.key] = (count[item.key] ?? 0) + 1;
  }
  return calls.where((item) => count[item.key] == 1).toList()
    ..sort((a, b) => a.call.start.compareTo(b.call.start));
}

/// Joins two copies of one call. [local] stays as it is written; what only
/// [other] has is added:
/// - an argument only [other] has becomes an argument;
/// - two plain lists of strings become their union;
/// - two dictionaries are joined key by key;
/// - any other difference keeps [local]'s value, with [other]'s below it as a
///   comment that names [from].
///
/// Comments that have no place inside a call written on one line come back in
/// `below`, as whole lines to put under it. Null when the two can't be joined
/// (one is not a balanced call, or they differ outside the parentheses).
({String source, List<String> below})? mergeCallCopies(
  String local,
  String other, {
  required String from,
}) {
  final openA = local.indexOf('('), openB = other.indexOf('(');
  if (openA < 0 || openB < 0) return null;
  final endA = _balancedEnd(local, openA), endB = _balancedEnd(other, openB);
  if (endA == null ||
      endB == null ||
      _unixLines(local.substring(endA)) != _unixLines(other.substring(endB))) {
    return null;
  }
  final merged = _mergeArguments(
    local.substring(openA, endA),
    other.substring(openB, endB),
    from: from,
  );
  return (
    source: local.replaceRange(openA, endA, merged.source),
    below: merged.below,
  );
}

/// [code] as Typst line comments that end with the source, one per line. Every
/// character Typst ends a line at starts a new comment, so no text gets out.
List<String> sourceComment(String code, String from) {
  final lines = [
    for (final line in code.split(_typstNewline))
      line.trim().isEmpty ? '//' : '// $line',
  ];
  final name = from.replaceAll(_typstNewline, ' ');
  return [...lines.take(lines.length - 1), '${lines.last} (from $name)'];
}

final _typstNewline = RegExp('\r\n|[\n\r\u000b\u000c\u0085\u2028\u2029]');

String _unixLines(String text) => text.replaceAll('\r\n', '\n').trim();

/// One comma-separated part of an argument list or dictionary.
class _Argument {
  const _Argument({
    required this.start,
    required this.codeStart,
    required this.codeEnd,
    required this.end,
    required this.key,
    required this.valueStart,
  });

  /// The part, without its comma. [end] is where the comma is, or the `)`.
  final int start, end;

  /// The part without the spaces and comments around it.
  final int codeStart, codeEnd;

  /// The argument name or dictionary key; null for a positional one.
  final String? key;
  final int valueStart;
}

final _argumentKey = RegExp(
  r'(?:"((?:\\.|[^"\\])*)"|([\p{L}_][\p{L}\p{N}_-]*))\s*:',
  unicode: true,
);

/// The parts of [list], a balanced `(...)`; the empty one after a last comma
/// is left out.
List<_Argument> _arguments(String list) {
  final result = <_Argument>[];
  var start = 1;
  for (final part in _splitTopLevel(list.substring(1, list.length - 1))) {
    final end = start + part.length;
    final codeStart = start + _skipTrivia(part, 0);
    if (codeStart < end) {
      final match = _argumentKey.matchAsPrefix(list, codeStart);
      var valueStart = codeStart;
      if (match != null) {
        valueStart = match.end;
        while (valueStart < end && _space(list.codeUnitAt(valueStart))) {
          valueStart++;
        }
      }
      result.add(
        _Argument(
          start: start,
          codeStart: codeStart,
          codeEnd: start + _codeEnd(part, part.length),
          end: end,
          key: switch (match?[1]) {
            final quoted? => unescapeTypstString(quoted),
            null => match?[2],
          },
          valueStart: valueStart,
        ),
      );
    }
    start = end + 1;
  }
  return result;
}

/// The first offset from [i] that is neither space nor comment.
int _skipTrivia(String source, int i) {
  while (i < source.length) {
    if (_space(source.codeUnitAt(i))) {
      i++;
    } else if (source.startsWith('//', i)) {
      final newline = source.indexOf('\n', i);
      i = newline < 0 ? source.length : newline;
    } else if (source.startsWith('/*', i)) {
      i = _skipBlockComment(source, i);
    } else {
      break;
    }
  }
  return i;
}

/// Offset just after the last code before [end]: no space, no comment.
int _codeEnd(String source, int end) {
  var i = 0, last = 0;
  while (true) {
    i = _skipTrivia(source, i);
    if (i >= end) return last;
    final code = source.codeUnitAt(i);
    i = code == 34
        ? _skipString(source, i)
        : code == 96
        ? _skipRaw(source, i)
        : i + 1;
    last = math.min(i, end);
  }
}

/// [source] (code, not markup) without its comments.
String _withoutComments(String source) {
  if (!source.contains('//') && !source.contains('/*')) return source;
  final out = StringBuffer();
  var i = 0;
  while (i < source.length) {
    if (source.startsWith('//', i) || source.startsWith('/*', i)) {
      i = _skipTrivia(source, i);
      out.write('\n');
      continue;
    }
    final code = source.codeUnitAt(i);
    final end = code == 34
        ? _skipString(source, i)
        : code == 96
        ? _skipRaw(source, i)
        : i + 1;
    out.write(source.substring(i, math.min(end, source.length)));
    i = end;
  }
  return out.toString();
}

/// The comments in [trivia], which holds only spaces and comments.
List<String> _commentsIn(String trivia) {
  final found = <String>[];
  var i = 0;
  while (i < trivia.length) {
    if (_space(trivia.codeUnitAt(i))) {
      i++;
      continue;
    }
    final newline = trivia.indexOf('\n', i);
    final end = trivia.startsWith('/*', i)
        ? _skipBlockComment(trivia, i)
        : newline < 0
        ? trivia.length
        : newline;
    found.add(trivia.substring(i, math.min(end, trivia.length)).trimRight());
    i = end;
  }
  return found;
}

const _stringSource = r'"(?:\\.|[^"\\])*"';
final _stringListSource = RegExp(
  '^\\(\\s*(?:$_stringSource\\s*(?:,\\s*$_stringSource\\s*)*(?:,\\s*)?)?\\)\$',
);
final _anyString = RegExp(_stringSource);
final _emptyCollection = RegExp(r'^\(\s*:?\s*\)$');

/// The string literals of a plain list. `("a")` is a string in Typst; under a
/// key that always holds a list it was meant as one.
List<String>? _stringLiterals(String value, String key) {
  if (!_stringListSource.hasMatch(value)) return null;
  final items = [for (final m in _anyString.allMatches(value)) m[0]!];
  final list =
      items.length != 1 ||
      value.substring(1, value.length - 1).trimRight().endsWith(',') ||
      key == 'tags' ||
      key == 'aliases';
  return list ? items : null;
}

/// The list [value] with the items of [other] it lacks added at the end.
String _unionLists(String value, List<String> items, List<String> other) {
  final added = [
    for (final item in {...other})
      if (!items.contains(item)) item,
  ];
  if (items.isEmpty) return '(${added.map((item) => '$item,').join(' ')})';
  if (added.isEmpty && items.length > 1) return value;
  final end = _codeEnd(value, value.length - 1);
  final comma = value[end - 1] == ',' ? end - 1 : end;
  final before = value.substring(0, value.lastIndexOf(items.last, comma));
  final space = before.substring(before.trimRight().length);
  final separator = space.contains('\n') ? space : ' ';
  return value.replaceRange(
    comma,
    end,
    ',${added.map((item) => '$separator$item,').join()}',
  );
}

bool _isDictionary(String value) {
  if (!value.startsWith('(') || _balancedEnd(value, 0) != value.length) {
    return false;
  }
  final entries = _arguments(value);
  return entries.isNotEmpty && entries.every((entry) => entry.key != null);
}

/// Joins two balanced `(...)` lists of named values; see [mergeCallCopies].
({String source, List<String> below}) _mergeArguments(
  String a,
  String b, {
  required String from,
}) {
  final argsA = _arguments(a), argsB = _arguments(b);
  final newline = a.contains('\r\n') ? '\r\n' : '\n';
  String textB(int start, int end) => b
      .substring(start, end)
      .replaceAll('\r\n', '\n')
      .replaceAll('\n', newline);
  final firstOfLine = argsA
      .where((arg) => a.substring(arg.start, arg.codeStart).contains('\n'))
      .firstOrNull;
  final lined = firstOfLine != null;
  final indent = lined ? _indentAt(a, firstOfLine.codeStart) : '';

  // What goes under argument i of [a]; -1 is before the first one.
  final comments = <int, List<String>>{}, added = <int, List<String>>{};
  final values = <int, String>{};
  final addedKeys = <String>{};

  // A new argument goes in front of the next one both have, so it follows
  // what this device added at the same place.
  int slotFor(int j) {
    for (final next in argsB.skip(j + 1)) {
      if (next.key == null) continue;
      final at = argsA.indexWhere((arg) => arg.key == next.key);
      if (at >= 0) return at - 1;
    }
    return argsA.length - 1;
  }

  void keepComments(int slot, int start, int end) {
    for (final comment in _commentsIn(textB(start, end))) {
      if (!a.contains(comment)) (comments[slot] ??= []).add(comment);
    }
  }

  for (var j = 0; j < argsB.length; j++) {
    final arg = argsB[j];
    final code = textB(arg.codeStart, arg.codeEnd);
    final i = argsA.indexWhere(
      (own) => arg.key != null
          ? own.key == arg.key
          : _unixLines(a.substring(own.codeStart, own.codeEnd)) ==
                _unixLines(code),
    );
    final slot = i >= 0 ? i : slotFor(j);
    keepComments(slot, arg.start, arg.codeStart);
    keepComments(slot, arg.codeEnd, arg.end);
    if (i < 0) {
      if (arg.key != null && addedKeys.add(arg.key!)) {
        (added[slot] ??= []).add(code);
      } else {
        (comments[slot] ??= []).addAll(sourceComment(code, from));
      }
      continue;
    }
    if (arg.key == null) continue;
    final own = argsA[i];
    final value = values[i] ?? a.substring(own.valueStart, own.codeEnd);
    final other = textB(arg.valueStart, arg.codeEnd);
    if (_unixLines(value) == _unixLines(other)) continue;
    final items = _stringLiterals(value, arg.key!);
    final otherItems = _stringLiterals(other, arg.key!);
    if (items != null && otherItems != null) {
      values[i] = _unionLists(value, items, otherItems);
    } else if (_emptyCollection.hasMatch(value) && _isDictionary(other)) {
      values[i] = other;
    } else if (_emptyCollection.hasMatch(other) && _isDictionary(value)) {
      continue;
    } else if (_isDictionary(value) && _isDictionary(other)) {
      final merged = _mergeArguments(value, other, from: from);
      values[i] = merged.source;
      (comments[i] ??= []).addAll(merged.below);
    } else {
      (comments[i] ??= []).addAll(sourceComment(code, from));
    }
  }
  // Comments after the last comma.
  if (argsB.isNotEmpty && argsB.last.end < b.length - 1) {
    keepComments(argsA.length - 1, argsB.last.end + 1, b.length - 1);
  }

  // From the end, so earlier offsets stay right.
  var out = a;
  final below = <String>[];
  for (var i = argsA.length - 1; i >= -1; i--) {
    final notes = comments[i] ?? const <String>[];
    final live = added[i] ?? const <String>[];
    final own = i < 0 ? null : argsA[i];
    final hasComma = own != null && own.end < a.length - 1;
    final at = own == null
        ? 1
        : hasComma
        ? own.end + 1
        : own.codeEnd;
    if (lined && (notes.isNotEmpty || live.isNotEmpty)) {
      var lines = [for (final note in notes) '$indent$note$newline'].join();
      final liveLines = [
        for (final code in live) '$indent$code,$newline',
      ].join();
      final lineEnd = a.indexOf('\n', at);
      // At the end new arguments go below the comments that are there.
      final close = a.lastIndexOf('\n') + 1;
      if (i == argsA.length - 1 &&
          lineEnd >= 0 &&
          a.substring(close, a.length - 1).trim().isEmpty) {
        out = out.replaceRange(close, close, liveLines);
      } else {
        lines += liveLines;
      }
      final rest = lineEnd < 0 ? null : a.substring(at, lineEnd);
      if (lines.isEmpty) {
        // All of it went to the end.
      } else if (rest != null &&
          !rest.contains('/*') &&
          _skipTrivia(rest, 0) == rest.length) {
        out = out.replaceRange(lineEnd + 1, lineEnd + 1, lines);
      } else {
        out = out.replaceRange(at, at, '$newline$lines$indent');
      }
    } else if (!lined) {
      below.insertAll(0, notes);
      if (live.isNotEmpty) {
        final code = live.join(', ');
        out = out.replaceRange(at, at, own == null ? '$code, ' : ' $code,');
      }
    }
    if (own == null) continue;
    // A comment needs the comma too: the app's writers take what follows the
    // value up to its comma for a part of the value.
    if (!hasComma && (live.isNotEmpty || (lined && notes.isNotEmpty))) {
      out = out.replaceRange(own.codeEnd, own.codeEnd, ',');
    }
    if (values[i] case final value?) {
      out = out.replaceRange(own.valueStart, own.codeEnd, value);
    }
  }
  return (source: out, below: below);
}

String _indentAt(String source, int offset) => RegExp(
  r'[ \t]*',
).matchAsPrefix(source, source.lastIndexOf('\n', offset) + 1)![0]!;
