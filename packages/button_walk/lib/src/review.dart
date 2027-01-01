// The review of the pictures: one walk left shots/shots.jsonl, the model is
// asked closed questions about each page, once for all roles. No Flutter here.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'look.dart';
import 'results.dart';
import 'reviewer.dart';
import 'roles.dart';

/// Change it when the prompt changes: kept answers are asked again.
const promptVersion = 2;

typedef Shot = Map<String, Object?>;

/// The pages of a run. Lines of errors have no elements and are left out.
List<Shot> readShots(File file) => [
  for (final line in readEvents(file))
    if (line['elements'] is List) line,
];

List<Map<String, Object?>> _maps(Object? list) => [
  if (list is List)
    for (final one in list)
      if (one is Map) one.cast<String, Object?>(),
];

/// The questions of all roles for a page: not those that code answers, that one
/// picture can't answer, or that are in [without].
List<(Role, Check)> questionsFor(
  RoleBook book,
  Shot shot, {
  Set<String> without = const {},
}) {
  final platform = shot['platform'] ?? 'phone';
  final asked = <String>{};
  return [
    for (final role in book.roles)
      if (role.runsOn.contains(platform))
        for (final check in role.checks)
          if (check.measured == null &&
              check.still &&
              !without.contains(check.id) &&
              (check.only ?? platform) == platform &&
              asked.add(check.id))
            (role, check),
  ];
}

List<List<T>> batches<T>(List<T> all, int most) => [
  for (var i = 0; i < all.length; i += most)
    all.sublist(i, min(i + most, all.length)),
];

/// The questions with who asks them.
String questionBlock(RoleBook book, List<(Role, Check)> batch) {
  final roles = {for (final (role, _) in batch) role};
  final personas = {for (final role in roles) ...book.personasOf(role)};
  return [
    for (final id in personas)
      if (book.personas[id] case final persona?)
        'Persona $id: ${persona.who}'
            '${persona.wordsToAvoid.isEmpty ? '' : ' Words to avoid: ${persona.wordsToAvoid.join(', ')}.'}',
    for (final role in roles) ...[
      '',
      'Asked by ${role.title}: ${role.who}'
          '${book.personasOf(role).isEmpty ? '' : ' (for ${book.personasOf(role).join(', ')})'}',
      for (final (of, check) in batch)
        if (of == role) '- ${check.id}: is this kept? ${check.text}',
    ],
  ].join('\n');
}

String systemPrompt(RoleBook book) =>
    'You review one page of ${book.about}. You get its picture, the numbered '
    'list of its elements, what code has measured, and closed questions. '
    'Answer with a JSON array of only the broken ones, [] when none is: '
    '{"check": "<question id>", "element": <number from the list>, '
    '"evidence": "what you see", "severity": 1-4, "fix": "..."}. '
    'Every finding names one element of the list; for something missing, the '
    'element nearest to where it belongs. Do not repeat what was measured. '
    'Say nothing when unsure. No other text.';

String pagePrompt(Shot shot, String questions) {
  final elements = [
    for (final e in _maps(shot['elements']))
      '${e['n']}. ${e['role']} "${e['label'] ?? ''}" at ${e['x']},${e['y']} '
          '${e['w']}x${e['h']}'
          '${e['selected'] == true ? ' selected' : ''}'
          '${e['enabled'] == false ? ' disabled' : ''}',
  ];
  final measured = [for (final m in _maps(shot['measured'])) _measuredLine(m)];
  return 'Page ${shot['page']}, ${shot['platform']}, '
      '${shot['width']}x${shot['height']} dp'
      '${shot['overlay'] == true ? ', over another page' : ''}.\n'
      'Elements:\n${elements.join('\n')}\n'
      'Measured:\n${measured.isEmpty ? '- nothing' : measured.join('\n')}\n'
      'Questions:\n$questions';
}

/// A fault of dark or large text only has no element number: that number is of
/// another picture.
String _measuredLine(Map<String, Object?> m) {
  final where = switch (m['variant']) {
    'dark' => '"${m['label']}" (dark theme)',
    'large' => '"${m['label']}" (large text)',
    _ => m['element'] == null ? '' : 'element ${m['element']}',
  };
  return '- ${m['check']}${where.isEmpty ? '' : ' $where'}: ${m['what']}';
}

/// The list in a reply; null when there is none, which is not "no findings".
List<Map<String, Object?>>? parseAnswer(String reply) {
  final text = reply.replaceAll(RegExp('<think>.*?</think>', dotAll: true), '');
  final from = text.indexOf('['), to = text.lastIndexOf(']');
  if (from < 0 || to < from) return null;
  try {
    final list = jsonDecode(text.substring(from, to + 1)) as List;
    if (list.any((one) => one is! Map)) return null;
    return _maps(list);
  } on FormatException {
    return null;
  }
}

/// Why a finding is dropped, or null when it stays.
String? dropReason(
  Map<String, Object?> finding,
  Set<String> checks,
  Shot shot,
) {
  if (!checks.contains(finding['check'])) return 'unknown check';
  final element = _element(shot, finding['element']);
  if (element == null) return 'element not on the page';
  final said = '${finding['evidence']}'.toLowerCase();
  final label = '${element['label'] ?? ''}'.trim();
  if (label.isNotEmpty &&
      RegExp(
        r'\b(no|without a|missing) (name|label)\b|unnamed|unlabell?ed',
      ).hasMatch(said)) {
    return 'contradicts a measurement';
  }
  final least = shot['platform'] == 'desktop' ? 24 : 48;
  if ((element['w'] as num? ?? 0) >= least &&
      (element['h'] as num? ?? 0) >= least &&
      RegExp(r'too small|(under|below|smaller than) (48|24)').hasMatch(said)) {
    return 'contradicts a measurement';
  }
  return null;
}

Map<String, Object?>? _element(Shot shot, Object? number) {
  final n = int.tryParse('$number');
  return _maps(shot['elements']).where((e) => e['n'] == n).firstOrNull;
}

/// Kept answers: one line per request, by the look, the questions, the model
/// and the prompt's version.
class Answers {
  Answers(this.file) {
    for (final line in readEvents(file)) {
      (_kept[line['key'] as String] ??= []).add(line);
    }
  }
  final File file;
  final _kept = <String, List<Event>>{};

  List<Map<String, Object?>>? find(String key, List<int>? grid) {
    for (final line in _kept[key] ?? const <Event>[]) {
      final kept = line['grid'] as String?;
      if (sameGrid(kept == null ? null : base64Decode(kept), grid)) {
        return _maps(line['answer']);
      }
    }
    return null;
  }

  void add(String key, List<int>? grid, List<Map<String, Object?>> answer) {
    final line = <String, Object?>{
      'key': key,
      'grid': grid == null ? null : base64Encode(grid),
      'answer': answer,
    };
    (_kept[key] ??= []).add(line);
    file.parent.createSync(recursive: true);
    file.writeAsStringSync('${jsonEncode(line)}\n', mode: FileMode.append);
  }
}

/// What the model said about a list of pages.
class Asked {
  /// By shot id, only of the pages that were reviewed; dropped ones are out.
  final findings = <String, List<Map<String, Object?>>>{};
  final dropped = <String, int>{};

  /// Ids of the pages whose answers were all kept ones.
  final memory = <String>{};

  /// How often the model was called.
  var requests = 0;

  /// Why it ended before the last page.
  String? stopped;
}

/// Asks about each page. [byId]: two pages with one look are still two, as in
/// the trial. [only]: just the request that holds this question of the page,
/// all of them when it names none.
Future<Asked> ask({
  required List<Shot> shots,
  required Directory pictures,
  required RoleBook book,
  required Reviewer reviewer,
  required Answers answers,
  int questions = 12,
  bool byId = false,
  Set<String> without = const {},
  String? Function(Shot)? only,
  void Function(String) log = print,
}) async {
  if (reviewer.uploads && isPrivate(pictures)) {
    throw StateError('${pictures.path} shows real notes: local models only');
  }
  final asked = Asked();
  void drop(String why) => asked.dropped[why] = (asked.dropped[why] ?? 0) + 1;
  final system = systemPrompt(book);
  var failed = 0;
  var answered = false;
  Object? failure;
  var waiting = 0;
  var at = '';
  for (final shot in shots) {
    final name = shot['picture'] as String?;
    final picture = name == null ? null : File('${pictures.path}/$name');
    final shown = picture != null && picture.existsSync() ? picture : null;
    final grid = shown == null ? null : colourGrid(shown);
    final look = '${byId ? shot['id'] : ''}\n${lookText(shot)}';
    final found = <Map<String, Object?>>[];
    var complete = true;
    var remembered = true;
    final requests =
        batches(questionsFor(book, shot, without: without), questions).where((
          b,
        ) {
          final one = only?.call(shot);
          return one == null || b.any((q) => q.$2.id == one);
        }).toList();
    for (final batch in requests) {
      final block = questionBlock(book, batch);
      final key = shortHash(
        '${reviewer.name}\n$promptVersion\n$system\n$block\n$look',
      );
      var answer = answers.find(key, grid);
      if (answer == null) {
        remembered = false;
        try {
          for (var again = 0; answer == null && again < 2; again++) {
            asked.requests++;
            answer = parseAnswer(
              await reviewer.ask(system, pagePrompt(shot, block), shown),
            );
            answered = true;
          }
          failed = 0;
        } on AtLimit catch (limit) {
          asked.stopped = 'the model is at its limit: ${limit.why}';
          return asked;
        } on Waiting catch (desk) {
          waiting++;
          at = desk.folder;
          complete = false;
          continue;
        } catch (error) {
          log('${shot['id']}: not reviewed: $error');
          failure = error;
          complete = false;
          if (++failed == 3) {
            asked.stopped = 'three requests in a row failed: $error';
            return asked;
          }
          break;
        }
        if (answer == null) {
          drop('unreadable answer');
          complete = false;
          continue;
        }
        answers.add(key, grid, answer);
      }
      final checks = {for (final (_, check) in batch) check.id};
      for (final finding in answer) {
        if (dropReason(finding, checks, shot) case final why?) {
          drop(why);
        } else {
          found.add(finding);
        }
      }
    }
    if (!complete) continue;
    asked.findings['${shot['id']}'] = found;
    if (remembered && requests.isNotEmpty) asked.memory.add('${shot['id']}');
    log('${shot['id']} ${shot['page']}: ${found.length} findings');
  }
  if (waiting > 0) {
    asked.stopped = '$waiting questions wait for their answers in $at';
  }
  // A model that is not running is not finished, however few the pages.
  if (!answered && failure != null) {
    asked.stopped = 'the model did not answer: $failure';
  }
  return asked;
}

const _severity = {
  'M-OVERFLOW': 3, 'M-CLOSE': 3, 'M-NAME': 3, //
  'M-SIZE': 2, 'M-CUT': 2, 'M-CONTRAST': 2, 'M-MENU': 2, 'M-WIDE': 2, //
  'M-UNASKED': 2, 'M-FAR': 2, //
  'M-WORD': 1,
};

String findingId(Object? check, Object? page, Object? label) =>
    '$check|$page|${'${label ?? ''}'.replaceAll(RegExp(r'\d'), '').trim()}';

/// One model's share of a review.
class Part {
  Part(this.model, this.questions, this.asked, this.pages, this.seconds);
  final String model;

  /// The ids of the questions that go to it.
  final Set<String> questions;
  final Asked asked;

  /// Ids of the pages it had something to ask about.
  final Set<String> pages;
  final int seconds;

  Set<String> get missed => pages.difference(asked.findings.keys.toSet());
}

/// The questions a model can be asked, by id.
Set<String> _askable(RoleBook book) => {
  for (final role in book.roles)
    for (final check in role.checks)
      if (check.measured == null && check.still) check.id,
};

/// Each question goes to the first model of [models], cheapest first, that the
/// trial trusts for it. Without a trial all go to the first one.
Map<String, Set<String>> route(
  RoleBook book,
  List<String> models,
  Map<String, Object?>? trial,
) {
  final routes = {for (final model in models) model: <String>{}};
  for (final id in _askable(book)) {
    final model = trial == null
        ? models.first
        : models.where((m) => _trusts(trial, m, id)).firstOrNull;
    if (model != null) routes[model]!.add(id);
  }
  return routes;
}

/// The results of one model in trial.json, by question.
Map<String, Object?> _checksOf(Map<String, Object?>? trial, String model) =>
    switch (trial?['models']) {
      final Map models => switch (models[model]) {
        {'checks': final Map checks} => checks.cast<String, Object?>(),
        _ => const {},
      },
      _ => const {},
    };

bool _trusts(Map<String, Object?>? trial, String model, String check) =>
    switch (_checksOf(trial, model)[check]) {
      {'trusted': true} => true,
      _ => false,
    };

/// The numbers and findings of a run: roles.json.
Map<String, Object?> summarize({
  required List<Shot> shots,
  required RoleBook book,
  required List<Part> parts,
  required int seconds,
  Map<String, Object?>? before,
  Map<String, Object?>? trial,
  String? trialFile,
}) {
  final routed = {for (final part in parts) ...part.questions};
  final without = _askable(book).difference(routed);
  final found = <String, Map<String, Object?>>{};
  // [across]: one finding for all page classes.
  void add(Shot shot, Map<String, Object?> one, {bool across = false}) {
    final id = findingId(
      one['check'],
      across ? '' : shot['page'],
      one['label'],
    );
    final finding = found.putIfAbsent(
      id,
      () => {...one, 'id': id, 'page': shot['page'], 'pages': <Object?>[]},
    );
    final pages = finding['pages'] as List<Object?>;
    if (!pages.contains(shot['id'])) pages.add(shot['id']);
    if (across) {
      final classes = (finding['classes'] ??= <Object?>[]) as List<Object?>;
      if (!classes.contains(shot['page'])) classes.add(shot['page']);
    }
    finding['severity'] = max(
      finding['severity'] as int,
      one['severity'] as int,
    );
  }

  String roleOf(Object? check, {bool measured = false}) =>
      book.roles
          .where(
            (role) =>
                role.checks.any((c) => (measured ? c.measured : c.id) == check),
          )
          .firstOrNull
          ?.id ??
      'code';

  for (final shot in shots) {
    for (final m in _maps(shot['measured'])) {
      add(shot, {
        'check': m['check'],
        'role': roleOf(m['check'], measured: true),
        'label': m['label'] ?? _element(shot, m['element'])?['label'] ?? '',
        'severity': _severity[m['check']] ?? 2,
        'evidence':
            '${m['what']}'
            '${m['variant'] == null || m['variant'] == 'base' ? '' : ' (${m['variant']})'}',
        'source': 'measured',
      });
    }
    for (final part in parts) {
      for (final f in part.asked.findings['${shot['id']}'] ?? const []) {
        add(shot, {
          'check': f['check'],
          'role': roleOf(f['check']),
          'label': _element(shot, f['element'])?['label'] ?? '',
          'severity': (int.tryParse('${f['severity']}') ?? 1).clamp(1, 4),
          'evidence': '${f['evidence'] ?? ''}',
          'fix': '${f['fix'] ?? ''}',
          'source': 'model',
          'model': part.model,
          // The trust of a question holds for the model that was tried.
          'trust': _trusts(trial, part.model, '${f['check']}')
              ? 'trusted'
              : 'not tried',
        });
      }
    }
  }

  // Words the personas should not meet: code finds them.
  final words = {
    for (final persona in book.personas.values)
      for (final word in persona.wordsToAvoid) word.toLowerCase(),
  };
  for (final word in words) {
    final whole = RegExp(
      '(?<![\\p{L}\\p{N}_])${RegExp.escape(word)}(?![\\p{L}\\p{N}_])',
      caseSensitive: false,
      unicode: true,
    );
    for (final shot in shots) {
      for (final element in _maps(shot['elements'])) {
        final label = '${element['label'] ?? ''}';
        if (!const {'button', 'header', 'text'}.contains(element['role']) ||
            !whole.hasMatch(label)) {
          continue;
        }
        add(shot, {
          'check': 'M-WORD',
          'role': roleOf('M-WORD', measured: true),
          'label': word,
          'severity': _severity['M-WORD'],
          'evidence': 'in "$label"',
          'source': 'measured',
        }, across: true);
      }
    }
  }

  final earlier = {for (final f in _maps(before?['findings'])) f['id']: f};
  for (final finding in found.values) {
    final verdict = (book.known[finding['id']] as Map?)?['verdict'];
    finding['verdict'] = verdict;
    finding['new'] = _isListed(finding) && !earlier.containsKey(finding['id']);
  }
  final all = found.values.toList()
    ..sort((a, b) {
      final measured = (a['source'] == 'measured' ? 0 : 1).compareTo(
        b['source'] == 'measured' ? 0 : 1,
      );
      return measured != 0
          ? measured
          : (b['severity'] as int).compareTo(a['severity'] as int);
    });
  final listed = all.where(_isListed).toList();

  // Gone only where this run looked again.
  final shotPages = {for (final shot in shots) shot['page']};
  // Of each question, the pages its model looked at again.
  final reviewedPages = {
    for (final part in parts)
      for (final id in part.questions)
        id: {
          for (final shot in shots)
            if (part.asked.findings.containsKey('${shot['id']}')) shot['page'],
        },
  };
  // Questions of this run's pages: asked, or left out and why.
  final asking = <String>{}, notAsked = <String>{}, noPicture = <String>{};
  for (final shot in shots) {
    final platform = shot['platform'] ?? 'phone';
    for (final role in book.roles.where((r) => r.runsOn.contains(platform))) {
      for (final check in role.checks) {
        if (check.measured != null || (check.only ?? platform) != platform) {
          continue;
        }
        (!check.still
                ? noPicture
                : without.contains(check.id)
                ? notAsked
                : asking)
            .add(check.id);
      }
    }
  }
  // A question that is not asked any more says nothing about its findings.
  final gone = [
    for (final f in earlier.values)
      if (!found.containsKey(f['id']) &&
          _isListed(f) &&
          (f['source'] == 'measured'
              ? (f['classes'] as List? ?? [f['page']]).every(shotPages.contains)
              : asking.contains(f['check']) &&
                    reviewedPages[f['check']]!.contains(f['page'])))
        f,
  ];
  final real = all.where((f) => f['verdict'] == 'real').length;
  final wrong = all.where((f) => f['verdict'] == 'false').length;
  final perRole = <String, Map<String, int>>{};
  for (final f in listed) {
    final checks = perRole['${f['role']}'] ??= {};
    checks['${f['check']}'] = (checks['${f['check']}'] ?? 0) + 1;
  }
  final missed = {for (final part in parts) ...part.missed};
  final stops = [
    for (final part in parts)
      if (part.asked.stopped case final why?)
        parts.length == 1 ? why : '${part.model}: $why',
  ];
  // A page nobody looked at makes the run no finished one: the next day would
  // compare with it.
  final stopped = [
    ...stops,
    if (stops.isEmpty && missed.isNotEmpty)
      '${missed.length} of ${shots.length} pages have no usable answer',
  ].join('; ');
  final fromMemory = shots.where((shot) {
    final id = '${shot['id']}';
    final of = parts.where((part) => part.pages.contains(id));
    return of.isNotEmpty && of.every((part) => part.asked.memory.contains(id));
  }).length;
  final dropped = <String, int>{};
  for (final part in parts) {
    for (final MapEntry(:key, :value) in part.asked.dropped.entries) {
      dropped[key] = (dropped[key] ?? 0) + value;
    }
  }
  return {
    'model': parts.map((part) => part.model).join(', '),
    'models': {
      for (final part in parts)
        part.model: {
          'questions': part.questions.intersection(asking).length,
          'pages': part.pages.length,
          'requests': part.asked.requests,
          'seconds': part.seconds,
          'fromMemory': part.asked.memory.length,
          'notReviewed': part.missed.length,
          'stopped': ?part.asked.stopped,
        },
    },
    'trial': ?trialFile,
    'finished': stopped.isEmpty,
    if (stopped.isNotEmpty) 'stopped': stopped,
    'pages': shots.length,
    'reviewed': shots.length - missed.length,
    'fromMemory': fromMemory,
    'notReviewed': missed.length,
    'seconds': seconds,
    'listed': listed.length,
    'new': listed.where((f) => f['new'] == true).length,
    'gone': gone,
    'judgedFalse': wrong,
    'notAsked': notAsked.length,
    'noPicture': noPicture.length,
    'realShare': real + wrong == 0 ? null : real / (real + wrong),
    'dropped': dropped,
    'perRole': perRole,
    'findings': all,
  };
}

/// Not a false finding, and not one that is so by design (`kept`).
bool _isListed(Map<String, Object?> finding) =>
    !const {'false', 'kept'}.contains(finding['verdict']);

/// The numbers of roles.json as rows of a table.
Map<String, String> numberRows(Map<String, Object?> report) {
  final dropped = (report['dropped'] as Map? ?? const {}).entries
      .map((e) => '${e.value} ${e.key}')
      .join(', ');
  return {
    'pages': '${report['pages']}',
    'reviewed': '${report['reviewed']}',
    'from memory': '${report['fromMemory']}',
    'not reviewed': '${report['notReviewed']}',
    'seconds': '${report['seconds']}',
    'findings': '${report['listed']}',
    'new': '${report['new']}',
    'gone': '${(report['gone'] as List?)?.length ?? 0}',
    'judged false': '${report['judgedFalse']}',
    'not asked': '${report['notAsked'] ?? 0}',
    'dropped': dropped.isEmpty ? '0' : dropped,
    'real among judged': switch (report['realShare']) {
      final num share => '${(share * 100).round()}%',
      _ => '-',
    },
  };
}

/// New findings, at most 5 per role, then what is gone.
String findingsText(Map<String, Object?> report) {
  final perRole = <Object?, List<Map<String, Object?>>>{};
  for (final f in _maps(report['findings'])) {
    if (_isListed(f) && f['new'] == true) (perRole[f['role']] ??= []).add(f);
  }
  final gone = _maps(report['gone']);
  return [
    '## New',
    if (perRole.isEmpty) '\nNothing new.',
    for (final MapEntry(key: role, value: findings) in perRole.entries) ...[
      '\n### $role\n',
      for (final f in findings.take(5))
        '- ${f['severity']} `${f['check']}` '
            '${f['source'] == 'measured' ? 'measured' : '${f['model']}, ${f['trust']}'}'
            '${f['verdict'] == 'real' ? ', real' : ''} · ${f['page']} '
            '"${f['label']}": ${f['evidence']}'
            '${'${f['fix'] ?? ''}'.isEmpty ? '' : ' → ${f['fix']}'}'
            ' (${(f['pages'] as List).join(', ')})',
      if (findings.length > 5) '- ${findings.length - 5} more in roles.json',
    ],
    if (gone.isNotEmpty) ...[
      '\n## Gone\n',
      for (final f in gone) '- `${f['check']}` ${f['page']} "${f['label']}"',
    ],
  ].join('\n');
}

String rolesText(Map<String, Object?> report) => [
  '# Role review (${report['model']})\n',
  if (report['stopped'] case final String why)
    'Not finished: $why. The answers are kept: run the same command again.\n',
  '| Number | Value |\n|---|---|',
  for (final MapEntry(:key, :value) in numberRows(report).entries)
    '| $key | $value |',
  '',
  report['trial'] == null
      ? 'No trial.json: every question goes to the first model.\n'
      : 'Trial: ${report['trial']}\n',
  for (final why in (report['questionMismatches'] as List? ?? const []))
    'Not trusted: $why.',
  '| Model | Questions | Pages | Requests | Seconds | From memory | Not reviewed |'
      '\n|---|---|---|---|---|---|---|',
  for (final MapEntry(:key, :value) in (report['models'] as Map).entries)
    '| $key | ${value['questions']} | ${value['pages']} | ${value['requests']} '
        '| ${value['seconds']} | ${value['fromMemory']} '
        '| ${value['notReviewed']} |',
  '',
  if (report['noPicture'] case final int count when count > 0)
    'Never asked, one picture can\'t answer them: $count questions.\n',
  findingsText(report),
  '',
].join('\n');

/// The question each pair of the trial is about.
Map<Object?, String> _planted(List<Shot> pages) => {
  for (final page in pages)
    if (page['fault'] case final String check) page['pair']: check,
};

/// A model's results in trial.json: per question of [open] what was found of
/// the planted faults, how often the good twin was accused, and on how many of
/// the good pages of other pairs it was named ("elsewhere").
Map<String, Object?> trialResult(
  RoleBook book,
  List<Shot> pages,
  Asked asked,
  Set<String> open,
) {
  final planted = _planted(pages);
  final applies = {
    for (final page in pages)
      page['id']: {for (final (_, check) in questionsFor(book, page)) check.id},
  };
  final checks = <String, Object?>{};
  for (final check in planted.values.toSet().where(open.contains)) {
    final count = {
      'planted': 0,
      'found': 0,
      'good': 0,
      'falseAlarms': 0,
      'notReviewed': 0,
      'elsewhere': 0,
      'elsewhereAsked': 0,
    };
    void up(String name) => count[name] = count[name]! + 1;
    for (final page in pages) {
      final own = planted[page['pair']] == check;
      if (!own &&
          (page['fault'] != null || !applies[page['id']]!.contains(check))) {
        continue;
      }
      final findings = asked.findings['${page['id']}'];
      if (findings == null) {
        if (own) up('notReviewed');
        continue;
      }
      // Once per page, however often it was named there.
      final said = findings.any((f) => f['check'] == check);
      final (all, hit) = !own
          ? ('elsewhereAsked', 'elsewhere')
          : page['fault'] == null
          ? ('good', 'falseAlarms')
          : ('planted', 'found');
      up(all);
      if (said) up(hit);
    }
    checks[check] = {
      ...count,
      // Not tried in full: neither trusted nor not.
      if (asked.stopped == null &&
          count['notReviewed'] == 0 &&
          count['planted']! > 0 &&
          count['good']! > 0)
        'trusted':
            count['found'] == count['planted'] &&
            count['falseAlarms'] == 0 &&
            count['elsewhere']! <= 1,
    };
  }
  return {
    'finished': asked.stopped == null,
    'stopped': ?asked.stopped,
    'checks': checks,
  };
}

int trialQuestions(Map<String, Object?>? trial, String model) =>
    ((trial?['models'] as Map?)?[model] as Map?)?['questions'] as int? ?? 12;

String trialText(Map<String, Object?> trial) => [
  for (final MapEntry(key: model, value: result)
      in (trial['models'] as Map).entries) ...[
    '# Trial ($model, ${result['questions'] ?? 12} questions per request)\n',
    if (result['stopped'] case final String why)
      'Not finished: $why. Run the same command again.\n',
    '| Check | Found | False alarms | Elsewhere | Trusted |'
        '\n|---|---|---|---|---|',
    for (final MapEntry(:key, :value) in (result['checks'] as Map).entries)
      '| $key | ${value['found']}/${value['planted']} '
          '| ${value['falseAlarms']}/${value['good']} '
          '| ${value['elsewhere'] ?? '-'}/${value['elsewhereAsked'] ?? '-'} '
          '| ${switch (value['trusted']) {
            true => 'yes',
            false => 'no',
            _ => 'not tried',
          }} |',
    '',
  ],
].join('\n');

Map<String, Object?>? readJson(File file) => file.existsSync()
    ? jsonDecode(file.readAsStringSync()) as Map<String, Object?>
    : null;

/// trial.json: {"models": {name: results}}. A file of one model, as written
/// before, is read as that.
Map<String, Object?>? readTrial(File file) {
  final trial = readJson(file);
  if (trial == null || trial['models'] != null) return trial;
  return {
    'models': {
      trial['model']: {...trial}..remove('model'),
    },
  };
}

/// The trial.json for a run: in its folder, then in each folder up to 3 levels
/// above it, there also in a subfolder trial*, the newest first.
File? findTrial(Directory out) {
  var folder = out.absolute;
  for (var level = 0; level <= 3; level++) {
    final own = File('${folder.path}/trial.json');
    if (own.existsSync()) return own;
    if (level > 0) {
      final found = <File>[];
      try {
        for (final sub in folder.listSync().whereType<Directory>()) {
          final name = sub.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
          final file = File('${sub.path}/trial.json');
          if (name.startsWith('trial') && file.existsSync()) found.add(file);
        }
      } on FileSystemException {
        // A folder above that may not be listed.
      }
      found.sort(
        (a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()),
      );
      if (found.isNotEmpty) return found.first;
    }
    folder = folder.parent;
  }
  return null;
}

void _writeJson(File file, Object? value) => file.writeAsStringSync(
  '${const JsonEncoder.withIndent('  ').convert(value)}\n',
);

/// `roles <out>`: the review of a run's pictures by [reviewers], cheapest
/// first. Null when it has no pictures. [shipped]: the trial.json that comes
/// with the package, for when there is none near the run.
Future<Map<String, Object?>?> reviewRun(
  Directory out, {
  required RoleBook book,
  required List<Reviewer> reviewers,
  Directory? against,
  File? shipped,
  int questions = 12,
  Map<String, int>? questionCounts,
  void Function(String) log = print,
}) async {
  final watch = Stopwatch()..start();
  final folder = Directory('${out.path}/shots');
  final shots = readShots(File('${folder.path}/shots.jsonl'));
  if (shots.isEmpty) return null;
  final runs = out.absolute.parent;
  final file =
      findTrial(out) ?? (shipped?.existsSync() ?? false ? shipped : null);
  final trial = file == null ? null : readTrial(file);
  final mismatches = <String>[];
  final eligible = <String>[];
  for (final r in reviewers) {
    final count = questionCounts?[r.name];
    if (trial != null &&
        count != null &&
        count != trialQuestions(trial, r.name)) {
      mismatches.add(
        '${r.name}: $count questions requested; trial used ${trialQuestions(trial, r.name)}',
      );
    } else {
      eligible.add(r.name);
    }
  }
  final routes = eligible.isEmpty
      ? <String, Set<String>>{}
      : route(book, eligible, trial);
  final answers = Answers(File('${runs.path}/answers.jsonl'));
  final parts = <Part>[];
  for (final reviewer in reviewers) {
    final own = routes[reviewer.name] ?? <String>{};
    final without = _askable(book).difference(own);
    final time = Stopwatch()..start();
    final asked = await ask(
      shots: shots,
      pictures: folder,
      book: book,
      reviewer: reviewer,
      answers: answers,
      questions: trial == null
          ? (questionCounts?[reviewer.name] ?? questions)
          : trialQuestions(trial, reviewer.name),
      without: without,
      log: log,
    );
    final pages = {
      for (final shot in shots)
        if (questionsFor(book, shot, without: without).isNotEmpty)
          '${shot['id']}',
    };
    parts.add(Part(reviewer.name, own, asked, pages, time.elapsed.inSeconds));
  }
  final report = summarize(
    shots: shots,
    book: book,
    parts: parts,
    seconds: watch.elapsed.inSeconds,
    before: against == null
        ? null
        : readJson(File('${against.path}/roles.json')),
    trial: trial,
    trialFile: file?.path,
  );
  report['questionMismatches'] = mismatches;
  _writeJson(File('${out.path}/roles.json'), report);
  File('${out.path}/roles.md').writeAsStringSync(rolesText(report));
  return report;
}

/// `trial <out>`: [reviewers], cheapest first, against the made-up pages of
/// [pages]. Each is asked what none before it is trusted for, or [all]. The
/// results of other models in `<out>/trial.json` stay. "finished" of the result:
/// every model got through what it was asked now.
Future<Map<String, Object?>> runTrial(
  Directory out, {
  required File pages,
  required RoleBook book,
  required List<Reviewer> reviewers,
  int questions = 12,
  bool all = false,
  Map<String, int>? questionCounts,
  int? pageLimit,
  void Function(String) log = print,
}) async {
  final shots = readShots(pages).take(pageLimit ?? 0x7fffffff).toList();
  final planted = _planted(shots);
  // Only the questions these roles ask.
  final ids = {
    for (final shot in shots)
      if (questionsFor(book, shot).any((q) => q.$2.id == planted[shot['pair']]))
        planted[shot['pair']]!,
  };
  out.createSync(recursive: true);
  final file = File('${out.path}/trial.json');
  final models = <String, Object?>{
    if (pageLimit == null)
      ...?readTrial(file)?['models'] as Map<String, Object?>?,
  };
  final trial = <String, Object?>{'models': models};
  final answers = Answers(File('${out.path}/answers.jsonl'));
  final before = <String>[];
  var finished = true;
  for (final reviewer in reviewers) {
    // Not given: as it was tried before.
    final count =
        questionCounts?[reviewer.name] ??
        (models.containsKey(reviewer.name)
            ? trialQuestions(trial, reviewer.name)
            : questions);
    if (models.containsKey(reviewer.name) &&
        trialQuestions(trial, reviewer.name) != count) {
      models.remove(reviewer.name);
    }
    final open = {
      for (final id in ids)
        if (all || !before.any((model) => _trusts(trial, model, id))) id,
    };
    before.add(reviewer.name);
    if (open.isEmpty) continue;
    final asked = await ask(
      // Every good page, so that "elsewhere" is measured.
      shots: [
        for (final shot in shots)
          if (shot['fault'] == null || open.contains(shot['fault'])) shot,
      ],
      pictures: pages.parent,
      book: book,
      reviewer: reviewer,
      answers: answers,
      questions: count,
      byId: true,
      without: _askable(book).difference(open),
      only: (shot) => shot['fault'] as String?,
      log: log,
    );
    if (asked.stopped != null) finished = false;
    final result = trialResult(book, shots, asked, open);
    models[reviewer.name] = {
      ...result,
      'questions': count,
      'checks': {
        ..._checksOf(trial, reviewer.name),
        ...result['checks']! as Map<String, Object?>,
      },
    };
    if (pageLimit == null) {
      _writeJson(file, trial);
    }
  }
  if (pageLimit == null) {
    _writeJson(file, trial);
    File('${out.path}/trial.md').writeAsStringSync(trialText(trial));
  }
  return {...trial, 'finished': finished};
}

final _day = RegExp(r'^(\d{4}-\d\d-\d\d)(?:-(\d+))?$');

/// The day folders in [runs], the oldest first.
List<Directory> dayFolders(Directory runs) {
  String order(Directory folder) {
    final name = folder.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
    final match = _day.firstMatch(name);
    return match == null
        ? ''
        : '${match[1]} ${(match[2] ?? '1').padLeft(4, '0')}';
  }

  if (!runs.existsSync()) return [];
  return runs
      .listSync()
      .whereType<Directory>()
      .where((folder) => order(folder).isNotEmpty)
      .toList()
    ..sort((a, b) => order(a).compareTo(order(b)));
}

/// `2026-12-24`, then `-2` for a second run of the day.
Directory newDayFolder(Directory runs, DateTime now) {
  final day = now.toIso8601String().substring(0, 10);
  var folder = Directory('${runs.path}/$day');
  for (var n = 2; folder.existsSync(); n++) {
    folder = Directory('${runs.path}/$day-$n');
  }
  return folder..createSync(recursive: true);
}

/// The latest earlier run whose review finished.
Directory? lastFinished(Directory runs, Directory today) => dayFolders(runs)
    .where(
      (folder) =>
          folder.uri.pathSegments.join('/') !=
              today.uri.pathSegments.join('/') &&
          readJson(File('${folder.path}/roles.json'))?['finished'] == true,
    )
    .lastOrNull;

/// daily.md: the numbers of the walk and of the review in one table, beside
/// those of the run before, then what is new.
String dailyText(Directory today, Directory? before) {
  Map<String, String> numbers(Directory? run) {
    if (run == null) return const {};
    final walk = readJson(File('${run.path}/numbers.json'));
    final review = readJson(File('${run.path}/roles.json'));
    return {
      for (final MapEntry(:key, :value) in (walk ?? const {}).entries)
        if (value is num) 'walk: $key': '$value',
      if (review != null)
        for (final MapEntry(:key, :value) in numberRows(review).entries)
          'review: $key': value,
    };
  }

  final now = numbers(today), then = numbers(before);
  final review = readJson(File('${today.path}/roles.json'));
  String name(Directory folder) =>
      folder.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
  return [
    '# ${name(today)}\n',
    '| Number | Today | ${before == null ? 'Before' : name(before)} |'
        '\n|---|---|---|',
    for (final MapEntry(:key, :value) in now.entries)
      '| $key | $value | ${then[key] ?? '-'} |',
    '',
    if (review == null)
      'The review did not run.'
    else ...[
      if (review['stopped'] case final String why) 'Not finished: $why.\n',
      for (final why in (review['questionMismatches'] as List? ?? const []))
        'Not trusted: $why.',
      findingsText(review),
    ],
    '',
  ].join('\n');
}
