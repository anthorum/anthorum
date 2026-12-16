import 'dart:convert';

import 'package:test/test.dart';
import 'package:anthorum_core/table.dart';

void main() {
  group('DatabaseViews', () {
    test('defaults to one All cards view', () {
      final view = DatabaseViews.defaults().views.single;
      expect(view.id, 'all');
      expect(view.name, 'All');
      expect(view.layout, ViewLayout.cards);
      expect(view.filter, isNull);
      expect(view.sort, isEmpty);
      expect(view.fields, isEmpty);
      expect(view.widths, isEmpty);
    });

    test('invalid and empty inputs use defaults', () {
      for (final text in [
        null,
        '',
        'not json',
        '[]',
        '{"schema":1}',
        '{"schema":1,"views":[]}',
      ]) {
        expect(
          DatabaseViews.parse(text).canonicalJson,
          DatabaseViews.defaults().canonicalJson,
        );
      }
    });

    test('round trips a board view', () {
      const text =
          '{"schema":1,"views":[{"id":"v1","name":"Todo","layout":"board","filter":{"field":"Status","op":"equals","value":"open"},"sort":[{"field":"Due","ascending":false}],"group":"Status","fields":["Name","Due"],"widths":{"Name":180.0}}]}';
      final parsed = DatabaseViews.parse(text);
      final view = parsed.views.single;
      expect(view.layout, ViewLayout.board);
      expect(view.group, 'Status');
      expect(view.sort.single.ascending, isFalse);
      expect(view.widths['Name'], 180.0);
      expect(jsonDecode(parsed.canonicalJson), jsonDecode(text));
    });

    test('preserves unknown keys', () {
      final parsed = DatabaseViews.parse(
        '{"schema":1,"future":1,"views":[{"id":"v","name":"V","color":"red"}]}',
      );
      final json = jsonDecode(parsed.canonicalJson) as Map;
      expect(json['future'], 1);
      expect((json['views'] as List).single['color'], 'red');
    });

    test('tolerates bad layouts, missing ids, and non-map entries', () {
      final parsed = DatabaseViews.parse(
        '{"schema":1,"views":[7,{"name":"X","layout":"wat"}]}',
      );
      expect(parsed.views.single.id, 'view-2');
      expect(parsed.views.single.layout, ViewLayout.cards);
      expect(
        DatabaseViews.parse('{"schema":1,"views":[7]}').canonicalJson,
        DatabaseViews.defaults().canonicalJson,
      );
    });

    test('canonical JSON is stable', () {
      final canonical = DatabaseViews.parse(
        '{"schema":1,"views":[{"id":"x","name":"X"}]}',
      ).canonicalJson;
      expect(DatabaseViews.parse(canonical).canonicalJson, canonical);
      final defaults = DatabaseViews.defaults().canonicalJson;
      expect(DatabaseViews.defaults().canonicalJson, defaults);
      expect(defaults, startsWith('{"schema":1'));
    });
  });

  group('TableSettings v2', () {
    const todoView = DatabaseView(
      id: 'v1',
      name: 'Todo',
      layout: ViewLayout.board,
      filter: FilterCondition('Status', FilterOp.equals, 'open'),
      sort: [SortKey('Due', ascending: false)],
      group: 'Status',
      fields: ['Name', 'Due'],
      widths: {'Name': 180.0},
    );

    test('reads and writes v2 without nesting types and options', () {
      final settings = TableSettings.fromJson({
        'version': 2,
        'types': {'A': 'number'},
        'options': {
          'S': ['x'],
        },
        'views': [todoView.toJson()],
      });
      expect(settings.types['A'], ColumnType.number);
      expect(settings.options['S'], ['x']);
      expect(settings.views.single.name, 'Todo');
      final json = settings.toJson();
      expect(json['version'], 2);
      expect((json['views'] as List), hasLength(1));
      expect(json['types'], isA<Map>());
      expect(json['options'], isA<Map>());
    });

    test('projects v1 settings to a default view and preserves v1 version', () {
      final settings = TableSettings.fromJson({
        'version': 1,
        'listColumns': ['A', 'B'],
        'sortColumn': 'A',
        'sortAscending': false,
        'filters': {
          'S': ['x', 'y'],
        },
      });
      final view = settings.viewsOrDefault.single;
      expect(view.name, 'All');
      expect(view.fields, ['A', 'B']);
      expect(view.sort.single.field, 'A');
      expect(view.sort.single.ascending, isFalse);
      expect(view.filter, isA<FilterGroup>());
      final group = view.filter! as FilterGroup;
      // Filters have no value equality: compare their JSON form.
      expect(group.items.map((item) => item.toJson()).toList(), [
        const FilterCondition('S', FilterOp.anyOf, ['x', 'y']).toJson(),
      ]);
      expect(
        TableSettings.fromJson({'version': 1, 'views': []}).toJson()['version'],
        1,
      );
      expect(const TableSettings().viewsOrDefault.single.name, 'All');
    });
  });
}
