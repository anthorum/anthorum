import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

NoteRef _note(
  String id, {
  String? title,
  List<String> partOf = const [],
  String kind = 'note',
}) => NoteRef(
  id: id,
  path: 'notes/$id.typ',
  title: title ?? id,
  outgoingLinks: const [],
  partOf: partOf,
  kind: kind,
);

VaultIndex _index({
  required List<NoteRef> notes,
  List<TaskRef> tasks = const [],
  List<IssueRef> issues = const [],
}) => VaultIndex(
  notesByPath: {for (final note in notes) note.path: note},
  backlinksByTarget: const {},
  tasks: tasks,
  issues: issues,
);

void main() {
  test('matches hasBoardItems for project, descendants, and name matches', () {
    final project = _note('P', title: 'Project P', kind: 'project');
    final child = _note('C', partOf: ['P']);
    final grandchild = _note('G', partOf: ['C']);
    final secondProject = _note('Q', kind: 'project');
    final empty = _note('N');
    final index = _index(
      notes: [project, child, grandchild, secondProject, empty],
      tasks: [
        TaskRef(id: 'nested-task', notePath: grandchild.path, text: 'Task'),
        TaskRef(
          id: 'named-task',
          notePath: 'notes/outside.typ',
          text: 'Task',
          project: project.title,
        ),
      ],
      issues: [
        IssueRef(
          notePath: secondProject.path,
          line: 1,
          text: 'Issue',
          projectId: secondProject.id,
          marker: 'issue',
        ),
      ],
    );

    final expected = {
      for (final note in index.notes)
        if (hasBoardItems(note.id, index)) note.id,
    };

    expect(expected, {'P', 'C', 'G', 'Q'});
    expect(boardEntityIds(index), expected);
  });

  test('terminates on part_of cycles and includes both entities', () {
    final a = _note('A', partOf: ['B']);
    final b = _note('B', partOf: ['A']);
    final index = _index(
      notes: [a, b],
      tasks: [TaskRef(id: 'task', notePath: a.path, text: 'Task')],
    );

    expect(boardEntityIds(index), {'A', 'B'});
  });

  test('boardCounts matches entity task, issue, and child counts', () {
    final project = _note('P', title: 'Project P', kind: 'project');
    final child = _note('C', partOf: ['P']);
    final grandchild = _note('G', partOf: ['C']);
    final empty = _note('N');
    final index = _index(
      notes: [project, child, grandchild, empty],
      tasks: [
        TaskRef(id: 'nested-task', notePath: grandchild.path, text: 'Task'),
        TaskRef(
          id: 'named-task',
          notePath: 'notes/outside.typ',
          text: 'Task',
          project: project.title,
        ),
      ],
      issues: [
        IssueRef(
          notePath: grandchild.path,
          line: 1,
          text: 'Issue',
          projectId: project.id,
          marker: 'issue',
        ),
      ],
    );

    final counts = boardCounts(index);

    expect(counts.keys.toSet(), {for (final note in index.notes) note.id});
    for (final note in index.notes) {
      final count = counts[note.id]!;
      expect(count.tasks, tasksForEntity(note.id, index).length);
      expect(count.issues, issuesForEntity(note.id, index).length);
      expect(
        count.children,
        childrenByParent(index.notes)[note.id]?.length ?? 0,
      );
    }
  });

  test('counts 20,000 notes in under two seconds', () {
    final notes = <NoteRef>[];
    final tasks = <TaskRef>[];
    for (var projectNumber = 0; projectNumber < 200; projectNumber++) {
      final projectId = 'project-$projectNumber';
      notes.add(_note(projectId, kind: 'project'));
      for (var childNumber = 0; childNumber < 99; childNumber++) {
        final childId = '$projectId-child-$childNumber';
        notes.add(_note(childId, partOf: [projectId]));
        if (childNumber % 10 == 0) {
          tasks.add(
            TaskRef(
              id: 'task-$childId',
              notePath: 'notes/$childId.typ',
              text: 'Task',
            ),
          );
        }
      }
    }
    final index = _index(notes: notes, tasks: tasks);
    final stopwatch = Stopwatch()..start();

    final result = boardCounts(index);

    stopwatch.stop();
    expect(result, hasLength(20000));
    expect(stopwatch.elapsed, lessThan(const Duration(seconds: 2)));
  });

  test('indexes 20,000 notes in under one second', () {
    final notes = <NoteRef>[];
    final tasks = <TaskRef>[];
    for (var projectNumber = 0; projectNumber < 200; projectNumber++) {
      final projectId = 'project-$projectNumber';
      notes.add(_note(projectId, kind: 'project'));
      for (var childNumber = 0; childNumber < 99; childNumber++) {
        final childId = '$projectId-child-$childNumber';
        notes.add(_note(childId, partOf: [projectId]));
        if (childNumber % 10 == 0) {
          tasks.add(
            TaskRef(
              id: 'task-$childId',
              notePath: 'notes/$childId.typ',
              text: 'Task',
            ),
          );
        }
      }
    }
    final index = _index(notes: notes, tasks: tasks);
    final stopwatch = Stopwatch()..start();

    final result = boardEntityIds(index);

    stopwatch.stop();
    expect(result, isNotEmpty);
    expect(stopwatch.elapsed, lessThan(const Duration(seconds: 1)));
  });
}
