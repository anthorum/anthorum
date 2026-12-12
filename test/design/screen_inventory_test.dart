import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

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
  final widget = RegExp(r'class (\w+) extends (?:StatelessWidget|StatefulWidget)');
  final anyClass = RegExp(r'^(?:abstract |final |base |sealed )*class ', multiLine: true);
  final found = <String, String>{};
  for (final entity in lib.listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.dart')) continue;
    if (entity.path.endsWith('.g.dart')) continue;
    final source = entity.readAsStringSync();
    final starts = anyClass.allMatches(source).map((m) => m.start).toList()..add(source.length);
    String bodyAt(int start) => source.substring(start, starts.firstWhere((s) => s > start));
    for (final match in widget.allMatches(source)) {
      final name = match.group(1)!;
      var body = bodyAt(match.start);
      final bare = name.startsWith('_') ? name.substring(1) : name;
      final state = RegExp('class _?${bare}State extends State<$name>').firstMatch(source);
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
    final inventory = (jsonDecode(File('design/screen_inventory.json').readAsStringSync()) as Map)
        .cast<String, Object?>();
    final frames = ((jsonDecode(File('design/screens.json').readAsStringSync()) as Map)['frames'] as Map)
        .cast<String, Object?>();
    final framed = (inventory['framed'] as Map).cast<String, Object?>();
    final parts = (inventory['parts'] as Map).cast<String, Object?>();
    final unframed = (inventory['unframed'] as Map).cast<String, Object?>();
    final baseline = ((inventory['baseline'] as Map)['unframed'] as num).toInt();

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
        problems.add('$name is listed in design/screen_inventory.json but is no longer a screen class in lib/: remove it');
      }
    }
    for (final e in framed.entries) {
      for (final frame in (e.value as List).cast<String>()) {
        if (!frames.containsKey(frame)) problems.add('${e.key} names frame $frame, which design/screens.json does not have');
      }
    }
    if (unframed.length > baseline) {
      problems.add(
        'unframed has ${unframed.length} entries, above its baseline $baseline: a new screen needs a frame, '
        'it cannot be added to unframed',
      );
    }
    expect(problems, isEmpty, reason: problems.join('\n'));
    expect(baseline, unframed.length, reason: 'lower baseline.unframed to ${unframed.length} now that a screen got its frame');
  });
}
