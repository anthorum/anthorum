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

/// What a run of only the rest needs: the ways to the pages where a run left
/// buttons or that it could not open again, and the presses of all other pages,
/// which are done. [unseen]: page classes it never came to, each by the door
/// of its name. [words]: see [wordsIn]; a control with one of them that was
/// taken for a row of a list is left too.
({List<Object?> starts, List<String> finished}) restOf(
  List<Event> events, {
  Set<String> unseen = const {},
  Set<String> words = const {},
}) {
  final result = RunResult(events);
  final left = {
    ...result.missingPages,
    for (final MapEntry(key: name, value: text) in result.alikeByName.entries)
      if (isOwn(name.split('|')[1], words)) _base(text.split(': ').first),
    ...lostPages(events).map((text) => _base(text.split(': ').first)),
  };
  final ways = <String, Object?>{
    for (final event in events)
      if (event['event'] == 'page' && left.contains(_base('${event['kind']}')))
        jsonEncode(event['path']): event['path'],
  };
  return (
    starts: [
      ...ways.values,
      for (final name in unseen.toList()..sort())
        [
          ['door|$name', 'tap'],
        ],
    ],
    finished: [
      for (final id in pressedIds(events))
        if (!left.contains(id.split('\t').first)) id,
    ],
  );
}

/// A page's kind without what is selected on it, as in the id of a press.
String _base(String kind) {
  final parts = kind.split('|');
  return [
    parts.first,
    '',
    if (parts.length > 2 && parts.last.startsWith('over:')) parts.last,
  ].join('|');
}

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
      case 'dead':
        out.add('${event['text']}');
    }
  }
  if (checking) out.add('CHECK: the checks before the walk did not end');
  return out;
}

String _at(Event event) =>
    '${(event['id'] as String).split('\t').first}: ${event['label']}';

/// Buttons that changed nothing on screen wherever they were tapped. Most are
/// right (the tab that is open already), so they are listed and no problem.
Map<String, String> didNothing(List<Event> events) {
  final nothing = <String, String>{};
  final works = <String>{};
  for (final event in events) {
    if (event['event'] != 'done' || event['how'] != 'tap') continue;
    final name = RunResult._name(event['id'] as String);
    if (event['result'] == 'no change') {
      nothing.putIfAbsent(name, () => _at(event));
    } else {
      works.add(name);
    }
  }
  return nothing..removeWhere((name, _) => works.contains(name));
}

/// Pages that could not be opened again and were not finished later, with the
/// reason.
List<String> lostPages(List<Event> events) {
  // By the way to it: the names of the pages start again with the app.
  var pages = <Object?, Event>{};
  String way(Object? page) => jsonEncode(pages[page]?['path'] ?? page);
  final lost = <String, String>{};
  for (final event in events) {
    switch (event['event']) {
      case 'start':
        pages = {};
      case 'page':
        pages[event['page']] = event;
      case 'done':
        lost.remove(way(event['page']));
      case 'unreached' when event.containsKey('page'):
        lost[way(event['page'])] =
            '${pages[event['page']]?['kind'] ?? event['page']}: '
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
          errors.putIfAbsent(_sameError('${event['error']}'), () => event);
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
          // What an earlier start left and this one says nothing about.
          missing.updateAll(
            (_, line) => line.endsWith(_notAgain) ? line : '$line$_notAgain',
          );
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
    _left = left;
    for (final id in done.followedBy(left.keys)) {
      (places[_name(id)] ??= {}).add(_place(id));
    }
    this.missing = [
      for (final MapEntry(:key, :value) in left.entries)
        if (!pressed.contains(_name(key))) value,
    ];
    missingPages = {
      for (final key in left.keys)
        if (!pressed.contains(_name(key))) key.split('\t').first,
    };
    elsewhere = [
      for (final MapEntry(:key, :value) in left.entries)
        if (pressed.contains(_name(key))) value,
    ];
    alikeByName = {
      for (final MapEntry(:key, :value) in alike.entries)
        if (!pressed.contains(key)) key: value,
    };
  }

  /// An error without what is new on each run: the hash that Riverpod and
  /// Flutter name an object by, addresses, UUIDs, times and temporary folders.
  static String _sameError(String error) => error.replaceAll(
    RegExp(
      r'#[0-9a-f]{5}\b'
      r'|\b0x[0-9a-f]+\b'
      r'|\b[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}\b'
      r'|\b\d{4}-\d\d-\d\d[T ]\d\d:\d\d(:\d\d(\.\d+)?)?Z?'
      r'|\b\d{10,}\b'
      r'''|(/private)?(/var/folders|/tmp)/[^\s'",)]*''',
      caseSensitive: false,
    ),
    '',
  );

  static const _notAgain = '; the next start did not come to it';

  /// The same button on any page: the id without the page and the column.
  /// Each button and field with the pages it was found on (their classes), as
  /// far as it was pressed or is named as left.
  final places = <String, Set<String>>{};

  /// What became of the buttons of [before], after a page was built anew. The
  /// words on a button are what says that it is the same one. [words]: see
  /// [wordsIn], those of the code then and now; when given, only the app's own
  /// controls count, not the user's things in a list.
  ({
    List<String> moved,
    List<String> gone,
    List<String> unpressed,
    List<String> added,
  })
  changedSince(RunResult before, {Set<String> words = const {}}) {
    bool counts(String name) =>
        words.isEmpty || isOwn(name.split('|')[1], words);
    // A dialog or menu over a page has another name on a computer.
    Set<String> bare(Set<String> pages) => {
      for (final page in pages) page.split(' (').first.split('>').last,
    };
    String on(Set<String> pages) => (bare(pages).toList()..sort()).join(', ');
    return (
      moved: [
        for (final MapEntry(key: name, value: old) in before.places.entries)
          if (places[name] case final now?
              when counts(name) && bare(now).intersection(bare(old)).isEmpty)
            '$name: ${on(old)} -> ${on(now)}',
      ],
      gone: [
        for (final MapEntry(key: name, value: old) in before.places.entries)
          if (counts(name) && !places.containsKey(name) && !seen.contains(name))
            '$name: ${on(old)}',
      ],
      unpressed: [
        for (final name in before.pressed.difference(pressed))
          if (counts(name) && seen.contains(name)) name,
      ],
      added: [
        for (final MapEntry(key: name, value: now) in places.entries)
          if (counts(name) &&
              !before.places.containsKey(name) &&
              !before.seen.contains(name))
            '$name: ${on(now)}',
      ],
    );
  }

  /// The list to keep: one line per button and page, tab separated, with what
  /// a press did or why there was none.
  String buttonList() {
    final lines = <String, String>{};
    void add(String id, String result) {
      final [_, key, how] = id.split('\t');
      final [kind, ...name] = key.split('|')..removeLast();
      lines[id] = [
        for (final cell in [_place(id), kind, how, name.join('|'), result])
          cell.replaceAll(RegExp(r'\s+'), ' ').trim(),
      ].join('\t');
    }

    for (final MapEntry(key: id, value: why) in _left.entries) {
      add(id, 'NOT PRESSED: ${why.split('): ').last}');
    }
    for (final event in events) {
      if (event case {'event': 'done', 'id': final String id}) {
        add(id, '${event['result']}');
      }
    }
    return [
      'page\tkind\thow\tbutton\tresult',
      ...lines.values.toSet().toList()..sort(),
      '',
    ].join('\n');
  }

  /// The page class of a press, with the dialog or menu over it.
  static String _place(String id) {
    final parts = id.split('\t').first.split('|');
    final over = parts.last.startsWith('over:') ? parts.last.substring(5) : '';
    return over.isEmpty ? parts.first : '${parts.first} ($over)';
  }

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

  late final Map<String, String> _left;

  /// Never pressed, and not pressed on this page but on another.
  late final List<String> missing;

  /// The pages of [missing], as in the ids of their presses.
  late final Set<String> missingPages;
  late final List<String> elsewhere;
  late final Map<String, String> alikeByName;
  Iterable<String> get alike => alikeByName.values;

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
  /// [words]: see [changedSince].
  String report({
    RunResult? before,
    Set<String> allPages = const {},
    Set<String> words = const {},
  }) {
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
      final silent = didNothing(before.events);
      list('Did nothing, and did something or was not there before', [
        for (final MapEntry(:key, :value) in didNothing(events).entries)
          if (!silent.containsKey(key)) value,
      ]);
      list('Pages seen before, not now', before.classes.difference(classes));
      if (before.places.isNotEmpty) {
        final change = changedSince(before, words: words);
        list('Same button, on another page now', change.moved);
        list('No longer there', change.gone);
        list('Still there, pressed before, not now', change.unpressed);
        list('New since then', change.added);
      } else {
        list('Pressed before, not now', before.pressed.difference(pressed));
      }
    }
    list('The app died after', deaths(events).map(_at));
    list('Errors', errors.values.map(error));
    list('Problems', problems(events));
    list('Changed nothing on screen', didNothing(events).values);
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

/// The words of the app itself: what its code in [folder] writes as text. A
/// button that says one of them is a control, not one of the user's things.
Set<String> wordsIn(Directory folder) => {
  for (final file in folder.listSync(recursive: true))
    if (file is File && file.path.endsWith('.dart'))
      for (final match in RegExp(
        r"'([A-Z][^'\$\\\n]{2,59})'",
      ).allMatches(file.readAsStringSync()))
        match[1]!,
};

/// True when [label] is one of [words], also with a number in brackets after
/// it: "Load more (12)".
bool isOwn(String label, Set<String> words) =>
    words.contains(label) || words.contains(label.split(' (').first);
