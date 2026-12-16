import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/widgets/note_picker_sheet.dart';
import 'package:anthorum/widgets/ds/app_sheet.dart';
import 'package:anthorum_core/models.dart';

NoteRef _note(
  String id,
  String title, {
  List<String> aliases = const [],
  String? kind,
}) => NoteRef(
  id: id,
  path: 'notes/$id.typ',
  title: title,
  aliases: aliases,
  kind: kind ?? 'note',
  outgoingLinks: const [],
);

void main() {
  final notes = [
    _note('esp32', 'ESP32'),
    _note('home', 'Home Assistant'),
    _note('godot', 'Godot', aliases: ['engine']),
  ];

  Future<void> pump(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: NotePickerSheet(notes: notes, createLabel: 'Create note'),
      ),
    ),
  );

  testWidgets('filter narrows by substring across title and alias', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('ESP32'), findsOneWidget);
    expect(find.text('Home Assistant'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'assist');
    await tester.pump();
    expect(find.text('Home Assistant'), findsOneWidget);
    expect(find.text('ESP32'), findsNothing);

    await tester.enterText(find.byType(TextField), 'engine');
    await tester.pump();
    expect(find.text('Godot'), findsOneWidget, reason: 'alias must match');
  });

  testWidgets('an exact title ranks first, then titles that start with it', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NotePickerSheet(
            notes: [
              _note('ragas', 'RAGAS: Automated Evaluation of RAG'),
              _note('p-eval', 'Evaluation of mobile LLMs'),
              _note('melting', 'MELTing Point: Mobile Evaluation'),
              _note('chapters/05-evaluation', 'Evaluation'),
            ],
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'evaluation');
    await tester.pump();
    final titles = tester
        .widgetList<ListTile>(find.byType(ListTile))
        .map((tile) => (tile.title as Text).data)
        .toList();
    expect(titles, [
      'Evaluation',
      'Evaluation of mobile LLMs',
      'RAGAS: Automated Evaluation of RAG',
      'MELTing Point: Mobile Evaluation',
    ]);
  });

  testWidgets('create row survives filtering', (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), 'zzz-no-match');
    await tester.pump();
    expect(find.text('Create note'), findsOneWidget);
  });

  testWidgets('bounds initial rows and loads more on demand', (tester) async {
    final many = [for (var i = 0; i < 51; i++) _note('n$i', 'Note $i')];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: NotePickerSheet(notes: many)),
      ),
    );
    expect(find.text('Note 0'), findsOneWidget);
    expect(find.text('Note 50'), findsNothing);
    await tester.drag(find.byType(ListView), const Offset(0, -10000));
    await tester.pump();
    expect(find.text('Load more (1)'), findsOneWidget);

    await tester.tap(find.text('Load more (1)'));
    await tester.pump();
    expect(find.text('Note 50'), findsOneWidget);
  });

  group('typed-text create row', () {
    final createNotes = [
      _note('guild', 'Quill Guild'),
      _note('studio', 'Quill Guild Studio'),
      _note('acme', 'Acme', kind: 'organization'),
    ];

    Future<void> pumpPicker(
      WidgetTester tester, {
      String? heading,
      String Function(String)? createLabelFor,
      String? createLabel,
      bool showDismissHint = true,
      void Function(Future<Object?> result)? onOpen,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () {
                  final result = showAppSheet<Object?>(
                    context,
                    isScrollControlled: true,
                    builder: (_) => NotePickerSheet(
                      notes: createNotes,
                      heading: heading,
                      createLabelFor: createLabelFor,
                      createLabel: createLabel,
                      showDismissHint: showDismissHint,
                    ),
                  );
                  onOpen?.call(result);
                },
                child: const Text('open picker'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open picker'));
      await tester.pumpAndSettle();
    }

    testWidgets('does not show a create row for empty text', (tester) async {
      await pumpPicker(tester, createLabelFor: (t) => "Create '$t'");
      expect(find.text("Create ''"), findsNothing);
    });

    testWidgets('shows matching notes followed by the create row', (
      tester,
    ) async {
      await pumpPicker(tester, createLabelFor: (t) => "Create '$t'");
      await tester.enterText(find.byType(TextField), 'Quill Gui');
      await tester.pump();
      final titles = tester
          .widgetList<ListTile>(find.byType(ListTile))
          .map((tile) => (tile.title as Text).data!)
          .toList();
      expect(titles, [
        'Quill Guild',
        'Quill Guild Studio',
        "Create 'Quill Gui'",
      ]);
    });

    for (final query in ['Acme', 'acme']) {
      testWidgets('exact title $query suppresses create row', (tester) async {
        await pumpPicker(tester, createLabelFor: (t) => "Create '$t'");
        await tester.enterText(find.byType(TextField), query);
        await tester.pump();
        expect(
          find.descendant(
            of: find.byType(ListTile),
            matching: find.text('Acme'),
          ),
          findsOneWidget,
        );
        expect(find.text("Create '$query'"), findsNothing);
      });
    }

    testWidgets('create tap returns trimmed typed text', (tester) async {
      Object? result;
      await pumpPicker(
        tester,
        createLabelFor: (t) => "Create '$t'",
        onOpen: (future) => future.then((value) => result = value),
      );
      await tester.enterText(find.byType(TextField), '  Quill Gui  ');
      await tester.pump();
      await tester.tap(find.text("Create 'Quill Gui'"));
      await tester.pumpAndSettle();
      expect(result, isA<NotePickerCreate>());
      expect((result! as NotePickerCreate).text, 'Quill Gui');
    });

    testWidgets('dismiss hint can be hidden and is shown by default', (
      tester,
    ) async {
      await pumpPicker(
        tester,
        heading: 'Choose a note',
        showDismissHint: false,
      );
      expect(find.text('Dismiss to use no filter'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await pumpPicker(tester, heading: 'Choose a note');
      expect(find.text('Dismiss to use no filter'), findsOneWidget);
    });

    testWidgets('legacy create row stays first and returns its sentinel', (
      tester,
    ) async {
      Object? result;
      await pumpPicker(
        tester,
        createLabel: 'Create note',
        onOpen: (future) => future.then((value) => result = value),
      );
      final titles = tester
          .widgetList<ListTile>(find.byType(ListTile))
          .map((tile) => (tile.title as Text).data!)
          .toList();
      expect(titles.first, 'Create note');
      await tester.tap(find.text('Create note'));
      await tester.pumpAndSettle();
      expect(result, NotePickerSheet.createSentinel);
    });
  });

  group('popover', () {
    final popoverNotes = [
      _note('guild', 'Quill Guild'),
      _note('studio', 'Quill Guild Studio'),
      _note('acme', 'Acme'),
    ];

    Future<
      ({
        Future<void> Function(
          Rect, {
          String? heading,
          String Function(String)? createLabelFor,
        })
        open,
        Future<Object?> Function() result,
      })
    >
    pumpPopover(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late BuildContext context;
      var anchor = Rect.zero;
      String? selectedHeading;
      String Function(String)? selectedCreateLabelFor;
      late Future<Object?> result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (buildContext) {
              context = buildContext;
              return Scaffold(
                body: TextButton(
                  onPressed: () {
                    result = showNotePickerPopover(
                      context,
                      anchor: anchor,
                      notes: popoverNotes,
                      heading: selectedHeading,
                      createLabelFor: selectedCreateLabelFor,
                    );
                  },
                  child: const Text('open picker'),
                ),
              );
            },
          ),
        ),
      );
      return (
        open:
            (
              Rect nextAnchor, {
              String? heading,
              String Function(String)? createLabelFor,
            }) async {
              anchor = nextAnchor;
              selectedHeading = heading;
              selectedCreateLabelFor = createLabelFor;
              await tester.tap(find.text('open picker'));
            },
        result: () => result,
      );
    }

    testWidgets('opens as an anchored 320 wide popover, not a sheet', (
      tester,
    ) async {
      final picker = await pumpPopover(tester);
      await picker.open(const Rect.fromLTWH(400, 300, 170, 48));
      await tester.pumpAndSettle();
      final popover = find.byKey(const ValueKey('note-picker-popover'));
      expect(popover, findsOneWidget);
      expect(
        find.byWidgetPredicate((widget) => widget is BottomSheet),
        findsNothing,
      );
      final rect = tester.getRect(popover);
      expect(rect.left, 400);
      expect(rect.top, 348);
      expect(rect.width, 320);
      expect(rect.height, lessThanOrEqualTo(360));
    });

    testWidgets('moves above a low anchor and stays inside the right edge', (
      tester,
    ) async {
      final picker = await pumpPopover(tester);
      await picker.open(const Rect.fromLTWH(400, 740, 170, 48));
      await tester.pumpAndSettle();
      var rect = tester.getRect(
        find.byKey(const ValueKey('note-picker-popover')),
      );
      expect(rect.bottom, 740);
      expect(rect.height, lessThanOrEqualTo(360));

      // Restore the launcher after dismissing the first popover.
      await tester.pumpWidget(const SizedBox());
      final pickerAgain = await pumpPopover(tester);
      await pickerAgain.open(const Rect.fromLTWH(1200, 300, 70, 48));
      await tester.pumpAndSettle();
      rect = tester.getRect(find.byKey(const ValueKey('note-picker-popover')));
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(1280));
    });

    testWidgets('shows heading, focuses search, and filters as typed', (
      tester,
    ) async {
      final picker = await pumpPopover(tester);
      await picker.open(
        const Rect.fromLTWH(400, 300, 170, 48),
        heading: 'Organization',
      );
      await tester.pumpAndSettle();
      expect(find.text('Organization'), findsOneWidget);
      expect(
        find.ancestor(
          of: find.byWidgetPredicate(
            (w) => w is EditableText && w.focusNode.hasFocus,
          ),
          matching: find.byType(TextField),
        ),
        findsOneWidget,
      );
      tester.testTextInput.enterText('Quill Gui');
      await tester.pump();
      expect(find.text('Quill Guild'), findsOneWidget);
      expect(find.text('Quill Guild Studio'), findsOneWidget);
      expect(find.text('Acme'), findsNothing);
    });

    testWidgets('selecting a note returns it and closes the popover', (
      tester,
    ) async {
      final picker = await pumpPopover(tester);
      await picker.open(const Rect.fromLTWH(400, 300, 170, 48));
      final result = picker.result();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Quill Guild').first);
      await tester.pumpAndSettle();
      expect(await result, same(popoverNotes.first));
      expect(find.byKey(const ValueKey('note-picker-popover')), findsNothing);
    });

    testWidgets('create row returns the typed text', (tester) async {
      final picker = await pumpPopover(tester);
      await picker.open(
        const Rect.fromLTWH(400, 300, 170, 48),
        createLabelFor: (typed) => "Create '$typed'",
      );
      final result = picker.result();
      await tester.pumpAndSettle();
      tester.testTextInput.enterText('Quill Gui');
      await tester.pump();
      expect(find.text("Create 'Quill Gui'"), findsOneWidget);
      await tester.tap(find.text("Create 'Quill Gui'"));
      await tester.pumpAndSettle();
      final value = await result;
      expect(value, isA<NotePickerCreate>());
      expect((value! as NotePickerCreate).text, 'Quill Gui');
    });

    testWidgets('Escape and outside tap dismiss with null', (tester) async {
      final picker = await pumpPopover(tester);
      await picker.open(const Rect.fromLTWH(400, 300, 170, 48));
      final escapeResult = picker.result();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(await escapeResult, isNull);

      await picker.open(const Rect.fromLTWH(400, 300, 170, 48));
      final outsideResult = picker.result();
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      expect(await outsideResult, isNull);
    });
  });

  testWidgets('opens with the cached notes while the full list loads (AU.5)', (
    tester,
  ) async {
    final pending = Completer<List<NoteRef>?>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NotePickerSheet(
            notes: [notes.first],
            pendingNotes: pending.future,
            createLabel: 'Create note',
          ),
        ),
      ),
    );
    expect(find.text('ESP32'), findsOneWidget);
    expect(find.byKey(const ValueKey('note-picker-loading')), findsOneWidget);

    pending.complete(notes);
    await tester.pump();
    expect(find.text('Home Assistant'), findsOneWidget);
    expect(find.text('Godot'), findsOneWidget);
    expect(find.byKey(const ValueKey('note-picker-loading')), findsNothing);
  });

  testWidgets('a failed or null load keeps the cached notes', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NotePickerSheet(
            notes: notes,
            pendingNotes: Future<List<NoteRef>?>.value(null),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Godot'), findsOneWidget);
    expect(find.byKey(const ValueKey('note-picker-loading')), findsNothing);
  });
}
