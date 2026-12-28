import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_ui/surfaces.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show optionalBuiltInExtensions;

import '../../tool/screen_lists.dart';
import '../support/app_code.dart';
import '../support/screen_sources.dart';

/// What the handbook calls each place.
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
    rows.write('| ${place.title} | $core | $extra |\n');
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

/// What is wrong between the code and enum Surface, one line per fault.
List<String> surfaceProblems(AppCode code) {
  final made = surfaceMapOf(code);
  final problems = [...made.problems];
  final used = {...(made.list['pages'] as Map).values};
  // The names each surface has in the app (RC.27).
  final names = <String, Set<String>>{};
  for (final entry in code.entries.where(
    (e) => e.label.startsWith('Surface.'),
  )) {
    final name = entry.label.substring('Surface.'.length);
    used.add(name);
    if (Surface.values.asNameMap()[name] case final s?) {
      names.putIfAbsent(name, () => {}).add(s.label);
    }
  }
  for (final owner in (made.list['entries'] as Map).values) {
    if (owner is! Map) {
      used.add(owner);
      continue;
    }
    for (final MapEntry(key: label, value: surface) in owner.entries) {
      used.add(surface);
      // An action's name in the code is not a text on the screen.
      if (!'$label'.startsWith('_')) {
        names.putIfAbsent('$surface', () => {}).add('$label');
      }
    }
  }
  for (final name in surfaceParts.keys.where((p) => !used.contains(p))) {
    problems.add('"$name" has no entry or page any more: remove it');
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
    late final code = AppCode.read(screenSources());

    test('menu entries and pages in lib/ belong to a surface', () {
      final problems = surfaceProblems(code);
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
        'new menu entries: Mind map',
      ),
      (
        'a row in More',
        'lib/app_mobile.dart',
        "final a = tile(_ShellAction.x, Icons.star, 'Your week');",
        'new menu entries: Your week',
      ),
      (
        'a block in a page',
        'lib/rich_editor/editor_parse.dart',
        "final a = AnthorumBlock(protectedLabel: 'Moods');",
        'new menu entries: Moods',
      ),
      (
        'a switch',
        'lib/widgets/sync_dashboard.dart',
        "final a = SwitchListTile(title: const Text('Calling'));",
        'new menu entries: Calling',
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
        final before = surfaceProblems(code).toSet();
        final with_ = AppCode([...code.entries], [...code.pages], [
          ...code.dialogs,
        ])..add(file, source);
        with_.classes.addAll(code.classes);
        with_.fileSurfaces.addAll(code.fileSurfaces);
        final added = surfaceProblems(with_).toSet().difference(before);
        expect(added, hasLength(1));
        expect(added.single, contains(named));
      });
    }

    test('a comment above a new entry says its surface', () {
      AppCode with_(String above) => AppCode([], [], [])
        ..add('lib/app_mobile.dart', '''
final a = [
  // Surface: $above
  tile(_ShellAction.x, Icons.star, 'Your week'),
];''');
      expect(surfaceMapOf(with_('moreYear')).problems, isEmpty);
      expect(surfaceMapOf(with_('later')).problems, [
        '"Your week" in lib/app_mobile.dart belongs to "later", which is no surface',
      ]);
    });

    test('a front door cannot say it once for all its entries', () {
      final code = AppCode([], [], [])
        ..add('lib/app_mobile.dart', '''
// Surface: moreYear
import 'a.dart';
final a = tile(_ShellAction.x, Icons.star, 'Your week');''');
      expect(surfaceMapOf(code).problems, [
        contains('is a front door'),
        contains('new menu entries: Your week'),
      ]);
    });
  });
}
