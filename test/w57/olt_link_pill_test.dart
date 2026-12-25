import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/table_grid.dart';
import 'package:anthorum/widgets/ds/ds.dart';
import 'package:anthorum_core/table.dart';

const _labColumn = TableColumn(
  'lab',
  ColumnType.entity,
  label: 'Lab',
  multiple: true,
);

Widget _app(Widget body) => MaterialApp(
  theme: anthorumTheme(Brightness.light),
  home: Scaffold(body: body),
);

Finder _pill(String label) => find.ancestor(
  of: find.text(label),
  matching: find.byType(PropertyPill),
);

void _expectLabIcon(WidgetTester tester, Finder pill) {
  final icon = find.descendant(of: pill, matching: find.byIcon(AppIcons.lab));
  expect(icon, findsOneWidget);
  expect(tester.widget<Icon>(icon).size, kIconSmall);
  final label = find.descendant(of: pill, matching: find.text('Main lab'));
  expect(
    tester.getTopLeft(icon).dx,
    lessThan(tester.getTopLeft(label).dx),
  );
  final textColor = tester.widget<Text>(label).style!.color;
  expect(tester.widget<Icon>(icon).color, textColor);
}

void main() {
  testWidgets('PropertyPill leading icon precedes its label in label color', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(const PropertyPill('Main lab', leading: AppIcons.lab)),
    );

    final pill = _pill('Main lab');
    _expectLabIcon(tester, pill);

    await tester.pumpWidget(_app(const PropertyPill('Ana')));
    expect(find.byType(Icon), findsNothing);
  });

  testWidgets('entity PropertyField decorates only OpenLabTwin links', (
    tester,
  ) async {
    Future<void> pumpField({required bool readOnly}) async {
      await tester.pumpWidget(
        _app(
          PropertyField(
            column: _labColumn,
            value: '[[olt-place-7|Main lab]], [[n1|Ana]]',
            readOnly: readOnly,
            onChanged: readOnly ? null : (_) {},
            onPickLink: readOnly ? null : () async => null,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    for (final readOnly in [false, true]) {
      await pumpField(readOnly: readOnly);
      _expectLabIcon(tester, _pill('Main lab'));
      expect(
        find.descendant(
          of: _pill('Ana'),
          matching: find.byIcon(AppIcons.lab),
        ),
        findsNothing,
      );
    }
  });

  testWidgets('TableGrid decorates OpenLabTwin links but not vault links', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final data = TableData(
      title: 'Labs',
      columns: const [_labColumn],
      rows: const [
        ['[[olt-place-7|Main lab]]'],
        ['[[n1|Ana]]'],
      ],
    );
    await tester.pumpWidget(_app(TableGrid(data: data, order: const [0])));
    await tester.pumpAndSettle();

    _expectLabIcon(tester, _pill('Main lab'));
    expect(
      find.descendant(
        of: _pill('Ana'),
        matching: find.byIcon(AppIcons.lab),
      ),
      findsNothing,
    );
  });

  testWidgets('olt without a hyphen is not an OpenLabTwin target', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const PropertyField(
          column: _labColumn,
          value: '[[olt|X]]',
          readOnly: true,
        ),
      ),
    );
    expect(find.text('X'), findsOneWidget);
    expect(find.byIcon(AppIcons.lab), findsNothing);
  });
}
