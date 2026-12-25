import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/app_code.dart';

/// What makes a widget class a screen, sheet or dialog: its build (or its
/// State's build) puts up one of these.
const _screenMarkers = [
  'Scaffold(',
  'SettingsPage(',
  'AppSheet(',
  'AlertDialog(',
  'Dialog.fullscreen(',
  'Dialog(',
];

/// Widget classes in lib/ whose code puts up a screen, sheet or dialog,
/// mapped to their file.
Map<String, String> screenClasses(Directory lib) {
  final widget = RegExp(
    r'class (\w+) extends (?:StatelessWidget|StatefulWidget)',
  );
  final anyClass = RegExp(
    r'^(?:abstract |final |base |sealed )*class ',
    multiLine: true,
  );
  final found = <String, String>{};
  for (final entity in lib.listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.dart')) continue;
    if (entity.path.endsWith('.g.dart')) continue;
    final source = entity.readAsStringSync();
    final starts = anyClass.allMatches(source).map((m) => m.start).toList()
      ..add(source.length);
    String bodyAt(int start) =>
        source.substring(start, starts.firstWhere((s) => s > start));
    for (final match in widget.allMatches(source)) {
      final name = match.group(1)!;
      var body = bodyAt(match.start);
      final bare = name.startsWith('_') ? name.substring(1) : name;
      final state = RegExp(
        'class _?${bare}State extends State<$name>',
      ).firstMatch(source);
      if (state != null) body += bodyAt(state.start);
      if (_screenMarkers.any(body.contains)) {
        found[name] = entity.path.replaceAll(r'\', '/');
      }
    }
  }
  return found;
}

void main() {
  test('every screen, sheet and dialog in lib/ has a FigCraft frame or is listed', () {
    final inventory =
        (jsonDecode(File('design/screen_inventory.json').readAsStringSync())
                as Map)
            .cast<String, Object?>();
    final frames =
        ((jsonDecode(File('design/screens.json').readAsStringSync())
                    as Map)['frames']
                as Map)
            .cast<String, Object?>();
    final framed = (inventory['framed'] as Map).cast<String, Object?>();
    final parts = (inventory['parts'] as Map).cast<String, Object?>();
    final unframed = (inventory['unframed'] as Map).cast<String, Object?>();
    final baseline = ((inventory['baseline'] as Map)['unframed'] as num)
        .toInt();

    final problems = <String>[];
    final found = screenClasses(Directory('lib'));
    for (final e in found.entries) {
      final lists = [
        if (framed.containsKey(e.key)) 'framed',
        if (parts.containsKey(e.key)) 'parts',
        if (unframed.containsKey(e.key)) 'unframed',
      ];
      if (lists.isEmpty) {
        problems.add(
          '${e.key} (${e.value}) is a new screen, sheet or dialog with no FigCraft frame. '
          'Draw it in design/figcraft/specs (light and dark), add it to design/screens.json '
          'with a screen test, then list ${e.key} under "framed" in design/screen_inventory.json '
          '(see docs/design-system.md, "Design pipeline").',
        );
      } else if (lists.length > 1) {
        problems.add('${e.key} is listed under both ${lists.join(' and ')}');
      }
    }
    for (final name in {...framed.keys, ...parts.keys, ...unframed.keys}) {
      if (!found.containsKey(name)) {
        problems.add(
          '$name is listed in design/screen_inventory.json but is no longer a screen class in lib/: remove it',
        );
      }
    }
    for (final e in framed.entries) {
      for (final frame in (e.value as List).cast<String>()) {
        if (!frames.containsKey(frame))
          problems.add(
            '${e.key} names frame $frame, which design/screens.json does not have',
          );
      }
    }
    if (unframed.length > baseline) {
      problems.add(
        'unframed has ${unframed.length} entries, above its baseline $baseline: a new screen needs a frame, '
        'it cannot be added to unframed',
      );
    }
    expect(problems, isEmpty, reason: problems.join('\n'));
    expect(
      baseline,
      unframed.length,
      reason:
          'lower baseline.unframed to ${unframed.length} now that a screen got its frame',
    );
  });

  test('every dialog and sheet built in a function is listed (FAST.46)', () {
    final inventory =
        (jsonDecode(File('design/screen_inventory.json').readAsStringSync())
                as Map)
            .cast<String, Object?>();
    final frames =
        (jsonDecode(File('design/screens.json').readAsStringSync())
                as Map)['frames']
            as Map;
    final problems = dialogProblems(
      AppCode.read(Directory('lib')),
      inventory,
      frames.keys.cast<String>().toSet(),
    );
    expect(problems, isEmpty, reason: problems.join('\n'));
  });

  test('a new dialog in a function fails, one of a listed class does not', () {
    final inventory = {
      'framed': {'GoodSheet': <String>[]},
      'unframed': <String, String>{},
      'dialogs': {
        'framed': <String, List<String>>{},
        'parts': <String, String>{},
        'unframed': <String, String>{},
      },
      'baseline': {'unframed': 0, 'dialogs': 0},
    };
    final code = AppCode([], [], [])
      ..add('lib/a.dart', '''
Future<void> ask(BuildContext context) => showDialog<void>(
  context: context,
  builder: (_) => AlertDialog(title: const Text('Sure?')),
);
Future<void> good(BuildContext context) =>
    showAppSheet<void>(context, builder: (_) => const GoodSheet());
''');
    expect(dialogProblems(code, inventory, {}), [
      contains('ask: Sure? (lib/a.dart:1)'),
    ]);
  });
}

/// What is wrong between the dialogs in the code and the inventory's
/// "dialogs", one line per fault.
List<String> dialogProblems(
  AppCode code,
  Map<String, Object?> inventory,
  Set<String> frames,
) {
  final dialogs = (inventory['dialogs'] as Map).cast<String, Object?>();
  final framed = (dialogs['framed'] as Map).cast<String, List<Object?>>();
  final parts = (dialogs['parts'] as Map).cast<String, String>();
  final unframed = (dialogs['unframed'] as Map).cast<String, String>();
  final baseline = ((inventory['baseline'] as Map)['dialogs'] as num).toInt();
  final found = code.functionDialogs({
    for (final list in ['framed', 'unframed'])
      ...(inventory[list] as Map).keys.cast<String>(),
  });
  final lists = [framed.keys, parts.keys, unframed.keys];
  return [
    for (final MapEntry(key: name, value: where) in found.entries)
      switch (lists.where((l) => l.contains(name)).length) {
        0 =>
          '$name ($where) is a new dialog or sheet with no FigCraft frame. Draw '
              'it (docs/design-system.md, "Design pipeline"), then list it under '
              'dialogs.framed in design/screen_inventory.json.',
        1 => null,
        _ => '$name is listed twice under "dialogs"',
      },
    for (final name in lists.expand((l) => l))
      if (!found.containsKey(name))
        '$name is listed under "dialogs" in design/screen_inventory.json but is '
            'no longer built in lib/: remove or rename it',
    for (final MapEntry(key: name, value: named) in framed.entries)
      for (final frame in named)
        if (!frames.contains(frame))
          '$name names frame $frame, which design/screens.json does not have',
    if (unframed.length > baseline)
      'dialogs.unframed has ${unframed.length} entries, above its baseline '
          '$baseline: a new dialog needs a frame',
    if (unframed.length < baseline)
      'lower baseline.dialogs to ${unframed.length}',
  ].nonNulls.toList();
}
