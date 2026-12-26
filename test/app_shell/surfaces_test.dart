import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_ui/surfaces.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show optionalBuiltInExtensions;

import '../support/app_code.dart';
import '../support/screen_sources.dart';

/// Where a feature gets its way in: these files say entry by entry, in
/// `design/surface_map.json`, which surface each one belongs to. Any other file
/// belongs to one surface as a whole.
const _doors = [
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
];

/// What the handbook calls each place.
const _placeNames = {
  SurfacePlace.bar: 'The bar with the main pages',
  SurfacePlace.libraryTab: 'Library',
  SurfacePlace.more: 'More',
  SurfacePlace.page: 'The top of an open page and its ⋮ menu',
  SurfacePlace.create: 'New in Library',
  SurfacePlace.settingsGroup: 'Settings',
  SurfacePlace.settingsRow: 'Inside the groups of Settings',
  SurfacePlace.maintenance: 'Settings > Maintenance',
  SurfacePlace.vaults: 'More > Vaults',
  SurfacePlace.entityAction: 'The page of a person, place or thing',
  SurfacePlace.boardView: 'Boards',
  SurfacePlace.inPage: 'In a page',
  SurfacePlace.today: 'Journal, on today',
  SurfacePlace.outside: 'From outside the app',
};

/// The handbook's list of names, made from `packages/anthorum_ui/lib/surfaces.dart`.
String _whereEverythingIs() {
  final rows = StringBuffer('| Where | Always there | With an extension |\n')
    ..write('|---|---|---|\n');
  for (final place in SurfacePlace.values) {
    final here = Surface.values.where((s) => s.place == place);
    final core = here.where((s) => s.isCore).map((s) => s.label).join(', ');
    final byOwner = <String, List<String>>{};
    for (final s in here.where((s) => !s.isCore)) {
      byOwner
          .putIfAbsent(optionalBuiltInExtensions[s.owner]!, () => [])
          .add(s.label);
    }
    final extra = [
      for (final MapEntry(key: name, value: labels) in byOwner.entries)
        '$name: ${labels.join(', ')}',
    ].join('; ');
    rows.write('| ${_placeNames[place]} | $core | $extra |\n');
  }
  return '$rows';
}

/// Places whose entries are drawn from literal names, so each surface there
/// must have one. Library tabs and Today blocks have none to read.
const _drawnPlaces = {
  SurfacePlace.bar,
  SurfacePlace.more,
  SurfacePlace.page,
  SurfacePlace.create,
  SurfacePlace.settingsGroup,
  SurfacePlace.settingsRow,
  SurfacePlace.maintenance,
  SurfacePlace.vaults,
  SurfacePlace.entityAction,
  SurfacePlace.boardView,
};

/// What is wrong between the code and the map, one line per fault.
List<String> surfaceProblems(AppCode code, Map<String, Object?> map) {
  final entries = (map['entries'] as Map).cast<String, Object>();
  final pages = (map['pages'] as Map).cast<String, String>();
  final unlisted = (map['unlisted'] as Map).cast<String, String>();
  final parts = (map['parts'] as Map).cast<String, String>();
  final baseline = ((map['baseline'] as Map)['unlisted'] as num).toInt();
  final surfaces = Surface.values.asNameMap();
  const how =
      'Add the feature to enum Surface in packages/anthorum_ui/lib/surfaces.dart, or name the '
      'surface it belongs to, in design/surface_map.json (docs/design-system.md, '
      '"Every way in is on the list").';

  final problems = <String>[];
  final used = <String>{};
  void owned(String what, String owner) {
    used.add(owner);
    if (surfaces.containsKey(owner) ||
        unlisted.containsKey(owner) ||
        parts.containsKey(owner)) {
      return;
    }
    problems.add('$what belongs to "$owner", which is no surface');
  }

  // An entry that takes its name from the list is on the list.
  final found = <String, Set<String>>{};
  // The names each surface has in the app (RC.27).
  final names = <String, Set<String>>{};
  for (final MapEntry(key: file, value: labels) in code.labelsByFile.entries) {
    final own = labels.where((l) => l.startsWith('Surface.'));
    for (final name in own.map((l) => l.substring('Surface.'.length))) {
      used.add(name);
      if (surfaces[name] case final s?) {
        names.putIfAbsent(name, () => {}).add(s.label);
      }
    }
    if (own.length < labels.length) found[file] = labels.difference({...own});
  }
  for (final MapEntry(key: file, value: labels) in found.entries) {
    final owner = entries[file];
    if (owner == null) {
      problems.add('$file has new menu entries: ${labels.join(', ')}. $how');
    } else if (owner is String) {
      owned(file, owner);
      if (_doors.contains(file)) {
        problems.add('$file is a front door: list its entries one by one');
      }
    } else {
      final listed = (owner as Map).cast<String, String>();
      for (final label in labels) {
        final surface = listed[label];
        if (surface == null) {
          problems.add('"$label" in $file is a new entry. $how');
        } else {
          owned('"$label" in $file', surface);
          // An action's name in the code is not a text on the screen.
          if (!label.startsWith('_')) {
            names.putIfAbsent(surface, () => {}).add(label);
          }
        }
      }
      for (final label in listed.keys.where((l) => !labels.contains(l))) {
        problems.add('"$label" is no longer in $file: remove it');
      }
    }
  }
  for (final file in entries.keys.where((f) => !found.containsKey(f))) {
    problems.add('$file has no menu entries any more: remove it');
  }

  final pushed = {for (final page in code.pages) page.name: page.file};
  for (final MapEntry(key: name, value: file) in pushed.entries) {
    final owner = pages[name];
    if (owner == null) {
      problems.add('$name ($file) is a new page. $how');
    } else {
      owned(name, owner);
    }
  }
  for (final name in pages.keys.where((p) => !pushed.containsKey(p))) {
    problems.add('$name is no longer a page: remove it');
  }

  for (final name in [...unlisted.keys, ...parts.keys]) {
    if (!used.contains(name)) {
      problems.add('"$name" has no entry or page any more: remove it');
    }
  }
  for (final surface in Surface.values) {
    if (_drawnPlaces.contains(surface.place) && !used.contains(surface.name)) {
      problems.add(
        '${surface.name} is in packages/anthorum_ui/lib/surfaces.dart but no entry opens it',
      );
    }
  }
  for (final surface in Surface.values) {
    final shown = names[surface.name];
    if (_drawnPlaces.contains(surface.place) &&
        // One entry of the page menu holds all its views.
        surface != Surface.pageViews &&
        shown != null &&
        !shown.contains(surface.label)) {
      problems.add(
        '${surface.name} is "${surface.label}" in packages/anthorum_ui/lib/surfaces.dart and '
        '${shown.join(', ')} in the app: one name for one thing',
      );
    }
  }
  if (unlisted.length != baseline) {
    problems.add(
      unlisted.length > baseline
          ? 'a new feature goes in packages/anthorum_ui/lib/surfaces.dart, not under "unlisted"'
          : 'lower baseline.unlisted to ${unlisted.length}',
    );
  }
  return problems;
}

/// CX.1: the core's first glance stays inside its budget (decision 0057).
void main() {
  test('core entries stay within the budget of each place', () {
    for (final place in SurfacePlace.values) {
      final core = Surface.values
          .where((s) => s.place == place && s.isCore)
          .map((s) => s.label)
          .toList();
      expect(
        core.length,
        lessThanOrEqualTo(coreBudget[place]!),
        reason:
            '$place has ${core.length} core entries $core; move one into an '
            'extension or raise coreBudget with a reason',
      );
    }
  });

  test('every owner is a first-party extension', () {
    for (final surface in Surface.values) {
      final owner = surface.owner;
      if (owner == null) continue;
      expect(
        optionalBuiltInExtensions.keys,
        contains(owner),
        reason: '${surface.name} names an unknown extension',
      );
    }
  });

  test('every extension entry is gated somewhere in the app', () {
    final source = [
      for (final file in screenSources())
        if (!file.path.endsWith('surfaces.dart')) file.readAsStringSync(),
    ].join('\n');
    for (final surface in Surface.values.where((s) => !s.isCore)) {
      expect(
        source.contains('Surface.${surface.name}'),
        isTrue,
        reason: '${surface.name} (${surface.owner}) is never checked',
      );
    }
  });

  test('a new vault shows no developer tool in Maintenance', () {
    final shown = Surface.values.where(
      (s) => s.place == SurfacePlace.maintenance && s.shownWith(const {}),
    );
    expect(shown.map((s) => s.label), [
      'Problems',
      'Repairs',
      'What Anthorum learned',
      'Duplicates',
      'Import vault',
      'Clean up imported pages',
    ]);
  });

  test('a new vault shows the core only', () {
    final shown = Surface.values.where((s) => s.shownWith(const {}));
    expect(shown.every((s) => s.isCore), isTrue);
    expect(
      Surface.values.where((s) => s.shownWith({'research'})),
      contains(Surface.libraryArticles),
    );
  });

  test('the handbook names every feature and its place (RC.27)', () {
    final table = _whereEverythingIs();
    expect(
      File('USER_MANUAL.md').readAsStringSync(),
      contains(table),
      reason: 'put this table under "Where everything is":\n$table',
    );
  });

  group('every way in is on the list (FAST.45)', () {
    final map =
        (jsonDecode(File('design/surface_map.json').readAsStringSync()) as Map)
            .cast<String, Object?>();
    late final code = AppCode.read(screenSources());

    test('menu entries and pages in lib/ belong to a surface', () {
      final problems = surfaceProblems(code, map);
      expect(problems, isEmpty, reason: problems.join('\n'));
    });

    // Each way a feature came in unseen before the audit of 25 Dec 2026.
    for (final (what, file, source, named) in [
      (
        'a row in Maintenance',
        'lib/widgets/settings/maintenance_page.dart',
        "final a = AppTile(title: 'New tool', onTap: () {});",
        'new menu entries: New tool',
      ),
      (
        'a view of a board',
        'lib/widgets/unified_board.dart',
        "const a = [(layout: 'x', name: 'Mind map', icon: Icons.hub)];",
        '"Mind map"',
      ),
      (
        'a row in More',
        'lib/app_mobile.dart',
        "final a = tile(_ShellAction.x, Icons.star, 'Your week');",
        '"Your week"',
      ),
      (
        'a block in a page',
        'lib/rich_editor/editor_parse.dart',
        "final a = AnthorumBlock(protectedLabel: 'Moods');",
        '"Moods"',
      ),
      (
        'a switch',
        'lib/widgets/sync_dashboard.dart',
        "final a = SwitchListTile(title: const Text('Calling'));",
        '"Calling"',
      ),
      (
        'a page',
        'lib/widgets/anything.dart',
        'void a() => push(MaterialPageRoute<void>(builder: (_) => NewPage()));',
        'NewPage (',
      ),
      (
        'a menu in a new file',
        'lib/widgets/anything.dart',
        "final a = [const PopupMenuItem(value: 1, child: Text('Spin'))];",
        'new menu entries: Spin',
      ),
    ]) {
      test('$what that is not listed fails', () {
        final before = surfaceProblems(code, map).toSet();
        final with_ = AppCode([...code.entries], [...code.pages], [
          ...code.dialogs,
        ])..add(file, source);
        final added = surfaceProblems(with_, map).toSet().difference(before);
        expect(added, hasLength(1));
        expect(added.single, contains(named));
      });
    }

    test('a feature cannot be parked under "unlisted"', () {
      final parked = {
        ...map,
        'unlisted': {...map['unlisted'] as Map, 'New': 'somewhere'},
      };
      expect(
        surfaceProblems(code, parked),
        contains(contains('goes in packages/anthorum_ui/lib/surfaces.dart')),
      );
    });
  });
}
