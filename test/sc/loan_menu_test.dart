import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/short_command_registry.dart';
import 'package:anthorum/widgets/settings/commands_page.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show ShortCommand, builtInShortCommands;

// SC.2 (ADR 0005): /loan is in the slash menu and writes `/loan ` for the
// typed loan line.
void main() {
  testWidgets('/lo offers /loan and picking it writes the command', (
    tester,
  ) async {
    final c = AnthorumEditingController(
      source: '',
      onSourceChanged: (_) {},
      onError: (e) => fail('$e'),
      onProtectedTap: (_) {},
      nextTaskId: (_) async => 'new',
    );
    addTearDown(c.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumRichEditor(controller: c, onInsert: () async {}),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('rich-journal-editor')));
    await tester.pump();
    const typed = 'student Petya /lo';
    c.value = const TextEditingValue(
      text: typed,
      selection: TextSelection.collapsed(offset: typed.length),
    );
    await tester.pump();
    expect(find.byKey(const Key('autocomplete-task-loan')), findsOneWidget);
    expect(find.text('Lend equipment: who, then the items'), findsOneWidget);
    await tester.tap(find.byKey(const Key('autocomplete-task-loan')));
    await tester.pump();
    expect(c.text, 'student Petya /loan ');
    expect(c.selection.extentOffset, c.text.length);
    expect(find.byKey(const Key('autocomplete-popup')), findsNothing);
    expect(c.document.toSource(), contains('student Petya /loan'));
  });

  testWidgets('an installed pack command writes its text; /pt writes #pt', (
    tester,
  ) async {
    final saved = shortCommandRegistry.value;
    addTearDown(() => shortCommandRegistry.value = saved);
    shortCommandRegistry.value = [
      ...builtInShortCommands,
      const ShortCommand(
        name: 'element',
        help: 'Link a chemical element',
        writes: '#element ',
        extension: 'chem',
        extensionName: 'Chemistry',
      ),
    ];
    final c = AnthorumEditingController(
      source: '',
      onSourceChanged: (_) {},
      onError: (e) => fail('$e'),
      onProtectedTap: (_) {},
      nextTaskId: (_) async => 'new',
    );
    addTearDown(c.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumRichEditor(controller: c, onInsert: () async {}),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('rich-journal-editor')));
    await tester.pump();
    Future<void> pick(String typed, String command) async {
      c.value = TextEditingValue(
        text: typed,
        selection: TextSelection.collapsed(offset: typed.length),
      );
      await tester.pump();
      await tester.tap(find.byKey(Key('autocomplete-task-$command')));
      await tester.pump();
    }

    await pick('Iron /el', 'element');
    expect(c.text, 'Iron #element ');
    await pick('Хочу кофе /pt-a', 'pt-audio');
    expect(c.text, 'Хочу кофе #pt-audio');
    expect(find.text('/pt-ask'), findsNothing);
  });

  testWidgets('Short commands page lists commands per extension', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: CommandsPage()));
    expect(find.text('OpenLabTwin'), findsOneWidget);
    expect(find.text('Meu português'), findsOneWidget);
    expect(find.text('/loan'), findsOneWidget);
    expect(find.text('/pt-ask-audio'), findsOneWidget);
  });

  testWidgets('/done on an issue line writes @done, not a task', (
    tester,
  ) async {
    final c = AnthorumEditingController(
      source: '',
      onSourceChanged: (_) {},
      onError: (e) => fail('$e'),
      onProtectedTap: (_) {},
      nextTaskId: (_) async => 'new',
    );
    addTearDown(c.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumRichEditor(controller: c, onInsert: () async {}),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('rich-journal-editor')));
    await tester.pump();
    const typed = 'Anthorum @fixit crash on save /do';
    c.value = const TextEditingValue(
      text: typed,
      selection: TextSelection.collapsed(offset: typed.length),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('autocomplete-task-done')));
    await tester.pump();
    expect(c.text, 'Anthorum @fixit crash on save @done');
    expect(c.document.toSource(), isNot(contains('tylog.task')));
    const plain = 'Call the bank /do';
    c.value = const TextEditingValue(
      text: plain,
      selection: TextSelection.collapsed(offset: plain.length),
    );
    await tester.pump();
    expect(find.byKey(const Key('autocomplete-task-done')), findsNothing);
  });
}
