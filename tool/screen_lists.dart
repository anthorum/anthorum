// Feature: ui_test_tools
//
// Writes the lists of screens, dialogs, ways in and features from the code:
//
//     dart run tool/screen_lists.dart
//
// design/screens.json: a new FigCraft frame, with the test that names it.
// design/screen_inventory.json: every screen and dialog with its frames.
// design/surface_map.json: every menu entry and page with its feature.
// design/features.json: the place of a new file.
//
// Nobody edits a list for a new screen. What the code cannot say stands in a
// comment above the screen (`// Frame:`, `// Surface:`, `// Feature:`,
// test/support/app_code.dart). test/design/screen_lists_test.dart fails when a
// list is not what this command writes.
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_ui/surfaces.dart';

import '../test/support/app_code.dart';
import '../test/support/screen_sources.dart';
import 'design_ratchet.dart';

typedef Json = Map<String, Object?>;

/// A list as the code says it, and what the code does not say yet.
typedef Made = ({Json list, List<String> problems});

const command = 'dart run tool/screen_lists.dart';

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

/// Where a feature gets its way in: here each entry says its surface. Any other
/// file can say it once, at its top.
const doors = {
  'lib/app_mobile.dart',
  'lib/app_mobile/home_panes.dart',
  'lib/rich_editor/block_palette.dart',
  'lib/rich_editor/document_model.dart',
  'lib/rich_editor/editor_choices.dart',
  'lib/rich_editor/editor_parse.dart',
  'packages/anthorum_ui/lib/table/database_screen.dart',
  'lib/widgets/entity_header.dart',
  'lib/widgets/primary_nav.dart',
  'lib/widgets/settings/about_page.dart',
  'lib/widgets/settings/ai_page.dart',
  'lib/widgets/settings/calendars_page.dart',
  'lib/widgets/settings/extensions_page.dart',
  'lib/widgets/settings/general_page.dart',
  'lib/widgets/settings/maintenance_page.dart',
  'lib/widgets/settings/settings_catalog.dart',
  'lib/widgets/settings/sync_storage_page.dart',
  'lib/widgets/start_page.dart',
  'lib/widgets/sync_dashboard.dart',
  'lib/widgets/unified_board.dart',
  'lib/widgets/vaults_sheet.dart',
  'lib/widgets/work_surface.dart',
};

/// Owners that are no feature of their own.
const surfaceParts = {
  'design system': 'a shared component, it opens nothing of its own',
  'editor': 'writing in a page: text formats, blocks and pictures',
  'relations': 'the links block of a person, place or project page',
};

/// Widget classes whose code puts up a screen, sheet or dialog, mapped to their
/// file. [sources] maps a path to its text.
Map<String, String> screenClasses(Map<String, String> sources) {
  final widget = RegExp(
    r'class (\w+) extends (?:StatelessWidget|StatefulWidget)',
  );
  final anyClass = RegExp(
    r'^(?:abstract |final |base |sealed )*class ',
    multiLine: true,
  );
  final found = <String, String>{};
  for (final MapEntry(key: path, value: source) in sources.entries) {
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
      if (_screenMarkers.any(body.contains)) found[name] = path;
    }
  }
  return found;
}

Map<String, T> _sorted<T>(Map<String, T> map) => {
  for (final key in map.keys.toList()..sort()) key: map[key] as T,
};

/// design/screen_inventory.json. [old] is the list as it is: a name without a
/// frame is allowed when it is there already, or when one of the same file went
/// away (a new name for an old dialog).
Made inventoryOf(
  AppCode code,
  Map<String, String> screens,
  Set<String> frames,
  Json old,
) {
  final problems = <String>[];

  Json sort(Map<String, ({String file, Marks marks, String where})> found, Map before) {
    final framed = <String, List<String>>{};
    final parts = <String, String>{}, unframed = <String, String>{};
    for (final MapEntry(key: name, value: it) in found.entries) {
      if (it.marks.noFrame case final why?) {
        parts[name] = why;
        if (it.marks.frames.isNotEmpty) {
          problems.add('$name (${it.where}) has both "Frame:" and "No frame:"');
        }
      } else if (it.marks.frames.isNotEmpty) {
        framed[name] = it.marks.frames;
        for (final frame in it.marks.frames.where((f) => !frames.contains(f))) {
          problems.add(
            '$name (${it.where}) names the frame $frame, which has no specs in '
            'design/figcraft/specs',
          );
        }
      } else {
        unframed[name] = it.file;
      }
    }
    final known = (before['unframed'] as Map? ?? const {}).cast<String, String>();
    final gone = [
      for (final e in known.entries)
        if (!unframed.containsKey(e.key)) e.value,
    ];
    for (final MapEntry(key: name, value: file) in unframed.entries) {
      if (known.containsKey(name) || gone.remove(file)) continue;
      problems.add(
        '$name (${found[name]!.where}) is a new screen, sheet or dialog with no '
        'FigCraft frame. Draw it in design/figcraft/specs (light and dark), '
        'compare it in a test, and write "// Frame: <its frame>" on the line '
        'above it (docs/design-system.md, "Design pipeline").',
      );
    }
    return {
      'framed': _sorted(framed),
      'parts': _sorted(parts),
      'unframed': _sorted(unframed),
    };
  }

  const none = (surface: null, frames: <String>[], noFrame: null);
  final classes = sort({
    for (final MapEntry(key: name, value: file) in screens.entries)
      name: (
        file: file,
        marks: code.classes[name]?.marks ?? none,
        where: file,
      ),
  }, old);
  final dialogs = code.functionDialogs({
    ...(classes['framed'] as Map).keys.cast<String>(),
    ...(classes['unframed'] as Map).keys.cast<String>(),
  });
  return (
    list: {
      'schema': 1,
      'about':
          'Written by $command from the code: do not edit. Every screen, sheet '
          'and dialog of the app, by class, and under "dialogs" those a '
          'function builds without a class ("function: title"). framed: its '
          'FigCraft frames (a "// Frame:" comment above it). parts: why it '
          'needs none ("// No frame:"). unframed: from before this check, may '
          'only shrink.',
      ...classes,
      'dialogs': sort({
        for (final MapEntry(key: name, value: d) in dialogs.entries)
          name: (
            file: d.file,
            marks: d.marks.frames.isEmpty && d.marks.noFrame == null
                ? code.classes[name]?.marks ?? d.marks
                : d.marks,
            where: '${d.file}:${d.line}',
          ),
      }, old['dialogs'] as Map? ?? const {}),
    },
    problems: problems,
  );
}

/// design/surface_map.json.
Made surfaceMapOf(AppCode code) {
  const how =
      'Add the feature to enum Surface in packages/anthorum_ui/lib/surfaces.dart '
      'and draw the entry with its label, or write "// Surface: <the surface it '
      'belongs to>" on the line above (docs/design-system.md, "Every way in is '
      'on the list").';
  final problems = <String>[];
  final known = {...Surface.values.asNameMap().keys, ...surfaceParts.keys};
  String owned(String what, String owner) {
    if (!known.contains(owner)) {
      problems.add('$what belongs to "$owner", which is no surface');
    }
    return owner;
  }

  final entries = <String, Object>{};
  for (final MapEntry(key: file, value: owner) in code.fileSurfaces.entries) {
    owned(file, owner);
    if (doors.contains(file)) {
      problems.add('$file is a front door: each entry says its own surface');
    }
  }
  final unowned = <String, Set<String>>{};
  for (final e in code.entries) {
    // An entry that takes its name from the list is on the list.
    if (e.label.startsWith('Surface.')) continue;
    final whole = doors.contains(e.file) ? null : code.fileSurfaces[e.file];
    if (whole != null && e.surface == null) {
      entries.putIfAbsent(e.file, () => whole);
    } else if (e.surface case final owner?) {
      final listed = entries[e.file];
      (listed is Map<String, String>
          ? listed
          : entries[e.file] = <String, String>{})[e.label] = owned(
        '"${e.label}" in ${e.file}',
        owner,
      );
    } else {
      (unowned[e.file] ??= {}).add('${e.label} (line ${e.line})');
    }
  }
  for (final MapEntry(key: file, value: labels) in unowned.entries) {
    problems.add('$file has new menu entries: ${labels.join(', ')}. $how');
  }

  final pages = <String, String>{};
  final homeless = <String, String>{};
  for (final page in code.pages) {
    final own = code.classes[page.name];
    final owner =
        own?.marks.surface ?? page.surface ?? code.fileSurfaces[own?.file];
    if (owner == null) {
      homeless[page.name] = '${page.file}:${page.line}';
    } else {
      pages[page.name] = owned(page.name, owner);
    }
  }
  for (final MapEntry(key: name, value: file) in homeless.entries) {
    if (!pages.containsKey(name)) {
      problems.add('$name ($file) is a new page. $how');
    }
  }
  return (
    list: {
      'schema': 1,
      'about':
          'Written by $command from the code: do not edit. Every menu entry and '
          'page of the app and the surface it belongs to: a name of enum '
          'Surface (packages/anthorum_ui/lib/surfaces.dart) or a key of '
          '"parts" (no feature of its own). The code says it in a '
          '"// Surface:" comment.',
      'entries': _sorted({
        for (final MapEntry(key: file, value: owner) in entries.entries)
          file: owner is Map<String, String> ? _sorted(owner) : owner,
      }),
      'pages': _sorted(pages),
      'parts': surfaceParts,
    },
    problems: problems,
  );
}

/// design/screens.json: [old] with a covered entry for each new frame, without
/// the frames whose specs are gone. [tests] maps a test's path to its text. Known
/// differences and frames checked by eye stay as they were written.
Made screensOf(
  Json old,
  Map<String, String> specHashes,
  Map<String, String> tests,
) {
  final problems = <String>[];
  final frames = <String, Object?>{};
  var removed = 0;
  final paths = tests.keys.toList()
    ..sort((a, b) {
      int rank(String p) => p.endsWith('_frames_test.dart') ? 0 : 1;
      return rank(a) != rank(b) ? rank(a) - rank(b) : a.compareTo(b);
    });
  String? testOf(String id) {
    // `'share_editor dark frame'` or `// frame: share_editor`.
    final named = RegExp('(?:[\'"]|// frame:.*\\b)${RegExp.escape(id)}\\b');
    return paths.where((p) => tests[p]!.contains(named)).firstOrNull;
  }

  for (final MapEntry(key: id, value: entry) in (old['frames'] as Map).entries) {
    final frame = (entry as Map).cast<String, Object?>();
    if (frame['status'] != 'pending' && !specHashes.containsKey(id)) {
      if (frame['status'] == 'covered') removed++;
      continue;
    }
    final moved =
        frame['status'] == 'covered' &&
        !(tests[frame['test']] ?? '').contains(id as String);
    frames[id as String] = moved ? {...frame, 'test': ?testOf(id)} : frame;
  }
  for (final id in specHashes.keys.toList()..sort()) {
    if (frames.containsKey(id)) continue;
    final test = testOf(id);
    if (test == null) {
      problems.add(
        'No test names the frame $id: compare the screen with it in a '
        'test/design/*_frames_test.dart',
      );
    } else {
      frames[id] = {'status': 'covered', 'test': test};
    }
  }
  final list = {...old, 'frames': _sorted(frames)};
  try {
    list['baseline'] = updatedBaseline(
      screens: list,
      specHashes: specHashes,
      removed: removed,
    );
  } on StateError catch (e) {
    problems.add('design/screens.json: ${e.message}');
  }
  return (list: list, problems: problems);
}

final _feature = RegExp(r'^\W*Feature: (\w+)\W*$', multiLine: true);

/// design/features.json: [old] with the files that say their feature at the top
/// (`Feature: <id>`, or the `// Surface:` of a whole file), without the files
/// that are gone. [tops] maps a code file to its first lines.
Made featuresOf(Json old, Map<String, String> tops, Map<String, String> fileSurfaces) {
  final problems = <String>[];
  final features = {
    for (final e in (old['features'] as Map).entries)
      e.key as String: {...(e.value as Map).cast<String, Object?>()},
  };
  bool there(String entry) => entry.endsWith('/')
      ? Directory(entry).existsSync()
      : tops.containsKey(entry) || File(entry).existsSync();
  final files = {
    for (final e in features.entries)
      e.key: [...(e.value['files'] as List).cast<String>().where(there)],
  };
  String? place(String path) {
    (int, String)? best;
    for (final MapEntry(key: id, value: entries) in files.entries) {
      for (final entry in entries) {
        if ((entry == path || entry.endsWith('/') && path.startsWith(entry)) &&
            entry.length > (best?.$1 ?? 0)) {
          best = (entry.length, id);
        }
      }
    }
    return best?.$2;
  }

  for (final MapEntry(key: path, value: top) in tops.entries) {
    final said = _feature.firstMatch(top)?.group(1);
    final surface = fileSurfaces[path];
    final now = place(path);
    final id =
        said ??
        (now != null || surface == null
            ? null
            : features.keys
                  .where(
                    (f) => (features[f]!['surfaces'] as List? ?? const [])
                        .contains(surface),
                  )
                  .firstOrNull);
    if (id == null || id == now) continue;
    if (!files.containsKey(id)) {
      problems.add('$path says "Feature: $id", which design/features.json does not have');
      continue;
    }
    for (final entries in files.values) {
      entries.remove(path);
    }
    if (place(path) != id) files[id]!.add(path);
  }
  for (final e in features.entries) {
    e.value['files'] = files[e.key];
  }
  return (list: {...old, 'features': features}, problems: problems);
}

String _text(File file) => file.readAsStringSync().replaceAll('\r\n', '\n');

/// The four lists as the code in this folder says them, by path.
Map<String, Made> madeLists() {
  Json read(String path) => (jsonDecode(_text(File(path))) as Map).cast();
  final files = screenSources()
      .where((f) => !f.path.endsWith('.g.dart'))
      .toList();
  final code = AppCode.read(files);
  final specs = readSpecHashes();
  final screens = screensOf(read('design/screens.json'), specs, {
    for (final f in Directory('test').listSync(recursive: true))
      if (f is File && f.path.endsWith('_test.dart'))
        f.path.replaceAll(r'\', '/'): _text(f),
  });
  final listed = Process.runSync('git', [
    'ls-files', '-co', '--exclude-standard', 'lib', 'packages', 'tool', //
    'android', 'ios', 'macos', 'linux', 'windows',
  ]);
  if (listed.exitCode != 0) throw StateError('git: ${listed.stderr}');
  final source = RegExp(
    r'\.(dart|py|sh|ps1|kt|java|swift|rs|c|cc|cpp|h|m|mm|js|mjs|ts)$',
  );
  final tops = <String, String>{};
  for (final path in const LineSplitter().convert('${listed.stdout}')) {
    if (!source.hasMatch(path) || !File(path).existsSync()) continue;
    tops[path] = utf8
        .decode(File(path).readAsBytesSync(), allowMalformed: true)
        .split('\n')
        .take(20)
        .join('\n');
  }
  return {
    'design/screens.json': screens,
    'design/screen_inventory.json': inventoryOf(
      code,
      screenClasses({
        for (final f in files) f.path.replaceAll(r'\', '/'): _text(f),
      }),
      {...(screens.list['frames'] as Map).keys.cast<String>(), ...specs.keys},
      read('design/screen_inventory.json'),
    ),
    'design/surface_map.json': surfaceMapOf(code),
    'design/features.json': featuresOf(
      read('design/features.json'),
      tops,
      code.fileSurfaces,
    ),
  };
}

String listText(Json list) =>
    '${const JsonEncoder.withIndent('  ').convert(list)}\n';

void main() {
  final lists = madeLists();
  final problems = [for (final made in lists.values) ...made.problems];
  if (problems.isNotEmpty) {
    stderr.writeln(problems.join('\n'));
    stderr.writeln('Nothing written.');
    exit(1);
  }
  for (final MapEntry(key: path, value: made) in lists.entries) {
    final file = File(path), text = listText(made.list);
    if (_text(file) == text) continue;
    file.writeAsStringSync(text);
    stdout.writeln('$path is new');
  }
}
