import 'dart:convert';

import '../support/library_fixture.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/table/content_list.dart';
import 'package:anthorum/widgets/audio_shelf.dart';
import 'package:anthorum_ui/ds/constants.dart' show kListMaxWidth;
import 'package:anthorum_ui/ds/app_section.dart';
import 'package:anthorum/widgets/task_list.dart';
import 'package:anthorum_core/table.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import '../support/tick_filter.dart';

NoteRef _audio(String id, String name, int ms) => NoteRef(
  id: id,
  path: 'notes/$name.typ',
  title: name,
  kind: 'audio',
  outgoingLinks: const [],
  properties: {'duration_ms': ms},
);

ListHost _host(Map<String, String> prefs) => (
  storage: null,
  prefs: prefs,
  onPrefsChanged: null,
  searchOpen: false,
  searchReady: true,
  searchRevision: 0,
  loading: false,
);

String _view(DatabaseView view) => jsonEncode(view.toJson());

Future<void> _pump(WidgetTester tester, Widget body) async {
  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: body)));
  await tester.pumpAndSettle();
}

void main() {
  final notes = [
    _audio('audio-20261115-100000', 'Short', 30000),
    _audio('audio-20261014-100000', 'Long', 600000),
    _audio('audio-20261013-100000', 'Middle', 90000),
  ];
  Widget shelf({
    Map<String, String> prefs = const {},
    void Function(NoteRef)? onDelete,
  }) => AudioShelf(
    notes: notes,
    onOpen: (_) {},
    onDelete: onDelete,
    host: _host(prefs),
  );

  double top(WidgetTester tester, String text) =>
      tester.getTopLeft(find.text(text)).dy;

  testWidgets('audio: month chips, and the kept table view sorts by length', (
    tester,
  ) async {
    await _pump(
      tester,
      shelf(
        prefs: {
          listViewPref('audio'): _view(
            const DatabaseView(
              id: 'all',
              name: 'All',
              layout: ViewLayout.table,
              sort: [SortKey('minutes')],
            ),
          ),
        },
      ),
    );
    expect(find.text('Minutes'), findsOneWidget);
    expect(find.text('10.0'), findsOneWidget);
    expect(top(tester, 'Short'), lessThan(top(tester, 'Middle')));
    expect(top(tester, 'Middle'), lessThan(top(tester, 'Long')));
    expect(await tickCounts(tester, 'month'), {
      'November 2026': 1,
      'October 2026': 2,
    });
    await toggleTick(tester, 'month', 'October 2026');
    expect(find.text('Short'), findsNothing);
    expect(find.text('Long'), findsOneWidget);
  });

  testWidgets('wide Library keeps the controls beside the kind', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: audioLibrary(shelf())));
    await tester.pumpAndSettle();
    final menu = tester.getRect(find.byKey(const Key('kind-menu')));
    for (final key in ['list-layout', 'list-display']) {
      final button = tester.getRect(find.byKey(ValueKey(key)));
      expect(button.center.dy, closeTo(menu.center.dy, 1));
      expect(button.right, lessThanOrEqualTo(kListMaxWidth));
      expect(button.shortestSide, greaterThanOrEqualTo(48));
    }
    final chips = tester.getRect(find.byKey(const Key('list-chips')));
    expect(chips.top, greaterThanOrEqualTo(menu.bottom));
  });

  testWidgets(
    'audio: Record and Import are reachable; an item can be deleted',
    (tester) async {
      NoteRef? deleted;
      await _pump(tester, audioLibrary(shelf(onDelete: (n) => deleted = n)));
      await tester.tap(find.byKey(const ValueKey('library-more')));
      await tester.pumpAndSettle();
      expect(find.text('Record'), findsOneWidget);
      expect(find.text('Import file'), findsOneWidget);
      await tester.tapAt(const Offset(1, 1));
      await tester.pumpAndSettle();
      await tester.longPress(find.text('Long'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(deleted?.title, 'Long');
    },
  );

  const tasks = [
    TaskRef(id: 'a', notePath: 'notes/a.typ', text: 'Undated'),
    TaskRef(
      id: 'b',
      notePath: 'notes/a.typ',
      text: 'Late',
      due: '2000-01-01T09:00',
    ),
  ];

  testWidgets('tasks are grouped by When', (tester) async {
    await _pump(
      tester,
      TaskList(
        tasks: tasks,
        notes: const {},
        onOpenPath: (_) {},
        onSetStatus: (_, _) async {},
      ),
    );
    expect(
      tester
          .widgetList<AppSectionHeader>(find.byType(AppSectionHeader))
          .map((h) => h.title),
      ['Overdue', 'No date'],
    );
  });

  testWidgets('tasks: a status and a date edited in the kept table view', (
    tester,
  ) async {
    final changes = <String>[];
    await _pump(
      tester,
      TaskList(
        tasks: const [
          TaskRef(id: 'a', notePath: 'notes/a.typ', text: 'Undated'),
        ],
        notes: const {},
        onOpenPath: (_) {},
        onSetStatus: (t, s) async => changes.add('${t.id}:$s'),
        onSetField: (t, f, v) async => changes.add('${t.id}:$f=$v'),
        prefs: {
          listViewPref('tasks'): _view(
            const DatabaseView(
              id: 'all',
              name: 'All',
              layout: ViewLayout.table,
            ),
          ),
        },
      ),
    );
    expect(find.text('Status'), findsOneWidget);
    await tester.tap(find.text('Todo').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done').last);
    await tester.pumpAndSettle();
    expect(changes, ['a:done']);
  });
}
