import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test('prints a referenced note card', () {
    final node = diagramNode(
      const BoardCard(
        id: 'c1',
        type: 'note',
        ref: 'n1',
        x: 10,
        y: 20,
        w: 240,
        h: 120,
        color: '#ff0000',
        frame: 'f1',
      ),
      titleOf: (r) => 'Title $r',
      bodyOf: (r) => 'Body $r',
    );
    expect(node.keys.toList(), [
      'id',
      'x',
      'y',
      'w',
      'h',
      'shape',
      'title',
      'body',
      'rows',
      'sections',
      'color',
      'frame',
    ]);
    expect(node, {
      'id': 'c1',
      'x': 10,
      'y': 20,
      'w': 240,
      'h': 120,
      'shape': 'card',
      'title': 'Title n1',
      'body': 'Body n1',
      'rows': [],
      'sections': [],
      'color': '#ff0000',
      'frame': 'f1',
    });
  });

  test(
    'prints text cards from their text, boxed like the canvas (W64.40b)',
    () {
      final node = diagramNode(
        const BoardCard(id: 't', type: 'text', text: 'Hello'),
        titleOf: (_) => 'unused',
      );
      expect(node['shape'], 'card');
      expect(node['title'], 'Hello');
      expect(node['body'], '');
    },
  );

  test('prints record rows and integer sections, dropping other values', () {
    final node = diagramNode(
      const BoardCard(
        id: 'r',
        type: 'record',
        text: 'User',
        extra: {
          'rows': ['id: int', 5, 'name: text'],
          'sections': [1, 'x'],
        },
      ),
      titleOf: (_) => 'unused',
    );
    expect(node['shape'], 'record');
    expect(node['rows'], ['id: int', 'name: text']);
    expect(node['sections'], [1]);
  });

  test('prints a person title and empty body without bodyOf', () {
    final node = diagramNode(
      const BoardCard(id: 'p', type: 'person', ref: 'p1'),
      titleOf: (r) => 'Title $r',
    );
    expect(node['shape'], 'person');
    expect(node['title'], 'Title p1');
    expect(node['body'], '');
  });

  test('prints person body when bodyOf is provided', () {
    final node = diagramNode(
      const BoardCard(id: 'p', type: 'person', ref: 'p1'),
      titleOf: (r) => 'Title $r',
      bodyOf: (_) => '1950-2020',
    );
    expect(node['body'], '1950-2020');
  });

  test('forces point dimensions to zero', () {
    final node = diagramNode(
      const BoardCard(id: 'pt', type: 'point', w: 5, h: 5),
      titleOf: (_) => 'unused',
    );
    expect(node['shape'], 'point');
    expect(node['w'], 0);
    expect(node['h'], 0);
  });

  test('uses card shape and text for an unreferenced URL', () {
    final node = diagramNode(
      const BoardCard(id: 'u', type: 'url', text: 'https://x'),
      titleOf: (_) => 'unused',
    );
    expect(node['shape'], 'card');
    expect(node['title'], 'https://x');
  });

  test('keeps fractional coordinates', () {
    final node = diagramNode(
      const BoardCard(id: 'c', type: 'text', x: 10.5),
      titleOf: (_) => 'unused',
    );
    expect(node['x'], 10.5);
  });

  test('a picture card prints its name, never the path of its file', () {
    String title(Map<String, Object?> extra) =>
        diagramNode(
              BoardCard(
                id: 'a',
                type: 'asset',
                ref: 'assets/boards/b/0a1b2c3d.png',
                extra: extra,
              ),
              titleOf: (ref) => ref,
            )['title']!
            as String;
    expect(title({'name': 'Cedar.png'}), 'Cedar.png');
    expect(title({}), 'Picture');
  });
}
