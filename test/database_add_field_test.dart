import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/add_field_dialog.dart';
import 'package:anthorum/table/database_controller.dart';
import 'package:anthorum/table/database_screen.dart';
import 'package:anthorum/widgets/ds/field_type_icons.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum/widgets/constants.dart';

class _Source implements TableSource {
  @override
  Future<TableData> load() async => const TableData(
    title: 'People',
    columns: [TableColumn('Name', ColumnType.text)],
    rows: [],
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

typedef _OnAdd =
    Future<AddFieldStatus> Function({
      required String key,
      required String type,
      String? label,
      List<String> options,
      bool multiple,
      String? range,
    });

Future<void> _pumpDialog(WidgetTester tester, {_OnAdd? onAdd}) async {
  // Nine 48 dp type rows plus the fields need more than the default 600 px.
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showAddFieldDialog(
              context,
              kind: 'person',
              onAdd: onAdd ?? _added,
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

Future<AddFieldStatus> _added({
  required String key,
  required String type,
  String? label,
  List<String> options = const [],
  bool multiple = false,
  String? range,
}) async => AddFieldStatus.added;

void main() {
  test('any label gives a name the vault accepts', () {
    expect(fieldKey('Phone number'), 'phone_number');
    expect(fieldKey('Número'), 'numero');
    expect(fieldKey('Имя'), 'imya');
    expect(fieldKey('E-mail (work)'), 'e_mail_work');
    expect(fieldKey('2nd phone'), 'field_2nd_phone');
    expect(fieldKey('名前'), 'field_540d_524d');
    for (final label in ['Número', 'Имя', '2nd phone', '名前', '★']) {
      expect(fieldKey(label), matches(RegExp(r'^[a-z][a-z0-9_]*$')));
    }
  });

  testWidgets('a label with other letters is added under its own words', (
    tester,
  ) async {
    (String, String?)? added;
    await _pumpDialog(
      tester,
      onAdd:
          ({
            required String key,
            required String type,
            String? label,
            List<String> options = const [],
            bool multiple = false,
            String? range,
          }) async {
            added = (key, label);
            return AddFieldStatus.added;
          },
    );
    await tester.enterText(find.byType(TextField).first, 'Número');
    await tester.pump();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(added, ('numero', 'Número'));
  });

  testWidgets('the floating Name label has room above the field (T88)', (
    tester,
  ) async {
    await _pumpDialog(tester);
    final scroll = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(SingleChildScrollView),
    );
    final room =
        tester.getTopLeft(find.byType(TextField).first).dy -
        tester.getTopLeft(scroll).dy;
    expect(room, greaterThanOrEqualTo(kSpace8));
  });

  testWidgets('dialog lists field types and starts with Text selected', (
    tester,
  ) async {
    await _pumpDialog(tester);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('Add field'), findsOneWidget);
    final name = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == 'Name',
    );
    expect(name, findsOneWidget);
    expect(tester.widget<TextField>(name).decoration!.border, kFieldBorder);
    final types = <String, ColumnType>{
      'Text': ColumnType.text,
      'Number': ColumnType.number,
      'Date': ColumnType.date,
      'Checkbox': ColumnType.checkbox,
      'Select': ColumnType.select,
      'Multi-select': ColumnType.multiSelect,
      'Link to': ColumnType.entity,
      'URL': ColumnType.url,
      'Email': ColumnType.email,
    };
    for (final entry in types.entries) {
      expect(find.text(entry.key), findsOneWidget);
      expect(find.byIcon(fieldTypeIcon(entry.value)), findsOneWidget);
    }
    expect(find.text('Cancel'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Add'))
          .onPressed,
      isNull,
    );
    expect(find.byType(AlertDialog), findsOneWidget);
  });

  for (final testCase
      in <({String name, String type, String key, String? label})>[
        (name: 'Phone', type: 'string', key: 'phone', label: 'Phone'),
        (
          name: 'Last contact',
          type: 'date',
          key: 'last_contact',
          label: 'Last contact',
        ),
        (
          name: 'Newsletter',
          type: 'boolean',
          key: 'newsletter',
          label: 'Newsletter',
        ),
        (name: 'Age', type: 'number', key: 'age', label: 'Age'),
        (name: 'Site', type: 'url', key: 'site', label: 'Site'),
        (name: 'Mail', type: 'email', key: 'mail', label: 'Mail'),
      ]) {
    testWidgets('${testCase.name} maps to ${testCase.type}', (tester) async {
      final calls = <Map<String, Object?>>[];
      await _pumpDialog(
        tester,
        onAdd:
            ({
              required key,
              required type,
              label,
              options = const [],
              multiple = false,
              range,
            }) async {
              calls.add({
                'key': key,
                'type': type,
                'label': label,
                'options': options,
                'multiple': multiple,
                'range': range,
              });
              return AddFieldStatus.added;
            },
      );
      await tester.enterText(
        find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.labelText == 'Name',
        ),
        testCase.name,
      );
      if (testCase.type != 'string') {
        await tester.tap(
          find.text(switch (testCase.type) {
            'date' => 'Date',
            'boolean' => 'Checkbox',
            'number' => 'Number',
            'url' => 'URL',
            _ => 'Email',
          }),
        );
      }
      await tester.pump(); // enterText and tap do not rebuild
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      expect(calls, hasLength(1));
      expect(calls.single, containsPair('key', testCase.key));
      expect(calls.single, containsPair('type', testCase.type));
      expect(calls.single, containsPair('label', testCase.label));
    });
  }

  testWidgets('Select and Multi-select parse options and require one', (
    tester,
  ) async {
    for (final multiple in [false, true]) {
      final calls = <Map<String, Object?>>[];
      await _pumpDialog(
        tester,
        onAdd:
            ({
              required key,
              required type,
              label,
              options = const [],
              multiple = false,
              range,
            }) async {
              calls.add({
                'key': key,
                'type': type,
                'label': label,
                'options': options,
                'multiple': multiple,
                'range': range,
              });
              return AddFieldStatus.added;
            },
      );
      await tester.tap(find.text(multiple ? 'Multi-select' : 'Select'));
      await tester.pump();
      expect(find.text('Options (comma separated)'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Add'))
            .onPressed,
        isNull,
      );
      await tester.enterText(
        find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.labelText == 'Name',
        ),
        'Role',
      );
      final options = find.byWidgetPredicate(
        (w) =>
            w is TextField &&
            w.decoration?.labelText == 'Options (comma separated)',
      );
      await tester.enterText(options, 'Engineer, Designer');
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Add'))
            .onPressed,
        isNotNull,
      );
      await tester.pump(); // enterText and tap do not rebuild
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      expect(calls.single, containsPair('options', ['Engineer', 'Designer']));
      expect(calls.single, containsPair('multiple', multiple));
    }
  });

  testWidgets('Link to offers a kind and Several switch', (tester) async {
    final calls = <Map<String, Object?>>[];
    await _pumpDialog(
      tester,
      onAdd:
          ({
            required key,
            required type,
            label,
            options = const [],
            multiple = false,
            range,
          }) async {
            calls.add({
              'key': key,
              'type': type,
              'label': label,
              'options': options,
              'multiple': multiple,
              'range': range,
            });
            return AddFieldStatus.added;
          },
    );
    await tester.tap(find.text('Link to'));
    await tester.pump();
    expect(find.text('Kind of note'), findsOneWidget);
    expect(find.text('Several'), findsOneWidget);
    await tester.enterText(
      find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == 'Name',
      ),
      'Organization',
    );
    final kind = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == 'Kind of note',
    );
    await tester.enterText(kind, 'organization');
    await tester.tap(find.text('Several'));
    await tester.pump(); // enterText and tap do not rebuild
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(calls.single, containsPair('type', 'entity'));
    expect(calls.single, containsPair('range', 'organization'));
    expect(calls.single, containsPair('multiple', true));
  });

  for (final status in AddFieldStatus.values) {
    testWidgets('handles add status $status', (tester) async {
      await _pumpDialog(
        tester,
        onAdd:
            ({
              required key,
              required type,
              label,
              options = const [],
              multiple = false,
              range,
            }) async => status,
      );
      await tester.enterText(
        find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.labelText == 'Name',
        ),
        status == AddFieldStatus.invalidKey ? '1x' : 'Phone',
      );
      await tester.pump(); // enterText and tap do not rebuild
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      if (status == AddFieldStatus.added || status == AddFieldStatus.failed) {
        expect(find.byType(AlertDialog), findsNothing);
        expect(
          find.text(
            status == AddFieldStatus.added
                ? 'Added field Phone'
                : 'Could not save the field.',
          ),
          findsOneWidget,
        );
      } else {
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(
          find.text(switch (status) {
            AddFieldStatus.exists => 'This field already exists',
            AddFieldStatus.conflict =>
              'A field named phone exists with another type',
            AddFieldStatus.invalidKey =>
              'This name is kept for passwords and keys. Choose another one.',
            _ => '',
          }),
          findsOneWidget,
        );
      }
    });
  }

  testWidgets('database more menu exposes Add field', (tester) async {
    final controller = DatabaseController(_Source());
    await controller.load();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DatabaseScreen(
            controller: controller,
            title: 'People',
            kind: 'person',
            icon: Icons.people,
            onAddField: _added,
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('database-more')));
    await tester.pumpAndSettle();
    expect(find.text('Add field…'), findsOneWidget);
  });
}
