import 'dart:convert';
import 'dart:io';

import 'package:button_walk/src/look.dart';
import 'package:button_walk/src/review.dart';
import 'package:button_walk/src/reviewer.dart';
import 'package:button_walk/src/roles.dart';
import 'package:flutter_test/flutter_test.dart';

class Pretend implements Reviewer {
  Pretend(this.replies, {this.uploads = false});
  String Function(String user) replies;
  var asks = 0;

  @override
  String get name => 'pretend:one';

  @override
  final bool uploads;

  @override
  Future<String> ask(String system, String user, File? picture) async {
    asks++;
    return replies(user);
  }
}

final book = RoleBook(
  roles: [
    Role(
      'words',
      personas: ['mum'],
      checks: [
        Check('W-PLAIN', 'plain words'),
        Check('W-ERROR', 'errors say what to do'),
        Check('W-CUT', 'nothing cut', measured: 'M-CUT'),
        Check('W-DESK', 'on a desktop', only: 'desktop'),
      ],
    ),
  ],
  personas: {
    'mum': Persona('mum', 'Ann, 70.', ['frontmatter']),
  },
  known: {
    'W-ERROR|Home|Save': {'verdict': 'false'},
    'W-PLAIN|Home|Vault': {'verdict': 'real'},
  },
);

Map<String, Object?> shot(String id, {String page = 'Home', String? label}) => {
  'id': id,
  'page': page,
  'width': 360,
  'height': 780,
  'platform': 'phone',
  'elements': [
    {
      'n': 1,
      'label': label ?? 'Vault 3',
      'role': 'button',
      'x': 0,
      'y': 0,
      'w': 100,
      'h': 48,
    },
    {
      'n': 2,
      'label': 'Save',
      'role': 'button',
      'x': 0,
      'y': 60,
      'w': 48,
      'h': 48,
    },
  ],
  'measured': [],
};

String said(List<(String, int, String)> findings) => jsonEncode([
  for (final (check, element, evidence) in findings)
    {'check': check, 'element': element, 'evidence': evidence, 'severity': 3},
]);

void main() {
  late Directory runs;
  setUp(() => runs = Directory.systemTemp.createTempSync('review_test'));
  tearDown(() => runs.deleteSync(recursive: true));

  Directory run(String name, List<Map<String, Object?>> shots) {
    final out = Directory('${runs.path}/$name');
    Directory('${out.path}/shots').createSync(recursive: true);
    File(
      '${out.path}/shots/shots.jsonl',
    ).writeAsStringSync([for (final s in shots) '${jsonEncode(s)}\n'].join());
    return out;
  }

  Future<Map<String, Object?>> review(
    Directory out,
    Reviewer reviewer, {
    Directory? against,
    int questions = 12,
  }) async => (await reviewRun(
    out,
    book: book,
    reviewer: reviewer,
    against: against,
    questions: questions,
    log: (_) {},
  ))!;

  test('drops what cannot be true and counts why', () async {
    final report = await review(
      run('a', [shot('s1')]),
      Pretend(
        (_) => said([
          ('W-NONE', 1, 'x'),
          ('W-PLAIN', 9, 'x'),
          ('W-PLAIN', 2, 'the button has no name'),
          ('W-PLAIN', 2, 'it is too small'),
          ('W-PLAIN', 1, 'a lab word'),
        ]),
      ),
    );
    expect(report['dropped'], {
      'unknown check': 1,
      'element not on the page': 1,
      'contradicts a measurement': 2,
    });
    expect(report['listed'], 1);
  });

  test('an unreadable answer is asked once more, then not reviewed', () async {
    final reviewer = Pretend((_) => 'all fine');
    final report = await review(run('a', [shot('s1')]), reviewer);
    expect(reviewer.asks, 2);
    expect(report['notReviewed'], 1);
    expect(report['dropped'], {'unreadable answer': 1});
    expect(report['finished'], true);
  });

  test('splits the questions, leaving out what code answers', () async {
    final users = <String>[];
    final reviewer = Pretend((user) {
      users.add(user);
      return '[]';
    });
    await review(run('a', [shot('s1')]), reviewer, questions: 1);
    expect(reviewer.asks, 2);
    expect(users.join(), isNot(contains('W-CUT')));
    expect(users.join(), isNot(contains('W-DESK')));
    expect(users.first, contains('Words to avoid: frontmatter'));
  });

  test('an unchanged page is not asked again', () async {
    final reviewer = Pretend((_) => said([('W-PLAIN', 1, 'x')]));
    await review(run('a', [shot('s1')]), reviewer);
    final again = await review(
      run('b', [shot('s7', label: 'Vault 4')]),
      reviewer,
    );
    expect(reviewer.asks, 1);
    expect(again['fromMemory'], 1);
    expect(again['listed'], 1);
    await review(run('c', [shot('s1', label: 'Other')]), reviewer);
    expect(reviewer.asks, 2);
  });

  test('verdicts, new, gone, one finding for many pages, numbers', () async {
    final first = run('a', [shot('s1', page: 'Old'), shot('s2')]);
    await review(first, Pretend((_) => said([('W-ERROR', 1, 'x')])));
    final two = shot('s2', label: 'Vault 5')
      ..['measured'] = [
        {'check': 'M-CUT', 'element': 2, 'label': 'Save', 'what': 'cut'},
      ];
    final report = await review(
      // Wider, so that the kept answers of the first run don't fit.
      run('b', [
        shot('s1')..['width'] = 400,
        two..['width'] = 400,
        shot('s3', page: 'Old', label: 'New'),
      ]),
      Pretend((_) => said([('W-ERROR', 2, 'x'), ('W-PLAIN', 1, 'x')])),
      against: first,
    );
    final findings = (report['findings'] as List).cast<Map>();
    expect(findings.first['source'], 'measured');
    expect(findings.first['role'], 'words');
    expect(
      findings.firstWhere((f) => f['id'] == 'W-PLAIN|Home|Vault')['pages'],
      ['s1', 's2'],
    );
    expect(report['judgedFalse'], 1); // W-ERROR|Home|Save
    expect((report['gone'] as List).map((f) => (f as Map)['id']), [
      'W-ERROR|Old|Vault',
      'W-ERROR|Home|Vault',
    ]);
    expect(report['pages'], 3);
    expect(report['reviewed'], 3);
    expect(report['realShare'], 0.5);
    expect(
      File('${runs.path}/b/roles.md').readAsStringSync(),
      contains('Gone'),
    );
  });

  test('at the limit it stops and keeps what is done', () async {
    var left = 1;
    final reviewer = Pretend((_) {
      if (left-- == 0) throw AtLimit('usage limit');
      return '[]';
    });
    final out = run('a', [shot('s1'), shot('s2', page: 'Two')]);
    final report = await review(out, reviewer);
    expect(report['finished'], false);
    expect(report['reviewed'], 1);
    left = 1;
    expect((await review(out, reviewer))['finished'], true);
  });

  test('a PRIVATE folder stays on the machine', () async {
    File('${runs.path}/PRIVATE').createSync();
    final out = run('a', [shot('s1')]);
    final reviewer = Pretend((_) => '[]', uploads: true);
    await expectLater(review(out, reviewer), throwsStateError);
    expect(reviewer.asks, 0);
  });

  test('a question that fails the trial is not asked any more', () async {
    final pages = File('${runs.path}/trial.jsonl')
      ..writeAsStringSync(
        [
          for (final (id, pair, fault) in [
            ('a', 'p', 'W-PLAIN'),
            ('b', 'p', null),
            ('c', 'e', 'W-ERROR'),
            ('d', 'e', null),
          ])
            '${jsonEncode({...shot(id, page: id), 'pair': pair, 'fault': fault})}\n',
        ].join(),
      );
    // W-PLAIN only on its faulty page, W-ERROR on every page.
    final reviewer = Pretend(
      (user) => said([
        if (user.startsWith('Page a,')) ('W-PLAIN', 1, 'x'),
        ('W-ERROR', 1, 'x'),
      ]),
    );
    final trial = await runTrial(
      runs,
      pages: pages,
      book: book,
      reviewer: reviewer,
      questions: 1,
      log: (_) {},
    );
    // Of each page only the request with the question of its pair.
    expect(reviewer.asks, 4);
    final checks = trial['checks'] as Map;
    expect((checks['W-PLAIN'] as Map)['trusted'], true);
    expect((checks['W-ERROR'] as Map)['trusted'], false);

    final users = <String>[];
    final again = Pretend((user) {
      users.add(user);
      return '[]';
    });
    final report = await review(run('a', [shot('s1')]), again);
    expect(users.single, contains('W-PLAIN'));
    expect(users.single, isNot(contains('W-ERROR')));
    expect(report['notAsked'], 1);
    expect(numberRows(report)['not asked'], '1');
    // The trial itself still asks it.
    reviewer.asks = 0;
    Directory('${runs.path}/again').createSync();
    await runTrial(
      Directory('${runs.path}/again'),
      pages: pages,
      book: book,
      reviewer: reviewer,
      log: (_) {},
    );
    expect(reviewer.asks, 4);
  });

  test('one picture cannot answer some questions: never asked', () async {
    final stills = RoleBook(
      roles: [
        Role(
          'r',
          checks: [
            Check('A', 'seen'),
            Check('B', 'needs two screens', still: false),
          ],
        ),
      ],
    );
    expect(questionsFor(stills, shot('s1')).map((q) => q.$2.id), ['A']);
    final report = (await reviewRun(
      run('a', [shot('s1')]),
      book: stills,
      reviewer: Pretend((_) => '[]'),
      log: (_) {},
    ))!;
    expect(report['noPicture'], 1);
    expect(rolesText(report), contains('one picture can\'t answer them: 1'));
  });

  test('a word to avoid is found by code, one finding per word', () async {
    final report = await review(
      run('a', [
        shot('s1', label: 'Edit FrontMatter'),
        shot('s2', page: 'Two', label: 'frontmatter 2'),
        shot('s3', page: 'Three', label: 'frontmatters'),
      ]),
      Pretend((_) => '[]'),
    );
    final finding = (report['findings'] as List).single as Map;
    expect(finding['id'], 'M-WORD||frontmatter');
    expect(finding['severity'], 1);
    expect(finding['source'], 'measured');
    expect(finding['pages'], ['s1', 's2']);
    // Gone only when all its pages were looked at again.
    final part = await review(
      run('b', [shot('s1')]),
      Pretend((_) => '[]'),
      against: Directory('${runs.path}/a'),
    );
    expect(part['gone'], isEmpty);
  });

  test('a fault of dark or large text is named without a number', () {
    final page = shot('s1')
      ..['measured'] = [
        {'check': 'M-SIZE', 'element': 1, 'what': 'small', 'variant': 'base'},
        {
          'check': 'M-CUT',
          'element': 2,
          'label': 'Save',
          'what': 'text is cut',
          'variant': 'large',
        },
      ];
    final prompt = pagePrompt(page, '');
    expect(prompt, contains('- M-SIZE element 1: small'));
    expect(prompt, contains('- M-CUT "Save" (large text): text is cut'));
  });

  test('the trial has two pairs for every question that is asked', () {
    final real = readRoles(
      {
        'roles': {
          // The app around the package, when there is one.
          'team': ['../../test/personas/team'],
        },
      },
      app: Directory.current,
      shared: Directory('roles'),
    );
    final pages = readShots(File('trial/trial.jsonl'));
    final byId = {for (final page in pages) page['id']: page};
    for (final role in real.roles) {
      for (final check in role.checks) {
        if (check.measured != null || !check.still) continue;
        final bad = pages.where((p) => p['fault'] == check.id).toList();
        expect(bad.length, greaterThanOrEqualTo(2), reason: check.id);
        for (final page in bad) {
          final good = byId['${page['pair']}-good']!;
          expect(good['fault'], isNull);
          expect(good['page'], page['page']);
          expect(File('trial/${page['picture']}').existsSync(), isTrue);
          expect(File('trial/${good['picture']}').existsSync(), isTrue);
          if (check.only case final only?) expect(page['platform'], only);
        }
      }
    }
  });

  test('day folders, the last finished one and daily.md', () async {
    final now = DateTime(2026, 12, 24);
    final first = newDayFolder(runs, now);
    File('${first.path}/roles.json').writeAsStringSync('{"finished": true}');
    final second = newDayFolder(runs, now);
    expect(second.path, endsWith('2026-12-24-2'));
    final third = newDayFolder(runs, now);
    expect(lastFinished(runs, third)!.path, endsWith('2026-12-24'));
    run('2026-12-24-3', [shot('s1')]);
    await review(third, Pretend((_) => '[]'));
    File('${third.path}/numbers.json').writeAsStringSync('{"pressed": 5}');
    final text = dailyText(third, first);
    expect(text, contains('| walk: pressed | 5 | - |'));
    expect(text, contains('| review: pages | 1 |'));
  });

  test('reads shared and app roles; an app role replaces a shared one', () {
    void role(String folder, String id, String check, [String run = 'lens']) =>
        File('${runs.path}/$folder/$id.yaml')
          ..createSync(recursive: true)
          ..writeAsStringSync(
            'id: $id\nrun: $run\nruns_on: [phone]\n'
            'checks:\n  - {id: $check, check: "c", measured: M-CUT}\n',
          );
    role('shared', 'one', 'A');
    role('shared', 'two', 'B');
    role('team', 'one', 'C');
    role('team', 'walker', 'D', 'monkey');
    final read = readRoles(
      {
        'roles': {
          'team': ['team'],
        },
      },
      app: runs,
      shared: Directory('${runs.path}/shared'),
    );
    expect(read.roles.map((r) => r.checks.single.id), ['C', 'B']);
    expect(read.roles.first.checks.single.measured, 'M-CUT');
  });

  test('a look ignores numbers and days; a grid allows a few cells', () {
    expect(
      lookText(shot('a', label: 'Monday 3 May')),
      lookText(shot('b', label: 'Friday 12 June')),
    );
    final grid = List.filled(24 * 48 * 3, 100);
    expect(sameGrid(grid, [...grid]..fillRange(0, 18, 200)), true);
    expect(sameGrid(grid, [...grid]..fillRange(0, 60, 200)), false);
  });
}
