import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart' show AddFieldStatus;
import 'package:anthorum_core/table.dart';
import 'package:anthorum_ui/atlas.dart';
import 'package:anthorum_ui/ds/record_properties.dart';
import 'package:anthorum_ui/table/add_field_dialog.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/widgets/atlas_bar.dart';
import 'package:anthorum/widgets/audio_inline_card.dart';
import 'package:anthorum/widgets/task_row.dart';
import 'package:anthorum/widgets/virtual_plain_editor.dart';
import 'package:anthorum/widgets/text_note_widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/unnamed.dart';

/// Every button and field has a name for a screen reader, also a field with
/// text in it.
void main() {
  Future<void> show(WidgetTester tester, Widget body) =>
      tester.pumpWidget(MaterialApp(home: Scaffold(body: body)));

  testWidgets('the text field of a page', (tester) async {
    final semantics = tester.ensureSemantics();
    final controller = AnthorumEditingController(
      source: 'Watered the tomatoes',
      onSourceChanged: (_) {},
      onError: (_) {},
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    await show(
      tester,
      AnthorumRichEditor(controller: controller, onInsert: () async {}),
    );
    expect(find.bySemanticsLabel(RegExp('^Page text')), findsOneWidget);
    expect(unnamed(tester), isEmpty);

    await show(
      tester,
      VirtualPlainEditor(source: 'one\n\ntwo', onChanged: (_) {}),
    );
    expect(find.bySemanticsLabel(RegExp('^Page text')), findsWidgets);
    expect(unnamed(tester), isEmpty);
    semantics.dispose();
  });

  testWidgets('the search of the map with a word in it', (tester) async {
    final semantics = tester.ensureSemantics();
    await show(
      tester,
      AtlasBar(
        atlas: const AtlasState(),
        onChanged: (_) {},
        kinds: const {},
        origins: const {},
      ),
    );
    await tester.tap(find.byTooltip('Search the map'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Search the map'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('atlas-search')), 'stairs');
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Search the map'), findsOneWidget);
    expect(unnamed(tester), isEmpty);
    semantics.dispose();
  });

  testWidgets('a task row, its tick and its options', (tester) async {
    final semantics = tester.ensureSemantics();
    for (final due in [null, '2026-12-20']) {
      await show(
        tester,
        ListView(
          children: [
            TaskRow(
              task: TaskRef(
                id: 't',
                notePath: 'notes/a.typ',
                text: 'Paint the fence',
                due: due,
              ),
              subtitle: 'Greenhouse',
              onOpenPath: (_) {},
              onSetStatus: (_, _) async {},
              onSetField: (_, _, _) async {},
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.bySemanticsLabel('Paint the fence\nGreenhouse'),
        findsOneWidget,
      );
      expect(unnamed(tester), isEmpty);
    }
    semantics.dispose();
  });

  testWidgets('code and the empty room below a page', (tester) async {
    final semantics = tester.ensureSemantics();
    final controller = AnthorumEditingController(
      source: 'Before\n\n```dart\nfinal a = 1;\n```\n\n#line(length: 100%)\n',
      onSourceChanged: (_) {},
      onError: (_) {},
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    await show(
      tester,
      AnthorumRichEditor(controller: controller, onInsert: () async {}),
    );
    await tester.pumpAndSettle();
    expect(unnamed(tester), isEmpty);

    // A long page is drawn in pieces, with room to tap below the last one.
    final long = AnthorumEditingController(
      source: 'A line of the page\n\n' * 400,
      onSourceChanged: (_) {},
      onError: (_) {},
      onProtectedTap: (_) {},
    );
    addTearDown(long.dispose);
    await show(
      tester,
      AnthorumRichEditor(controller: long, onInsert: () async {}),
    );
    await tester.pumpAndSettle();
    expect(unnamed(tester), isEmpty);
    semantics.dispose();
  });

  testWidgets('a line of a recording with its translation', (tester) async {
    final semantics = tester.ensureSemantics();
    await show(
      tester,
      ListView(
        children: [
          AudioTranscriptRow(
            segment: (ms: 1000, text: 'Good morning'),
            translation: 'Bom dia',
            onTap: () {},
          ),
        ],
      ),
    );
    expect(unnamed(tester), isEmpty);
    expect(find.bySemanticsLabel(RegExp('Bom dia')), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('the open list of kinds in Add field', (tester) async {
    final semantics = tester.ensureSemantics();
    tester.view.physicalSize = const Size(360, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await show(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showAddFieldDialog(
            context,
            kinds: const {'person', 'project'},
            onAdd:
                ({
                  required key,
                  required type,
                  label,
                  options = const [],
                  multiple = false,
                  range,
                }) async => AddFieldStatus.added,
          ),
          child: const Text('Open'),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Link to'));
    await tester.pumpAndSettle();
    expect(unnamed(tester), isEmpty);
    await tester.tap(find.byType(DropdownMenu<String>));
    await tester.pumpAndSettle();
    expect(find.text('project'), findsWidgets);
    expect(unnamed(tester), isEmpty);
    semantics.dispose();
  });

  testWidgets('a tick among the properties and a recording', (tester) async {
    final semantics = tester.ensureSemantics();
    await show(
      tester,
      RecordProperties(
        columns: const [TableColumn('Returned', ColumnType.checkbox)],
        values: const ['yes'],
        includeFirst: true,
        onChanged: (_, _) {},
      ),
    );
    expect(find.byType(Checkbox), findsOneWidget);
    expect(unnamed(tester), isEmpty);
    await show(
      tester,
      AudioInlineCard(
        label: 'lesson.mp3',
        peaks: const [0, 128, 255],
        readBytes: () async => Uint8List(0),
        extension: 'mp3',
        onExpand: (_) async {},
      ),
    );
    await tester.pump();
    expect(unnamed(tester), isEmpty);
    semantics.dispose();
  });

  // A hint goes away with the first letter, so it is no name by itself.
  test('every text field in the code has a name that stays', () {
    final field = RegExp(r'\b(TextField|TextFormField)\($', multiLine: true);
    final named = RegExp(r'(HintName\(|Semantics\()[^;]*\bchild: $');
    final nameless = <String>[];
    final folders = [
      Directory('lib'),
      for (final package in Directory('packages').listSync())
        if (Directory('${package.path}/lib') case final lib
            when lib.existsSync())
          lib,
    ];
    for (final file
        in folders
            .expand((folder) => folder.listSync(recursive: true))
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart'))) {
      final source = file.readAsStringSync().replaceAll('\r\n', '\n');
      for (final match in field.allMatches(source)) {
        final indent = RegExp(r'^ *').stringMatch(
          source.substring(source.lastIndexOf('\n', match.start) + 1),
        )!;
        final end = source.indexOf(RegExp('\n$indent[)]'), match.end);
        final before = source.substring(max(0, match.start - 200), match.start);
        if (!source.substring(match.end, end).contains('labelText:') &&
            !named.hasMatch(before)) {
          final line = '\n'.allMatches(source.substring(0, match.start)).length;
          nameless.add('${file.path}:${line + 1}');
        }
      }
    }
    expect(nameless, isEmpty, reason: 'labelText, HintName or Semantics');
  });
}
