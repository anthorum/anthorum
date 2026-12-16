import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/add_field_dialog.dart';
import 'package:anthorum/table/database_controller.dart';
import 'package:anthorum/table/database_screen.dart';
import 'package:anthorum/table/record_peek.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/anthorum_core.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

class _Source implements TableSource {
  @override
  Future<TableData> load() async => TableData(
    title: 'People',
    columns: [
      TableColumn('title', ColumnType.text, label: 'Name', readOnly: true),
      TableColumn('nickname', ColumnType.text, label: 'Nickname'),
      TableColumn('email', ColumnType.email, label: 'Email'),
      TableColumn(
        'role',
        ColumnType.select,
        label: 'Role',
        options: ['Engineer', 'Designer', 'Advisor'],
      ),
      TableColumn('organization', ColumnType.entity, label: 'Organization'),
      TableColumn('phone', ColumnType.text, label: 'Phone'),
      TableColumn('last_contact', ColumnType.date, label: 'Last contact'),
      TableColumn('newsletter', ColumnType.checkbox, label: 'Newsletter'),
      TableColumn('part_of', ColumnType.text, label: 'Part of'),
    ],
    rows: [
      [
        'Mara Voss',
        'Mara',
        'mara.voss@example.org',
        'Engineer',
        '[[o1|Northwind Labs]]',
        '',
        '2026-03-12',
        'true',
        'Platform team',
      ],
      [
        'Dr. Alexandra Wojciechowska-Lindqvist',
        '',
        'a.wojciechowska-lindqvist@example.net',
        'Editor in chief',
        '[[o2|Harbor Press]]',
        '',
        '',
        '',
        '',
      ],
      ['Teo Brandt', '', '', 'Designer', '', '', '', '', 'Platform team'],
      [
        'Ines Okafor',
        '',
        'ines@example.org',
        '',
        '[[o1|Northwind Labs]]',
        '',
        '',
        '',
        '',
      ],
      for (var i = 4; i < 89; i++)
        ['Person $i', '', '', '', '', '', '', '', ''],
    ],
    rowPaths: [
      'notes/mara.typ',
      'notes/alexandra.typ',
      'notes/teo.typ',
      'notes/ines.typ',
      for (var i = 4; i < 89; i++) 'notes/person_$i.typ',
    ],
    rowModified: [
      DateTime(2026, 3, 29).millisecondsSinceEpoch,
      for (var i = 1; i < 89; i++) null,
    ],
    fixedColumns: true,
  );
  @override
  Future<SaveResult> save(TableChanges changes) async => SaveResult.saved;
  @override
  Future<String?> saveCopy(TableChanges changes) async => null;
  @override
  TableSettings get settings => const TableSettings();
  @override
  Future<void> saveSettings(TableSettings settings) async {}
}

void main() {
  final frames =
      (jsonDecode(File('design/screens.json').readAsStringSync())
              as Map)['frames']
          as Map;
  for (final frame in [
    'db_peek_sheet',
    'db_peek_edit',
    'db_add_field',
    'db_saved_undo',
  ]) {
    for (final brightness in Brightness.values) {
      testWidgets('$frame ${brightness.name}', (tester) async {
        final spec =
            (jsonDecode(
                      File(
                        'design/figcraft/specs/${frame}_${brightness.name}.json',
                      ).readAsStringSync(),
                    )
                    as Map)
                .cast<String, Object?>();
        tester.view.physicalSize = spec['size'] == 'desktop'
            ? const Size(1280, 800)
            : const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final controller = DatabaseController(
          _Source(),
          clock: () => DateTime(2026, 3, 30),
        );
        await controller.load();
        addTearDown(controller.dispose);
        late BuildContext context;
        await tester.pumpWidget(
          MaterialApp(
            theme: anthorumTheme(brightness),
            home: Scaffold(
              body: SafeArea(
                child: Builder(
                  builder: (c) {
                    context = c;
                    return DatabaseScreen(
                      controller: controller,
                      title: 'People',
                      icon: Icons.people,
                      initialLayout: ViewLayout.cards,
                      onNew: () {},
                      onOpenPath: (_) {},
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (frame == 'db_add_field') {
          showAddFieldDialog(
            context,
            kind: 'person',
            onAdd:
                ({
                  required key,
                  required type,
                  label,
                  options = const [],
                  multiple = false,
                  range,
                }) async => AddFieldStatus.added,
          );
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byWidgetPredicate(
              (w) => w is TextField && w.decoration?.labelText == 'Name',
            ),
            'Phone',
          );
          await tester.tap(find.text('Select'));
          await tester.pumpAndSettle();
        } else if (frame == 'db_saved_undo') {
          await commitRowWithSnack(context, controller, 0, [
            'Mara Voss',
            'Mara',
            'mara.voss@example.org',
            'Designer',
            '[[o1|Northwind Labs]]',
            '',
            '2026-03-12',
            'true',
            'Platform team',
          ], count: 1);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
        } else {
          showRecordPeek(
            context,
            controller: controller,
            row: 0,
            onOpenPath: (_) {},
          );
          await tester.pumpAndSettle();
          if (frame == 'db_peek_edit') {
            await tester.tap(find.text('mara.voss@example.org').last);
            await tester.pumpAndSettle();
            await tester.tap(find.text('Engineer').last);
            await tester.pumpAndSettle();
          }
        }
        final drift =
            ((frames[frame] as Map)['knownDrift'] as List? ?? const [])
                .cast<String>()
                .toSet();
        final result = compareScreen(
          tester,
          frameDigest(spec),
          brightness: brightness,
          knownDrift: drift,
          // The dialog draws Cancel left of the action; the digest lists the action first.
          unordered: frame == 'db_add_field' ? {'Cancel'} : const {},
        );
        expect(result.ok, isTrue, reason: result.toString());
      });
    }
  }
}
