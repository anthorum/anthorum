// ignore_for_file: depend_on_referenced_packages

import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/add_to_note_sheet.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/main.dart';
import 'package:anthorum_core/scanner.dart';
import 'package:anthorum/vault.dart';
import '../support/memory_vault.dart';
import '../support/notifications.dart';
import '../support/settle.dart';
import 'support/home.dart';

void main() {
  FlutterLocalNotificationsPlatform.instance = NoNotifications();

  testWidgets(
    'Typst help Task chip allocates unique IDs across unsaved insertions',
    (tester) async {
      final (_, home) = await mountTaskTimers(tester);
      for (var i = 0; i < 2; i++) {
        await tester.pumpAndSettle();
        await tester.tap(find.text('More').last);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ListTile, 'Settings'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('General'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Insert formatting'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ActionChip, 'Task'));
        await tester.pumpAndSettle();
      }
      final calls = locateTypstCalls(
        home.sourceController.text as String,
        names: const {'tylog.task'},
      ).where((call) => taskField(call.source, 'text') == 'Task').toList();
      expect(calls.length, 2);
      final ids = calls.map((call) => taskField(call.source, 'id')).toSet();
      expect(ids.length, 2);
      expect(ids, isNot(contains('task-id')));
      await tester.pumpWidget(const SizedBox());
    },
  );

  // The Library header (W55.M9) shows search and more only, so it has no capture button.
  // From the Journal itself: 'the Journal heading has the capture button' in
  // journal_place_test.dart.
  for (final destination in ['graph', 'normal', 'source', 'split']) {
    testWidgets('clock captures today from $destination', (tester) async {
      final storage = MemoryVault();
      final vault = Vault.withStorage(storage);
      await tester.runAsync(() => vault.ensureCreated());
      await storage.writeText('notes/other.typ', 'Other note');
      await tester.pumpWidget(
        const MaterialApp(home: HomeScreen(startup: emptyStartup)),
      );
      await tester.pumpAndSettle();
      final dynamic home = tester.state(find.byType(HomeScreen));
      home.workspace.vault = vault;
      home.workspace.replaceNote('notes/other.typ', 'Other note');
      home.sourceController.text = 'Other note';
      home.richController.loadSource('Other note');
      home.mode = destination;
      home.primaryDestination = 2;
      home.workspace.notifyListeners();
      await tester.pump();
      expect(find.byTooltip('Add a line with the time'), findsOneWidget);
      await tester.tap(find.byTooltip('Add a line with the time'));
      await tester.pump();
      await tester.pump();
      expect(home.workspace.note, await vault.todayNote(DateTime.now()));
      expect(home.richController.text, matches(r'• \d{2}:\d{2} \n$'));
      // Caret ends the new item (before the trailing newline).
      expect(
        home.richController.selection.baseOffset,
        home.richController.text.length - 1,
      );
      expect(home.primaryDestination, 0);
      expect(home.mode, 'normal');
      final field = tester.widget<TextField>(
        find.byKey(const Key('rich-journal-editor')),
      );
      expect(field.focusNode!.hasFocus, isTrue);
      expect(await storage.readText('notes/other.typ'), 'Other note');
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('a line with a deadline in words offers Make task (N-003)', (
    tester,
  ) async {
    final storage = MemoryVault();
    final vault = Vault.withStorage(storage);
    await tester.runAsync(() => vault.ensureCreated());
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: emptyStartup)),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = vault;
    home.workspace.notifyListeners();
    await tester.pump();
    await tester.tap(find.byTooltip('Add a line with the time'));
    await tester.pump();
    await tester.pump();
    final editor = find.byKey(const Key('rich-journal-editor'));
    final String text = home.richController.text;
    await tester.enterText(
      editor,
      '${text.substring(0, text.length - 1)}Essay on Bauhaus due tomorrow\n',
    );
    await tester.pump(const Duration(milliseconds: 1300));
    await tester.pump();
    expect(find.text('Make task'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500)); // snack slides in
    await tester.tap(find.text('Make task'));
    // The task ID comes from the vault (real I/O).
    await settleUntil(
      tester,
      () => '${home.richController.document.toSource()}'.contains(
        '#anthorum.task(',
      ),
    );
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    final day =
        '${tomorrow.year}-${tomorrow.month.toString().padLeft(2, '0')}-'
        '${tomorrow.day.toString().padLeft(2, '0')}';
    final String source = home.richController.document.toSource();
    expect(source, contains('#anthorum.task('));
    expect(source, contains('text: "Essay on Bauhaus"'));
    expect(source, contains('due: "$day"'));
    expect(source, isNot(contains('due tomorrow')));
    await tester.pumpWidget(const SizedBox());
  });

  for (final keyboardOpen in [false, true]) {
    for (final headerless in [false, true]) {
      testWidgets(
        'timestamp reveals caret with keyboard ${keyboardOpen ? "open" : "closed"}, ${headerless ? "headerless" : "daily template"}',
        (tester) async {
          tester.view.physicalSize = const Size(400, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetViewInsets);
          final storage = MemoryVault();
          final vault = Vault.withStorage(storage);
          final path = await vault.todayNote(DateTime.now());
          final template = await vault.readText(path);
          final source =
              '${headerless ? '' : template}\n\n${List.generate(80, (i) => 'Line $i').join('\n\n')}\n\n== Reading\n\n${List.generate(30, (i) => 'Book $i').join('\n\n')}';
          await storage.writeText(path, source);
          await tester.pumpWidget(
            const MaterialApp(home: HomeScreen(startup: emptyStartup)),
          );
          await tester.pumpAndSettle();
          final dynamic home = tester.state(find.byType(HomeScreen));
          home.workspace.vault = vault;
          home.workspace.replaceNote(path, source);
          home.sourceController.text = source;
          home.richController.loadSource(source);
          home.workspace.notifyListeners();
          await tester.pump(const Duration(milliseconds: 300));
          if (keyboardOpen) {
            await tester.tap(find.byKey(const Key('rich-journal-editor')));
            tester.view.viewInsets = const FakeViewPadding(bottom: 300);
            await tester.pump(const Duration(milliseconds: 300));
          }
          await tester.tap(find.byTooltip('Add a line with the time'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          await tester.pump(const Duration(milliseconds: 500));
          final editable = tester
              .state<EditableTextState>(find.byType(EditableText))
              .renderEditable;
          final caret = editable.getLocalRectForCaret(
            home.richController.selection.extent,
          );
          expect(
            home.richController.selection.baseOffset,
            home.richController.text.indexOf('•') + 8,
          );
          expect(caret.top, greaterThanOrEqualTo(0));
          expect(caret.bottom, lessThanOrEqualTo(editable.size.height));
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }

  testWidgets('timestamp capture retains the invisible daily template', (
    tester,
  ) async {
    final storage = MemoryVault();
    final vault = Vault.withStorage(storage);
    final path = await vault.todayNote(DateTime.now());
    final template = await vault.readText(path);
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: emptyStartup)),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = vault;
    home.workspace.replaceNote(path, template);
    await tester.pump();
    await tester.tap(find.byTooltip('Add a line with the time'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final saved = await storage.readText(path);
    expect(saved, startsWith(template.trimRight()));
    // A real list item, never an escaped literal dash.
    expect(saved, matches(r'\n- \d{2}:\d{2} '));
    expect(saved, isNot(contains(r'\-')));
    expect(vault.isPendingSyncWrite(path), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('day capture appends to the unsaved daily buffer', (
    tester,
  ) async {
    final storage = MemoryVault();
    final vault = Vault.withStorage(storage);
    final path = await vault.todayNote(DateTime.now());
    final original = await vault.readText(path);
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final workspace = home.workspace;
    workspace.vault = vault;
    workspace.replaceNote(path, original);
    home.sourceController.text = original;
    home.richController.loadSource(original);
    workspace.notifyListeners();
    await tester.pump();
    final rich = find.byKey(const Key('rich-journal-editor'));
    await tester.enterText(rich, 'Unsaved daily text');
    await tester.tap(find.byTooltip('Add a line with the time'));
    await tester.pump();
    await tester.pump();
    expect(
      home.richController.text,
      matches(r'^Unsaved daily text\n\n• \d{2}:\d{2} \n$'),
    );
    expect(
      home.richController.selection.baseOffset,
      home.richController.text.length - 1,
    );
    expect(workspace.source, contains('Unsaved daily text'));
    await tester.pump(const Duration(seconds: 1));
    expect(await storage.readText(path), contains('Unsaved daily text'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Magic menu exposes the complete command set', (tester) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pumpAndSettle();
    await openEditorVault(tester);

    await tester.tap(find.byKey(const Key('rich-journal-editor')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add to page'));
    await tester.pumpAndSettle();

    final menu = find.byType(AddToNoteSheet);
    expect(menu, findsOneWidget);
    expect(find.text('Add to page'), findsOneWidget);
    await tester.tap(
      find.descendant(of: menu, matching: find.text('More for writing')),
    );
    await tester.pumpAndSettle();
    for (final label in const [
      'Photo',
      'File',
      'Task',
      'Link to a page',
      'Table',
      'Heading',
      'List',
      'Person or place',
      'Tag',
      'Date',
      'Time',
      'Source',
      'Recording',
      'Formula',
      'Bold',
      'Italic',
      'Underline',
      'Cross out',
      'Highlight',
      'Code letters',
      'Put in a trip',
      'Report',
    ]) {
      final item = find.descendant(of: menu, matching: find.text(label));
      await tester.scrollUntilVisible(
        item,
        100,
        scrollable: find
            .descendant(
              of: menu,
              // The tile grids inside do not scroll by themselves.
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(item, findsOneWidget);
      expect(item.hitTestable(), findsOneWidget);
    }
    expect(find.text('H1'), findsWidgets);
  });

  testWidgets('Magic Table validates size and leaves the editor writable', (
    tester,
  ) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pumpAndSettle();
    await openEditorVault(tester);
    final editor = find.byKey(const Key('rich-journal-editor'));
    await tester.tap(editor);
    await tester.pump();

    await openMagicAction(tester, 'Table');
    expect(find.text('Table size'), findsOneWidget);
    final fields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(fields.at(0)).controller!.text, '2');
    expect(tester.widget<TextField>(fields.at(1)).controller!.text, '2');

    await tester.enterText(fields.at(0), '0');
    await tester.tap(find.widgetWithText(FilledButton, 'Insert'));
    await tester.pump();
    expect(find.text('Use 1–10'), findsOneWidget);

    await tester.enterText(fields.at(0), '3');
    await tester.enterText(fields.at(1), '4');
    await tester.tap(find.widgetWithText(FilledButton, 'Insert'));
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(editor);
    expect(field.controller!.text, contains('￼'));
    expect(field.focusNode!.hasFocus, isTrue);

    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: '${field.controller!.text}x',
        selection: TextSelection.collapsed(
          offset: field.controller!.text.length + 1,
        ),
      ),
    );
    await tester.pump();
    expect(field.controller!.text, endsWith('x'));
  });

  testWidgets('Magic Equation prompts and Cancel restores focus', (
    tester,
  ) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pumpAndSettle();
    await openEditorVault(tester);
    final editor = find.byKey(const Key('rich-journal-editor'));
    await tester.tap(editor);
    await tester.pump();

    await openMagicAction(tester, 'Formula');
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(editor).focusNode!.hasFocus, isTrue);

    await openMagicAction(tester, 'Formula');
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'x + y',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(editor).controller!.text, contains('￼'));
    expect(tester.widget<TextField>(editor).focusNode!.hasFocus, isTrue);
  });

  testWidgets('source Magic Cancel restores source focus', (tester) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pumpAndSettle();
    await openEditorVault(tester);
    await openSource(tester);
    await tester.pumpAndSettle();
    final editor = find.byType(TextField);
    await tester.tap(editor);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Add to page'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();

    expect(tester.widget<TextField>(editor).focusNode!.hasFocus, isTrue);
  });
}

Future<void> openMagicAction(WidgetTester tester, String label) async {
  // The dock slides open over 150ms after the editor gains focus; let it
  // finish before aiming at its buttons.
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('Add to page'));
  await tester.pumpAndSettle();
  if (find.text(label).evaluate().isEmpty &&
      find.text('More for writing').evaluate().isNotEmpty) {
    await tester.ensureVisible(find.text('More for writing'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('More for writing'));
    await tester.pumpAndSettle();
  }
  await tester.scrollUntilVisible(
    find.text(label),
    100,
    scrollable: find.byType(Scrollable).last,
  );
  await tester.ensureVisible(find.text(label));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}
