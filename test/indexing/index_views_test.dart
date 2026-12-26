// CON.6: what a screen works out from the whole index is worked out once for
// each change of the index, not on each redraw. The vault is made up.
import 'dart:collection';

import 'package:anthorum_ui/surfaces.dart';
import 'package:anthorum/index_views.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum/widgets/work_surface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Counts how often somebody walks all notes; a lookup by path is free.
class _Notes extends MapBase<String, NoteRef> {
  _Notes(this._of);

  final Map<String, NoteRef> _of;
  var walks = 0;

  @override
  NoteRef? operator [](Object? key) => _of[key];
  @override
  void operator []=(String key, NoteRef value) => _of[key] = value;
  @override
  NoteRef? remove(Object? key) => _of.remove(key);
  @override
  void clear() => _of.clear();
  @override
  bool containsKey(Object? key) => _of.containsKey(key);
  @override
  Iterable<String> get keys {
    walks++;
    return _of.keys;
  }
}

class _Tasks extends ListBase<TaskRef> {
  _Tasks(this._of);

  final List<TaskRef> _of;
  var walks = 0;

  @override
  int get length => _of.length;
  @override
  set length(int value) => _of.length = value;
  @override
  void add(TaskRef element) => _of.add(element);
  @override
  void operator []=(int index, TaskRef value) => _of[index] = value;
  @override
  TaskRef operator [](int index) {
    if (index == 0) walks++;
    return _of[index];
  }

  @override
  Iterator<TaskRef> get iterator {
    walks++;
    return _of.iterator;
  }
}

NoteRef _note(String id, {String kind = 'note', String? date}) => NoteRef(
  path: 'notes/$id.typ',
  id: id,
  title: 'Title $id',
  date: date,
  tags: const [],
  aliases: const [],
  kind: kind,
  outgoingLinks: const [],
);

String _today() => DateTime.now().toIso8601String().substring(0, 10);

TaskRef _task(String id) =>
    TaskRef(id: id, notePath: 'notes/a.typ', text: 'Do $id', due: _today());

void main() {
  late _Notes notes;
  late _Tasks tasks;
  late VaultIndex index;

  setUp(() {
    notes = _Notes({
      for (final note in [
        _note('a'),
        _note('b', kind: 'person'),
        _note('c', kind: 'article'),
        _note('d', kind: 'screenshot', date: _today()),
      ])
        note.path: note,
    });
    tasks = _Tasks([_task('one')]);
    index = VaultIndex(
      notesByPath: notes,
      backlinksByTarget: const {},
      tasks: tasks,
    );
  });

  test('a view is made once until the index or its other input changes', () {
    var made = 0;
    int view(Object? on) => index.view('x', () => ++made, on: on);
    expect([view(1), view(1)], [1, 1]);
    expect(view(2), 2);
    index.viewsChanged();
    expect(view(2), 3);
  });

  test('a view may be null, and another index has its own', () {
    var made = 0;
    String? none(VaultIndex of) => of.view('none', () {
      made++;
      return null;
    });
    none(index);
    none(index);
    expect(made, 1);
    none(VaultIndex(notesByPath: const {}, backlinksByTarget: const {}));
    expect(made, 2);
  });

  Future<void> show(WidgetTester tester, Surface tab) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: LibraryView(
          key: ValueKey(tab),
          initialTab: tab,
          index: index,
          calendar: _calendar,
          dayMarks: const (daily: <String>{}, refs: <String>{}),
          progressByPath: const {},
          onOpenPath: (_) {},
          onOpenDay: (_) {},
          onSetTaskStatus: (_, _) async {},
          onSetReadStatus: (_, _) async {},
          onSetRelevance: (_, _) async {},
          onCreateNote: (_) {},
          onCreateEntity: () {},
          onImportMarkdownArticles: () async {},
          onReadPath: (_) {},
          onDeleteArticle: (_) async {},
        ),
      ),
    ),
  );

  for (final (tab, name) in const [
    (Surface.libraryNotes, 'Pages'),
    (Surface.libraryArticles, 'Articles'),
    (Surface.libraryScreenshots, 'Screenshots'),
    (Surface.libraryTasks, 'Tasks'),
    (Surface.libraryCalendar, 'Calendar'),
  ]) {
    testWidgets('a redraw of $name walks no notes and no tasks', (
      tester,
    ) async {
      await show(tester, tab);
      await tester.pumpAndSettle();
      notes.walks = tasks.walks = 0;
      for (var i = 0; i < 3; i++) {
        await show(tester, tab);
        await tester.pump();
      }
      expect((notes.walks, tasks.walks), (0, 0));
    });
  }

  testWidgets('what the workspace changes in place shows', (tester) async {
    await show(tester, Surface.libraryNotes);
    await tester.pumpAndSettle();
    expect(find.text('Title a'), findsOneWidget);
    notes['notes/new.typ'] = _note('new');
    notes.remove('notes/a.typ');
    index.viewsChanged();
    await show(tester, Surface.libraryNotes);
    await tester.pumpAndSettle();
    expect(find.text('Title new'), findsOneWidget);
    expect(find.text('Title a'), findsNothing);

    await show(tester, Surface.libraryTasks);
    await tester.pumpAndSettle();
    tasks.add(_task('two'));
    index.viewsChanged();
    await show(tester, Surface.libraryTasks);
    await tester.pumpAndSettle();
    expect(find.text('Do two'), findsOneWidget);

    await show(tester, Surface.libraryCalendar);
    await tester.pumpAndSettle();
    tasks[0] = _task('three');
    index.viewsChanged();
    await show(tester, Surface.libraryCalendar);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Do three'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Do one'), findsNothing);
  });
}

const _calendar = <CalendarItem>[];
