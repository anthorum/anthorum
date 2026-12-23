import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/table.dart';
import 'package:test/test.dart';

TaskRef _t(
  String id, {
  String priority = 'normal',
  String status = 'todo',
  String? due,
  List<String> tags = const [],
  Map<String, Object?> properties = const {},
  String path = 'p.typ',
}) => TaskRef(
  id: id,
  notePath: path,
  text: 'Task $id',
  priority: priority,
  status: status,
  due: due,
  tags: tags,
  properties: properties,
);

void main() {
  final tasks = [
    _t('g1'),
    _t('a', priority: 'low', tags: ['g1', 'app'], due: '2026-12-20T09:00'),
    _t('b', priority: 'urgent', properties: {'parent': 'g1'}),
    _t('c', priority: 'high', properties: {'column': 'backlog'}),
  ];
  final data = taskTable(tasks, columns: ['backlog', 'todo', 'doing', 'done']);

  test('a parent is the property, else a tag that is a task id', () {
    expect(taskParents(tasks), {1: tasks[0], 2: tasks[0]});
    // Set by hand to nothing it knows: the tag does not step in.
    expect(
      taskParents([
        _t('g1'),
        _t('x', tags: ['g1'], properties: {'parent': ''}),
      ]),
      isEmpty,
    );
    expect(
      taskParents([
        _t('x', tags: ['x']),
      ]),
      isEmpty,
    );
    final here = _t('g', path: 'here.typ');
    final both = [
      _t('g', path: 'other.typ'),
      here,
      _t('x', tags: ['g'], path: 'here.typ'),
    ];
    expect(taskParents(both)[2], same(here));
  });

  test('priority sorts by importance, not by the alphabet', () {
    expect(queryRows(data, sort: const [SortKey('priority')]), [2, 3, 0, 1]);
  });

  test('filters by several priorities, by tag, by status and by day', () {
    List<int> rows(FilterCondition c) =>
        queryRows(data, filter: c, today: DateTime(2026, 12, 19));
    expect(
      rows(
        const FilterCondition('priority', FilterOp.anyOf, ['urgent', 'high']),
      ),
      [2, 3],
    );
    expect(rows(const FilterCondition('tags', FilterOp.anyOf, ['app'])), [1]);
    expect(rows(const FilterCondition('status', FilterOp.anyOf, ['Backlog'])), [
      3,
    ]);
    expect(rows(const FilterCondition('due', FilterOp.withinDays, 7)), [1]);
  });

  test('groups by parent, tasks without one last', () {
    final groups = groupRows(data, [0, 1, 2, 3], 'parent');
    expect([for (final g in groups) g.name], ['Task g1', '']);
    expect(groups.first.rows, [1, 2]);
  });

  group('levels', () {
    final milestone = _t('m');
    final phase = _t('p', properties: {'parent': 'm'});
    final done = _t('x', status: 'done', properties: {'parent': 'p'});
    final open = _t('y', properties: {'parent': 'p'});
    final gone = _t('z', status: 'cancelled', properties: {'parent': 'm'});
    final tree = TaskTree([milestone, phase, done, open, gone]);

    test('any depth, with parents and everything below', () {
      expect(tree.ancestorsOf(open), [phase, milestone]);
      expect(tree.descendantsOf(milestone), [phase, done, open, gone]);
      expect(TaskTree([_t('a'), _t('b')]).hasLevels, isFalse);
    });

    test('progress counts the lowest tasks, without cancelled ones', () {
      expect(tree.progressOf(milestone), (done: 1, total: 2));
      expect(tree.progressOf(open), (done: 0, total: 0));
    });

    test('a loop is cut and nothing in it is lost', () {
      final a = _t('a', properties: {'parent': 'b'});
      final b = _t('b', properties: {'parent': 'a'});
      final under = _t('c', properties: {'parent': 'a'});
      final cut = TaskTree([under, a, b]);
      expect(cut.parentOf(a), isNull);
      expect(cut.descendantsOf(a), [under, b]);
    });
  });

  test('setTaskParent writes the property and leaves the rest', () {
    const source = 'Hi\n#tylog.task(id: "a", text: "T")\nbye';
    final set = setTaskParent(source, 'a', 'g1');
    expect(set, contains('"parent": "g1"'));
    expect(set, startsWith('Hi\n#tylog.task('));
    expect(setTaskParent(set, 'a', ''), contains('"parent": ""'));
  });

  test('a board adds its own fields to the table', () {
    const size = TableColumn(
      'size',
      ColumnType.select,
      label: 'Size',
      options: ['S', 'L'],
    );
    const cost = TableColumn('cost', ColumnType.number);
    final board = boardWithFields(
      Board.fromJson({'id': 'b', 'title': 'B', 'mine': 1}),
      [size, cost, const TableColumn('due', ColumnType.text)],
    );
    expect(board.extra['mine'], 1, reason: 'the rest of the file is kept');
    final fields = boardFields(Board.fromJson(board.toJson()));
    expect(fields.map((f) => f.name), ['size', 'cost'], reason: 'due is taken');
    expect(fields.first.title, 'Size');

    final data = taskTable(
      [
        _t('a', properties: {'size': 'L', 'cost': 12}),
        _t('b', properties: {'size': 'XL', 'cost': '3.5'}),
        _t('c', properties: {'size': 'S'}),
      ],
      columns: ['todo'],
      fields: fields,
    );
    expect(data.columns[8].options, ['S', 'L', 'XL']);
    expect(data.rows[0].skip(8), ['L', '12']);
    expect(queryRows(data, sort: const [SortKey('size')]), [
      2,
      0,
      1,
    ], reason: 'sorted in the order of the options');
    expect(queryRows(data, sort: const [SortKey('cost')]).take(2), [1, 0]);
  });

  test('setTaskProperty writes and removes one property', () {
    const source = '#tylog.task(id: "a", text: "T", properties: ("x": 1,))';
    final set = setTaskProperty(source, 'a', 'size', 'L "x"');
    expect(set, contains(r'"size": "L \"x\""'));
    expect(set, contains('"x": 1'));
    expect(setTaskProperty(set, 'a', 'size', null), isNot(contains('size')));
    // The commas inside another field's text are not the ones to tidy up.
    final tidy = setTaskProperty(
      '#tylog.task(id: "a", text: "T", properties: ("x": "a,,b (, c", "y": 1,))',
      'a',
      'y',
      null,
    );
    expect(tidy, contains('"x": "a,,b (, c"'));
    expect(tidy, isNot(contains('"y"')));
  });

  test('pictures of a task are its vault pictures, once each', () {
    TaskRef task(Object? pictures) => TaskRef(
      id: 'a',
      notePath: 'a.typ',
      text: 'T',
      properties: {'pictures': pictures},
    );
    expect(
      taskPictures(
        task(
          'assets/b/1.png, assets/b/2.jpg,assets/b/1.png, '
          'assets/../x.png, /etc/x.png, https://x.org/a.png',
        ),
      ),
      ['assets/b/1.png', 'assets/b/2.jpg'],
    );
    expect(taskPictures(task(null)), isEmpty);
    expect(canAddBoardField('pictures'), isFalse);
  });

  test('saved views stay in the board file with their own keys', () {
    const view = DatabaseView(
      id: 'v1',
      name: 'Urgent',
      filter: FilterCondition('priority', FilterOp.equals, 'urgent'),
      sort: [SortKey('due')],
      group: 'parent',
      extra: {'board': 'gantt', 'search': 'x'},
    );
    final board = boardWithViews(
      Board.fromJson({'id': 'b', 'title': 'B', 'mine': 1}),
      [view],
    );
    final read = Board.fromJson(board.toJson());
    expect(read.extra['mine'], 1);
    expect(boardViews(read).single.toJson(), view.toJson());
    expect(boardViews(Board.fromJson({'id': 'b', 'views': 'broken'})), isEmpty);
  });
}
