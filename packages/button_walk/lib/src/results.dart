// What a run wrote, read back: for going on after a crash and for the report.
// No Flutter here: bin/button_walk.dart runs on plain Dart.
import 'dart:convert';
import 'dart:io';

typedef Event = Map<String, Object?>;

List<Event> readEvents(File file) => [
  if (file.existsSync())
    for (final line in file.readAsLinesSync()) ?_event(line),
];

Event? _event(String line) {
  try {
    return jsonDecode(line) as Event;
  } on FormatException {
    return null; // cut off when the app died
  }
}

/// The presses that are done, and those that ended the app: both are not
/// pressed again.
Set<String> pressedIds(List<Event> events) => {
  for (final event in events)
    if (event case {'event': 'press' || 'done', 'id': final String id}) id,
};

/// The ways to the pages that are not finished yet. A page that two starts in
/// a row got nothing out of is given up, so that a run always ends.
List<List<Object?>> openPages(List<Event> events) {
  final ways = <String, List<Object?>>{};
  final idle = <String, int>{};
  final complete = <String>{};
  // The names of the pages start again with the app.
  var names = <Object?, String>{};
  for (final event in events) {
    final way = names[event['page']];
    switch (event['event']) {
      case 'start':
        names = {};
      case 'page':
        final path = event['path'] as List<Object?>;
        final key = names[event['page']] = jsonEncode(path);
        ways.putIfAbsent(key, () => path);
      case 'visit' when way != null:
        idle[way] = (idle[way] ?? 0) + 1;
      case 'done' when way != null:
        idle[way] = 0;
      case 'complete' when way != null:
        complete.add(way);
    }
  }
  return [
    for (final MapEntry(key: way, value: path) in ways.entries)
      if (!complete.contains(way) && (idle[way] ?? 0) < 2) path,
  ];
}

/// The ways to the pages of these classes, for a run of only what a fix
/// changed.
List<Object?> waysTo(List<Event> events, List<String> classes) => [
  for (final event in events)
    if (event['event'] == 'page' &&
        (event['kind'] as String)
            .split('|')
            .first
            .split('>')
            .any(classes.contains))
      event['path'],
];

/// Presses that were begun and never came back: the app died there.
List<Event> deaths(List<Event> events) {
  final dead = <Event>[];
  Event? open;
  for (final event in events) {
    if (event['event'] == 'press') {
      if (open != null) dead.add(open);
      open = event;
    } else if (event['event'] == 'done' || event['event'] == 'report') {
      open = null;
    }
  }
  return [...dead, ?open];
}

/// Checks and presses with a wrong result, from every start of the run: the
/// last report knows only its own.
List<String> problems(List<Event> events) {
  final out = <String>[];
  var checking = false;
  for (final event in events) {
    switch (event['event']) {
      case 'start':
        if (checking) {
          out.add('CHECK: the app died or hung in the checks before the walk');
        }
        checking = event['checks'] == true;
      case 'checks':
        checking = false;
        for (final MapEntry(:key, :value) in (event['checks'] as Map).entries) {
          if (value != null) out.add('CHECK $key: $value');
        }
      case 'report':
        checking = false;
      case 'done' when (event['result'] as String).startsWith('PROBLEM'):
        out.add('${_at(event)}: ${event['result']}');
    }
  }
  if (checking) out.add('CHECK: the checks before the walk did not end');
  return out;
}

String _at(Event event) =>
    '${(event['id'] as String).split('\t').first}: ${event['label']}';

/// Pages that could not be opened again and were not finished later, with the
/// reason.
List<String> lostPages(List<Event> events) {
  final kinds = <String, Object?>{};
  final lost = <String, String>{};
  var start = 0;
  for (final event in events) {
    final page = '$start ${event['page']}';
    switch (event['event']) {
      case 'start':
        start++;
      case 'page':
        kinds[page] = event['kind'];
      case 'done':
        lost.remove(page);
      case 'unreached' when event.containsKey('page'):
        lost[page] =
            '${kinds[page] ?? event['page']}: '
            '${event['why'] ?? 'no reason noted'}';
    }
  }
  return lost.values.toList();
}

/// The numbers and lists of a run, all its starts added up.
class RunResult {
  RunResult(this.events) {
    final done = <String>{};
    final missing = <String, String>{};
    final alike = <String, String>{};
    var part = 0; // milliseconds of this start so far
    for (final event in events) {
      if (event['ms'] case final int ms) part = ms;
      switch (event['event']) {
        case 'start':
          starts++;
          seconds += part ~/ 1000;
          part = 0;
        case 'page':
          final kind = '${event['kind']}';
          pages.add(kind);
          classes.addAll(
            kind.split('|').first.split('>').where((name) => name.isNotEmpty),
          );
        case 'done':
          presses++;
          done.add(event['id'] as String);
        case 'error':
          // Riverpod and Flutter name an object by a hash, new on each run.
          errors.putIfAbsent(
            '${event['error']}'.replaceAll(RegExp(r'#[0-9a-f]{5}\b'), ''),
            () => event,
          );
        case 'report':
          ended = event['finished'] == true;
          part = (event['seconds'] as int) * 1000;
          // An older run may lack some of these, or have them as lists.
          Iterable<String> all(String name) => switch (event[name]) {
            final List<Object?> list => list.cast(),
            _ => const [],
          };
          Map<String, String> texts(String name) => switch (event[name]) {
            final Map<String, Object?> map => map.cast(),
            _ => const {},
          };
          seen.addAll(all('seenNames'));
          pressed.addAll(all('pressedNames'));
          classes.addAll(all('pageClasses'));
          unreadable.addAll(all('unreadable'));
          missing.addAll(texts('missing'));
          alike.addAll(texts('alike'));
          if (event['seenNames'] == null) {
            pressed.addAll(done.map(_name));
            _buttons = event['buttons'] as int?;
          }
      }
    }
    seconds += part ~/ 1000;
    final left = {
      for (final MapEntry(:key, :value) in missing.entries)
        if (!done.contains(key)) key: value,
    };
    this.missing = [
      for (final MapEntry(:key, :value) in left.entries)
        if (!pressed.contains(_name(key))) value,
    ];
    elsewhere = [
      for (final MapEntry(:key, :value) in left.entries)
        if (pressed.contains(_name(key))) value,
    ];
    this.alike = [
      for (final MapEntry(:key, :value) in alike.entries)
        if (!pressed.contains(key)) value,
    ];
  }

  /// The same button on any page: the id without the page and the column.
  static String _name(String id) {
    final [_, key, how] = id.split('\t');
    return '${key.substring(0, key.lastIndexOf('|'))}|$how';
  }

  final List<Event> events;

  /// The last start came to its own end: nothing reachable is left.
  bool ended = false;

  /// Of a run by the first version, which gave no names.
  int? _buttons;
  int starts = 0;
  int seconds = 0;
  int presses = 0;

  /// Different buttons and fields, by name.
  final seen = <String>{};
  final pressed = <String>{};
  final pages = <String>{};
  final errors = <String, Event>{};
  final classes = <String>{};
  final unreadable = <String>{};

  /// Never pressed, and not pressed on this page but on another.
  late final List<String> missing;
  late final List<String> elsewhere;
  late final List<String> alike;

  Map<String, Object?> get numbers => {
    'finished': ended,
    'seconds': seconds,
    'presses': presses,
    'buttons': _buttons ?? seen.length,
    'pressed': pressed.length,
    'pages': pages.length,
    'starts': starts,
    'deaths': deaths(events).length,
    'errors': errors.length,
    'problems': problems(events).length,
    'missing': missing.length,
    'elsewhere': elsewhere.length,
    'unreadable': unreadable.length,
  };

  /// [before]: an earlier run, to say what is new. [allPages]: the page classes
  /// in the app's code, to say which the walk never came to: a walk that ends
  /// is not proof that it saw everything.
  String report({RunResult? before, Set<String> allPages = const {}}) {
    final out = StringBuffer(
      '${ended ? 'Finished' : 'NOT finished'}: ${pressed.length} of '
      '${seen.length} different buttons and fields pressed, $presses presses '
      'in ${(seconds / 60).toStringAsFixed(1)} min '
      '(${presses * 60 ~/ (seconds == 0 ? 1 : seconds)} a minute), '
      '${pages.length} pages, $starts ${starts == 1 ? 'start' : 'starts'}\n',
    );
    final unseen = allPages.difference(classes);
    if (allPages.isNotEmpty) {
      out.write(
        '${allPages.length - unseen.length} of ${allPages.length} page classes '
        'in the code were seen\n',
      );
    }
    void list(String title, Iterable<String> items) {
      if (items.isEmpty) return;
      out.write('\n$title (${items.length}):\n');
      for (final item in items) {
        out.write('- $item\n');
      }
    }

    String error(Event e) =>
        '${e['error']} (after ${e['after']})'
        '${(e['frames'] as List).isEmpty ? '' : '\n  ${(e['frames'] as List).first}'}';
    if (before != null) {
      out.write(
        '\nBefore: ${before.pressed.length} of ${before.numbers['buttons']} '
        'pressed, '
        '${(before.seconds / 60).toStringAsFixed(1)} min, '
        '${before.errors.length} errors\n',
      );
      list('New errors', [
        for (final MapEntry(:key, :value) in errors.entries)
          if (!before.errors.containsKey(key)) error(value),
      ]);
      list('Pages seen before, not now', before.classes.difference(classes));
      list('Pressed before, not now', before.pressed.difference(pressed));
    }
    list('The app died after', deaths(events).map(_at));
    list('Errors', errors.values.map(error));
    list('Problems', problems(events));
    list('Pages never seen', unseen.toList()..sort());
    list('Not pressed', missing);
    list('Not pressed here, but on another page', elsewhere);
    list('Left out as like the others', alike);
    list('Pages not opened again', lostPages(events));
    list("A screen reader can't press or name", unreadable);
    return '$out';
  }
}

/// The widget classes in [folder] whose name matches [pattern].
Set<String> pageClassesIn(Directory folder, RegExp pattern) => {
  for (final file in folder.listSync(recursive: true))
    if (file is File && file.path.endsWith('.dart'))
      for (final match in RegExp(
        r'^class (\w+) extends \w*Widget\b',
        multiLine: true,
      ).allMatches(file.readAsStringSync()))
        if (pattern.hasMatch(match.group(1)!)) match.group(1)!,
};
