// The walker on small apps.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:button_walk/button_walk.dart';
import 'package:button_walk/src/results.dart' show didNothing, problems;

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

/// A menu whose choices do nothing but close it; the page behind it is named
/// after what was opened before.
class _Behind extends _Small {
  _Behind(super.pressed);

  var _opened = 0;

  @override
  List<String> pages(WidgetController tester) => [
    'First',
    if (_opened == 1 && find.text('One').evaluate().isNotEmpty) 'Old',
  ];

  @override
  Future<void> start(WidgetController tester) =>
      (tester as WidgetTester).pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: Material(
            child: Center(
              child: PopupMenuButton<String>(
                onOpened: () => _opened++,
                onSelected: pressed.add,
                itemBuilder: (_) => [
                  for (final name in ['One', 'Two', 'Three'])
                    PopupMenuItem(value: name, child: Text(name)),
                ],
              ),
            ),
          ),
        ),
      );
}

/// The first press takes the second button away for good.
class _Vanishing extends _Small {
  _Vanishing(super.pressed);

  @override
  Future<void> start(WidgetController tester) =>
      (tester as WidgetTester).pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: Material(
            child: StatefulBuilder(
              builder: (_, setState) => Column(
                children: [
                  TextButton(
                    onPressed: () => setState(() => pressed.add('first')),
                    child: const Text('first'),
                  ),
                  if (!pressed.contains('first'))
                    TextButton(
                      onPressed: () => pressed.add('second'),
                      child: const Text('second'),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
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
/// A calendar: one page a month, for more than a hundred years.
class _Months extends _Small {
  _Months(super.pressed);

  @override
  Future<void> start(WidgetController tester) =>
      (tester as WidgetTester).pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: Material(
            child: PageView.builder(
              controller: PageController(initialPage: 1500),
              itemCount: 3000,
              itemBuilder: (_, month) {
                if ((month - 1500).abs() > 1) pressed.add('far month');
                return Center(
                  child: TextButton(
                    onPressed: () => pressed.add('day'),
                    child: const Text('Day'),
                  ),
                );
              },
            ),
          ),
        ),
      );
}

/// A message covers the last row and the field for four seconds.
class _Told extends _Small {
  _Told(super.pressed);

  @override
  Future<void> start(WidgetController tester) =>
      (tester as WidgetTester).pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  TextButton(
                    onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: SizedBox(height: 60, child: Text('Resumed')),
                      ),
                    ),
                    child: const Text('Resume'),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => pressed.add('last row'),
                    child: const Text('Last row'),
                  ),
                  TextField(
                    decoration: const InputDecoration(labelText: 'New tag'),
                    onChanged: (_) => pressed.add('typed'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}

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

/// A small button in the middle of a row that does something else.
class _Nested extends _Small {
  _Nested(super.pressed);

  @override
  Future<void> start(WidgetController tester) =>
      (tester as WidgetTester).pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: Material(
            child: Center(
              child: SizedBox(
                width: 300,
                height: 100,
                child: Semantics(
                  container: true,
                  explicitChildNodes: true,
                  button: true,
                  label: 'Row',
                  onTap: () {},
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => pressed.add('row'),
                    child: Center(
                      child: TextButton(
                        onPressed: () => pressed.add('chip'),
                        child: const Text('Chip'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}

/// A row that opens a page and says something else afterwards, as a task does
/// at midnight; the page has a button that closes it.
class _Renamed extends _Small {
  _Renamed(super.pressed);

  var _opened = 0;

  @override
  Future<void> start(WidgetController tester) =>
      (tester as WidgetTester).pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: Material(
            child: StatefulBuilder(
              builder: (context, setState) => Column(
                children: [
                  TextButton(
                    onPressed: () async {
                      setState(() => _opened++);
                      await showDialog<void>(
                        context: context,
                        builder: (context) => AlertDialog(
                          content: const Text('Lamp'),
                          actions: [
                            for (final name in [
                              'Cancel',
                              'Lend',
                              'Sell',
                              'Keep',
                            ])
                              TextButton(
                                onPressed: () {
                                  pressed.add(name);
                                  Navigator.pop(context);
                                },
                                child: Text(name),
                              ),
                          ],
                        ),
                      );
                    },
                    child: Text(
                      'Mend the lamp in the hall '
                      '${_opened == 0 ? 'When Today' : 'When Overdue'}',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}

/// A field that a first tap misses, as when the keyboard moves it.
class _Moving extends _Small {
  _Moving(super.pressed);

  @override
  Future<void> start(WidgetController tester) {
    var still = false;
    return (tester as WidgetTester).pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        home: Material(
          child: StatefulBuilder(
            builder: (_, setState) => Listener(
              onPointerUp: (_) => setState(() => still = true),
              child: AbsorbPointer(
                absorbing: !still,
                child: TextField(
                  decoration: const InputDecoration(labelText: 'Name'),
                  onChanged: (_) => pressed.add('typed'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Each tab shows its own buttons, and a choice goes back to the first tab.
class _Modes extends _Small {
  _Modes(super.pressed);

  @override
  Future<void> start(WidgetController tester) {
    var mode = 'Listen';
    return (tester as WidgetTester).pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        home: Material(
          child: StatefulBuilder(
            builder: (context, setState) => Column(
              children: [
                for (final name in ['Listen', 'Play'])
                  TextButton(
                    onPressed: () => setState(() => mode = name),
                    child: Text(name),
                  ),
                if (mode == 'Play')
                  for (final name in ['Low', 'High'])
                    TextButton(
                      onPressed: () {
                        pressed.add(name);
                        setState(() => mode = 'Listen');
                        showDialog<void>(
                          context: context,
                          builder: (context) => AlertDialog(
                            content: Text('$name tone'),
                            actions: [
                              TextButton(
                                onPressed: () => pressed.add('$name louder'),
                                child: const Text('Louder'),
                              ),
                            ],
                          ),
                        );
                      },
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

/// A button that works for a second before its page opens.
class _Slow extends _Small {
  _Slow(super.pressed);

  @override
  Future<void> start(WidgetController tester) =>
      (tester as WidgetTester).pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () async {
                  await Future<void>.delayed(const Duration(seconds: 1));
                  if (!context.mounted) return;
                  await Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => _Late(() => pressed.add('behind it')),
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

  @override
  List<String> pages(WidgetController tester) => [
    if (find.byType(_Late).evaluate().isNotEmpty) 'Second' else 'First',
  ];
}

/// A dialog that closes first and opens its page a while later.
class _SlowMenu extends _Small {
  _SlowMenu(super.pressed);

  @override
  Future<void> start(WidgetController tester) =>
      (tester as WidgetTester).pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () async {
                  final yes = await showDialog<bool>(
                    context: context,
                    builder: (context) => AlertDialog(
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text('Tree'),
                        ),
                      ],
                    ),
                  );
                  if (yes != true) return;
                  await Future<void>.delayed(const Duration(milliseconds: 900));
                  if (!context.mounted) return;
                  await Navigator.push<void>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => _Late(() => pressed.add('behind it')),
                    ),
                  );
                },
                child: const Text('Choose'),
              ),
            ),
          ),
        ),
      );
}

class _Late extends StatelessWidget {
  const _Late(this.onPressed);

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Center(
    child: TextButton(onPressed: onPressed, child: const Text('Behind it')),
  );
}

/// Two main tabs; the second is also reached from a page of the first.
class _TwoTabs extends _Small {
  _TwoTabs(super.pressed);

  String _shown = 'One';
  late StateSetter _set;

  void _show(String name) => _set(() => _shown = name);

  @override
  Future<void> start(WidgetController tester) {
    _shown = 'One';
    return (tester as WidgetTester).pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        home: Material(
          child: StatefulBuilder(
            builder: (_, setState) {
              _set = setState;
              return Column(
                children: [
                  if (!_shown.startsWith('Page'))
                    TextButton(
                      onPressed: () => _show('Page of $_shown'),
                      child: const Text('Deeper'),
                    ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      for (final (i, name) in ['One', 'Two'].indexed)
                        TextButton(
                          onPressed: () => _show(name),
                          child: Text('$name Tab ${i + 1} of 2'),
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  @override
  Future<bool> home(WidgetController tester) async {
    _show('One');
    return true;
  }

  @override
  List<String> pages(WidgetController tester) => [_shown];
}

/// A bar at the bottom lies over a row until the list is scrolled.
class _Covered extends _Small {
  _Covered(super.pressed);

  @override
  Future<void> start(WidgetController tester) =>
      (tester as WidgetTester).pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: Material(
            child: Stack(
              children: [
                ListView(
                  children: [
                    for (var row = 0; row < 20; row++)
                      ListTile(
                        title: Text('Row ${'abcdefghijklmnopqrst'[row]}'),
                        onTap: () => pressed.add('row $row'),
                      ),
                  ],
                ),
                Align(
                  alignment: Alignment.bottomCenter,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    excludeFromSemantics: true,
                    onTap: () {},
                    child: const SizedBox(height: 100, width: 800),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

/// A page that only a link from outside opens.
class _Door extends _Small {
  _Door(super.pressed);

  late WidgetTester _tester;

  Future<void> _show(Key key, String name) => _tester.pumpWidget(
    MaterialApp(
      key: key,
      home: Center(
        child: TextButton(
          onPressed: () => pressed.add(name),
          child: Text(name),
        ),
      ),
    ),
  );

  @override
  Future<void> start(WidgetController tester) {
    _tester = tester as WidgetTester;
    return _show(UniqueKey(), 'inside');
  }

  @override
  Future<bool> home(WidgetController tester) async => false;

  @override
  Map<String, Future<void> Function()> get doors => {
    'broken': () async => throw StateError('no such place'),
    '/shared': () => _show(const ValueKey('door'), 'behind the door'),
  };
}

/// A list of the user's things, with a menu that has nothing to do with them.
class _ListMenu extends _Small {
  _ListMenu(super.pressed);

  @override
  bool listsContent(String kind) => true;

  @override
  Future<void> start(WidgetController tester) =>
      (tester as WidgetTester).pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: Material(
            child: Center(
              child: PopupMenuButton<String>(
                onSelected: pressed.add,
                itemBuilder: (_) => [
                  for (var i = 0; i < 9; i++)
                    PopupMenuItem(
                      value: 'c${_letters(i)}',
                      child: Text('c${_letters(i)}'),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
}

/// A menu's button shows the last choice; a screen reader can't press the tab.
class _Menu extends _Small {
  _Menu(super.pressed);

  @override
  Future<void> start(WidgetController tester) {
    var chosen = 'Auto';
    return (tester as WidgetTester).pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        home: Material(
          child: StatefulBuilder(
            builder: (_, setState) => Column(
              children: [
                PopupMenuButton<String>(
                  tooltip: '',
                  onSelected: (name) => setState(() {
                    pressed.add(name);
                    chosen = name;
                  }),
                  itemBuilder: (_) => [
                    for (final name in ['Auto', 'Slow', 'Fast'])
                      PopupMenuItem(value: name, child: Text('Take $name')),
                  ],
                  child: Text('$chosen speed'),
                ),
                GestureDetector(
                  excludeFromSemantics: true,
                  onTap: () => pressed.add('tab'),
                  child: Semantics(
                    button: true,
                    excludeSemantics: true,
                    label: 'Songs',
                    child: const SizedBox(
                      width: 80,
                      height: 40,
                      child: Text('x'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Settings lie behind a long chain of pages and behind a tab.
class _Deep extends _Small {
  _Deep(super.pressed);

  @override
  List<String> pages(WidgetController tester) => [
    for (final page in tester.widgetList<_Level>(find.byType(_Level)))
      'Level${page.depth}',
  ];

  @override
  Future<void> start(WidgetController tester) => (tester as WidgetTester)
      .pumpWidget(MaterialApp(key: UniqueKey(), home: _Level(0, pressed)));
}

class _Level extends StatelessWidget {
  const _Level(this.depth, this.pressed);

  final int depth;
  final Set<String> pressed;

  @override
  Widget build(BuildContext context) {
    void open(int depth) => Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => _Level(depth, pressed)));
    return Material(
      child: Column(
        children: [
          if (depth < 16)
            TextButton(
              onPressed: () => open(depth + 1),
              child: Text('Further ${_letters(depth)}'),
            ),
          if (depth == 0)
            TextButton(
              onPressed: () => open(15),
              child: const Text('Settings\nTab 2 of 2'),
            ),
          if (depth == 16)
            TextButton(
              onPressed: () => pressed.add('the last'),
              child: const Text('Switch'),
            ),
        ],
      ),
    );
  }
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

/// "Add" opens its page once: what leaving it started never ends, and the next
/// press waits for that. "Fine" opens each time; "Silent" does nothing.
class _OnlyOnce extends _Small {
  _OnlyOnce(super.pressed);

  Future<void> _before = Future.value();

  @override
  Future<void> start(WidgetController tester) =>
      (tester as WidgetTester).pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: Material(
            child: Builder(
              builder: (context) {
                Future<void> open() => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => _Second(pressed)),
                );
                return Column(
                  children: [
                    TextButton(
                      onPressed: () async {
                        await _before;
                        await open();
                        _before = Completer<void>().future;
                      },
                      child: const Text('Add'),
                    ),
                    TextButton(onPressed: open, child: const Text('Fine')),
                    TextButton(onPressed: () {}, child: const Text('Silent')),
                  ],
                );
              },
            ),
          ),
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

  testWidgets('reports a button that works only once', (tester) async {
    final (report, _, lines) = await walk(tester, app: _OnlyOnce.new);
    expect(report['problems'], [
      allOf(contains('Add'), contains('second press did nothing')),
    ]);
    final events = lines.cast<Map<String, Object?>>();
    expect(problems(events), report['problems']);
    expect(didNothing(events).values, contains(contains('Silent')));
    expect(didNothing(events).values, isNot(contains(contains('Fine'))));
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

  testWidgets('presses the app\'s own buttons in a content list', (
    tester,
  ) async {
    final (_, pressed, _) = await walk(
      tester,
      app: (pressed) => _Things(pressed)..words = {'Bay', 'Fig'},
    );
    expect(pressed, containsAll(['Bay', 'Fig']));
    expect(pressed, hasLength(7));
  });

  testWidgets('presses every choice of a menu over a content list', (
    tester,
  ) async {
    final (report, pressed, _) = await walk(tester, app: _ListMenu.new);
    expect(
      pressed,
      containsAll([for (var i = 0; i < 9; i++) 'c${_letters(i)}']),
    );
    expect(report['missing'], isEmpty);
  });

  testWidgets('knows a menu again whatever page lies behind it', (
    tester,
  ) async {
    final (report, pressed, lines) = await walk(tester, app: _Behind.new);
    expect(pressed, {'One', 'Two', 'Three'});
    expect(report['missing'], isEmpty);
    expect(lines.where((line) => line['event'] == 'unreached'), isEmpty);
  });

  testWidgets('says why a button was never pressed', (tester) async {
    final (report, pressed, _) = await walk(tester, app: _Vanishing.new);
    expect(pressed, {'first'});
    expect(
      (report['missing'] as Map).values.single,
      endsWith('second (tap): was gone from the page when it was its turn'),
    );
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

  testWidgets('presses a row beside the button in its middle', (tester) async {
    final (_, pressed, _) = await walk(tester, app: _Nested.new);
    expect(pressed, {'row', 'chip'});
  });

  testWidgets('taps a field again that moved away', (tester) async {
    final (report, pressed, _) = await walk(tester, app: _Moving.new);
    expect(pressed, {'typed'});
    expect(report['problems'], isEmpty);
  });

  testWidgets('waits for a page that opens late', (tester) async {
    final (_, pressed, lines) = await walk(tester, app: _Slow.new);
    expect(pressed, {'behind it'});
    expect(
      lines.where((line) => line['label'] == 'Open').last['result'],
      startsWith('-> Second'),
    );
  });

  testWidgets('waits for a page that opens after its dialog closed', (
    tester,
  ) async {
    final (_, pressed, lines) = await walk(tester, app: _SlowMenu.new);
    expect(pressed, {'behind it'});
    expect(
      lines.where((line) => line['label'] == 'Tree').first['result'],
      isNot('-> First|'),
    );
  });

  testWidgets('starts a way at its last main tab', (tester) async {
    final (report, _, lines) = await walk(tester, app: _TwoTabs.new);
    expect(report['missing'], isEmpty);
    final paths = {
      for (final line in lines)
        if (line['event'] == 'page') line['kind']: line['path'],
    };
    expect(paths['Page of Two|'], [
      ['button|Two Tab # of #|10', 'tap'],
      ['button|Deeper|6', 'tap'],
    ]);
  });

  testWidgets('taps again what lay under a bar', (tester) async {
    final (_, pressed, _) = await walk(tester, app: _Covered.new);
    // The last rows stay under the bar however far the list is scrolled.
    expect(
      pressed,
      containsAll([for (var row = 0; row < 18; row++) 'row $row']),
    );
  });

  testWidgets('goes in through doors that no button leads to', (tester) async {
    final (report, pressed, _) = await walk(tester, app: _Door.new);
    // One that breaks is an error of the app and doesn't end the walk.
    expect('${report['errors']}', contains('no such place'));
    expect(pressed, {'inside', 'behind the door'});
    expect(report['missing'], isEmpty);
  });

  testWidgets('opens a menu again whose button shows the last choice', (
    tester,
  ) async {
    final (report, pressed, _) = await walk(tester, app: _Menu.new);
    expect(pressed, {'Auto', 'Slow', 'Fast', 'tab'});
    expect(report['missing'], isEmpty);
    expect(report['unreadable'], ['First: "Songs" without a tap action']);
  });

  testWidgets('brings back what only a tab or filter shows', (tester) async {
    final (report, pressed, _) = await walk(tester, app: _Modes.new);
    expect(pressed, containsAll(['Low', 'High']));
    expect(report['missing'], isEmpty);
  });

  testWidgets('finds a page again when its row says something else', (
    tester,
  ) async {
    final (report, pressed, lines) = await walk(tester, app: _Renamed.new);
    expect(pressed, {'Cancel', 'Lend', 'Sell', 'Keep'});
    // What closes the page comes last.
    final order = [
      for (final line in lines)
        if (line['event'] == 'press') line['label'],
    ];
    expect(order.indexOf('Cancel'), greaterThan(order.indexOf('Keep')));
    expect(report['missing'], isEmpty);
    expect(lines.where((line) => line['event'] == 'unreached'), isEmpty);
  });

  testWidgets('tabs come first and no page is too far away', (tester) async {
    final (report, pressed, lines) = await walk(tester, app: _Deep.new);
    expect(pressed, {'the last'});
    expect(report['pages'], 17);
    expect(report['missing'], isEmpty);
    final last = lines.firstWhere(
      (line) => '${line['kind']}'.startsWith('Level15'),
    );
    expect(last['path'], hasLength(1));
  });

  testWidgets('a broken check does not stop the walk', (tester) async {
    final (report, pressed, _) = await walk(tester, app: _BrokenCheck.new);
    expect(pressed, {'tap', 'long', 'typed', 'far down'});
    expect(report['problems'], [contains('broken check')]);
  });

  testWidgets('does not turn a calendar through a hundred years', (
    tester,
  ) async {
    final (report, pressed, _) = await walk(tester, app: _Months.new);
    expect(pressed, {'day'});
    expect(report['finished'], isTrue);
  });

  testWidgets('waits until the message over a button or field has gone', (
    tester,
  ) async {
    final (report, pressed, _) = await walk(tester, app: _Told.new);
    expect(pressed, {'last row', 'typed'});
    expect(report['problems'], isEmpty);
  });

  testWidgets('an overflow names the row that is too narrow', (tester) async {
    final keep = FlutterError.onError;
    String? named;
    FlutterError.onError = (details) =>
        named = ButtonWalk.widgetNamed('$details');
    await tester.pumpWidget(
      const Center(
        child: SizedBox(
          width: 10,
          child: Row(
            textDirection: TextDirection.ltr,
            children: [SizedBox(width: 20, height: 5)],
          ),
        ),
      ),
    );
    FlutterError.onError = keep;
    expect(named, contains('Row:file://'));
    expect(named, contains('walk_test.dart:'));
  });
}
