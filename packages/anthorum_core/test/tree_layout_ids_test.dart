import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  group('layoutTreeIds', () {
    test('lays out a root with no children', () {
      final layout = layoutTreeIds('r', {});

      expect(layout.positions.keys, {'r'});
      expect(layout.positions['r']!.x, 32);
      expect(layout.positions['r']!.y, 32);
      expect(layout.edges, isEmpty);
    });

    test('centers a root over ordered leaf children', () {
      final layout = layoutTreeIds('r', {
        'r': ['a', 'b'],
      });

      expect(layout.positions['a']!.x, 32);
      expect(layout.positions['a']!.y, 212);
      expect(layout.positions['b']!.x, 312);
      expect(layout.positions['b']!.y, 212);
      expect(layout.positions['r']!.x, 172);
      expect(layout.positions['r']!.y, 32);
      expect(layout.edges.map((edge) => (edge.from, edge.to)), [
        ('r', 'a'),
        ('r', 'b'),
      ]);
    });

    test('places a chain at increasing depths on one x coordinate', () {
      final layout = layoutTreeIds('r', {
        'r': ['a'],
        'a': ['b'],
      });

      expect(layout.positions['r']!.x, 32);
      expect(layout.positions['r']!.y, 32);
      expect(layout.positions['a']!.x, 32);
      expect(layout.positions['a']!.y, 212);
      expect(layout.positions['b']!.x, 32);
      expect(layout.positions['b']!.y, 392);
    });

    test('uses requested leaf and level gaps', () {
      final layout = layoutTreeIds(
        'r',
        {
          'r': ['a', 'b'],
        },
        leafGap: 100,
        levelGap: 50,
      );

      expect(layout.positions['a']!.x, 32);
      expect(layout.positions['a']!.y, 82);
      expect(layout.positions['b']!.x, 132);
      expect(layout.positions['b']!.y, 82);
      expect(layout.positions['r']!.x, 82);
      expect(layout.positions['r']!.y, 32);
    });

    test(
      'keeps every diamond relationship while first parent places shared child',
      () {
        final layout = layoutTreeIds('r', {
          'r': ['a', 'b'],
          'a': ['c'],
          'b': ['c'],
        });

        expect(layout.positions, hasLength(4));
        expect(layout.positions['c']!.x, 32);
        expect(layout.positions['c']!.y, 392);
        expect(
          layout.edges.map((edge) => (edge.from, edge.to)),
          contains(('b', 'c')),
        );
      },
    );

    test('stops at a cycle and retains the cycle edge', () {
      final layout = layoutTreeIds('r', {
        'r': ['a'],
        'a': ['r'],
      });

      expect(layout.positions.keys, containsAll(['r', 'a']));
      expect(layout.positions, hasLength(2));
      expect(layout.edges.map((edge) => (edge.from, edge.to)), [
        ('r', 'a'),
        ('a', 'r'),
      ]);
    });

    test('treats missing map entries as leaves and omits unreachable ids', () {
      final layout = layoutTreeIds('r', {
        'r': ['leaf'],
        'unreachable': ['other'],
      });

      expect(layout.positions.keys, {'r', 'leaf'});
      expect(layout.edges.map((edge) => (edge.from, edge.to)), [('r', 'leaf')]);
    });

    test('keeps the listed child order', () {
      final layout = layoutTreeIds('r', {
        'r': ['b', 'a'],
      });

      expect(layout.positions['b']!.x, 32);
      expect(layout.positions['a']!.x, 312);
      expect(layout.edges.map((edge) => (edge.from, edge.to)), [
        ('r', 'b'),
        ('r', 'a'),
      ]);
    });
  });
}
