part of '../scanner.dart';

const _keep = Object();

/// Omit nullable fields to keep them; pass null to write Typst `none`, or a string to set them.
String setTaskFields(
  String source,
  String id, {
  String? status,
  String? priority,
  Object? scheduled = _keep,
  Object? due = _keep,
  Object? recurrence = _keep,
}) {
  final call = _locateTaskCall(source, id);
  var replacement = call.source;
  for (final entry in {
    'status': status ?? _keep,
    'priority': priority ?? _keep,
    'scheduled': scheduled,
    'due': due,
    'recurrence': recurrence,
  }.entries) {
    if (identical(entry.value, _keep)) continue;
    final value = entry.value == null
        ? 'none'
        : typstString(entry.value as String);
    final field = _locateTopLevelField(replacement, entry.key);
    replacement = field == null
        ? _appendCallField(
            replacement,
            entry.key,
            value,
            allowed: writableTaskFields,
          )
        : replacement.replaceRange(
            field.start,
            field.end,
            '${entry.key}: $value',
          );
  }
  return source.replaceRange(call.start, call.end, replacement);
}

/// Takes the task's whole `#tylog.task(...)` call out of [source]; a line left
/// empty by it goes too. Undo is the old source (the caller keeps it).
String removeTask(String source, String id) {
  final call = _locateTaskCall(source, id);
  var start = call.start;
  var end = call.end;
  if (start > 0 && source[start - 1] == '#') start--;
  final lineStart = source.lastIndexOf('\n', start - 1) + 1;
  var lineEnd = source.indexOf('\n', end);
  if (lineEnd < 0) lineEnd = source.length;
  if (source.substring(lineStart, start).trim().isEmpty &&
      source.substring(end, lineEnd).trim().isEmpty) {
    start = lineStart;
    end = lineEnd < source.length ? lineEnd + 1 : lineEnd;
  }
  return source.replaceRange(start, end, '');
}

/// The own field that says what remains of a task that is built already
/// (ID.64). Agents see it with every open task, whatever columns they ask for.
const taskLeftField = 'left';

/// The words of [taskLeftField] when the task last ended: while they are the
/// same they are of that round, and nothing remains of them in the next one.
const taskLeftDoneField = 'left_done';

/// [source] with what remained of the task [id] marked as over, when the task
/// ends with the status [next] or is opened again. The words stay: a board can
/// have a field of that name.
String _leftIsOver(String source, String id, String next) {
  final call = _locateTaskCall(source, id).source;
  const ended = {'done', 'cancelled'};
  if (!ended.contains(next) && !ended.contains(taskField(call, 'status'))) {
    return source;
  }
  final properties = _parseProperties(call);
  final left = properties[taskLeftField];
  return left == null || left == '' || '$left' == properties[taskLeftDoneField]
      ? source
      : setTaskProperty(source, id, taskLeftDoneField, '$left');
}

/// Records repeat completions and starts/stops the task clock on status transitions.
String applyTaskStatus(String source, String id, String next, DateTime now) {
  source = _leftIsOver(source, id, next);
  final call = _locateTaskCall(source, id);
  final timestamp = now.toUtc().toIso8601String();
  if (next == 'doing') {
    for (final other in locateTypstCalls(source, names: const {'tylog.task'})) {
      final otherId = taskField(other.source, 'id');
      if (_parseProperties(call.source)['loan'] == true ||
          _parseProperties(other.source)['loan'] == true ||
          otherId == null ||
          otherId == id ||
          ClockEntry.latestRunning(parseClockedField(other.source)) == null) {
        continue;
      }
      source = replaceTaskStatus(
        stopTaskClock(source, otherId, timestamp),
        otherId,
        'todo',
      );
    }
    source = replaceTaskStatus(source, id, next);
    return taskField(call.source, 'status') == 'doing' &&
            ClockEntry.latestRunning(parseClockedField(call.source)) != null
        ? source
        : startTaskClock(source, id, timestamp);
  }
  source = stopTaskClock(source, id, timestamp);
  final recurrence = taskField(call.source, 'recurrence');
  if (next == 'done' && recurrence != null && recurrence.isNotEmpty) {
    return completeTaskOccurrence(
      replaceTaskStatus(source, id, 'todo'),
      id,
      timestamp,
    );
  }
  return replaceTaskStatus(source, id, next);
}

/// The statuses a task can have. Any other board column (Backlog, Review, a
/// column of your own) is the `column` property of a todo task.
const taskStatuses = {'todo', 'doing', 'done', 'cancelled'};

/// Moves the task to a board [column], as a drop on the board does. Without
/// [clock], a task that becomes `doing` starts no clock and stops none.
String moveTaskToColumn(
  String source,
  String id,
  String column,
  DateTime now, {
  bool clock = true,
}) {
  final isStatus = taskStatuses.contains(column);
  final target = isStatus ? column : 'todo';
  final status = taskField(_locateTaskCall(source, id).source, 'status');
  return setTaskColumn(
    (status ?? 'todo') == target
        ? source
        : target == 'doing' && !clock
        ? replaceTaskStatus(_leftIsOver(source, id, target), id, target)
        : applyTaskStatus(source, id, target, now),
    id,
    isStatus ? null : column,
  );
}

String replaceTaskStatus(String source, String id, String status) =>
    setTaskFields(source, id, status: status);

String addTaskAssignee(String source, String id, String personId) {
  final call = _locateTaskCall(source, id);
  final field = _locateTopLevelField(call.source, 'assignees');
  final value = field == null
      ? '()'
      : call.source.substring(field.valueStart, field.valueEnd);
  final next = _appendTaskStringList(value, personId);
  if (next == value) return source;
  final replacement = field == null
      ? _appendCallField(
          call.source,
          'assignees',
          next,
          allowed: writableTaskFields,
        )
      : call.source.replaceRange(field.valueStart, field.valueEnd, next);
  return source.replaceRange(call.start, call.end, replacement);
}

/// Replaces the people of a task with [personIds].
String setTaskAssignees(String source, String id, List<String> personIds) {
  final call = _locateTaskCall(source, id);
  final field = _locateTopLevelField(call.source, 'assignees');
  if (field == null && personIds.isEmpty) return source;
  final value = '(${personIds.map((p) => '${typstString(p)},').join(' ')})';
  final replacement = field == null
      ? _appendCallField(
          call.source,
          'assignees',
          value,
          allowed: writableTaskFields,
        )
      : call.source.replaceRange(field.valueStart, field.valueEnd, value);
  return source.replaceRange(call.start, call.end, replacement);
}

String addTaskEquipment(String source, String id, String equipmentId) {
  final call = _locateTaskCall(source, id);
  if (_parseProperties(call.source)['loan'] == true) return source;
  final field = _locateTopLevelField(call.source, 'properties');
  final dict = field == null
      ? '(:)'
      : call.source.substring(field.valueStart, field.valueEnd);
  if (!dict.startsWith('(') || !dict.endsWith(')')) {
    throw StateError('Task properties must be a literal dictionary');
  }
  final entry = _locateDictEntry(dict, 'equipment');
  final value = entry == null
      ? '()'
      : dict.substring(entry.valueStart, entry.end).trim();
  final next = _appendTaskStringList(value, equipmentId);
  if (next == value) return source;
  return source.replaceRange(
    call.start,
    call.end,
    _setTaskProperty(call.source, 'equipment', next),
  );
}

String _appendTaskStringList(String value, String id) {
  if (!RegExp(r'^\(\s*(?:"(?:\\.|[^"\\])*"\s*,\s*)*\)$').hasMatch(value)) {
    throw StateError('Task list must be a literal string array');
  }
  final ids = _quoted
      .allMatches(value)
      .map((m) => unescapeTypstString(m.group(1)!));
  if (ids.contains(id)) return value;
  final close = value.lastIndexOf(')');
  return value.replaceRange(close, close, '${typstString(id)},');
}

String completeTaskOccurrence(String source, String id, String timestamp) {
  final call = _locateTaskCall(source, id);
  final field = _locateTopLevelField(call.source, 'completed');
  final value = field == null
      ? ''
      : call.source.substring(field.valueStart, field.valueEnd).trim();
  _requireLiteralList(value);
  if (!value.startsWith('(') || !value.endsWith(')')) {
    return setTaskCompleted(source, id, [
      ...taskCompleted(call.source),
      timestamp,
    ]);
  }
  final entries = value.substring(1, value.length - 1);
  if (entries.replaceAll(_quoted, '').contains('//')) {
    // What is put behind a comment would be part of it.
    return source.replaceRange(
      call.start,
      call.end,
      call.source.replaceRange(
        field!.start,
        field.end,
        'completed: ("$timestamp", $entries)',
      ),
    );
  }
  final last = entries.trimRight();
  // A list written by hand may end without a comma.
  final comma = last.isEmpty || last.endsWith(',') ? '' : ', ';
  return source.replaceRange(
    call.start,
    call.end,
    call.source.replaceRange(
      field!.start,
      field.end,
      'completed: (${comma.isEmpty ? entries : last}$comma"$timestamp",)',
    ),
  );
}

/// A value that is worked out by code must not be replaced by its strings.
void _requireLiteralList(String value) {
  if (value.isEmpty || value == 'none' || value == 'auto') return;
  final rest = value
      .replaceAll(RegExp(r'"(?:\\.|[^"\\])*"', dotAll: true), '')
      .replaceAll(RegExp(r'/\*.*?\*/|//[^\n]*', dotAll: true), '');
  if (!RegExp(r'^\(?[\s,]*\)?$').hasMatch(rest)) {
    throw StateError('Task list must be a literal string array');
  }
}

/// The `completed` entries of a task call, as written.
List<String> taskCompleted(String callSource) {
  final field = _locateTopLevelField(callSource, 'completed');
  if (field == null) return const [];
  return [
    for (final match in _quoted.allMatches(
      callSource.substring(field.valueStart, field.valueEnd),
    ))
      match.group(1)!,
  ];
}

/// Replaces the `completed` entries of a task.
String setTaskCompleted(String source, String id, List<String> entries) {
  final call = _locateTaskCall(source, id);
  final field = _locateTopLevelField(call.source, 'completed');
  if (field == null && entries.isEmpty) return source;
  if (field != null) {
    _requireLiteralList(
      call.source.substring(field.valueStart, field.valueEnd).trim(),
    );
  }
  final value = entries.isEmpty
      ? '()'
      : '(${entries.map((e) => '${typstString(e)},').join(' ')})';
  final replacement = field == null
      ? _appendCallField(
          call.source,
          'completed',
          value,
          allowed: writableTaskFields,
        )
      : call.source.replaceRange(field.valueStart, field.valueEnd, value);
  return source.replaceRange(call.start, call.end, replacement);
}

/// Field names Anthorum may write into a `#tylog.task(...)` call.
///
/// Bound to `typst/tylog/lib.typ` by `package_contract_test.dart`: every name
/// here must be a parameter the shipped package actually declares. That test
/// exists because this is the failure that cost 167 notes — the app started
/// writing `clocked:` as a named argument the package had never declared, so
/// every note carrying one stopped compiling. Nothing caught it, because the
/// fallback parser reads a broken call back as a perfectly good task.
///
/// Adding a field here without adding it to the package fails the test. Adding
/// it to neither means the writer cannot emit it at all.
const writableTaskFields = {
  'assignees',
  'status',
  'priority',
  'scheduled',
  'due',
  'recurrence',
  'completed',
  'text',
  'properties',
};

/// Field names Anthorum may write into a `tylog.note.with(...)` header.
/// Same contract as [writableTaskFields].
const writableNoteFields = {
  'id',
  'title',
  'kind',
  'date',
  'tags',
  'aliases',
  'project',
  'properties',
};

/// Inserts `name: value` just before a Typst call's closing paren — used for
/// both `#tylog.task(...)` fields and `tylog.note.with(...)` header fields.
///
/// The separator depends on how the call was written: the multi-line form ends
/// `,\n)` and needs none, while a single-line `#tylog.task(id: "x", text: "y")`
/// ends on a value and needs `, `. Getting this wrong produces
/// `priority: "normal"  clocked: (...)`, which is not valid Typst and silently
/// makes the whole task unreadable.
String _appendCallField(
  String callSource,
  String name,
  String value, {
  required Set<String> allowed,
}) {
  // A field the package does not declare is a hard Typst error, and the
  // fallback parser will happily read the broken call back as valid.
  assert(
    allowed.contains(name),
    'Anthorum may not write "$name" — see writableTaskFields/writableNoteFields',
  );
  final close = callSource.lastIndexOf(')');
  if (close < 0) return callSource;
  var before = close - 1;
  while (before >= 0 && _isSpace(callSource.codeUnitAt(before))) {
    before--;
  }
  if (before < 0) return callSource;
  final code = _codeEnd(callSource, close);
  if (code <= before) {
    // Comments follow the last field: the new one goes on a line below them.
    final comments = callSource.substring(code, before + 1);
    final comma = ',('.contains(callSource[code - 1]) ? '' : ',';
    return callSource.replaceRange(
      code,
      close,
      '$comma$comments\n  $name: $value,\n',
    );
  }
  final previous = callSource[before];
  final multiline = callSource.substring(before + 1, close).contains('\n');
  if (previous == ',') {
    return callSource.replaceRange(
      before + 1,
      close,
      multiline ? '\n  $name: $value,\n' : ' $name: $value,',
    );
  }
  if (previous == '(') {
    return callSource.replaceRange(before + 1, close, '$name: $value,');
  }
  return callSource.replaceRange(before + 1, close, ', $name: $value,');
}

bool _isSpace(int code) => code == 32 || code == 9 || code == 10 || code == 13;

/// Appends `"key": value` to a Typst dictionary literal, supplying the comma
/// the previous entry may not have.
///
/// `("status": "read")` has no trailing comma, so a blind splice before the
/// closing paren yields `("status": "read""clocked": …)` — the same
/// missing-separator defect that made 406 task calls unreadable, one level
/// down.
///
/// [keepLayout] (note properties) copies the last entry's indentation and its
/// trailing-comma habit and leaves the whitespace before `)` alone, so
/// removing the entry again restores the text. Task writers keep their fixed
/// `, "k": v,)` shape.
String _appendDictEntry(
  String dict,
  String key,
  String rawValue, {
  bool keepLayout = false,
}) {
  final entry = '${typstString(key)}: $rawValue';
  if (dict.trim() == '(:)' || dict.trim() == '()') return '($entry,)';
  final close = dict.lastIndexOf(')');
  if (close < 0) return dict;
  var before = close - 1;
  while (before >= 0 && _space(dict.codeUnitAt(before))) {
    before--;
  }
  if (before < 0) return dict;
  final code = _codeEnd(dict, close);
  if (code <= before) {
    final comments = dict.substring(code, before + 1);
    final comma = ',('.contains(dict[code - 1]) ? '' : ',';
    return dict.replaceRange(code, close, '$comma$comments\n    $entry,\n  ');
  }
  if (dict[before] == '(') {
    return dict.replaceRange(before + 1, close, '$entry,');
  }
  final trailingComma = dict[before] == ',';
  if (!keepLayout) {
    return dict.replaceRange(
      before + 1,
      close,
      '${trailingComma ? ' ' : ', '}$entry,',
    );
  }
  final last = _splitTopLevel(
    dict.substring(1, close),
  ).lastWhere((part) => part.trim().isNotEmpty);
  final indent = RegExp(r'^\s*').stringMatch(last)!;
  final separator = indent.isEmpty ? ' ' : indent;
  return dict.replaceRange(
    before + 1,
    before + 1,
    trailingComma ? '$separator$entry,' : ',$separator$entry',
  );
}

/// Sets [id]'s tracked sessions, stored as `properties("clocked")`.
///
/// Duplicate `(start, end)` pairs collapse — the imported data holds 171 exact
/// repeats — and order is preserved otherwise.
String setTaskClocked(String source, String id, List<ClockEntry> entries) {
  final seen = <String>{};
  final unique = <ClockEntry>[];
  for (final entry in entries) {
    if (seen.add('${entry.start}|${entry.end}')) unique.add(entry);
  }
  final rendered = unique
      .map(
        (entry) =>
            '("${entry.start}", ${entry.end == null ? 'none' : '"${entry.end}"'})',
      )
      .join(', ');
  final call = _locateTaskCall(source, id);
  return source.replaceRange(
    call.start,
    call.end,
    // Also drops a legacy top-level `clocked:` argument, so a note written
    // before the data moved into properties migrates the first time it is
    // touched — and stops failing to compile on packages that never had that
    // argument.
    _removeTaskField(
      _setTaskProperty(
        call.source,
        'clocked',
        unique.isEmpty ? null : '($rendered,)',
      ),
      'clocked',
    ),
  );
}

/// Removes a top-level named argument from a task call, tidying the comma.
String _removeTaskField(String callSource, String name) {
  final field = _locateTopLevelField(callSource, name);
  if (field == null) return callSource;
  var end = field.end;
  while (end < callSource.length && _space(callSource.codeUnitAt(end))) {
    end++;
  }
  if (end < callSource.length && callSource[end] == ',') end++;
  var start = field.start;
  // If nothing follows, take the comma that preceded it instead.
  if (end >= callSource.length || callSource.substring(end).trim() == ')') {
    while (start > 0 && _space(callSource.codeUnitAt(start - 1))) {
      start--;
    }
    if (start > 0 && callSource[start - 1] == ',') start--;
  }
  return callSource.replaceRange(start, end, '');
}

/// Whether [value] is one dictionary written out, `("a": 1)` or `(:)`: not a
/// call, not a sum of two, not a name in parentheses.
bool _isDictLiteral(String value) {
  if (!value.startsWith('(') || _groupEnd(value) != value.length) return false;
  final inner = value.substring(1, value.length - 1);
  if (inner.trim() case '' || ':') return true;
  final entry = RegExp(
    r'^(?:\.\.|"(?:\\.|[^"\\])*"\s*:|[\p{L}_][\p{L}\p{M}\p{N}_-]*\s*:)',
    unicode: true,
  );
  return _splitTopLevel(inner)
      .map((part) => part.substring(_skipTrivia(part, 0)))
      .where((part) => part.isNotEmpty)
      .every(entry.hasMatch);
}

/// Where the group that opens at the start of [source] ends; -1 if it doesn't.
int _groupEnd(String source) {
  var depth = 0;
  var i = 0;
  while (i < source.length) {
    if (source.startsWith('//', i)) {
      final end = source.indexOf('\n', i);
      if (end < 0) return -1;
      i = end;
    } else if (source.startsWith('/*', i)) {
      i = _skipBlockComment(source, i);
    } else if (source[i] == '"') {
      i = _skipString(source, i);
    } else if (source[i] == '`') {
      i = _skipRaw(source, i);
    } else {
      if ('([{'.contains(source[i])) depth++;
      if (')]}'.contains(source[i]) && --depth == 0) return i + 1;
      i++;
    }
  }
  return -1;
}

/// Sets (or removes, when [rawValue] is null) `properties[key]` on a task
/// call, leaving every other argument byte-identical.
///
/// Time tracking lives here rather than in a named argument because a dict
/// tolerates keys an older Typst package has never seen, while an unknown
/// named argument is a hard compile error — and the package syncs between
/// devices that may be on different builds.
String _setTaskProperty(String callSource, String key, String? rawValue) {
  final field = _locateTopLevelField(callSource, 'properties');
  if (field == null) {
    if (rawValue == null) return callSource;
    return _appendCallField(
      callSource,
      'properties',
      '(${typstString(key)}: $rawValue,)',
      allowed: writableTaskFields,
    );
  }
  final dict = callSource.substring(field.valueStart, field.valueEnd);
  if (!_isDictLiteral(dict)) {
    if (rawValue == null && !dict.contains(key)) return callSource;
    throw StateError('Task properties must be a literal dictionary');
  }
  final entry = _locateDictEntry(dict, key);
  final String next;
  if (entry != null) {
    next = rawValue == null
        ? _stripDictEntry(dict, entry)
        : dict.replaceRange(
            entry.start,
            entry.end,
            '${typstString(key)}: $rawValue',
          );
  } else if (rawValue == null) {
    return callSource;
  } else {
    next = _appendDictEntry(dict, key, rawValue);
  }
  return callSource.replaceRange(field.valueStart, field.valueEnd, next);
}

/// Removes one entry from a dictionary literal, collapsing the comma it left.
String _stripDictEntry(String dict, _DictEntry entry) {
  // With a comment between two entries the comma it left is next to no other.
  final comma =
      dict.contains('//') && entry.end < dict.length && dict[entry.end] == ',';
  final without = dict.replaceRange(
    entry.start,
    comma ? entry.end + 1 : entry.end,
    '',
  );
  // Quoted text keeps its own commas.
  final cleaned = without.replaceAllMapped(
    RegExp(r'"(?:\\.|[^"\\])*"|,\s*,|\(\s*,'),
    (match) => switch (match[0]![0]) {
      '"' => match[0]!,
      final first => first,
    },
  );
  return _dictWithEntries(cleaned);
}

/// Reads a task's sessions from the current source, including unsaved edits.
List<ClockEntry> taskClocked(String source, String id) =>
    parseClockedField(_locateTaskCall(source, id).source);

/// Opens a new tracked session on [id].
///
/// Closes the session currently running on this task first, so a task can
/// never accumulate two open clocks — Logseq's willingness to do exactly that
/// is how 107 of this vault's sessions ended with no end at all. Older strays
/// are left open for the flagging path rather than back-dated.
///
/// Stopping a clock running on a *different* task is the caller's job; see the
/// one-running-clock rule in the app layer.
String startTaskClock(String source, String id, String startIso) {
  final closed = stopTaskClock(source, id, startIso);
  final call = _locateTaskCall(closed, id);
  return setTaskClocked(closed, id, [
    ...parseClockedField(call.source),
    ClockEntry(start: startIso),
  ]);
}

/// Closes the session running on [id]. A no-op when nothing is running.
///
/// Only the most recent open session closes. Four tasks in the real vault
/// carry two, and closing both to one timestamp invented a second session of
/// identical length and double-counted the time.
String stopTaskClock(String source, String id, String endIso) {
  final call = _locateTaskCall(source, id);
  final entries = parseClockedField(call.source);
  final running = ClockEntry.latestRunning(entries);
  final index = running == null ? -1 : entries.lastIndexOf(running);
  if (index < 0) return source;
  final next = [...entries];
  next[index] = ClockEntry(start: next[index].start, end: endIso);
  return setTaskClocked(source, id, next);
}

String replaceTaskText(String source, String id, String text) {
  final call = _locateTaskCall(source, id);
  final quoted = typstString(text);
  final field = _locateTopLevelField(call.source, 'text');
  final replacement = field == null
      ? _appendCallField(
          call.source,
          'text',
          quoted,
          allowed: writableTaskFields,
        )
      : call.source.replaceRange(field.start, field.end, 'text: $quoted');
  return source.replaceRange(call.start, call.end, replacement);
}

/// Structurally reads the top-level string field [name] from a single call's
/// source (e.g. `#tylog.task(...)`). Returns the unescaped string value, or
/// null when the field is absent or its value isn't a double-quoted string
/// literal (e.g. `due: none`).
String? taskField(String callSource, String name) {
  final field = _locateTopLevelField(callSource, name);
  if (field == null) return null;
  final value = callSource.substring(field.valueStart, field.valueEnd);
  final quoted = RegExp(r'^"((?:\\.|[^"\\])*)"$').firstMatch(value);
  if (quoted == null) return null;
  return unescapeTypstString(quoted.group(1)!);
}

/// Locates the single `tylog.task(...)` call whose `id` field equals [id].
///
/// Throws a [StateError] if no task with that id exists, or if more than
/// one task shares the id (rather than silently mutating a random match).
TypstCall _locateTaskCall(String source, String id) {
  final matches = locateTypstCalls(
    source,
    names: const {'tylog.task'},
  ).where((call) => _field(call.source, 'id') == id).toList();
  if (matches.isEmpty) throw StateError('Task $id not found');
  if (matches.length > 1) {
    throw StateError('Duplicate task id "$id" (${matches.length} matches)');
  }
  return matches.single;
}

/// The `[start, end)` byte range of a `name: value` pair, plus the
/// `[valueStart, valueEnd)` range of just the value, as found at the top
/// level of a single Typst call's argument list (depth 1, i.e. directly
/// inside the call's outer parens, outside any string/comment/raw block and
/// outside any nested `(...)`/`[...]`).
class _TopLevelField {
  const _TopLevelField(this.start, this.end, this.valueStart, this.valueEnd);

  final int start;
  final int end;
  final int valueStart;
  final int valueEnd;
}

/// Structurally locates the top-level `name: value` field inside a single
/// call's source (e.g. `#tylog.task(...)`), reusing the same char-scanning
/// primitives as [locateTypstCalls] so strings, comments, raw blocks, and
/// nested parens/brackets can't be mistaken for a field boundary.
///
/// Returns null if the field isn't present at the top level of the call.
_TopLevelField? _locateTopLevelField(String callSource, String name) {
  final open = callSource.indexOf('(');
  if (open < 0) return null;
  var i = open + 1;
  const outerDepth = 1;
  var depth = outerDepth;
  while (i < callSource.length && depth > 0) {
    if (callSource.startsWith('//', i)) {
      final nl = callSource.indexOf('\n', i);
      i = nl < 0 ? callSource.length : nl;
      continue;
    }
    if (callSource.startsWith('/*', i)) {
      i = _skipBlockComment(callSource, i);
      continue;
    }
    final code = callSource.codeUnitAt(i);
    if (code == 34) {
      i = _skipString(callSource, i);
      continue;
    }
    if (code == 96) {
      i = _skipRaw(callSource, i);
      continue;
    }
    if (code == 40 || code == 91) {
      depth++;
      i++;
      continue;
    }
    if (code == 41 || code == 93) {
      depth--;
      i++;
      continue;
    }
    if (depth == outerDepth && _identifierStart(code)) {
      final identStart = i;
      while (i < callSource.length && _identifier(callSource.codeUnitAt(i))) {
        i++;
      }
      final ident = callSource.substring(identStart, i);
      var j = i;
      while (j < callSource.length && _space(callSource.codeUnitAt(j))) {
        j++;
      }
      if (ident != name ||
          j >= callSource.length ||
          callSource.codeUnitAt(j) != 58) {
        continue;
      }
      var k = j + 1;
      while (k < callSource.length && _space(callSource.codeUnitAt(k))) {
        k++;
      }
      final valueStart = k;
      var valueDepth = outerDepth;
      while (k < callSource.length) {
        if (callSource.startsWith('//', k)) {
          final nl = callSource.indexOf('\n', k);
          k = nl < 0 ? callSource.length : nl;
          continue;
        }
        if (callSource.startsWith('/*', k)) {
          k = _skipBlockComment(callSource, k);
          continue;
        }
        final vcode = callSource.codeUnitAt(k);
        if (vcode == 34) {
          k = _skipString(callSource, k);
          continue;
        }
        if (vcode == 96) {
          k = _skipRaw(callSource, k);
          continue;
        }
        if (vcode == 40 || vcode == 91) {
          valueDepth++;
          k++;
          continue;
        }
        if (vcode == 41 || vcode == 93) {
          if (valueDepth == outerDepth) break;
          valueDepth--;
          k++;
          continue;
        }
        if (vcode == 44 && valueDepth == outerDepth) break;
        k++;
      }
      var valueEnd = k;
      while (valueEnd > valueStart &&
          _space(callSource.codeUnitAt(valueEnd - 1))) {
        valueEnd--;
      }
      return _TopLevelField(identStart, valueEnd, valueStart, valueEnd);
    }
    i++;
  }
  return null;
}

bool _identifierStart(int code) =>
    code >= 65 && code <= 90 || code >= 97 && code <= 122 || code == 95;

/// Column id of a task on a board: the `column` property while the status is todo, else the status (W67.A2-10).
String taskColumn(TaskRef task) {
  if (task.status != 'todo') return task.status;
  final column = task.properties['column'];
  return column is String && column.isNotEmpty ? column : 'todo';
}

/// Sets (or, with null, clears) the task `column` property; every other byte stays (W67.A2-10).
String setTaskColumn(String source, String id, String? column) {
  if (column != null && column.isEmpty) {
    throw ArgumentError.value(column, 'column', 'Must not be empty');
  }
  final call = _locateTaskCall(source, id);
  return source.replaceRange(
    call.start,
    call.end,
    _setTaskProperty(
      call.source,
      'column',
      column == null ? null : typstString(column),
    ),
  );
}

/// Sets the task's `parent` property: the id of the task it belongs to, or ''
/// for none (which also switches off a parent that comes from a tag).
String setTaskParent(String source, String id, String parent) =>
    setTaskProperty(source, id, 'parent', parent);

/// Sets the task's property [key], such as a field of its board, or removes
/// it when [value] is null.
String setTaskProperty(String source, String id, String key, String? value) {
  final call = _locateTaskCall(source, id);
  return source.replaceRange(
    call.start,
    call.end,
    _setTaskProperty(
      call.source,
      key,
      value == null ? null : typstString(value),
    ),
  );
}
