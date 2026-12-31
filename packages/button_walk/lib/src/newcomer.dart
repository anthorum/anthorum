// The newcomer role: a model gets one goal in a person's words and sees only
// the screen. This half asks the model and counts; newcomer_desk.dart is the
// half inside the running app. They talk through files in the run's folder.
// No Flutter here.
import 'dart:convert';
import 'dart:io';

import 'package:yaml/yaml.dart';

import 'reviewer.dart';

/// One goal, as a person would say it.
class NewcomerJob {
  NewcomerJob(this.id, this.goal);
  final String id;
  final String goal;
}

/// One kind of new person: how they act, how long they keep trying and what
/// of a screen reaches them.
class NewcomerType {
  NewcomerType(this.id, this.who, this.steps, this.sees);
  final String id;

  /// The whole text the player gets about itself.
  final String who;

  /// Their patience: the app ends the run after that many moves.
  final int steps;

  /// Limits of [screenText]: "words", "long", "pale".
  final Map<String, Object?> sees;
}

/// The kinds of people, and the jobs. The first kind is the one a run plays
/// when none is named.
///
/// The jobs come from the app's file [jobs]; `player`, `steps` and `types` from
/// the [shared] one. The app's file may have those three too: its `player` and
/// `steps` count, its type replaces the shared one of the same id, others come
/// last. `{app}` in what the player is told becomes [app].
({List<NewcomerType> types, List<NewcomerJob> jobs}) readNewcomer(
  File jobs, {
  File? shared,
  String app = 'the app',
}) {
  YamlMap read(File file) => loadYaml(file.readAsStringSync()) as YamlMap;
  final own = read(jobs);
  final base = shared == null ? null : read(shared);
  final frame = ((own['player'] ?? base?['player']) as String).trim();
  final steps = (own['steps'] ?? base?['steps']) as int?;
  // A map keeps the place of a key that is written again.
  final types = {
    for (final yaml in [?base, own])
      for (final type in yaml['types'] as YamlList? ?? const [])
        (type as YamlMap)['id'] as String: type,
  };
  String named(String text) => text.replaceAll('{app}', app);
  return (
    types: [
      for (final MapEntry(key: id, value: type) in types.entries)
        NewcomerType(
          id,
          named('$frame ${(type['how'] as String).trim()}'),
          type['steps'] as int? ?? steps!,
          {...?(type['sees'] as YamlMap?)}.cast<String, Object?>(),
        ),
    ],
    jobs: [
      for (final job in own['jobs'] as YamlList)
        NewcomerJob(
          job['id'] as String,
          named((job['goal'] as String).trim()),
        ),
    ],
  );
}

String _number(int step) => '$step'.padLeft(3, '0');
File stepFile(Directory run, int step) =>
    File('${run.path}/step-${_number(step)}.json');
File moveFile(Directory run, int step) =>
    File('${run.path}/move-${_number(step)}.json');

/// Written when the app has stopped, also when it broke.
File endedFile(Directory run) => File('${run.path}/ended');
String stepPicture(int step) => 'step-${_number(step)}.png';

/// Written beside and renamed: the other side never reads half a file.
void writeWhole(File file, Object? json) => (File(
  '${file.path}.part',
)..writeAsStringSync(jsonEncode(json))).renameSync(file.path);

const newcomerMoves = '''
  tap <n>             tap thing n
  hold <n>            press and hold thing n
  type <n> <text>     tap the field n and type the text
  scroll down         (or up, left, right) swipe the page; "scroll left <n>" swipes thing n
  back                the phone's back button
  home                the phone's home screen
  done <answer>       you have what you wanted
  giveup <why>        you stop trying
After every move write | and how this screen left you, before you moved:
  clear, slightly (a bit confusing) or very (very confusing, a guess)''';

/// People get stuck where a model only wonders: it finishes nearly everything,
/// but it can say which screens confuse, and those are where people fail
/// (Synthetic Cognitive Walkthrough, arXiv 2512.03568).
const _feelings = ['clear', 'slightly', 'very'];

/// What the player gets to read about a screen, beside its picture. It does
/// not say what can be tapped: a person can't see that either. [sees] takes
/// away what this kind of person does not take in:
///   {"words": 2}    the first two words of each thing
///   {"long": 8}     no word of more than eight letters
///   {"pale": false} nothing grey
///   {"reach": 30}   nothing in the top 30 % of the screen (one thumb)
///   {"finger": 44}  nothing to press that is smaller than 44 points
///   {"hears": true} no picture: each thing by the name a screen reader says
/// The numbers stay, and but for "hears" so does the picture: a limit here is
/// a strong hint to the player, not a wall.
String screenText(
  Map<String, Object?> step, {
  Map<String, Object?> sees = const {},
}) {
  final things = (step['things'] as List).cast<Map<String, Object?>>();
  final hears = sees['hears'] == true;
  String words(Map<String, Object?> thing) {
    if (hears) {
      final name = '${thing['name'] ?? thing['words']}'.trim();
      return name.isEmpty ? '"button" (it has no name)' : '"$name"';
    }
    if (sees['reach'] case final int top when (thing['y']! as int) < top) {
      return '[too high for your thumb]';
    }
    if (thing['words'] == '') return '[a small picture, no words]';
    if (sees['pale'] == false && thing['grey'] == true) {
      return '[too pale for you to read]';
    }
    var words = '${thing['words']}'.split(' ');
    if (sees['long'] case final int most) {
      words = [
        for (final word in words)
          word.replaceAll(RegExp(r'[^\p{L}]', unicode: true), '').length > most
              ? '…'
              : word,
      ];
    }
    if (sees['words'] case final int most when words.length > most) {
      words = [...words.take(most), '…'];
    }
    return '"${words.join(' ')}"';
  }

  String size(Map<String, Object?> thing) =>
      switch ((sees['finger'], thing['size'])) {
        (final int least, final int size) when size < least =>
          ', too small for your finger: you hit it one time in two',
        _ => '',
      };

  return [
    if (step['note'] case final String note) '($note)',
    hears
        ? 'Your phone reads the screen to you, in this order (number, what it says):'
        : 'On the screen now (number, words, where from the left and the top in %):',
    for (final (i, thing) in things.indexed)
      '${i + 1}. ${words(thing)}'
          '${hears ? '' : ' at ${thing['x']},${thing['y']}'}'
          '${thing['field'] == true ? ', a place to type' : ''}'
          '${thing['on'] == true ? ', marked' : ''}'
          '${thing['grey'] == true && !hears ? ', grey' : ''}'
          '${size(thing)}',
  ].join('\n');
}

/// "tap 3" as the app's half reads it; throws [FormatException] with what is
/// wrong. [things] is how many the screen has.
Map<String, Object?> parseMove(String line, int things) {
  final bar = line.lastIndexOf('|');
  if (bar >= 0) {
    final felt = line.substring(bar + 1).trim().toLowerCase();
    if (!_feelings.contains(felt)) {
      throw const FormatException('after | clear, slightly or very');
    }
    return {..._move(line.substring(0, bar), things), 'felt': felt};
  }
  final last = line.trim().split(RegExp(r'\s+')).last;
  // Without the bar the word would be typed into the app.
  if (last != line.trim() && _feelings.contains(last.toLowerCase())) {
    throw FormatException('put | before "$last"');
  }
  return _move(line, things);
}

Map<String, Object?> _move(String line, int things) {
  final words = line.trim().split(RegExp(r'\s+'));
  int thing(String? word) {
    final n = int.tryParse(word?.replaceAll(RegExp(r'[^\d]'), '') ?? '');
    if (n == null || n < 1 || n > things) {
      throw FormatException('there is no thing "${word ?? ''}"');
    }
    return n;
  }

  final rest = words.length < 2 ? '' : words.sublist(1).join(' ');
  switch (words.first.toLowerCase()) {
    case final how && ('tap' || 'hold'):
      return {'do': how, 'n': thing(words.elementAtOrNull(1))};
    case 'type':
      final text = words.length < 3 ? '' : words.sublist(2).join(' ');
      if (text.isEmpty) throw const FormatException('type <n> <text>');
      return {'do': 'type', 'n': thing(words[1]), 'text': text};
    case 'scroll':
      final way = words.elementAtOrNull(1)?.toLowerCase();
      if (!const {'down', 'up', 'left', 'right'}.contains(way)) {
        throw const FormatException('scroll down, up, left or right');
      }
      return {
        'do': 'scroll',
        'way': way,
        if (words.length > 2) 'n': thing(words[2]),
      };
    case final how && ('back' || 'home'):
      return {'do': how};
    case 'done':
      return {'do': 'done', 'say': rest};
    case 'giveup' || 'give':
      return {'do': 'giveup', 'say': rest};
  }
  throw FormatException('not a move: "$line"');
}

/// The next screen, or null when the app has ended.
Future<Map<String, Object?>?> waitForStep(
  Directory run,
  int step, {
  Future<int>? ended,
  Duration patience = const Duration(minutes: 10),
}) async {
  var over = false;
  if (ended != null) ended.then((_) => over = true).ignore();
  final clock = Stopwatch()..start();
  while (clock.elapsed < patience) {
    final file = stepFile(run, step);
    if (file.existsSync()) {
      return jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    }
    if (over || endedFile(run).existsSync()) return null;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  return null;
}

/// The number of the screen that waits for a move.
int currentStep(Directory run) {
  var step = 0;
  while (stepFile(run, step + 1).existsSync()) {
    step++;
  }
  return step;
}

/// Plays a run to its end: each screen is one question to [player], with what
/// it did before in words. The app counts; this only asks.
Future<void> playNewcomer(
  Directory run,
  Reviewer player, {
  required String who,
  required String goal,
  required Future<int> ended,
  Map<String, Object?> sees = const {},
}) async {
  final system =
      '$who\n\nEach time you get the picture of your phone and the things on '
      'it. Answer with two lines and nothing else. The first says in a few '
      'words what you think. The second is one move:\n$newcomerMoves';
  final before = <String>[];
  for (var step = 1; ; step++) {
    final screen = await waitForStep(run, step, ended: ended);
    if (screen == null) return;
    final things = (screen['things'] as List).length;
    Map<String, Object?>? move;
    var wrong = '';
    for (var tries = 0; move == null && tries < 3; tries++) {
      final answer = await player.ask(
        system,
        'What you want: $goal\n\n'
        '${before.isEmpty ? '' : 'What you did so far:\n${before.join('\n')}\n\n'}'
        '${screenText(screen, sees: sees)}$wrong',
        File('${run.path}/${stepPicture(step)}'),
      );
      final lines = [
        for (final line in answer.trim().split('\n'))
          if (line.trim().isNotEmpty) line.trim(),
      ];
      if (lines.isEmpty) continue;
      try {
        move = {
          ...parseMove(
            lines.last.replaceAll(RegExp('^[`*> ]+|[`*]+\$'), ''),
            things,
          ),
          'think': lines.take(lines.length - 1).join(' '),
        };
        before.add('$step. ${move['think']} -> ${_said(move, screen)}');
      } on FormatException catch (error) {
        wrong = '\n\n(${error.message}. Two lines: a thought, then one move.)';
      }
    }
    writeWhole(
      moveFile(run, step),
      move ?? {'do': 'giveup', 'say': 'the player gave no move'},
    );
  }
}

String _said(Map<String, Object?> move, Map<String, Object?> screen) {
  final n = move['n'] as int?;
  final words = n == null
      ? ''
      : ' "${((screen['things'] as List)[n - 1] as Map)['words']}"';
  return '${move['do']}${move['way'] == null ? '' : ' ${move['way']}'}$words'
      '${move['text'] == null ? '' : ': ${move['text']}'}';
}

/// The screens of [run] that were very confusing, by their first words.
List<String> _lostAt(Directory run) => [
  for (var step = 1; stepFile(run, step).existsSync(); step++)
    if (moveFile(run, step).existsSync())
      if (jsonDecode(moveFile(run, step).readAsStringSync()) case {
        'felt': 'very',
      })
        '$step: ${[for (final thing in (jsonDecode(stepFile(run, step).readAsStringSync()) as Map)['things'] as List)
          if ((thing as Map)['words'] != '') thing['words']].take(3).join(' / ')}',
];

String _typeOf(Directory run) {
  final config = File('${run.path}/config.json');
  if (!config.existsSync()) return '';
  return '${(jsonDecode(config.readAsStringSync()) as Map)['type'] ?? ''}';
}

/// One line per run of [folder] (its outcome.json, at any depth).
String newcomerReport(Directory folder) {
  final runs = [
    for (final file in folder.listSync(recursive: true).whereType<File>())
      if (file.path.endsWith('outcome.json'))
        (
          file.parent.path.substring(folder.path.length).replaceAll(r'\', '/'),
          {
            ...jsonDecode(file.readAsStringSync()) as Map<String, Object?>,
            'type': _typeOf(file.parent),
            'lostAt': _lostAt(file.parent).join('; '),
          },
        ),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  String cell(Object? text) =>
      '${text ?? ''}'.replaceAll('|', '/').replaceAll('\n', ' ');
  const columns = {
    'type': 'As',
    'end': 'Said',
    'taps': 'Taps',
    'turnedBack': 'Turned back',
    'nothing': 'Nothing happened',
    'seconds': 'Seconds',
    'lostAt': 'Very confusing',
    'lastScreen': 'Last screen',
    'say': 'Why',
  };
  return [
    '| Run | Job | Finished | ${columns.values.join(' | ')} |',
    '|${'---|' * (columns.length + 3)}',
    for (final (name, run) in runs)
      '| ${[name, run['job'], run['finished'] == true ? 'yes' : 'no', for (final key in columns.keys) run[key]].map(cell).join(' | ')} |',
    '',
  ].join('\n');
}
