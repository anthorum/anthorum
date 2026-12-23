// The walker of integration_test/every_button_test.dart, on a small app.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../integration_test/support/button_walk.dart';

class _Small extends WalkApp {
  _Small(this.pressed);

  final Set<String> pressed;

  @override
  Future<void> start(WidgetController tester) async {
    await (tester as WidgetTester).pumpWidget(
      MaterialApp(key: UniqueKey(), home: _First(pressed)),
    );
  }

  @override
  Future<bool> home(WidgetController tester) async {
    (tester as WidgetTester)
        .state<NavigatorState>(find.byType(Navigator).first)
        .popUntil((route) => route.isFirst);
    return true;
  }

  @override
  List<String> pages(WidgetController tester) => [
    if (find.byType(_Second).evaluate().isNotEmpty) 'Second' else 'First',
  ];
}

class _BrokenCheck extends _Small {
  _BrokenCheck(super.pressed);

  @override
  Future<Map<String, String?>> check(ButtonWalk walk) async =>
      throw StateError('broken check');
}

class _Things extends _Small {
  _Things(super.pressed);

  @override
  bool listsContent(String kind) => true;

  @override
  Future<void> start(WidgetController tester) =>
      (tester as WidgetTester).pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: Column(
            children: [
              for (final name in 'Ash Elm Fir Oak Yew Box Bay Fig'.split(' '))
                SizedBox(
                  width: 120,
                  child: TextButton(
                    onPressed: () => pressed.add(name),
                    child: Text(name),
                  ),
                ),
            ],
          ),
        ),
      );
}

/// A filter that shows as selected changes the page in place.
class _Filters extends _Small {
  _Filters(super.pressed);

  @override
  Future<void> start(WidgetController tester) {
    var chosen = '';
    return (tester as WidgetTester).pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        home: Material(
          child: StatefulBuilder(
            builder: (_, setState) => Column(
              children: [
                for (final name in ['High', 'Low', 'None'])
                  ChoiceChip(
                    label: Text(name),
                    selected: chosen == name,
                    onSelected: (_) => setState(() {
                      pressed.add(name);
                      chosen = name;
                    }),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Each choice folds the row again that showed it.
class _Folding extends _Small {
  _Folding(super.pressed);

  @override
  Future<void> start(WidgetController tester) {
    var open = false;
    return (tester as WidgetTester).pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        home: Material(
          child: StatefulBuilder(
            builder: (_, setState) => Column(
              children: [
                for (final name in open ? ['a', 'b', 'c'] : ['Unfold'])
                  TextButton(
                    onPressed: () => setState(() {
                      if (open) pressed.add(name);
                      open = !open;
                    }),
                    child: Text(name),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _letters(int i) => String.fromCharCodes([97 + i ~/ 10, 97 + i % 10]);

/// Forty different buttons, a few on screen at once, that each open a dialog.
class _Wide extends _Small {
  _Wide(super.pressed);

  @override
  Future<void> start(WidgetController tester) =>
      (tester as WidgetTester).pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: Material(
            child: Builder(
              builder: (context) => ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (var i = 0; i < 40; i++)
                    SizedBox(
                      width: 150,
                      child: TextButton(
                        onPressed: () {
                          pressed.add('n${_letters(i)}');
                          showDialog<void>(
                            context: context,
                            builder: (_) =>
                                const AlertDialog(content: Text('Card')),
                          );
                        },
                        child: Text('n${_letters(i)}'),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
}

class _First extends StatelessWidget {
  const _First(this.pressed);

  final Set<String> pressed;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      children: [
        TextButton(
          onPressed: () => Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => _Second(pressed))),
          child: const Text('Open'),
        ),
        TextButton(
          onPressed: () => pressed.add('tap'),
          onLongPress: () => pressed.add('long'),
          child: const Text('Both'),
        ),
        const TextButton(onPressed: null, child: Text('Grey')),
      ],
    ),
  );
}

class _Second extends StatelessWidget {
  const _Second(this.pressed);

  final Set<String> pressed;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: ListView(
      children: [
        TextField(
          decoration: const InputDecoration(labelText: 'Name'),
          onChanged: (_) => pressed.add('typed'),
        ),
        const SizedBox(height: 2000),
        TextButton(
          onPressed: () {
            pressed.add('far down');
            throw StateError('broken button');
          },
          child: const Text('Far down'),
        ),
      ],
    ),
  );
}

void main() {
  Future<(Map<String, Object?>, Set<String>, List<Map>)> walk(
    WidgetTester tester, {
    Set<String> finished = const {},
    List<List<WalkStep>> starts = const [],
    WalkApp Function(Set<String>) app = _Small.new,
  }) async {
    // Closing the last page asks the system to end the app.
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (_) async => null,
    );
    final semantics = tester.ensureSemantics();
    final pressed = <String>{};
    final lines = <Map>[];
    final report = await ButtonWalk(
      tester,
      app(pressed),
      log: (line) => lines.add(jsonDecode(line) as Map),
      finished: finished,
      starts: starts,
    ).run();
    semantics.dispose();
    return (report, pressed, lines);
  }

  testWidgets('presses, holds, types and scrolls on every page', (
    tester,
  ) async {
    final (report, pressed, lines) = await walk(tester);
    expect(pressed, {'tap', 'long', 'typed', 'far down'});
    expect(report['finished'], isTrue);
    expect(report['missing'], isEmpty);
    expect(report['pages'], 2);
    // The broken button is reported with its name, and the walk went on.
    final error = (report['errors']! as List).single as Map;
    expect(error['error'], contains('broken button'));
    expect(error['after'], contains('Far down'));
    expect(lines.last['event'], 'report');
  });

  testWidgets('goes on after an earlier run', (tester) async {
    final (_, _, lines) = await walk(tester);
    final ids = {
      for (final line in lines)
        if (line['event'] == 'done') line['id'] as String,
    };
    final (_, pressed, _) = await walk(tester, finished: ids);
    expect(pressed, isEmpty);
  });

  testWidgets('opens one page directly', (tester) async {
    final (_, _, lines) = await walk(tester);
    final second = lines.lastWhere((line) => line['event'] == 'page');
    final (_, pressed, _) = await walk(
      tester,
      starts: [
        [
          for (final step in second['path'] as List)
            (
              (step as List)[0] as String,
              Press.values.byName(step[1] as String),
            ),
        ],
      ],
    );
    expect(pressed, {'typed', 'far down'});
  });

  testWidgets('presses a few of many things in a content list', (tester) async {
    final (report, pressed, _) = await walk(tester, app: _Things.new);
    expect(pressed, hasLength(5));
    expect(report['missing'], isEmpty);
  });

  testWidgets('a chosen filter is not another page', (tester) async {
    final (report, pressed, _) = await walk(tester, app: _Filters.new);
    expect(pressed, {'High', 'Low', 'None'});
    expect(report['pages'], 1);
    expect(report['replays'], 0);
  });

  testWidgets('goes on from where it stands, not from the start', (
    tester,
  ) async {
    final (report, pressed, _) = await walk(tester, app: _Folding.new);
    expect(pressed, {'a', 'b', 'c'});
    // Only the way out of the unfolded page, not one for each choice.
    expect(report['replays'], lessThanOrEqualTo(2));
    expect(report['missing'], isEmpty);
  });

  testWidgets('a scrolled part is still the same page', (tester) async {
    final (report, pressed, _) = await walk(tester, app: _Wide.new);
    expect(pressed, {for (var i = 0; i < 40; i++) 'n${_letters(i)}'});
    expect(report['pages'], 2);
    expect(report['replays'], lessThanOrEqualTo(2));
  });

  testWidgets('a broken check does not stop the walk', (tester) async {
    final (report, pressed, _) = await walk(tester, app: _BrokenCheck.new);
    expect(pressed, {'tap', 'long', 'typed', 'far down'});
    expect(report['problems'], [contains('broken check')]);
  });
}
