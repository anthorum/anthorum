import 'dart:convert';
import 'dart:io';

import 'package:button_walk/button_walk.dart';
import 'package:button_walk/src/newcomer.dart';
import 'package:button_walk/src/reviewer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late Directory box;
  setUp(() => box = Directory.systemTemp.createTempSync('newcomer'));
  tearDown(() => box.deleteSync(recursive: true));

  Map<String, Object?> step(int n) =>
      jsonDecode(stepFile(box, n).readAsStringSync()) as Map<String, Object?>;

  test('a move is read, and a wrong one says what is wrong', () {
    expect(parseMove('tap 2', 3), {'do': 'tap', 'n': 2});
    expect(parseMove('type 1 call the dentist', 3), {
      'do': 'type',
      'n': 1,
      'text': 'call the dentist',
    });
    expect(parseMove('scroll left 3', 3), {
      'do': 'scroll',
      'way': 'left',
      'n': 3,
    });
    expect(parseMove('giveup no idea', 3), {'do': 'giveup', 'say': 'no idea'});
    expect(parseMove('tap 2 | very', 3), {'do': 'tap', 'n': 2, 'felt': 'very'});
    expect(parseMove('done the sky is clear | clear', 3), {
      'do': 'done',
      'say': 'the sky is clear',
      'felt': 'clear',
    });
    for (final wrong in [
      'tap 4',
      'tap 2 | odd',
      'tap 2 very',
      'type 1 bread clear',
      'tap',
      'type 1',
      'scroll',
      'open 1',
      '',
    ]) {
      expect(() => parseMove(wrong, 3), throwsFormatException, reason: wrong);
    }
  });

  test('the app adds its jobs and kinds to the shared ones', () {
    final shared = File('${box.path}/shared.yaml')
      ..writeAsStringSync('''
player: You have {app}.
steps: 30
types:
  - {id: hurried, how: Fast.}
  - {id: careful, how: Slow., steps: 20}
''');
    final jobs = File('${box.path}/jobs.yaml')
      ..writeAsStringSync('''
types:
  - {id: hurried, how: 'Fast in {app}.', sees: {words: 2}}
  - {id: cook, how: Busy.}
jobs:
  - {id: note, goal: 'Write in {app}.'}
''');
    final role = readNewcomer(jobs, shared: shared, app: 'Lamp');
    expect(
      [for (final t in role.types) (t.id, t.who, t.steps)],
      [
        ('hurried', 'You have Lamp. Fast in Lamp.', 30),
        ('careful', 'You have Lamp. Slow.', 20),
        ('cook', 'You have Lamp. Busy.', 30),
      ],
    );
    expect(role.types.first.sees, {'words': 2});
    expect(role.jobs.single.goal, 'Write in Lamp.');
    jobs.writeAsStringSync('''
player: Mine, {app}.
steps: 5
jobs: []
''');
    final own = readNewcomer(jobs, shared: shared);
    expect(own.types.first.who, 'Mine, the app. Fast.');
    expect([for (final t in own.types) t.steps], [5, 20]);
  });

  testWidgets('the player sees words, not names of buttons, and is counted', (
    tester,
  ) async {
    writeWhole(File('${box.path}/config.json'), {'newcomer': 'on', 'steps': 9});
    final moves = [
      {'do': 'tap', 'n': 1}, // a plain text: nothing happens
      {'do': 'tap', 'n': 2}, // the picture button opens a sheet
      {'do': 'back'},
      {'do': 'tap', 'n': 3},
      {'do': 'done', 'say': 'it is on'},
    ];
    for (final (i, move) in moves.indexed) {
      writeWhole(moveFile(box, i + 1), move);
    }
    final app = _Lamp();
    final outcome = await newcomerIn(box, tester, app);

    final first = screenText(step(1));
    expect(first, contains('"The lamp is off"'));
    expect(first, contains('[a small picture, no words]'));
    expect(first, isNot(contains('Secret name')));
    expect(first, isNot(contains('button')));
    expect(step(2)['note'], 'nothing changed');
    // What lies behind a sheet is not read out.
    expect(screenText(step(3)), contains('About lamps'));
    expect(screenText(step(3)), contains('the dimmed page behind'));
    expect(screenText(step(3)), isNot(contains('The lamp is off')));
    expect(outcome, containsPair('finished', true));
    expect(outcome, containsPair('reachedAt', 5));
    expect(outcome, containsPair('taps', 4));
    expect(outcome, containsPair('nothing', 1));
    expect(outcome, containsPair('turnedBack', 1));
    expect(File('${box.path}/${stepPicture(1)}').existsSync(), isTrue);
  });

  testWidgets('saying done does not finish a job', (tester) async {
    writeWhole(File('${box.path}/config.json'), {
      'newcomer': 'on',
      'steps': 9,
      'type': 'careful',
    });
    writeWhole(moveFile(box, 1), {
      'do': 'done',
      'say': 'surely',
      'felt': 'very',
    });
    final outcome = await newcomerIn(box, tester, _Lamp());
    expect(outcome, containsPair('finished', false));
    writeWhole(File('${box.path}/outcome.json'), outcome);
    expect(newcomerReport(box), contains('| on | no | careful | done | 0 |'));
    expect(newcomerReport(box), contains('| 1: The lamp is off / Switch |'));
  });

  test('a kind of person takes in less of a screen', () {
    final screen = {
      'things': [
        {'words': 'Connect Nextcloud to sync this vault', 'x': 1, 'y': 2},
        {'words': 'Earlier days', 'x': 1, 'y': 3, 'grey': true},
      ],
    };
    expect(
      screenText(screen, sees: {'words': 2}),
      allOf(contains('"Connect Nextcloud …"'), isNot(contains('sync'))),
    );
    expect(
      screenText(screen, sees: {'long': 8}),
      contains('"Connect … to sync this vault"'),
    );
    expect(
      screenText(screen, sees: {'pale': false}),
      allOf(contains('too pale'), isNot(contains('Earlier')), contains('2. ')),
    );
    final bar = {
      'things': [
        {'words': '', 'x': 90, 'y': 4, 'name': 'Sync', 'size': 40},
        {'words': '', 'x': 90, 'y': 60, 'size': 48},
      ],
    };
    expect(screenText(bar, sees: {'reach': 30}), contains('too high'));
    expect(
      screenText(bar, sees: {'finger': 44}),
      allOf(
        contains('1. [a small picture, no words] at 90,4, too small'),
        isNot(contains('90,60, too small')),
      ),
    );
    expect(
      screenText(bar, sees: {'hears': true}),
      allOf(contains('1. "Sync"'), contains('2. "button" (it has no name)')),
    );
  });

  test('the model gets its goal and the screen, and is asked again', () async {
    writeWhole(stepFile(box, 1), {
      'things': [
        {'words': 'Library', 'x': 1, 'y': 2},
      ],
    });
    File('${box.path}/${stepPicture(1)}').writeAsBytesSync([1]);
    final player = _Player(['Looks right.\ntap 7', 'Looks right.\n`tap 1`']);
    final played = playNewcomer(
      box,
      player,
      who: 'In a hurry.',
      goal: 'Read the book.',
      ended: Future<int>.delayed(const Duration(milliseconds: 500), () => 0),
    );
    await played;
    expect(player.asked, hasLength(2));
    expect(player.asked.first, contains('Read the book.'));
    expect(player.asked.last, contains('there is no thing "7"'));
    expect(jsonDecode(moveFile(box, 1).readAsStringSync()), {
      'do': 'tap',
      'n': 1,
      'think': 'Looks right.',
    });
  });
}

class _Player implements Reviewer {
  _Player(this.answers);
  final List<String> answers;
  final asked = <String>[];
  @override
  String get name => 'made up';
  @override
  bool get uploads => false;
  @override
  Future<String> ask(String system, String user, File? picture) async {
    asked.add(user);
    return answers[asked.length - 1];
  }
}

class _Lamp extends NewcomerApp {
  late WidgetTester tester;

  @override
  Future<void> start(WidgetTester tester, String job) async {
    this.tester = tester;
    await tester.pumpWidget(const MaterialApp(home: _LampPage()));
  }

  @override
  Future<void> back() async {
    await tester.state<NavigatorState>(find.byType(Navigator)).maybePop();
  }

  @override
  Future<void> home() async {}

  @override
  Future<bool> reached(String job, Iterable<String> seen) async =>
      seen.contains('The lamp is on');
}

class _LampPage extends StatefulWidget {
  const _LampPage();
  @override
  State<_LampPage> createState() => _LampPageState();
}

class _LampPageState extends State<_LampPage> {
  var _on = false;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      children: [
        const SizedBox(height: 40),
        Text('The lamp is ${_on ? 'on' : 'off'}'),
        IconButton(
          tooltip: 'Secret name',
          onPressed: () => showModalBottomSheet<void>(
            context: context,
            builder: (_) =>
                const SizedBox(height: 200, child: Text('About lamps')),
          ),
          icon: const Icon(Icons.info),
        ),
        TextButton(
          onPressed: () => setState(() => _on = true),
          child: const Text('Switch'),
        ),
      ],
    ),
  );
}
