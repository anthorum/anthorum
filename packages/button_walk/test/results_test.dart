import 'dart:io';

import 'package:button_walk/src/phone.dart';
import 'package:button_walk/src/results.dart';
import 'package:flutter_test/flutter_test.dart';

const _way = [
  ['button|More|3', 'tap'],
];
const Event _page = {
  'event': 'page',
  'page': 'p1',
  'kind': 'HomeScreen>DevicesPage|More|',
  'path': _way,
};
const Event _press = {
  'event': 'press',
  'id': 'k\tbutton|A|1\ttap',
  'label': 'A',
};
const Event _done = {
  'event': 'done',
  'page': 'p1',
  'id': 'k\tbutton|A|1\ttap',
  'label': 'A',
  'result': 'typed',
};
const Event _visit = {'event': 'visit', 'page': 'p1'};
const Event _start = {'event': 'start', 'checks': false};

Event _report({
  required List<String> seen,
  required List<String> pressed,
  Map<String, String> missing = const {},
  bool finished = true,
}) => {
  'event': 'report',
  'finished': finished,
  'broken': !finished,
  'seconds': 30,
  'seenNames': seen,
  'pressedNames': pressed,
  'missing': missing,
  'pageClasses': const ['FirstScreen'],
  'unreadable': const <String>[],
  'alike': const <String, String>{},
};

void main() {
  test('a press without an end is a death', () {
    expect(deaths([_press, _done]), isEmpty);
    expect(deaths([_press, _page, _press, _done, _press]), [_press, _press]);
  });

  test('a page is found by its class', () {
    expect(waysTo([_page], ['DevicesPage']), [_way]);
    expect(waysTo([_page], ['Devices']), isEmpty);
  });

  test('the rest: pages with buttons left, and doors never seen', () {
    const other = {
      'event': 'page',
      'page': 'p2',
      'kind': 'ListScreen|All|over:Menu',
      'path': [
        ['button|List|1', 'tap'],
      ],
    };
    Event done(String id) => {'event': 'done', 'id': id, 'page': 'p2'};
    final rest = restOf(
      [
        _start,
        _page,
        other,
        done('ListScreen||over:Menu\tbutton|A|1\ttap'),
        done('HomeScreen>DevicesPage|\tbutton|B|1\ttap'),
        _report(
          seen: [],
          pressed: [],
          missing: {
            'ListScreen||over:Menu\tbutton|C|1\ttap':
                'ListScreen|All|over:Menu: C (tap): was gone',
          },
        ),
      ],
      unseen: {'LoginScreen'},
    );
    expect(rest.starts, [
      other['path'],
      [
        ['door|LoginScreen', 'tap'],
      ],
    ]);
    // The page with something left is walked whole again.
    expect(rest.finished, ['HomeScreen>DevicesPage|\tbutton|B|1\ttap']);
  });

  test('the app\'s own words are controls, also with a number', () {
    final folder = Directory.systemTemp.createTempSync('button_walk_');
    addTearDown(() => folder.deleteSync(recursive: true));
    File(
      '${folder.path}/a.dart',
    ).writeAsStringSync("Text('Load more'); Text('Hi \$name'); key('id');");
    final words = wordsIn(folder);
    expect(words, {'Load more'});
    expect(isOwn('Load more (12)', words), isTrue);
    expect(isOwn('Garden (12)', words), isFalse);
  });

  test('a cut line is left out', () {
    final folder = Directory.systemTemp.createTempSync('button_walk_');
    addTearDown(() => folder.deleteSync(recursive: true));
    final file = File('${folder.path}/results.jsonl')
      ..writeAsStringSync('{"event": "page"}\n{"event": "pre');
    expect(readEvents(file), [
      {'event': 'page'},
    ]);
  });

  test('a new start goes on with the pages that are not finished', () {
    const complete = {'event': 'complete', 'page': 'p1'};
    expect(openPages([_start, _page, _visit, _done]), [_way]);
    expect(openPages([_start, _page, _visit, _done, complete]), isEmpty);
  });

  test('a page that two starts got nothing out of is given up', () {
    final once = [_start, _page, _visit];
    expect(openPages(once), [_way]);
    expect(openPages([...once, ...once]), isEmpty);
    expect(openPages([...once, _done, ...once]), [_way]);
  });

  test('problems from before a restart are kept', () {
    const first = {'event': 'start', 'checks': true};
    const none = {'event': 'checks', 'checks': <String, Object?>{}};
    expect(
      problems([first, _start, none, _press, _done]).single,
      contains('died or hung in the checks'),
    );
    expect(problems([first]).single, contains('did not end'));
    expect(
      problems([
        first,
        {
          'event': 'checks',
          'checks': {'undo': 'no button', 'search': null},
        },
        _press,
        {..._done, 'result': 'PROBLEM: no keyboard'},
        _press,
        _start,
        none,
      ]),
      ['CHECK undo: no button', 'k: A: PROBLEM: no keyboard'],
    );
  });

  test('a lost page is named with the reason unless it was opened later', () {
    const gone = {
      'event': 'unreached',
      'page': 'p1',
      'why': 'no "button|More|3" on HomeScreen||',
    };
    expect(lostPages([_page, gone]), [
      'HomeScreen>DevicesPage|More|: no "button|More|3" on HomeScreen||',
    ]);
    expect(lostPages([_page, gone, _done]), isEmpty);
  });

  test('the starts of a run add up', () {
    final result = RunResult([
      _start,
      _page,
      _press,
      _report(
        seen: ['a', 'b'],
        pressed: ['a'],
        missing: {
          '${_done['id']}': 'A',
          'k\tbutton|B|2\ttap': 'B',
          'k\tbutton|C|2\ttap': 'C',
        },
        finished: false,
      ),
      _start,
      _press,
      _done,
      _report(seen: ['b', 'c'], pressed: ['b', 'button|C|tap']),
    ]);
    expect(result.numbers, {
      'finished': true,
      'seconds': 60,
      'presses': 1,
      'buttons': 3,
      'pressed': 3,
      'pages': 1,
      'starts': 2,
      'deaths': 0,
      'errors': 0,
      'problems': 0,
      'missing': 1,
      'elsewhere': 1,
      'unreadable': 0,
    });
    expect(result.missing, ['B; the next start did not come to it']);
    expect(result.elsewhere, ['C; the next start did not come to it']);
    expect(
      result.report(allPages: {'FirstScreen', 'LoginScreen'}),
      contains('Pages never seen (1):\n- LoginScreen'),
    );
  });

  test('what only an earlier start left says so', () {
    final run = RunResult([
      _start,
      _report(
        seen: const ['button|A|tap', 'button|B|tap'],
        pressed: const [],
        missing: const {
          'p\tbutton|A|1\ttap': 'First: A (tap)',
          'p\tbutton|B|1\ttap': 'First: B (tap)',
        },
      ),
      _start,
      _report(
        seen: const ['button|B|tap'],
        pressed: const [],
        missing: const {'p\tbutton|B|1\ttap': 'First: B (tap): was gone'},
      ),
    ]);
    expect(run.missing, [
      'First: A (tap); the next start did not come to it',
      'First: B (tap): was gone',
    ]);
  });

  test('a run is compared with an earlier one', () {
    Event error(String text) => {
      'event': 'error',
      'error': text,
      'after': 'x',
      'frames': const <String>[],
    };
    final before = RunResult([
      error('old'),
      _report(seen: ['a', 'b'], pressed: ['a', 'b']),
    ]);
    final text = RunResult([
      error('old'),
      error('new'),
      _report(seen: ['a'], pressed: ['a']),
    ]).report(before: before);
    expect(text, contains('New errors (1):\n- new'));
    expect(text, contains('Pressed before, not now (1):\n- b'));
  });

  test('a run that got to no report says so', () {
    expect(RunResult([_start, _press]).report(), startsWith('NOT finished'));
  });

  test('another app in front is seen', () {
    expect(
      frontApp(
        '    mResumedActivity: ActivityRecord{4e5ff7d u0 '
        'com.example.translate/.copydrop.TapActivity t92319}',
      ),
      'com.example.translate',
    );
    expect(frontApp(''), isNull);
  });

  test('compares with a run of the first version', () {
    final before = RunResult([
      {'event': 'page', 'page': 'p0', 'kind': 'HomeScreen>DevicesPage|'},
      {'event': 'done', 'id': 'k\tbutton|Pair|2\ttap', 'result': 'no change'},
      {
        'event': 'error', 'error': 'disposed Provider#fd95e', //
        'after': 'x', 'frames': <Object?>[],
      },
      {
        'event': 'report', 'finished': true, 'seconds': 60, 'buttons': 4, //
        'missing': ['A'], 'alike': <Object?>[],
      },
    ]);
    final now = RunResult([
      {
        'event': 'error', 'error': 'disposed Provider#2e26b', //
        'after': 'x', 'frames': <Object?>[],
      },
    ]).report(before: before);
    expect(now, contains('Before: 1 of 4 pressed, 1.0 min, 1 errors'));
    expect(now, contains('Pages seen before, not now (2)'));
    expect(now, contains('- button|Pair|tap'));
    expect(now, isNot(contains('New errors')));
  });

  test('an id, a time or a temporary folder does not make an error new', () {
    Event error(String text) => {
      'event': 'error',
      'error': text,
      'after': 'x',
      'frames': const <String>[],
    };
    for (final (then, now) in const [
      (
        'No song 3f2504e0-4f89-41d3-9a0c-0305e82c3301',
        'No song 7c9e6679-7425-40de-944b-e07fc1f90ae7',
      ),
      ('at 0x10f3a2b40', 'at 0x7ffee4c0'),
      ('late since 2026-12-24 18:12:46.120', 'late since 2026-12-31T09:01:02Z'),
      ('timer 1798000000123', 'timer 1798500000999'),
      (
        "Not found: '/var/folders/x1/T/walkAbC/song.json'",
        "Not found: '/var/folders/x1/T/walkDeF/song.json'",
      ),
    ]) {
      final report = RunResult([
        error(now),
      ]).report(before: RunResult([error(then)]));
      expect(report, isNot(contains('New errors')), reason: now);
    }
    expect(
      RunResult([
        error('Only 4 songs'),
      ]).report(before: RunResult([error('Only 3 songs')])),
      contains('New errors'),
    );
  });

  group('after a page was built anew', () {
    Event press(String page, String button, {String result = 'typed'}) => {
      'event': 'done',
      'page': 'p1',
      'id': '$page\tbutton|$button|0\ttap',
      'label': button,
      'result': result,
    };
    final before = RunResult([
      press('Shelf|', 'Add'),
      press('Shelf|', 'Sort'),
      press('Shelf|', 'Old'),
      _report(
        seen: ['button|Add|tap', 'button|Sort|tap', 'button|Old|tap'],
        pressed: ['button|Add|tap', 'button|Sort|tap', 'button|Old|tap'],
      ),
    ]);
    final after = RunResult([
      press('Menu||over:Dialog', 'Add', result: '-> Form|'),
      press('Shelf|', 'New'),
      _report(
        seen: ['button|Add|tap', 'button|Sort|tap', 'button|New|tap'],
        pressed: ['button|Add|tap', 'button|New|tap'],
        missing: {
          'Shelf|\tbutton|Sort|0\ttap':
              'Shelf|: Sort (tap): was gone from the page when it was its turn',
        },
      ),
    ]);

    test('each button of before is found again by its words', () {
      final change = after.changedSince(before);
      expect(change.moved, ['button|Add|tap: Shelf -> Menu']);
      expect(change.gone, ['button|Old|tap: Shelf']);
      expect(change.unpressed, ['button|Sort|tap']);
      expect(change.added, ['button|New|tap: Shelf']);
      expect(after.report(before: before), contains('No longer there (1)'));
      expect(after.changedSince(before, words: {'Add'}).gone, isEmpty);
    });

    test('the list has every button with its result', () {
      expect(after.buttonList().trim().split('\n'), [
        'page\tkind\thow\tbutton\tresult',
        'Menu (Dialog)\tbutton\ttap\tAdd\t-> Form|',
        'Shelf\tbutton\ttap\tNew\ttyped',
        'Shelf\tbutton\ttap\tSort\t'
            'NOT PRESSED: was gone from the page when it was its turn',
      ]);
    });
  });
}
