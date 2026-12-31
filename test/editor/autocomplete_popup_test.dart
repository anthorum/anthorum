import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'dart:io';
import 'package:anthorum/calendar_feeds.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum_core/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/editor_autocomplete.dart';
import '../support/temp_dir.dart';

void main() {
  testWidgets('a page that closes under its open menu makes no error', (
    tester,
  ) async {
    final controller = AnthorumEditingController(
      source: '',
      onSourceChanged: (_) {},
      onError: (e) => fail('$e'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    Widget app(Widget body) => MaterialApp(home: Scaffold(body: body));
    await tester.pumpWidget(
      app(AnthorumRichEditor(controller: controller, onInsert: () async {})),
    );
    final field = find.byKey(const Key('rich-journal-editor'));
    await tester.tap(field);
    await tester.enterText(field, '/task');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('autocomplete-task-task')), findsOneWidget);
    await tester.pumpWidget(app(const Text('Next')));
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('autocomplete-task-task')), findsNothing);
  });

  testWidgets('/task palette entry keeps /todo as an alias', (tester) async {
    final controller = AnthorumEditingController(
      source: '',
      onSourceChanged: (_) {},
      onError: (e) => fail('$e'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumRichEditor(
            controller: controller,
            onInsert: () async {},
          ),
        ),
      ),
    );
    final field = find.byKey(const Key('rich-journal-editor'));
    await tester.tap(field);
    await tester.enterText(field, '/task');
    await tester.pumpAndSettle();
    final task = find.byKey(const Key('autocomplete-task-task'));
    expect(
      find.descendant(of: task, matching: find.text('Task')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: task, matching: find.text('/task')),
      findsOneWidget,
    );
    await tester.enterText(field, '/todo');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('autocomplete-task-todo')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('word:: offers the detail names in use and writes the choice', (
    tester,
  ) async {
    final controller = AnthorumEditingController(
      source: '',
      onSourceChanged: (_) {},
      onError: (e) => fail('$e'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    NoteRef note(String id, Map<String, Object?> properties) => NoteRef(
      id: id,
      path: 'notes/$id.typ',
      title: id,
      kind: 'person',
      properties: properties,
      outgoingLinks: const [],
    );
    final notes = [
      note('a', {'nickname': 'Annie', 'nif': '1'}),
      note('b', {'nickname': 'Bo'}),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumRichEditor(
            controller: controller,
            onInsert: () async {},
            detailNames: (word) => detailNames(notes, word),
          ),
        ),
      ),
    );
    final field = find.byKey(const Key('rich-journal-editor'));
    await tester.tap(field);
    await tester.enterText(field, 'ni::');
    await tester.pumpAndSettle();
    final first = find.byKey(const Key('autocomplete-detail-nickname'));
    expect(
      tester.getTopLeft(first).dy,
      lessThan(
        tester.getTopLeft(find.byKey(const Key('autocomplete-detail-nif'))).dy,
      ),
    );
    await tester.tap(first);
    await tester.pumpAndSettle();
    expect(controller.text, 'nickname:: ');
    await tester.enterText(field, 'zz::');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('autocomplete-popup')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Enter after a whole detail name is a new line', (tester) async {
    final controller = AnthorumEditingController(
      source: '',
      onSourceChanged: (_) {},
      onError: (e) => fail('$e'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    NoteRef note(String id, Map<String, Object?> properties) => NoteRef(
      id: id,
      path: 'notes/$id.typ',
      title: id,
      properties: properties,
      outgoingLinks: const [],
    );
    final notes = [
      note('a', {'date_added': '1', 'born_in': 'Porto', 'born': '1990'}),
      note('b', {'date_added': '2', 'born_in': 'Lagos'}),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumRichEditor(
            controller: controller,
            onInsert: () async {},
            detailNames: (word) => detailNames(notes, word),
          ),
        ),
      ),
    );
    final field = find.byKey(const Key('rich-journal-editor'));
    await tester.tap(field);
    // `born` is in use; `date` is a page's own, never in the list.
    for (final (word, longer) in [
      ('born', 'born_in'),
      ('date', 'date_added'),
    ]) {
      await tester.enterText(field, '$word::');
      await tester.pumpAndSettle();
      expect(find.byKey(Key('autocomplete-detail-$longer')), findsOneWidget);
      await tester.enterText(field, '$word::\n');
      await tester.pumpAndSettle();
      expect(controller.text.trimRight(), '$word::');
      expect(controller.text, contains('\n'));
      // An arrow still picks.
      await tester.enterText(field, '$word::');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(controller.text, '$longer:: ');
    }
    // A name that is not whole takes the first one, as before.
    await tester.enterText(field, 'dat::');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(controller.text, 'date_added:: ');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a command from the / menu that fails says so', (tester) async {
    final controller = AnthorumEditingController(
      source: '',
      onSourceChanged: (_) {},
      onError: (e) => fail('$e'),
      onProtectedTap: (_) {},
      nextTaskId: (_) async => throw const FileSystemException('no room'),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumRichEditor(
            controller: controller,
            onInsert: () async {},
            onCommandSelected: (_) async =>
                throw const FileSystemException('no room'),
          ),
        ),
      ),
    );
    final field = find.byKey(const Key('rich-journal-editor'));
    await tester.tap(field);
    for (final (typed, row, said) in [
      ('/table', 'autocomplete-command-table', 'Could not do that'),
      ('/task', 'autocomplete-task-task', 'Could not make the task'),
    ]) {
      await tester.enterText(field, typed);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key(row)));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.textContaining(said), findsOneWidget);
      await tester.pump(const Duration(seconds: 12));
      await tester.pumpAndSettle();
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Add to page stays first and visible when the dock scrolls', (
    tester,
  ) async {
    final controller = AnthorumEditingController(
      source: '',
      onSourceChanged: (_) {},
      onError: (e) => fail('$e'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumRichEditor(
            controller: controller,
            onInsert: () async {},
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('rich-journal-editor')));
    await tester.pumpAndSettle();
    final add = find.byTooltip('Add to page');
    final before = tester.getRect(add);
    expect(before.left, lessThan(tester.getRect(find.byTooltip('Undo')).left));
    await tester.drag(find.byTooltip('Bold'), const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(tester.getRect(add), before);
    expect(add.hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('stale mention result is ignored during the next debounce', (
    tester,
  ) async {
    final first = Completer<List<MentionSuggestion>>();
    final second = Completer<List<MentionSuggestion>>();
    final controller = AnthorumEditingController(
      source: '',
      onSourceChanged: (_) {},
      onError: (e) => fail('$e'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumRichEditor(
            controller: controller,
            onInsert: () async {},
            onMentionQuery: (query, _) =>
                query == 'f' ? first.future : second.future,
          ),
        ),
      ),
    );
    final field = find.byKey(const Key('rich-journal-editor'));
    await tester.tap(field);
    await tester.enterText(field, '@f');
    await tester.pump(const Duration(milliseconds: 150));
    await tester.enterText(field, '@fix');
    first.complete(const [MentionSuggestion(id: 'stale', title: 'Stale')]);
    await tester.pump();
    expect(find.byKey(const Key('autocomplete-mention-stale')), findsNothing);
    await tester.pump(const Duration(milliseconds: 150));
    second.complete(const [MentionSuggestion(id: 'fresh', title: 'Fresh')]);
    await tester.pump();
    expect(find.byKey(const Key('autocomplete-mention-fresh')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    '@fixit is debounced and IME notifications do not restart the lookup',
    (tester) async {
      final calls = <String>[];
      final controller = AnthorumEditingController(
        source: '',
        onSourceChanged: (_) {},
        onError: (e) => fail('$e'),
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnthorumRichEditor(
              controller: controller,
              onInsert: () async {},
              onMentionQuery: (query, _) async {
                calls.add(query);
                return const [MentionSuggestion(id: 'fixit', title: 'Fixit')];
              },
            ),
          ),
        ),
      );
      final field = find.byKey(const Key('rich-journal-editor'));
      await tester.tap(field);
      for (final text in ['@f', '@fi', '@fix', '@fixit']) {
        await tester.enterText(field, text);
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(calls, isEmpty);
      controller.value = controller.value.copyWith(
        composing: const TextRange(start: 1, end: 6),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(calls, ['fixit']);
      expect(
        find.byKey(const Key('autocomplete-mention-fixit')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'mention rows, popup bounds and keyboard selection survive a narrower query',
    (tester) async {
      final pending = Completer<List<MentionSuggestion>>();
      final controller = AnthorumEditingController(
        source: '',
        onSourceChanged: (_) {},
        onError: (e) => fail('$e'),
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnthorumRichEditor(
              controller: controller,
              onInsert: () async {},
              onMentionQuery: (query, _) async => query == 'f'
                  ? const [
                      MentionSuggestion(id: 'a', title: 'Fix A'),
                      MentionSuggestion(id: 'b', title: 'Fix B'),
                      MentionSuggestion(id: 'f', title: 'f', create: true),
                    ]
                  : pending.future,
            ),
          ),
        ),
      );
      final field = find.byKey(const Key('rich-journal-editor'));
      await tester.tap(field);
      await tester.enterText(field, '@f');
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();
      final bounds = tester.getRect(
        find.byKey(const Key('autocomplete-popup')),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.enterText(field, '@fixit');
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.byKey(const Key('autocomplete-mention-b')), findsOneWidget);
      pending.complete(const [
        MentionSuggestion(id: 'b', title: 'Fix B'),
        MentionSuggestion(id: 'a', title: 'Fix A'),
        MentionSuggestion(id: 'fixit', title: 'fixit', create: true),
      ]);
      await tester.pump();
      await tester.pump();
      expect(
        tester.getRect(find.byKey(const Key('autocomplete-popup'))).top,
        bounds.top,
      );
      expect(
        tester.getRect(find.byKey(const Key('autocomplete-popup'))).size,
        bounds.size,
      );
      expect(
        tester.getTopLeft(find.byKey(const Key('autocomplete-mention-a'))).dy,
        lessThan(
          tester.getTopLeft(find.byKey(const Key('autocomplete-mention-b'))).dy,
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(controller.document.toSource(), contains('#tylog.ref-note("b")'));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'failed or stalled query releases loading and a later query still works',
    (tester) async {
      final stalled = Completer<List<MentionSuggestion>>();
      final controller = AnthorumEditingController(
        source: '',
        onSourceChanged: (_) {},
        onError: (e) => fail('$e'),
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnthorumRichEditor(
              controller: controller,
              onInsert: () async {},
              onMentionQuery: (query, _) {
                if (query == 'fixit') return stalled.future;
                if (query == 'bad') throw StateError('lookup failed');
                return Future.value(const [
                  MentionSuggestion(id: 'ok', title: 'Okay'),
                ]);
              },
            ),
          ),
        ),
      );
      final field = find.byKey(const Key('rich-journal-editor'));
      await tester.tap(field);
      for (final text in ['@bad', '@fixit']) {
        await tester.enterText(field, text);
        await tester.pump(const Duration(milliseconds: 150));
        await tester.pump(const Duration(seconds: 3));
        await tester.pump();
        expect(find.text('No matches'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      await tester.enterText(field, '@okay');
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();
      expect(find.byKey(const Key('autocomplete-mention-ok')), findsOneWidget);
      stalled.complete(const [MentionSuggestion(id: 'late', title: 'Late')]);
      await tester.pump();
      expect(find.byKey(const Key('autocomplete-mention-late')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('popup moves above a low caret and follows editor scrolling', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = AnthorumEditingController(
      source: '',
      onSourceChanged: (_) {},
      onError: (e) => fail('$e'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumRichEditor(
            controller: controller,
            onInsert: () async {},
            onMentionQuery: (_, _) async => const [
              MentionSuggestion(id: 'fixit', title: 'Fixit'),
            ],
          ),
        ),
      ),
    );
    final field = find.byKey(const Key('rich-journal-editor'));
    await tester.tap(field);
    await tester.enterText(
      field,
      '${List.filled(15, 'Line').join('\n')}\n@fixit',
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    Rect caretRect() {
      final editable = tester
          .state<EditableTextState>(find.byType(EditableText))
          .renderEditable;
      return editable
          .getLocalRectForCaret(
            TextPosition(offset: editable.selection!.extentOffset),
          )
          .shift(editable.localToGlobal(Offset.zero));
    }

    var popup = tester.getRect(find.byKey(const Key('autocomplete-popup')));
    expect(popup.overlaps(caretRect()), isFalse);
    expect(popup.bottom, lessThan(caretRect().top));
    final scroll = tester.widget<TextField>(field).scrollController!;
    scroll.jumpTo(
      (scroll.offset - 40).clamp(0, scroll.position.maxScrollExtent),
    );
    await tester.pump();
    await tester.pump();
    popup = tester.getRect(find.byKey(const Key('autocomplete-popup')));
    expect(popup.overlaps(caretRect()), isFalse);
    expect(popup.bottom, lessThan(caretRect().top));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('rendered popup stays clear of a multiline query caret', (
    tester,
  ) async {
    final controller = AnthorumEditingController(
      source: '',
      onSourceChanged: (_) {},
      onError: (e) => fail('$e'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumRichEditor(
            controller: controller,
            onInsert: () async {},
            onMentionQuery: (_, _) async => const [
              MentionSuggestion(id: 'near', title: 'Near match'),
              MentionSuggestion(id: 'new', title: 'Query', create: true),
            ],
          ),
        ),
      ),
    );
    final field = find.byKey(const Key('rich-journal-editor'));
    await tester.tap(field);
    await tester.enterText(field, 'First line\nSecond line\n@Query');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    final editable = tester
        .state<EditableTextState>(find.byType(EditableText))
        .renderEditable;
    final local = editable.getLocalRectForCaret(
      TextPosition(offset: editable.selection!.extentOffset),
    );
    final caret = local.shift(editable.localToGlobal(Offset.zero));
    final popup = tester.getRect(find.byKey(const Key('autocomplete-popup')));
    expect(popup.overlaps(caret), isFalse);
    expect(popup.top, greaterThan(caret.bottom));
    expect(
      tester.getTopLeft(find.byKey(const Key('autocomplete-mention-new'))).dy,
      greaterThan(
        tester
            .getTopLeft(find.byKey(const Key('autocomplete-mention-near')))
            .dy,
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(controller.document.toSource(), contains('#tylog.ref-note("near")'));
  });
  testWidgets('selecting a future class twice creates one note and links it', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync(
      'anthorum_future_mention_',
    );
    addTearDown(() => deleteTempDir(root));
    final vault = Vault(root);
    final workspace = WorkspaceController(taskScheduler: TaskScheduler());
    addTearDown(workspace.dispose);
    workspace.vault = vault;
    final date = DateTime.now()
        .add(const Duration(days: 2))
        .toIso8601String()
        .substring(0, 10);
    final event = FeedEvent('future-class', 'Ética', date, {
      'course': 'Ética',
      'start': '19:00',
      'end': '21:00',
      'rooms': '020',
    });
    workspace.feedEvents = [event];
    final controller = AnthorumEditingController(
      source: '',
      onSourceChanged: (_) {},
      onError: (e) => fail('$e'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    Future<String>? flight;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumRichEditor(
            controller: controller,
            onInsert: () async {},
            onMentionQuery: (query, _) async => [
              for (final e in searchFeedEvents(
                workspace.feedEvents,
                query,
                today: DateTime.now(),
              ))
                MentionSuggestion(id: e.id, title: e.title, noteKind: 'event'),
            ],
            onSelectMention: (item) async {
              flight = workspace.materializeEvent(event.path);
              await flight;
            },
          ),
        ),
      ),
    );
    for (var i = 0; i < 2; i++) {
      final field = find.byKey(const Key('rich-journal-editor'));
      await tester.tap(field);
      await tester.enterText(field, '@Éti');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      await tester.runAsync(() async {
        await tester.tap(find.byKey(Key('autocomplete-mention-${event.id}')));
        await flight;
      });
      await tester.pumpAndSettle();
      expect(
        controller.document.toSource(),
        contains('#tylog.ref-note("future-class")'),
      );
      if (i == 0) {
        await tester.runAsync(
          () async => vault.storage.writeText(
            event.path,
            '${await vault.storage.readText(event.path)}\nWritten once',
          ),
        );
      }
    }
    await tester.runAsync(() async {
      expect(
        await vault.storage.readText(event.path),
        contains('Written once'),
      );
      final files = await vault.storage.list(recursive: true);
      expect(
        files.where((e) => e.path.startsWith('events/') && !e.isDirectory),
        hasLength(1),
      );
    });
  });
  test('create page follows real matches', () {
    final rows = orderMentionSuggestions(const [
      MentionSuggestion(id: 'near', title: 'Near'),
      MentionSuggestion(id: 'new', title: 'New', create: true),
    ]);
    expect(rows.first.create, isFalse);
    expect(rows.last.create, isTrue);
  });
  test('popup stays below caret or above when space is limited', () {
    const size = Size(400, 600);
    const popup = Size(320, 288);
    for (final caret in [
      const Rect.fromLTWH(30, 100, 2, 24),
      const Rect.fromLTWH(390, 550, 2, 24),
      const Rect.fromLTWH(30, 280, 2, 24),
    ]) {
      final rect = autocompletePopupRect(caret, size, popup);
      expect(rect.overlaps(caret), isFalse);
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(size.width));
      expect(rect.bottom, lessThanOrEqualTo(size.height));
    }
    expect(
      autocompletePopupRect(
        const Rect.fromLTWH(30, 100, 2, 24),
        size,
        popup,
      ).top,
      128,
    );
    expect(
      autocompletePopupRect(
        const Rect.fromLTWH(30, 550, 2, 24),
        size,
        popup,
      ).bottom,
      546,
    );
  });
}
