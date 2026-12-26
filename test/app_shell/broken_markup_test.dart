// ignore_for_file: depend_on_referenced_packages

import 'package:material_ui/material_ui.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/main.dart';
import 'package:anthorum/vault.dart';
import '../support/memory_vault.dart';
import '../support/notifications.dart';
import 'support/home.dart';

void main() {
  FlutterLocalNotificationsPlatform.instance = NoNotifications();

  testWidgets('unclosed formatting offers Source and resumes after repair', (
    tester,
  ) async {
    const source = '= Day\n\n#emph[unfinished';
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
    await tester.pump();
    final text = home.richController.text as String;
    home.richController.value = TextEditingValue(
      text: '$text!',
      selection: TextSelection.collapsed(offset: text.length + 1),
    );
    await tester.pump();
    expect(find.text('This page has broken markup on line 3.'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Open Source'));
    await tester.pumpAndSettle();
    expect(home.mode, 'source');
    expect(home.sourceController.text, source);
    home.sourceController.text = '$source]';
    await setViewMode(tester, 'Edit');
    final repairedText = home.richController.text as String;
    home.richController.value = TextEditingValue(
      text: '$repairedText!',
      selection: TextSelection.collapsed(offset: repairedText.length + 1),
    );
    expect(home.sourceController.text, contains('!'));
  });

  testWidgets('unclosed table offers Source and editing resumes after repair', (
    tester,
  ) async {
    const source = '= Day\n\n#table(\n  columns: 2,\n  [one], [two]';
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
    await tester.pump();
    final text = home.richController.text as String;
    home.richController.value = TextEditingValue(
      text: '$text!',
      selection: TextSelection.collapsed(offset: text.length + 1),
    );
    await tester.pump();
    expect(find.text('This page has broken markup on line 3.'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Open Source'));
    await tester.pumpAndSettle();
    expect(home.mode, 'source');
    expect(home.sourceController.text, source);
    home.sourceController.text = '$source\n)';
    await setViewMode(tester, 'Edit');
    final repairedText = home.richController.text as String;
    home.richController.value = TextEditingValue(
      text: '$repairedText!',
      selection: TextSelection.collapsed(offset: repairedText.length + 1),
    );
    expect(home.sourceController.text, contains('!'));
  });

  testWidgets(
    'task string corruption offers Source and editing resumes after repair',
    (tester) async {
      const source =
          '= Day\n\n#tylog.task(\n  id: "1",\n'
          '  text: "Ask #tylog.ref-note("angela")[Angela] tomorrow",\n'
          '  status: "todo",\n)\n\nOther text';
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
      await tester.pump();
      final text = home.richController.text as String;
      home.richController.value = TextEditingValue(
        text: '$text!',
        selection: TextSelection.collapsed(offset: text.length + 1),
      );
      await tester.pump();
      expect(
        find.text('This page has broken markup on line 5.'),
        findsOneWidget,
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Open Source'));
      await tester.pumpAndSettle();
      expect(home.mode, 'source');
      expect(home.sourceController.text, source);
      final repaired = source.replaceFirst(
        '#tylog.ref-note("angela")[Angela]',
        'Angela',
      );
      home.sourceController.text = repaired;
      await setViewMode(tester, 'Edit');
      final repairedText = home.richController.text as String;
      home.richController.value = TextEditingValue(
        text: '$repairedText!',
        selection: TextSelection.collapsed(offset: repairedText.length + 1),
      );
      expect(home.sourceController.text, contains('Other text!'));
    },
  );

  testWidgets('unclosed task offers Source and editing resumes after repair', (
    tester,
  ) async {
    const source = '= Day\n\n#tylog.task(\n  id: "1",\n  text: "Call"';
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
    await tester.pump();
    final text = home.richController.text as String;
    home.richController.value = TextEditingValue(
      text: '$text!',
      selection: TextSelection.collapsed(offset: text.length + 1),
    );
    await tester.pump();
    expect(find.text('This page has broken markup on line 3.'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Open Source'));
    await tester.pumpAndSettle();
    expect(home.mode, 'source');
    expect(home.sourceController.text, source);
    home.sourceController.text = '$source\n)';
    await setViewMode(tester, 'Edit');
    final repairedText = home.richController.text as String;
    home.richController.value = TextEditingValue(
      text: '$repairedText!',
      selection: TextSelection.collapsed(offset: repairedText.length + 1),
    );
    expect(home.sourceController.text, contains('!'));
  });

  testWidgets('broken markup stays visible with an Open Source action', (
    tester,
  ) async {
    final storage = MemoryVault();
    await tester.runAsync(() => Vault.withStorage(storage).ensureCreated());
    await storage.writeText('notes/a.typ', 'A');
    await storage.writeText('notes/broken.typ', '#emph[unfinished');
    final (_, home) = await mountTaskTimers(tester, existing: storage);
    home.mode = 'normal';
    home.primaryDestination = 0;
    home.workspace.replaceNote('notes/broken.typ', '#emph[unfinished');
    home.sourceController.text = '#emph[unfinished';
    home.richController.loadSource('#emph[unfinished');
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('markup-error')), findsOneWidget);
    expect(find.text('This page has broken markup on line 1.'), findsOneWidget);
    await tester.tap(find.text('Open Source'));
    await tester.pumpAndSettle();
    expect(home.mode, 'source');
    await tester.pumpWidget(const SizedBox());
  });
}
