import 'dart:async';
// ignore_for_file: depend_on_referenced_packages

import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/main.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum_core/scanner.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/widgets/work_surface.dart';
import 'package:anthorum/widgets/virtual_plain_editor.dart';
import '../support/memory_vault.dart';
import '../support/notifications.dart';
import '../support/settle.dart';
import 'support/home.dart';

void main() {
  FlutterLocalNotificationsPlatform.instance = NoNotifications();

  testWidgets('edit during clean save does not write stale text', (tester) async {
    final storage = DelayedStorage();
    await tester.pumpWidget(const MaterialApp(home: HomeScreen(startup: emptyStartup)));
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = Vault.withStorage(storage);
    home.workspace.replaceNote('notes/missing.typ', 'old');
    final gate = Completer<void>();
    storage.existsGate = gate.future;
    storage.gateNextExists = true;
    final Future<bool> saving = home.workspace.save(syncAfter: false);
    await tester.pump();
    home.workspace.edit('new');
    gate.complete();
    await tester.pump();
    expect(await saving, isFalse);
    expect(await storage.exists('notes/missing.typ'), isFalse);
  });

  testWidgets('transient workspace status leaves editor bounds unchanged', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: emptyStartup)),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = Vault.withStorage(MemoryVault());
    home.workspace.index = VaultIndex(
      notesByPath: const {},
      backlinksByTarget: const {},
    );
    home.workspace.replaceNote('notes/test.typ', 'Plain text');
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    final editor = find.byType(AnthorumRichEditor);
    expect(editor, findsOneWidget);
    final before = tester.getRect(editor);
    home.workspace.syncing = true;
    home.workspace.syncStage = 'Uploading…';
    home.workspace.notifyListeners();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.getRect(editor), before);
    expect(find.text('Uploading…'), findsNothing);
    expect(find.byTooltip('Syncing…'), findsOneWidget);
    // A long upload is not an unreachable server.
    await tester.pump(const Duration(minutes: 5));
    expect(find.byTooltip('Still trying to connect…'), findsNothing);
    expect(find.byTooltip('Syncing…'), findsOneWidget);
    home.workspace.syncStage = 'probe-root';
    home.workspace.notifyListeners();
    await tester.pump();
    await tester.pump(const Duration(seconds: 30));
    expect(find.byTooltip('Still trying to connect…'), findsOneWidget);
    expect(find.byIcon(AppIcons.warning), findsOneWidget);
    home.workspace.syncing = false;
    home.workspace.syncStage = null;
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    expect(tester.getRect(editor), before);
    home.workspace.status = 'Index rebuilt';
    home.workspace.rebuildProgress = 1.0;
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('Index rebuilt'), findsOneWidget);
    expect(tester.getRect(editor), before);
  });

  testWidgets(
    'autosave failure floats above editor and Retry Save preserves text',
    (tester) async {
      final (storage, home) = await mountTaskTimers(tester);
      home.mode = 'normal';
      home.workspace.notifyListeners();
      await tester.pumpAndSettle();
      final before = tester.getRect(find.byType(AnthorumRichEditor));
      storage.failNotes = true;
      home.sourceController.text = '${home.workspace.source}Unsaved prose';
      home.workspace.edit(home.sourceController.text as String);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(home.workspace.dirty, isTrue);
      expect(find.text('Retry Save'), findsOneWidget);
      expect(tester.getRect(find.byType(AnthorumRichEditor)), before);
      storage.failNotes = false;
      await tester.tap(find.text('Retry Save'));
      await tester.pumpAndSettle();
      expect(home.workspace.dirty, isFalse);
      expect(await storage.readText('notes/a.typ'), contains('Unsaved prose'));
      expect(find.text('Retry Save'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('typing across long-note thresholds keeps editor and focus', (
    tester,
  ) async {
    final (_, home) = await mountTaskTimers(tester);
    home.workspace.replaceNote('notes/short.typ', 'short');
    home.mode = 'normal';
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    final editor = tester.element(find.byType(AnthorumRichEditor));
    await tester.tap(find.byType(TextField).first);
    await tester.pumpAndSettle();
    final focus = FocusManager.instance.primaryFocus;
    home.richController.value = TextEditingValue(
      text: 'a' * (32 * 1024),
      selection: const TextSelection.collapsed(offset: 1),
    );
    await tester.pumpAndSettle();
    expect(find.byType(VirtualPlainEditor), findsNothing);
    expect(tester.element(find.byType(AnthorumRichEditor)), same(editor));
    expect(FocusManager.instance.primaryFocus, same(focus));
    home.workspace.replaceNote(
      'notes/long.typ',
      List.filled(200, 'paragraph').join('\n\n'),
    );
    await tester.pumpAndSettle();
    final plain = tester.element(find.byType(VirtualPlainEditor));
    home.richController.value = const TextEditingValue(
      text: 'short again',
      selection: TextSelection.collapsed(offset: 1),
    );
    await tester.pumpAndSettle();
    expect(tester.element(find.byType(VirtualPlainEditor)), same(plain));
    home.workspace.replaceNote('notes/other.typ', 'small');
    await tester.pumpAndSettle();
    expect(find.byType(VirtualPlainEditor), findsNothing);
    expect(find.byType(AnthorumRichEditor), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Enter and Undo work at the cursor of a long plain page', (
    tester,
  ) async {
    final (_, home) = await mountTaskTimers(tester);
    final source = [for (var i = 0; i < 200; i++) 'paragraph $i'].join('\n\n');
    home.workspace.replaceNote('notes/long.typ', source);
    home.mode = 'normal';
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    final row = find.byType(EditableText).first;
    EditableTextState field() => tester.state<EditableTextState>(row);
    Future<void> handedOn() async {
      await tester.pump(const Duration(milliseconds: 320));
      await tester.pumpAndSettle();
    }

    await tester.showKeyboard(row);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'para\ngraph 0',
        selection: TextSelection.collapsed(offset: 5),
      ),
    );
    await handedOn();
    final split = source.replaceFirst('paragraph 0', 'para\ngraph 0');
    expect(home.richController.text, split);
    expect(home.workspace.source, split);
    expect(field().widget.focusNode.hasFocus, isTrue);
    expect(field().textEditingValue.selection.extentOffset, 5);

    final undo = find.descendant(
      of: find.byType(AppBar),
      matching: find.byTooltip('Undo'),
    );
    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect(home.richController.text, source);
    expect(field().widget.focusNode.hasFocus, isTrue);

    // Backspace at the start of the empty second line joins it.
    await tester.showKeyboard(find.byType(EditableText).at(1));
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await handedOn();
    expect(
      home.richController.text,
      source.replaceFirst('paragraph 0\n\n', 'paragraph 0\n'),
    );
    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect(home.richController.text, source);

    // Letters on the empty line between two paragraphs.
    await tester.enterText(find.byType(EditableText).at(1), 'between');
    await handedOn();
    final between = source.replaceFirst('\n\n', '\nbetween\n');
    expect(home.richController.text, between);
    expect(home.workspace.source, between);

    // Two lines joined, then Ctrl+Z: the page's undo, not the line's.
    final second = tester.widget<EditableText>(find.byType(EditableText).at(1));
    second.controller.selection = const TextSelection.collapsed(offset: 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await handedOn();
    expect(home.richController.text, source.replaceFirst('\n\n', 'between\n'));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(home.richController.text, between);
    // The cursor is back at the start of the second line.
    final back = tester.widget<EditableText>(find.byType(EditableText).at(1));
    expect(back.controller.text, 'between');
    expect(back.focusNode.hasFocus, isTrue);
    expect(back.controller.selection.extentOffset, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Redo twice from the menu leaves the cursor at the change', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 780);
    addTearDown(tester.view.reset);
    final (_, home) = await mountTaskTimers(tester);
    final source = [for (var i = 0; i < 200; i++) 'paragraph $i'].join('\n\n');
    home.workspace.replaceNote('notes/long.typ', source);
    home.mode = 'normal';
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    final fields = find.descendant(
      of: find.byType(VirtualPlainEditor),
      matching: find.byType(EditableText),
    );
    // Another line first, then two lines above joined in two steps.
    await tester.enterText(fields.at(6), 'edited');
    await tester.pump(const Duration(milliseconds: 320));
    final start = home.richController.text;
    await tester.tap(fields.at(2));
    await tester.pumpAndSettle();
    for (var i = 0; i < 2; i++) {
      final joined = find.byWidgetPredicate(
        (widget) => widget is EditableText && widget.focusNode.hasFocus,
      );
      tester.widget<EditableText>(joined).controller.selection =
          const TextSelection.collapsed(offset: 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pump(const Duration(milliseconds: 320));
      await tester.pumpAndSettle();
    }
    expect(home.richController.text, startsWith('paragraph 0paragraph 1\n'));
    final undo = find.descendant(
      of: find.byType(AppBar),
      matching: find.byTooltip('Undo'),
    );
    await tester.tap(undo);
    await tester.pumpAndSettle();
    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect(home.richController.text, start);
    for (var i = 0; i < 2; i++) {
      await tester.tap(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byIcon(Icons.more_vert),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Redo'));
      await tester.pumpAndSettle();
    }
    expect(home.richController.text, startsWith('paragraph 0paragraph 1\n'));
    final line = tester.widget<EditableText>(
      find.byWidgetPredicate(
        (widget) => widget is EditableText && widget.focusNode.hasFocus,
      ),
    );
    expect(line.controller.text, 'paragraph 0paragraph 1');
    expect(line.controller.selection.extentOffset, 11);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('long plain editor has Undo Redo in app bar and restores prose', (
    tester,
  ) async {
    final (_, home) = await mountTaskTimers(tester);
    final source = List.filled(200, 'paragraph').join('\n\n');
    home.workspace.replaceNote('notes/long.typ', source);
    home.mode = 'normal';
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(VirtualPlainEditor),
        matching: find.byType(IconButton),
      ),
      findsNothing,
    );
    final undo = find.descendant(
      of: find.byType(AppBar),
      matching: find.byTooltip('Undo'),
    );
    final redo = find.descendant(
      of: find.byType(AppBar),
      matching: find.byTooltip('Redo'),
    );
    expect(undo, findsOneWidget);
    expect(redo, findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'edited');
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pump();
    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect(home.richController.text, source);
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      'paragraph',
    );
    await tester.tap(redo);
    await tester.pumpAndSettle();
    expect(home.richController.text, startsWith('edited'));
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      'edited',
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('long plain editor saves pending typing before navigation', (
    tester,
  ) async {
    final (storage, home) = await mountTaskTimers(tester);
    home.workspace.replaceNote(
      'notes/long.typ',
      List.filled(200, 'paragraph').join('\n\n'),
    );
    home.mode = 'normal';
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Last keystrokes');
    await tester.tap(find.text('Library').last);
    await tester.pumpAndSettle();
    expect(
      await storage.readText('notes/long.typ'),
      startsWith('Last keystrokes'),
    );
    expect(home.workspace.dirty, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('formatting-only remote update survives rich typing', (
    tester,
  ) async {
    final (_, home) = await mountTaskTimers(tester);
    home.workspace.replaceNote('notes/a.typ', 'hello');
    home.workspace.replaceNote('notes/a.typ', '*hello*');
    home.richController.value = const TextEditingValue(
      text: 'hello!',
      selection: TextSelection.collapsed(offset: 6),
    );
    final edited = AnthorumDocument.parse(
      home.richController.document.toSource() as String,
    );
    expect(edited.blocks.first.parts.first.style.bold, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('metadata-only external change updates the open task line', (
    tester,
  ) async {
    final (_, home) = await mountTaskTimers(tester);
    home.mode = 'normal';
    home.primaryDestination = 0;
    final originalText = home.richController.text;
    final metadata = setTaskFields(
      home.workspace.source as String,
      'a',
      priority: 'high',
      scheduled: '2026-10-09',
    );
    home.workspace.replaceNote('notes/a.typ', metadata);
    await tester.pumpAndSettle();
    expect(home.richController.text, originalText);
    expect(find.byKey(const Key('task-chip-a-priority')), findsOneWidget);
    expect(find.byKey(const Key('task-chip-a-scheduled')), findsOneWidget);
    final updated = setTaskFields(
      metadata,
      'a',
      status: 'cancelled',
      priority: 'high',
      scheduled: '2026-10-09',
    );
    home.workspace.replaceNote('notes/a.typ', updated);
    await tester.pumpAndSettle();
    expect(home.richController.text, contains('☒ Task a'));
    expect(home.richController.document.toSource(), updated);
    expect(find.byKey(const Key('task-chip-a-priority')), findsOneWidget);
    expect(find.byKey(const Key('task-chip-a-scheduled')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('journal rich editor shows one body and formats the selection', (
    tester,
  ) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pump();
    await openEditorVault(tester);

    await openSource(tester);
    const raw = '= Heading\n\nVisible text\n\n#custom()[Secret]';
    await tester.enterText(find.byType(TextField), raw);

    await setViewMode(tester, 'Edit');
    final rich = find.byKey(const Key('rich-journal-editor'));
    expect(rich, findsOneWidget);
    expect(tester.widget<TextField>(rich).readOnly, isFalse);
    expect(tester.widget<TextField>(rich).focusNode!.hasFocus, isFalse);
    expect(find.text('Done'), findsNothing);
    expect(find.byTooltip('Bold'), findsNothing);
    expect(
      tester.widget<TextField>(rich).controller!.text,
      'Heading\n\nVisible text\n\n\uFFFC',
    );
    expect(find.text('Secret'), findsOneWidget);

    await tester.tap(rich);
    // Let the formatting dock finish sliding open before aiming at it.
    await tester.pumpAndSettle();
    expect(find.byTooltip('Bold'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('Bold'));
    final controller = tester.widget<TextField>(rich).controller!;
    final start = controller.text.indexOf('Visible text');
    controller.selection = TextSelection(
      baseOffset: start,
      extentOffset: start + 'Visible text'.length,
    );
    await tester.tap(find.byTooltip('Bold'));
    await tester.pump();
    expect(find.byKey(const Key('rich-journal-editor')), findsOneWidget);
    tester.widget<TextField>(rich).focusNode!.unfocus();
    await tester.pump();
    expect(tester.widget<TextField>(rich).focusNode!.hasFocus, isFalse);
    expect(find.byTooltip('Bold'), findsNothing);

    await openSource(tester);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '= Heading\n\n#strong[Visible text]\n\n#custom()[Secret]',
    );
    expect(find.byTooltip('Read or edit'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('journal mode hides Typst system prelude', (tester) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pumpAndSettle();

    await tester.tap(find.text('Journal').last);
    await tester.pumpAndSettle();

    expect(find.textContaining('#import'), findsNothing);
    expect(find.textContaining('#show:'), findsNothing);
  });

  // Journal feed windowing (scroll-triggered lazy loading) is covered in
  // test/journal/journal_feed_test.dart, which needs a real (Live) test binding to
  // exercise actual vault I/O — see the comment at the top of that file.

  testWidgets('source keeps focus while typing consecutive characters', (
    tester,
  ) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pumpAndSettle();
    await openEditorVault(tester);

    await openSource(tester);
    final editor = find.byType(TextField);
    await tester.tap(editor);
    await tester.pump();

    for (final value in const ['a', 'ab', 'abc']) {
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: value,
          selection: TextSelection.collapsed(offset: value.length),
        ),
      );
      await tester.pump();
      expect(tester.testTextInput.isVisible, isTrue);
      expect(tester.widget<TextField>(editor).focusNode!.hasFocus, isTrue);
    }

    expect(tester.widget<TextField>(editor).controller!.text, 'abc');
  });

  testWidgets('journal renders a trailing newline before the next character', (
    tester,
  ) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pumpAndSettle();
    await openEditorVault(tester);
    final editor = find.byKey(const Key('rich-journal-editor'));
    await tester.tap(editor);
    await tester.pump();
    final controller = tester.widget<TextField>(editor).controller!;

    controller.value = const TextEditingValue(
      text: 'строка\n',
      selection: TextSelection.collapsed(offset: 7),
    );
    await tester.pump();
    expect(controller.text, 'строка\n');

    controller.value = const TextEditingValue(
      text: 'строка\n\n',
      selection: TextSelection.collapsed(offset: 8),
    );
    await tester.pump();
    expect(controller.text, 'строка\n\n');

    controller.value = const TextEditingValue(
      text: 'строка\n\nм',
      selection: TextSelection.collapsed(offset: 9),
      composing: TextRange(start: 8, end: 9),
    );
    await tester.pump();
    expect(controller.text, 'строка\n\nм');
  });

  testWidgets('editor changes are autosaved', (tester) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pumpAndSettle();
    await openEditorVault(tester);

    await openSource(tester);

    await tester.enterText(find.byType(TextField), 'autosave text');
    await tester.pump();

    // Pending autosave shows as the dirty marker on the AppBar date title.
    expect(find.textContaining('•'), findsOneWidget);
  });

  testWidgets('typing during autosave keeps the newer editor text dirty', (
    tester,
  ) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pumpAndSettle();
    await openEditorVault(tester);

    await openSource(tester);

    await tester.enterText(find.byType(TextField), 'first draft');
    await tester.pump(const Duration(milliseconds: 700));
    await tester.enterText(find.byType(TextField), 'newer draft');
    await tester.pump();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, 'newer draft');
    // Dirty marker moved to the AppBar date title.
    expect(find.textContaining('•'), findsOneWidget);
  });

  testWidgets('failed save keeps the current note during navigation', (
    tester,
  ) async {
    final storage = MemoryVault();
    final vault = Vault.withStorage(storage);
    await storage.writeText('notes/a.typ', 'Note A');
    await storage.writeText('notes/b.typ', 'Note B');
    storage.failNotes = true;

    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pump();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final controller = home.workspace;
    await settleUntil(tester, () => controller.status != null);
    controller.vault = vault;
    controller.replaceNote('notes/a.typ', 'Note A');
    home.sourceController.text = 'unsaved edit A';
    controller.edit('unsaved edit A');
    home.mode = 'library';
    controller.notifyListeners();
    await tester.pump();

    final page = tester.widget<LibraryView>(find.byType(LibraryView));
    page.onOpenPath('notes/b.typ');
    await tester.pump();
    await settleUntil(tester, () => controller.status.contains('Save failed'));
    expect(controller.note, 'notes/a.typ');
    expect(controller.source, 'unsaved edit A');
    expect(controller.dirty, isTrue);
    expect(controller.status, contains('Save failed'));
    storage.failNotes = false;
    page.onOpenPath('notes/b.typ');
    await tester.pump();
    await settleUntil(tester, () => controller.note == 'notes/b.typ');
    expect(controller.note, 'notes/b.typ');
    expect(controller.source, 'Note B');
    expect(controller.dirty, isFalse);
  });

  testWidgets('latest note selection wins across a delayed vault read', (
    tester,
  ) async {
    final oldStorage = DelayedStorage();
    final newStorage = DelayedStorage();
    await oldStorage.writeText('notes/a.typ', 'Old note');
    await newStorage.writeText('notes/b.typ', 'New note');
    final oldVault = Vault.withStorage(oldStorage);
    final newVault = Vault.withStorage(newStorage);

    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final controller = home.workspace;
    controller.vault = oldVault;
    controller.replaceNote('notes/current.typ', 'Current note');
    home.mode = 'library';
    controller.notifyListeners();
    await tester.pump();

    final page = tester.widget<LibraryView>(find.byType(LibraryView));
    final releaseOldRead = Completer<void>();
    oldStorage.readGate = releaseOldRead.future;
    oldStorage.gatedPath = 'notes/a.typ';
    page.onOpenPath('notes/a.typ');
    await tester.pump();
    controller.vault = newVault;
    page.onOpenPath('notes/b.typ');
    await tester.pump();
    await settleUntil(tester, () => controller.note == 'notes/b.typ');
    expect(controller.note, 'notes/b.typ');
    expect(controller.source, 'New note');

    releaseOldRead.complete();
    await tester.pump();
    expect(controller.note, 'notes/b.typ');
    expect(controller.source, 'New note');
  });

  testWidgets('a delayed note read is ignored after disposal', (tester) async {
    final storage = DelayedStorage();
    await storage.writeText('notes/a.typ', 'Old note');
    final vault = Vault.withStorage(storage);
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final controller = home.workspace;
    controller.vault = vault;
    home.mode = 'library';
    controller.notifyListeners();
    await tester.pump();
    final release = Completer<void>();
    storage.readGate = release.future;
    storage.gatedPath = 'notes/a.typ';
    final page = tester.widget<LibraryView>(find.byType(LibraryView));
    page.onOpenPath('notes/a.typ');
    await tester.pump();
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    release.complete();
    await tester.pump();
    expect(find.byType(SizedBox), findsOneWidget);
  });

  testWidgets('a delayed Today path cannot overwrite a later note selection', (
    tester,
  ) async {
    final storage = DelayedStorage();
    await storage.writeText('notes/b.typ', 'New note');
    final vault = Vault.withStorage(storage);
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final controller = home.workspace;
    controller.vault = vault;
    controller.replaceNote('notes/current.typ', 'Current note');
    home.mode = 'library';
    controller.notifyListeners();
    await tester.pump();

    // Today now switches the shell at once, so the Library callback is
    // captured first: a stale in-flight open from that view must still lose.
    final page = tester.widget<LibraryView>(find.byType(LibraryView));
    final releaseTodayPath = Completer<void>();
    storage.existsGate = releaseTodayPath.future;
    storage.gateNextExists = true;
    await tester.tap(
      find.byWidgetPredicate(
        (widget) =>
            widget is NavigationDestination && widget.label == 'Journal',
      ),
    );
    await tester.pump();
    page.onOpenPath('notes/b.typ');
    await tester.pump();
    expect(controller.note, 'notes/b.typ');
    expect(controller.source, 'New note');

    releaseTodayPath.complete();
    await tester.pump();
    expect(controller.note, 'notes/b.typ');
    expect(controller.source, 'New note');
  });

  group('the open page follows a change from outside', () {
    const head = 'Head paragraph.\n\n';
    const tail = '\n\nTail paragraph.';
    for (final (name, before, after) in [
      ('table cell', '#table(columns: 1, [one])', '#table(columns: 1, [two])'),
      ('code block', '```\nx = 1\n```', '```\nx = 2\n```'),
      ('formula', r'$ a + b $', r'$ a + c $'),
      ('inline formula', r'Sum $x^2$ here', r'Sum $x^3$ here'),
      ('picture path', '#image("/assets/a.png")', '#image("/assets/b.png")'),
      (
        'picture width',
        '#image("/assets/a.png", width: 50%)',
        '#image("/assets/a.png", width: 80%)',
      ),
      (
        'picture caption',
        '#figure(image("/assets/a.png"), caption: [One])',
        '#figure(image("/assets/a.png"), caption: [Two])',
      ),
      ('whiteboard', '#link("board:one")[Plan]', '#link("board:two")[Plan]'),
      (
        'link',
        'See #link("https://example.org/a")[site] now',
        'See #link("https://example.org/b")[site] now',
      ),
      (
        'reference',
        'See #tylog.ref-note("alpha")[Name] now',
        'See #tylog.ref-note("beta")[Name] now',
      ),
      ('tag', 'Is #tylog.tag("a") now', 'Is #tylog.tag("b") now'),
      (
        'date',
        'On #tylog.date-ref("2026-01-02")[day] then',
        'On #tylog.date-ref("2026-01-03")[day] then',
      ),
      (
        'task',
        '#tylog.task(id: "t", text: "Buy")',
        '#tylog.task(id: "t", text: "Buy", due: "2026-01-02")',
      ),
      ('comment line', '// one', '// two'),
      ('raw call', '#lorem(3)', '#lorem(4)'),
      ('draft note', '#draft[one]', '#draft[two]'),
      (
        'divider',
        '#line(length: 100%, stroke: 1pt)',
        '#line(length: 100%, stroke: 2pt)',
      ),
      ('heading level', '= Title', '== Title'),
      ('list kind', '- item', '+ item'),
    ]) {
      testWidgets(name, (tester) async {
        final home = await _openPage(tester, '$head$before$tail');
        const caret = TextSelection.collapsed(offset: 4);
        home.richController.selection = caret;
        final wasVisible = home.richController.text as String;
        final outside = '$head$after$tail';

        home.workspace.source = outside;
        home.workspace.notifyListeners();
        await tester.pump();

        expect(home.richController.document.toSource(), outside);
        expect(home.sourceController.text, outside);
        if (home.richController.text == wasVisible) {
          expect(home.richController.selection, caret);
        }
        _typeAtEnd(home, ' Zq8');
        await tester.pump();
        expect(home.workspace.source, '$outside Zq8');
        await tester.pump(const Duration(seconds: 2));
      });
    }

    testWidgets('trailing empty lines alone leave the editor as it is', (
      tester,
    ) async {
      final home = await _openPage(tester, '- one\n- two');
      final shown = home.richController.document;
      home.workspace.source = '- one\n- two\n\n';
      home.workspace.notifyListeners();
      await tester.pump();
      expect(home.richController.document, same(shown));
    });

    testWidgets('the Source editor shows it', (tester) async {
      final home = await _openPage(
        tester,
        '$head#table(columns: 1, [one])$tail',
      );
      await openSource(tester);
      await tester.pumpAndSettle();
      final outside = '$head#table(columns: 1, [two])$tail';
      home.workspace.source = outside;
      home.workspace.notifyListeners();
      await tester.pumpAndSettle();
      expect(home.sourceController.text, outside);
      expect(find.textContaining('[two]'), findsWidgets);
      await tester.pump(const Duration(seconds: 2));
    });

    final blockField = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(EditableText),
    );
    Future<void> changeAndSave(
      WidgetTester tester,
      dynamic home,
      String outside,
    ) async {
      // The other program wrote the file; the app read it.
      final storage = home.workspace.vault.storage as VaultStorage;
      await storage.writeText(home.workspace.note as String, outside);
      home.workspace.source = outside;
      home.workspace.notifyListeners();
      await tester.pump();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(FilledButton),
        ),
      );
      await tester.pumpAndSettle();
    }

    for (final (name, table, outsideTable, merged) in [
      (
        'another cell changed',
        '#table(columns: 2, [one], [other])',
        '#table(columns: 2, [one], [changed])',
        '#table(columns: 2, [typed here], [changed])',
      ),
      (
        'a row added',
        '#table(columns: 2, [one], [other])',
        '#table(columns: 2, [one], [other], [new], [row])',
        '#table(columns: 2, [typed here], [other], [new], [row])',
      ),
    ]) {
      testWidgets('an open cell dialog with $name keeps both', (tester) async {
        final home = await _openPage(tester, '$head$table$tail');
        await _openCellDialog(tester, home);
        await tester.enterText(blockField, 'typed here');
        // A new paragraph above: the table is no longer the block it was.
        await changeAndSave(tester, home, 'New.\n\n$head$outsideTable$tail');
        expect(home.workspace.source, 'New.\n\n$head$merged$tail');
        expect(home.workspace.syncConflicts, isEmpty);
        await tester.pump(const Duration(seconds: 6));
      });
    }

    for (final (name, before, after, typed, saved, open) in [
      (
        'cell',
        '#table(columns: 1, [one])',
        '#table(columns: 1, [two])',
        'typed here',
        '#table(columns: 1, [typed here])',
        _openCellDialog,
      ),
      (
        'code',
        '```\nx = 1\n```',
        '```\nx = 2\n```',
        '```\nx = 3\n```',
        '```\nx = 3\n```',
        _openBlockDialog,
      ),
      (
        'formula',
        r'$ a + b $',
        r'$ a + c $',
        r'$ a + d $',
        r'$ a + d $',
        _openBlockDialog,
      ),
      (
        'draft note',
        '#draft[one]',
        '#draft[two]',
        'three',
        '#draft[three]',
        _openBlockDialog,
      ),
    ]) {
      testWidgets('an open $name dialog keeps a copy of the other text', (
        tester,
      ) async {
        final home = await _openPage(tester, '$head$before$tail');
        await open(tester, home);
        await tester.enterText(blockField, typed);
        final outside = '$head$after$tail';
        await changeAndSave(tester, home, outside);
        expect(home.workspace.source, '$head$saved$tail');
        final conflict = (home.workspace.syncConflicts as List).single;
        final storage = home.workspace.vault.storage as VaultStorage;
        expect(await storage.readText(conflict.remoteSnapshot), outside);
        expect(
          await storage.readText(conflict.localSnapshot),
          '$head$saved$tail',
        );
        expect(find.text('Sync conflict needs attention'), findsOneWidget);
        await tester.pump(const Duration(seconds: 6));
      });
    }

    for (final (name, before, after, typed, open, message) in [
      (
        'cell',
        '#table(columns: 1, [one])',
        'Table gone.',
        'typed here',
        _openCellDialog,
        'The table changed; your text is on the clipboard.',
      ),
      (
        'code',
        '```\nx = 1\n```',
        'Code gone.',
        '```\nx = 3\n```',
        _openBlockDialog,
        'The block changed; your text is on the clipboard.',
      ),
      (
        'draft note',
        '#draft[one]',
        'Note gone.',
        'three',
        _openBlockDialog,
        'The block changed; your text is on the clipboard.',
      ),
      (
        'one of two tables',
        '#table(columns: 1, [one])\n\n#table(columns: 1, [six])',
        '#table(columns: 1, [six])',
        'typed here',
        _openCellDialog,
        'The table changed; your text is on the clipboard.',
      ),
    ]) {
      testWidgets('an open $name dialog whose block is gone', (tester) async {
        final copied = <String>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              copied.add((call.arguments as Map)['text'] as String);
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );
        final home = await _openPage(tester, '$head$before$tail');
        if (name == 'one of two tables') {
          await tester.tap(find.byTooltip('Unlock to edit cells').first);
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('table-cell-0-0')).first);
          await tester.pumpAndSettle();
        } else {
          await open(tester, home);
        }
        await tester.enterText(blockField, typed);
        final outside = '$head$after$tail';
        await changeAndSave(tester, home, outside);
        expect(find.text(message), findsOneWidget);
        expect(copied, [typed]);
        expect(home.workspace.source, outside);
        expect(home.richController.document.toSource(), outside);
        await tester.pump(const Duration(seconds: 6));
      });
    }
  });
}

Future<dynamic> _openPage(WidgetTester tester, String source) async {
  await tester.pumpWidget(
    const MaterialApp(home: HomeScreen(startup: emptyStartup)),
  );
  await openEditorVault(tester);
  final dynamic home = tester.state(find.byType(HomeScreen));
  home.workspace.replaceNote('notes/test.typ', source);
  home.sourceController.text = source;
  home.richController.loadSource(source);
  home.mode = 'normal';
  home.primaryDestination = 0;
  home.workspace.notifyListeners();
  await tester.pumpAndSettle();
  return home;
}

void _typeAtEnd(dynamic home, String typed) {
  final next = '${home.richController.text}$typed';
  home.richController.value = TextEditingValue(
    text: next,
    selection: TextSelection.collapsed(offset: next.length),
  );
}

Future<void> _openCellDialog(WidgetTester tester, dynamic home) async {
  await tester.tap(find.byTooltip('Unlock to edit cells'));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('table-cell-0-0')));
  await tester.pumpAndSettle();
}

/// The dialog a tap on the page's special block or chip opens.
Future<void> _openBlockDialog(WidgetTester tester, dynamic home) async {
  final blocks = home.richController.document.blocks;
  String? id;
  for (final block in blocks) {
    if (block.isProtected) id ??= block.id as String;
    for (final part in block.parts) {
      if (part.isAtom) id ??= part.id as String;
    }
  }
  home.richController.onProtectedTap(id!);
  await tester.pumpAndSettle();
}
