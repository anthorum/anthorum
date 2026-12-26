import 'package:test/test.dart';

import 'package:anthorum_core/src/namespace_plan.dart';

void main() {
  group('planNamespaces', () {
    test(
      'creates a page change and two missing ancestors for three levels',
      () {
        final NamespacePlan plan = planNamespaces(<NamespacePage>[
          const NamespacePage('page', 'A/B/C', <String>[]),
        ]);

        expect(plan.changes.map((change) => change.fullPath).toList(), <String>[
          'A',
          'A/B',
          'A/B/C',
        ]);
        expect(
          plan.changes.map((change) => change.existingId).toList(),
          <String?>[null, null, 'page'],
        );
        expect(plan.changes[0].newTitle, 'A');
        expect(plan.changes[0].parentPath, isNull);
        expect(plan.changes[1].newTitle, 'B');
        expect(plan.changes[1].parentPath, 'A');
        expect(plan.changes[2].newTitle, 'C');
        expect(plan.changes[2].parentPath, 'A/B');
        expect(plan.skipped, isEmpty);
      },
    );

    test('does not reuse a descendant as its own ancestor', () {
      final plan = planNamespaces([
        const NamespacePage('child', 'A/B', ['A']),
      ]);
      expect(plan.changes.first.existingId, isNull);
      expect(plan.changes.last.existingId, 'child');
    });

    test('reuses an existing ancestor by title', () {
      final NamespacePlan plan = planNamespaces(<NamespacePage>[
        const NamespacePage('ancestor', 'A/B', <String>[]),
        const NamespacePage('child', 'A/B/C', <String>[]),
      ]);

      final NamespaceChange change = plan.changes.singleWhere(
        (item) => item.fullPath.toLowerCase() == 'a/b',
      );
      expect(change.existingId, 'ancestor');
    });

    test('reuses an existing ancestor by alias', () {
      final NamespacePlan plan = planNamespaces(<NamespacePage>[
        const NamespacePage('ancestor', 'B', <String>['A/B']),
        const NamespacePage('child', 'A/B/C', <String>[]),
      ]);

      final NamespaceChange change = plan.changes.singleWhere(
        (item) => item.fullPath.toLowerCase() == 'a/b',
      );
      expect(change.existingId, 'ancestor');
    });

    test('a page already parent under one name is reused through its alias', () {
      // Real vault 2026-11-29: Portugal (alias Португалия after a merge) is the
      // parent of Portugal/…, and Португалия/Налоги must not get a new page.
      final NamespacePlan plan = planNamespaces(<NamespacePage>[
        const NamespacePage('pt', 'Portugal', <String>['Португалия']),
        const NamespacePage('band', 'Portugal/cover band', <String>[]),
        const NamespacePage('tax', 'Португалия/Налоги', <String>[]),
      ]);

      expect(plan.changes.where((c) => c.existingId == null), isEmpty);
      final NamespaceChange alias = plan.changes.singleWhere(
        (item) => item.fullPath == 'Португалия',
      );
      expect(alias.existingId, 'pt');
      expect(alias.newTitle, 'Portugal');
      expect(alias.parentPath, isNull);
      expect(
        plan.changes.singleWhere((c) => c.existingId == 'tax').parentPath,
        'Португалия',
      );
    });

    test(
      'skips URLs, academic years, special prefixes, and empty segments',
      () {
        final List<String> titles = <String>[
          'https://example.com/path',
          '2026/2027',
          'r/foo',
          'A//B',
        ];
        final NamespacePlan plan = planNamespaces(
          titles.indexed
              .map(
                (entry) =>
                    NamespacePage('page-${entry.$1}', entry.$2, <String>[]),
              )
              .toList(),
        );

        expect(plan.changes, isEmpty);
        expect(plan.skipped, titles);
      },
    );

    test('a Logseq ___ file name is a namespace even when a segment reads '
        'like a sentence (1201)', () {
      // 9 real pages stayed `bbc___block4.1`: the prose rules (a dot, more than
      // four words) were meant for `A/B` text, not for Logseq's own file names.
      final NamespacePlan plan = planNamespaces(const <NamespacePage>[
        NamespacePage('a', 'bbc___block4.1', <String>[]),
        NamespacePage(
          'b',
          'blender___project___inz-graf___inz-graf.1.1.a',
          <String>[],
        ),
        NamespacePage(
          'c',
          'Coding Train___GIT and GitHub for Poets',
          <String>[],
        ),
        NamespacePage('d', 'Notes/See e.g. the manual', <String>[]),
        NamespacePage(
          'e',
          'donetick___donetick: Donetick an open-source, user-friendly app for '
              'managing tasks and chores',
          <String>[],
        ),
      ]);
      final byId = {
        for (final change in plan.changes)
          if (change.existingId != null) change.existingId!: change,
      };
      expect(byId['a']!.newTitle, 'block4.1');
      expect(byId['a']!.parentPath, 'bbc');
      expect(byId['b']!.newTitle, 'inz-graf.1.1.a');
      expect(byId['b']!.parentPath, 'blender/project/inz-graf');
      expect(byId['c']!.newTitle, 'GIT and GitHub for Poets');
      expect(byId['e']!.parentPath, 'donetick');
      expect(plan.skipped, ['Notes/See e.g. the manual']);
    });

    test('creates a shared ancestor only once', () {
      final NamespacePlan plan = planNamespaces(<NamespacePage>[
        const NamespacePage('one', 'A/B/One', <String>[]),
        const NamespacePage('two', 'A/B/Two', <String>[]),
      ]);

      expect(
        plan.changes
            .where((change) => change.fullPath.toLowerCase() == 'a/b')
            .length,
        1,
      );
    });

    test('deduplicates paths case-insensitively', () {
      final NamespacePlan plan = planNamespaces(<NamespacePage>[
        const NamespacePage('one', 'A/B/C', <String>[]),
        const NamespacePage('two', 'a/b/c', <String>[]),
      ]);

      expect(
        plan.changes
            .where((change) => change.fullPath.toLowerCase() == 'a/b/c')
            .length,
        1,
      );
    });

    test('preserves Cyrillic titles and sorts the paths', () {
      final NamespacePlan plan = planNamespaces(<NamespacePage>[
        const NamespacePage('page', 'poplar bear/Проект/Мебель', <String>[]),
      ]);

      expect(plan.changes.map((change) => change.fullPath).toList(), <String>[
        'poplar bear',
        'poplar bear/Проект',
        'poplar bear/Проект/Мебель',
      ]);
      expect(plan.changes.last.newTitle, 'Мебель');
      expect(plan.changes.last.parentPath, 'poplar bear/Проект');
    });

    test('a title with ___ separators is planned like a slash path', () {
      final NamespacePlan plan = planNamespaces(<NamespacePage>[
        const NamespacePage(
          'p1',
          'blender___project___Malinki___13-main stage',
          <String>[],
        ),
      ]);

      final NamespaceChange page = plan.changes.singleWhere(
        (change) => change.fullPath == 'blender/project/Malinki/13-main stage',
      );
      expect(page.existingId, 'p1');
      expect(page.newTitle, '13-main stage');
      expect(page.parentPath, 'blender/project/Malinki');
      expect(
        plan.changes.map((change) => change.fullPath).toSet(),
        containsAll(<String>[
          'blender',
          'blender/project',
          'blender/project/Malinki',
        ]),
      );
      for (final String ancestor in <String>[
        'blender',
        'blender/project',
        'blender/project/Malinki',
      ]) {
        expect(
          plan.changes
              .singleWhere((change) => change.fullPath == ancestor)
              .existingId,
          isNull,
        );
      }
    });

    test('a ___ page and a slash page share ancestors', () {
      final NamespacePlan plan = planNamespaces(<NamespacePage>[
        const NamespacePage('a1', 'blender___project___X', <String>[]),
        const NamespacePage('a2', 'blender/project/Y', <String>[]),
      ]);

      expect(
        plan.changes
            .where((change) => change.fullPath == 'blender/project')
            .length,
        1,
      );
    });

    test('an existing ___ page is reused as an ancestor', () {
      final NamespacePlan plan = planNamespaces(<NamespacePage>[
        const NamespacePage('root', 'blender___project', <String>[]),
        const NamespacePage('leaf', 'blender___project___X', <String>[]),
      ]);

      final List<NamespaceChange> changes = plan.changes
          .where((change) => change.fullPath == 'blender/project')
          .toList();
      expect(changes, hasLength(1));
      expect(changes.single.existingId, 'root');
    });

    test('a phrase ending in a unit is not a namespace', () {
      // Real vault 2026-11-29: a page "avg speed km/h" was planned as page
      // "h" under a new page "avg speed km".
      final NamespacePlan plan = planNamespaces(<NamespacePage>[
        const NamespacePage('u', 'avg speed km/h', <String>[]),
        const NamespacePage('x', 'distance m/s', <String>[]),
        const NamespacePage('ui', 'UX/UI', <String>[]),
        const NamespacePage('ok', 'Learning/AI', <String>[]),
        const NamespacePage('year', 'trip/2023', <String>[]),
      ]);

      expect(
        plan.changes.map((c) => c.existingId).whereType<String>().toSet(),
        {'ok', 'year', 'ui'},
      );
      expect(
        plan.skipped,
        containsAll(<String>['avg speed km/h', 'distance m/s']),
      );
    });

    test('single underscores are not separators', () {
      final NamespacePlan plan = planNamespaces(<NamespacePage>[
        const NamespacePage('u', 'snake_case_name', <String>[]),
      ]);

      expect(plan.changes, isEmpty);
    });
  });
}
