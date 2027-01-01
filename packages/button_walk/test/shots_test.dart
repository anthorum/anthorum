// Pictures and measurements on small pages: one per fault, and good ones.
import 'dart:convert';
import 'dart:io';

import 'package:button_walk/button_walk.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _page(Widget child) => Scaffold(body: Center(child: child));

Widget _button(String name, {VoidCallback? onPressed}) =>
    TextButton(onPressed: onPressed ?? () {}, child: Text(name));

class _SearchPage extends StatelessWidget {
  const _SearchPage({this.typed = '', this.filter = false});
  final String typed;
  final bool filter;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      children: [
        const SizedBox(height: 40),
        TextFormField(
          initialValue: typed,
          decoration: const InputDecoration(labelText: 'Search'),
        ),
        FilterChip(
          label: const Text('Letters'),
          selected: filter,
          onSelected: (_) {},
        ),
        const Text('No matches'),
      ],
    ),
  );
}

/// A button "Open" that opens a sheet or dialog.
Widget _opens(void Function(BuildContext context) open) =>
    _page(Builder(builder: (c) => _button('Open', onPressed: () => open(c))));

Widget _sheet(List<Widget> children) => _opens(
  (context) => showModalBottomSheet<void>(
    context: context,
    builder: (_) => Column(mainAxisSize: MainAxisSize.min, children: children),
  ),
);

Widget _menu(int entries) => _page(
  PopupMenuButton<int>(
    tooltip: 'More',
    itemBuilder: (_) => [
      for (var i = 0; i < entries; i++)
        PopupMenuItem(value: i, child: Text('Entry $i')),
    ],
  ),
);

final _faults = <String, Widget>{
  'M-SIZE': _page(
    Semantics(
      container: true,
      button: true,
      label: 'Tiny',
      onTap: () {},
      child: const SizedBox(width: 20, height: 20),
    ),
  ),
  'M-NAME': _page(
    GestureDetector(onTap: () {}, child: const SizedBox(width: 60, height: 60)),
  ),
  'M-CUT': _page(
    const SizedBox(
      width: 80,
      child: Text(
        'A long name that has no room',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    ),
  ),
  'M-OVERFLOW': _page(
    const SizedBox(
      width: 100,
      child: Row(children: [SizedBox(width: 200, child: Text('Too wide'))]),
    ),
  ),
  'M-CONTRAST': _page(
    const Text('Pale words', style: TextStyle(color: Color(0xFFDDDDDD))),
  ),
  'M-CLOSE': _sheet([const Text('No way out')]),
  'M-MENU': _menu(12),
  'M-WIDE': _opens(
    (context) => showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        insetPadding: EdgeInsets.zero,
        child: SizedBox(width: 700, child: _button('Close')),
      ),
    ),
  ),
  'M-UNASKED': const _SearchPage(),
};

final _good = <String, Widget>{
  'page': _page(_button('Save')),
  'sheet': _sheet([_button('Close')]),
  'menu': _menu(3),
};

/// The made-up app of the walk: a first page with a button to a long list.
class _Two extends WalkApp {
  @override
  Future<void> start(WidgetController tester) =>
      (tester as WidgetTester).pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: Builder(
            builder: (context) => _page(
              _button(
                'Next',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => Scaffold(
                      appBar: AppBar(title: const Text('Second')),
                      body: ListView(
                        children: [
                          for (var i = 0; i < 30; i++) _button('Line $i'),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  @override
  Future<bool> home(WidgetController tester) async {
    (tester as WidgetTester)
        .state<NavigatorState>(find.byType(Navigator).first)
        .popUntil((route) => route.isFirst);
    return true;
  }

  @override
  List<String> pages(WidgetController tester) => [
    find.byType(AppBar).evaluate().isEmpty ? 'First' : 'Second',
  ];
}

List<Map<String, Object?>> _lines(Directory folder) => [
  for (final line in File('${folder.path}/shots.jsonl').readAsLinesSync())
    jsonDecode(line) as Map<String, Object?>,
];

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('shots'));
  tearDown(() => folder.deleteSync(recursive: true));

  Future<Map<String, Object?>> shoot(
    WidgetTester tester,
    Widget page, {
    Finder? open,
    Size? size,
  }) async {
    if (size != null) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
    }
    final semantics = tester.ensureSemantics();
    final log = <String>[];
    final shots = Shots(tester, folder, log: log.add);
    await shots.loadFonts();
    await tester.pumpWidget(MaterialApp(key: UniqueKey(), home: page));
    tester.takeException(); // the page that overflows says so
    for (final open in [find.text('Open'), find.byTooltip('More'), ?open]) {
      if (open.evaluate().isNotEmpty) await tester.tap(open);
    }
    await tester.pumpAndSettle();
    await shots.take(page: 'Page', kind: 'Page||', overlay: false);
    semantics.dispose();
    expect(log.where((line) => line.contains('shot-error')), isEmpty);
    return _lines(folder).last;
  }

  List<Map> measured(Map<String, Object?> shot) =>
      (shot['measured']! as List).cast<Map>();

  for (final MapEntry(key: check, value: page) in _faults.entries) {
    testWidgets('$check finds its fault', (tester) async {
      final shot = await shoot(tester, page);
      expect([for (final f in measured(shot)) f['check']], contains(check));
    });
  }

  Iterable<Object?> checks(Map<String, Object?> shot) =>
      measured(shot).map((f) => f['check']);

  testWidgets('a list behind a menu does not cut it', (tester) async {
    final shot = await shoot(
      tester,
      Scaffold(
        appBar: AppBar(
          actions: [
            PopupMenuButton<int>(
              tooltip: 'More',
              itemBuilder: (_) => [
                for (var i = 0; i < 5; i++)
                  PopupMenuItem(value: i, child: Text('Entry $i')),
              ],
            ),
          ],
        ),
        // Narrow, so that its middle lies under the menu.
        body: Align(
          alignment: Alignment.topRight,
          child: SizedBox(
            width: 100,
            height: 100,
            child: ListView(children: const [SizedBox(height: 900)]),
          ),
        ),
      ),
    );
    expect(checks(shot), isNot(contains('M-MENU')));
  });

  testWidgets('text under an open dropdown is not measured', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: _sheet([
          DropdownButton<int>(
            value: 0,
            onChanged: (_) {},
            items: [
              for (var i = 0; i < 3; i++)
                DropdownMenuItem(value: i, child: Text('Item $i')),
            ],
          ),
          for (var i = 0; i < 4; i++) Text('Behind $i'),
          _button('Close'),
        ]),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Item 0'));
    await tester.pumpAndSettle();
    await Shots(tester, folder).take(page: 'P', kind: 'P||', overlay: true);
    semantics.dispose();
    final shot = _lines(folder).last;
    expect(
      measured(shot).where((f) => '${f['label']}'.startsWith('Behind')),
      isEmpty,
    );
    expect(checks(shot), isNot(contains('M-CLOSE')));
  });

  testWidgets('text that is painted over is not measured', (tester) async {
    final shot = await shoot(
      tester,
      _page(
        const Stack(
          children: [
            SizedBox(
              width: 80,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Pale', style: TextStyle(color: Color(0xFFDDDDDD))),
                  Text(
                    'A long name that has no room',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Row(children: [SizedBox(width: 200, child: Text('Wide'))]),
                ],
              ),
            ),
            Positioned.fill(child: ColoredBox(color: Color(0xFF000000))),
          ],
        ),
      ),
    );
    expect(shot['measured'], isEmpty);
  });

  testWidgets('supplementary private-use glyphs are icons', (tester) async {
    final shot = await shoot(
      tester,
      _page(
        const Text('\u{F0000}', style: TextStyle(color: Color(0xFFDDDDDD))),
      ),
    );
    expect(checks(shot), isNot(contains('M-CONTRAST')));
    expect(checks(shot), isNot(contains('M-CUT')));
  });

  testWidgets('a dropdown list is as wide as its field', (tester) async {
    final shot = await shoot(
      tester,
      _page(
        SizedBox(
          width: 340,
          child: DropdownButton<int>(
            isExpanded: true,
            value: 0,
            onChanged: (_) {},
            items: [
              for (var i = 0; i < 3; i++)
                DropdownMenuItem(value: i, child: Text('Entry $i')),
            ],
          ),
        ),
      ),
      open: find.byType(DropdownButton<int>),
    );
    expect(checks(shot), isNot(contains('M-WIDE')));
  });

  testWidgets('no matches is right after a search or with a filter on', (
    tester,
  ) async {
    for (final page in [
      const _SearchPage(typed: 'zebra'),
      const _SearchPage(filter: true),
    ]) {
      final shot = await shoot(tester, page);
      expect(checks(shot), isNot(contains('M-UNASKED')));
    }
  });

  testWidgets('a switch at the far end of a wide row is named', (tester) async {
    Widget row(double width, Widget end) => Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: width,
          child: ListTile(title: const Text('Repair pages'), trailing: end),
        ),
      ),
    );
    final button = Switch(value: true, onChanged: (_) {});
    const wide = Size(1440, 900);
    expect(
      checks(await shoot(tester, row(1440, button), size: wide)),
      contains('M-FAR'),
    );
    for (final good in [row(840, button), row(1440, const Text('On'))]) {
      expect(
        checks(await shoot(tester, good, size: wide)),
        isNot(contains('M-FAR')),
      );
    }
  });

  testWidgets('an open menu is not judged in the dark', (tester) async {
    // It keeps the light surface it was opened with.
    final shot = await shoot(
      tester,
      _page(
        PopupMenuButton<int>(
          tooltip: 'More',
          itemBuilder: (_) => [
            PopupMenuItem(
              value: 0,
              child: Builder(
                builder: (context) => Text(
                  'Entry',
                  style: TextStyle(
                    color:
                        MediaQuery.platformBrightnessOf(context) ==
                            Brightness.dark
                        ? const Color(0xFFDDDDDD)
                        : const Color(0xFF000000),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    expect(checks(shot), isNot(contains('M-CONTRAST')));
  });

  testWidgets('a map that can be moved cuts no text', (tester) async {
    final shot = await shoot(
      tester,
      _page(
        SizedBox(
          width: 200,
          height: 60,
          child: InteractiveViewer(
            constrained: false,
            child: const Text('A long name beyond the edge of the map'),
          ),
        ),
      ),
    );
    expect(checks(shot), isNot(contains('M-CUT')));
  });

  testWidgets('text half behind a clip has no contrast of its own', (
    tester,
  ) async {
    final shot = await shoot(
      tester,
      _page(
        ClipRect(
          child: SizedBox(
            width: 200,
            height: 20,
            child: OverflowBox(
              maxHeight: 60,
              alignment: Alignment.topLeft,
              child: Transform.translate(
                offset: const Offset(0, 8),
                child: const Text(
                  'Pale words',
                  style: TextStyle(color: Color(0xFFDDDDDD)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(checks(shot), isNot(contains('M-CONTRAST')));
  });

  testWidgets('selectable text is a text, not a field', (tester) async {
    final shot = await shoot(tester, _page(const SelectableText('Read me')));
    expect(shot['measured'], isEmpty);
    expect(
      (shot['elements']! as List).single,
      allOf(containsPair('role', 'text'), containsPair('label', 'Read me')),
    );
  });

  for (final way in const ['Not now', 'No', 'Skip', 'Later']) {
    testWidgets('"$way" is a way out of a sheet', (tester) async {
      final shot = await shoot(tester, _sheet([_button(way)]));
      expect(checks(shot), isNot(contains('M-CLOSE')));
    });
  }

  for (final MapEntry(key: name, value: page) in _good.entries) {
    testWidgets('a good $name has no fault', (tester) async {
      final shot = await shoot(tester, page);
      expect(shot['measured'], isEmpty);
      expect(shot['elements'], isNotEmpty);
    });
  }

  testWidgets('writes a line and a picture, and ids go on', (tester) async {
    await shoot(tester, _good['page']!);
    final shot = await shoot(tester, _good['page']!);
    expect(shot['id'], 's002');
    expect(shot['platform'], 'phone');
    expect(shot['width'], 800);
    expect((shot['elements']! as List).single, containsPair('label', 'Save'));
    // A PNG, two pixels for each logical one.
    final png = File('${folder.path}/s002.png').readAsBytesSync();
    expect(ByteData.sublistView(png).getUint32(16), 1600);
  });

  testWidgets('a fault of large text only has its own picture', (tester) async {
    final shot = await shoot(
      tester,
      _page(const SizedBox(width: 70, child: Text('Just fits', maxLines: 1))),
    );
    expect(measured(shot), [
      allOf(containsPair('check', 'M-CUT'), containsPair('variant', 'large')),
    ]);
    expect(shot['pictures'], {'large': 's001-large.png'});
    expect(File('${folder.path}/s001-large.png').existsSync(), isTrue);
    expect(tester.platformDispatcher.textScaleFactor, 1);
  });

  testWidgets('a picture that fails is logged, not thrown', (tester) async {
    final log = <String>[];
    File('${folder.path}/taken').createSync();
    await Shots(
      tester,
      Directory('${folder.path}/taken'),
      log: log.add,
    ).take(page: 'Page', kind: 'Page||', overlay: false);
    expect(log.single, contains('shot-error'));
  });

  testWidgets('the walk ends the same with and without shots', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (_) async => null,
    );
    Future<Map<String, Object?>> walk({required bool shots}) async {
      File(
        '${folder.path}/config.json',
      ).writeAsStringSync(jsonEncode({'shots': shots}));
      final report = await walkIn(folder, tester, _Two());
      return {...report}..remove('seconds');
    }

    final shots = Directory('${folder.path}/shots');
    final without = await walk(shots: false);
    expect(shots.existsSync(), isFalse);
    expect(await walk(shots: true), without);
    expect(
      [for (final shot in _lines(shots)) shot['page']],
      ['First', 'Second'],
    );
    expect(
      File('${folder.path}/results.jsonl').readAsStringSync(),
      isNot(contains('shot-')),
    );
  });
}
