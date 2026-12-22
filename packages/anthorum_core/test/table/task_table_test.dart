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
}
