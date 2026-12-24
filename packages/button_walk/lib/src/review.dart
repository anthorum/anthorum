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
  final personas = {for (final role in roles) ...role.personas};
  return [
    for (final id in personas)
      if (book.personas[id] case final persona?)
        'Persona $id: ${persona.who}'
            '${persona.wordsToAvoid.isEmpty ? '' : ' Words to avoid: ${persona.wordsToAvoid.join(', ')}.'}',
    for (final role in roles) ...[
      '',
      'Asked by ${role.title}: ${role.who}'
          '${role.personas.isEmpty ? '' : ' (for ${role.personas.join(', ')})'}',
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
  final measured = [
    for (final m in _maps(shot['measured'])) _measuredLine(m),
  ];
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

/// FNV-1a: a short name for a long text.
String _hash(String text) {
  var hash = 0xcbf29ce484222325;
  for (final byte in utf8.encode(text)) {
    hash = (hash ^ byte) * 0x100000001b3;
  }
  return '${hash.toUnsigned(32).toRadixString(16)}-'
      '${(hash >> 32).toUnsigned(32).toRadixString(16)}';
}

/// What the model said about a list of pages.
class Asked {
  /// By shot id, only of the pages that were reviewed; dropped ones are out.
  final findings = <String, List<Map<String, Object?>>>{};
  final dropped = <String, int>{};
  var fromMemory = 0;

  /// Why it ended before the last page.
  String? stopped;
}

/// Asks about each page. [byId]: two pages with one look are still two, as in
/// the trial. [only]: just the request that holds this question of the page.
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
  for (final shot in shots) {
    final name = shot['picture'] as String?;
    final picture = name == null ? null : File('${pictures.path}/$name');
    final shown = picture != null && picture.existsSync() ? picture : null;
    final grid = shown == null ? null : colourGrid(shown);
    final look = '${byId ? shot['id'] : ''}\n${lookText(shot)}';
    final found = <Map<String, Object?>>[];
    var complete = true;
    var remembered = true;
    final requests = batches(
      questionsFor(book, shot, without: without),
      questions,
    ).where((b) => only == null || b.any((q) => q.$2.id == only(shot)));
    for (final batch in requests) {
      final block = questionBlock(book, batch);
      final key = _hash(
        '${reviewer.name}\n$promptVersion\n$system\n$block\n$look',
      );
      var answer = answers.find(key, grid);
      if (answer == null) {
        remembered = false;
        try {
          for (var again = 0; answer == null && again < 2; again++) {
            answer = parseAnswer(
              await reviewer.ask(system, pagePrompt(shot, block), shown),
            );
          }
          failed = 0;
        } on AtLimit catch (limit) {
          asked.stopped = 'the model is at its limit: ${limit.why}';
          return asked;
        } catch (error) {
          log('${shot['id']}: not reviewed: $error');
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
    if (remembered) asked.fromMemory++;
    log('${shot['id']} ${shot['page']}: ${found.length} findings');
  }
  return asked;
}

const _severity = {
  'M-OVERFLOW': 3, 'M-CLOSE': 3, 'M-NAME': 3, //
  'M-SIZE': 2, 'M-CUT': 2, 'M-CONTRAST': 2, 'M-MENU': 2, 'M-WIDE': 2, //
  'M-WORD': 1,
};

String findingId(Object? check, Object? page, Object? label) =>
    '$check|$page|${'${label ?? ''}'.replaceAll(RegExp(r'\d'), '').trim()}';

/// The numbers and findings of a run: roles.json.
Map<String, Object?> summarize({
  required List<Shot> shots,
  required RoleBook book,
  required Asked asked,
  required String model,
  required int seconds,
  Map<String, Object?>? before,
  Map<String, Object?>? trial,
  Set<String> without = const {},
}) {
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

  // The trust of a question holds for the model that was tried.
  final tried = trial?['model'] == model ? trial!['checks'] as Map? : null;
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
    for (final f in asked.findings['${shot['id']}'] ?? const []) {
      add(shot, {
        'check': f['check'],
        'role': roleOf(f['check']),
        'label': _element(shot, f['element'])?['label'] ?? '',
        'severity': (int.tryParse('${f['severity']}') ?? 1).clamp(1, 4),
        'evidence': '${f['evidence'] ?? ''}',
        'fix': '${f['fix'] ?? ''}',
        'source': 'model',
        'trust': switch (tried?[f['check']]) {
          {'trusted': true} => 'trusted',
          _ => 'not tried',
        },
      });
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
    finding['new'] = verdict != 'false' && !earlier.containsKey(finding['id']);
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
  final reviewedPages = {
    for (final shot in shots)
      if (asked.findings.containsKey('${shot['id']}')) shot['page'],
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
          f['verdict'] != 'false' &&
          (f['source'] == 'measured'
              ? (f['classes'] as List? ?? [f['page']]).every(shotPages.contains)
              : asking.contains(f['check']) &&
                    reviewedPages.contains(f['page'])))
        f,
  ];
  final real = all.where((f) => f['verdict'] == 'real').length;
  final wrong = all.where((f) => f['verdict'] == 'false').length;
  final perRole = <String, Map<String, int>>{};
  for (final f in listed) {
    final checks = perRole['${f['role']}'] ??= {};
    checks['${f['check']}'] = (checks['${f['check']}'] ?? 0) + 1;
  }
  return {
    'model': model,
    'finished': asked.stopped == null,
    'stopped': ?asked.stopped,
    'pages': shots.length,
    'reviewed': asked.findings.length,
    'fromMemory': asked.fromMemory,
    'notReviewed': shots.length - asked.findings.length,
    'seconds': seconds,
    'listed': listed.length,
    'new': listed.where((f) => f['new'] == true).length,
    'gone': gone,
    'judgedFalse': wrong,
    'notAsked': notAsked.length,
    'noPicture': noPicture.length,
    'realShare': real + wrong == 0 ? null : real / (real + wrong),
    'dropped': asked.dropped,
    'perRole': perRole,
    'findings': all,
  };
}

bool _isListed(Map<String, Object?> finding) => finding['verdict'] != 'false';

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
            '${f['source'] == 'measured' ? 'measured' : 'model, ${f['trust']}'}'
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
  if (report['noPicture'] case final int count when count > 0)
    'Never asked, one picture can\'t answer them: $count questions.\n',
  findingsText(report),
  '',
].join('\n');

/// The questions that failed the trial of this model.
Set<String> untrusted(Map<String, Object?>? trial, String model) => {
  if (trial != null && trial['model'] == model)
    for (final MapEntry(:key, :value) in (trial['checks'] as Map).entries)
      if (value case {'trusted': false}) '$key',
};

/// The question each pair of the trial is about.
Map<Object?, String> _planted(List<Shot> pages) => {
  for (final page in pages)
    if (page['fault'] case final String check) page['pair']: check,
};

/// trial.json: per check what was found of the planted faults and how often
/// the good twin was accused.
Map<String, Object?> trialResult(List<Shot> pages, Asked asked, String model) {
  final planted = _planted(pages);
  final checks = <String, Map<String, int>>{};
  for (final page in pages) {
    final check = planted[page['pair']];
    if (check == null) continue;
    final count = checks[check] ??= {
      'planted': 0,
      'found': 0,
      'good': 0,
      'falseAlarms': 0,
      'notReviewed': 0,
    };
    void up(String name) => count[name] = count[name]! + 1;
    final findings = asked.findings['${page['id']}'];
    if (findings == null) {
      up('notReviewed');
      continue;
    }
    final said = findings.any((f) => f['check'] == check);
    if (page['fault'] == null) {
      up('good');
      if (said) up('falseAlarms');
    } else {
      up('planted');
      if (said) up('found');
    }
  }
  return {
    'model': model,
    'finished': asked.stopped == null,
    'stopped': ?asked.stopped,
    'checks': {
      for (final MapEntry(key: check, value: count) in checks.entries)
        check: {
          ...count,
          // Not tried in full: neither trusted nor not.
          if (count['notReviewed'] == 0 &&
              count['planted']! > 0 &&
              count['good']! > 0)
            'trusted':
                count['found'] == count['planted'] && count['falseAlarms'] == 0,
        },
    },
  };
}

String trialText(Map<String, Object?> trial) => [
  '# Trial (${trial['model']})\n',
  if (trial['stopped'] case final String why)
    'Not finished: $why. Run the same command again.\n',
  '| Check | Found | False alarms | Trusted |\n|---|---|---|---|',
  for (final MapEntry(:key, :value) in (trial['checks'] as Map).entries)
    '| $key | ${value['found']}/${value['planted']} | '
        '${value['falseAlarms']}/${value['good']} | '
        '${switch (value['trusted']) {
          true => 'yes',
          false => 'no',
          _ => 'not tried',
        }} |',
  '',
].join('\n');

Map<String, Object?>? readJson(File file) => file.existsSync()
    ? jsonDecode(file.readAsStringSync()) as Map<String, Object?>
    : null;

void _writeJson(File file, Object? value) => file.writeAsStringSync(
  '${const JsonEncoder.withIndent('  ').convert(value)}\n',
);

/// `roles <out>`: the review of a run's pictures. Null when it has none.
Future<Map<String, Object?>?> reviewRun(
  Directory out, {
  required RoleBook book,
  required Reviewer reviewer,
  Directory? against,
  int questions = 12,
  void Function(String) log = print,
}) async {
  final watch = Stopwatch()..start();
  final folder = Directory('${out.path}/shots');
  final shots = readShots(File('${folder.path}/shots.jsonl'));
  if (shots.isEmpty) return null;
  final runs = out.absolute.parent;
  final trial =
      readJson(File('${out.path}/trial.json')) ??
      readJson(File('${runs.path}/trial.json'));
  final without = untrusted(trial, reviewer.name);
  final asked = await ask(
    shots: shots,
    pictures: folder,
    book: book,
    reviewer: reviewer,
    answers: Answers(File('${runs.path}/answers.jsonl')),
    questions: questions,
    without: without,
    log: log,
  );
  final report = summarize(
    shots: shots,
    book: book,
    asked: asked,
    model: reviewer.name,
    seconds: watch.elapsed.inSeconds,
    before: against == null
        ? null
        : readJson(File('${against.path}/roles.json')),
    trial: trial,
    without: without,
  );
  _writeJson(File('${out.path}/roles.json'), report);
  File('${out.path}/roles.md').writeAsStringSync(rolesText(report));
  return report;
}

/// `trial <out>`: the reviewer against the made-up pages of [pages].
Future<Map<String, Object?>> runTrial(
  Directory out, {
  required File pages,
  required RoleBook book,
  required Reviewer reviewer,
  int questions = 12,
  void Function(String) log = print,
}) async {
  final all = readShots(pages);
  final planted = _planted(all);
  // Only the pairs whose question these roles ask.
  final shots = [
    for (final shot in all)
      if (questionsFor(book, shot).any((q) => q.$2.id == planted[shot['pair']]))
        shot,
  ];
  out.createSync(recursive: true);
  final asked = await ask(
    shots: shots,
    pictures: pages.parent,
    book: book,
    reviewer: reviewer,
    answers: Answers(File('${out.path}/answers.jsonl')),
    questions: questions,
    byId: true,
    only: (shot) => planted[shot['pair']],
    log: log,
  );
  final trial = trialResult(shots, asked, reviewer.name);
  _writeJson(File('${out.path}/trial.json'), trial);
  File('${out.path}/trial.md').writeAsStringSync(trialText(trial));
  return trial;
}

final _day = RegExp(r'^(\d{4}-\d\d-\d\d)(?:-(\d+))?$');

/// The day folders in [runs], the oldest first.
List<Directory> _days(Directory runs) {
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
Directory? lastFinished(Directory runs, Directory today) => _days(runs)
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
      findingsText(review),
    ],
    '',
  ].join('\n');
}
