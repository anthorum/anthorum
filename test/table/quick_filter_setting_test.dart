import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_ui/table/quick_filters.dart';
import 'package:anthorum_core/table.dart';

void main() {
  group('quick filter setting', () {
    test('ids identify Recent and the missing field', () {
      expect(const QuickFilter.recent(2).id, 'recent');
      expect(
        const QuickFilter.noField('organization', 'No organization', 3).id,
        'organization',
      );
    });

    test('reads hidden ids defensively from views extra', () {
      expect(hiddenQuickFilters(DatabaseViews.defaults()), isEmpty);
      expect(
        hiddenQuickFilters(
          const DatabaseViews(
            [],
            extra: {
              'hiddenQuickFilters': ['recent', 'email'],
            },
          ),
        ),
        {'recent', 'email'},
      );
      expect(
        hiddenQuickFilters(
          const DatabaseViews(
            [],
            extra: {
              'hiddenQuickFilters': ['a', 3],
            },
          ),
        ),
        {'a'},
      );
      expect(
        hiddenQuickFilters(
          const DatabaseViews(
            [],
            extra: {'hiddenQuickFilters': 5},
          ),
        ),
        isEmpty,
      );
    });

    test('updates only the hidden ids setting and sorts it', () {
      const views = DatabaseViews(
        [
          DatabaseView(
            id: 'all',
            name: 'All',
            sort: [SortKey('email')],
          ),
        ],
        extra: {'x': 1},
      );
      final beforeViews = jsonEncode(
        views.views.map((view) => view.toJson()).toList(),
      );

      final result = withHiddenQuickFilters(views, {'recent', 'email'});
      expect(result.extra['hiddenQuickFilters'], ['email', 'recent']);
      expect(result.extra['x'], 1);
      expect(
        jsonEncode(result.views.map((view) => view.toJson()).toList()),
        beforeViews,
      );

      final cleared = withHiddenQuickFilters(views, {});
      expect(
        jsonEncode(cleared.toJson()),
        jsonEncode(DatabaseViews(views.views, extra: {'x': 1}).toJson()),
      );
    });

    test('filters hidden chips without changing order', () {
      const recent = QuickFilter.recent(2);
      const noOrg = QuickFilter.noField('organization', 'No organization', 3);
      const noEmail = QuickFilter.noField('email', 'No email', 1);
      const all = [recent, noOrg, noEmail];

      final visible = visibleQuickFilters(all, {'recent', 'email'});
      expect(visible, hasLength(1));
      expect(visible.single, same(noOrg));
      expect(
        visibleQuickFilters(all, {}).map((filter) => filter.id),
        ['recent', 'organization', 'email'],
      );
      expect(
        visibleQuickFilters(all, {'missing'}).map((filter) => filter.id),
        ['recent', 'organization', 'email'],
      );
    });

    test('hidden ids survive the canonical JSON round trip', () {
      final views = DatabaseViews.defaults();
      final changed = withHiddenQuickFilters(views, {'recent'});
      expect(
        hiddenQuickFilters(DatabaseViews.parse(changed.canonicalJson)),
        {'recent'},
      );
    });
  });
}
