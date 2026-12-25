import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum/widgets/ds/ds.dart';

const _orgs = TableColumn(
  'organization',
  ColumnType.entity,
  label: 'Organization',
  multiple: true,
);
const _boss = TableColumn('boss', ColumnType.entity, label: 'Boss');
const _multi = TableColumn('tags', ColumnType.multiSelect, label: 'Tags');
const _value = '[[o1|Acme]], [[o2|Beta, Inc.]]';

Widget _app(Widget body) => MaterialApp(
  theme: anthorumTheme(Brightness.light),
  home: Scaffold(body: body),
);

Future<void> _pump(
  WidgetTester tester, {
  required TableColumn column,
  required String value,
  ValueChanged<String>? onChanged,
  Future<({String id, String title})?> Function()? onPickLink,
  Set<String> fixedLinks = const {},
  bool readOnly = false,
  String? lockedReason,
}) async {
  await tester.pumpWidget(
    _app(
      PropertyField(
        column: column,
        value: value,
        onChanged: onChanged,
        onPickLink: onPickLink,
        fixedLinks: fixedLinks,
        readOnly: readOnly,
        lockedReason: lockedReason,
      ),
    ),
  );
}

void _expectTapSize(WidgetTester tester, Finder finder) {
  expect(tester.getSize(finder).width, greaterThanOrEqualTo(48));
  expect(tester.getSize(finder).height, greaterThanOrEqualTo(48));
}

void main() {
  testWidgets('multiple links show removable pills and add control', (
    tester,
  ) async {
    await _pump(
      tester,
      column: _orgs,
      value: _value,
      onChanged: (_) {},
      onPickLink: () async => null,
    );

    expect(find.text('Acme'), findsOneWidget);
    expect(find.text('Beta, Inc.'), findsOneWidget);
    expect(find.byKey(const Key('link-remove-o1')), findsOneWidget);
    expect(find.byKey(const Key('link-remove-o2')), findsOneWidget);
    expect(find.byKey(const Key('link-add-organization')), findsOneWidget);
  });

  testWidgets('removing a link emits the remaining serialized link', (
    tester,
  ) async {
    final changes = <String>[];
    await _pump(
      tester,
      column: _orgs,
      value: _value,
      onChanged: changes.add,
      onPickLink: () async => null,
    );

    await tester.tap(find.byKey(const Key('link-remove-o1')));
    expect(changes, ['[[o2|Beta, Inc.]]']);
  });

  testWidgets('adding a link appends it, while cancelling changes nothing', (
    tester,
  ) async {
    final changes = <String>[];
    var picks = 0;
    await _pump(
      tester,
      column: _orgs,
      value: _value,
      onChanged: changes.add,
      onPickLink: () async {
        picks++;
        return (id: 'o3', title: 'Core');
      },
    );

    await tester.tap(find.byKey(const Key('link-add-organization')));
    expect(picks, 1);
    expect(changes, ['[[o1|Acme]], [[o2|Beta, Inc.]], [[o3|Core]]']);

    changes.clear();
    await _pump(
      tester,
      column: _orgs,
      value: _value,
      onChanged: changes.add,
      onPickLink: () async {
        picks++;
        return null;
      },
    );
    await tester.tap(find.byKey(const Key('link-add-organization')));
    expect(picks, 2);
    expect(changes, isEmpty);
  });

  testWidgets('single link is replaced by the picked link', (tester) async {
    final changes = <String>[];
    await _pump(
      tester,
      column: _boss,
      value: '[[p1|Ana]]',
      onChanged: changes.add,
      onPickLink: () async => (id: 'p2', title: 'Bo'),
    );

    expect(find.text('Ana'), findsOneWidget);
    expect(find.byKey(const Key('link-remove-p1')), findsOneWidget);
    expect(find.byKey(const Key('link-add-boss')), findsOneWidget);
    await tester.tap(find.byKey(const Key('link-add-boss')));
    expect(changes, ['[[p2|Bo]]']);
  });

  testWidgets('empty editable link uses the muted add placeholder', (
    tester,
  ) async {
    await _pump(
      tester,
      column: _orgs,
      value: '',
      onChanged: (_) {},
      onPickLink: () async => null,
    );
    final linkAdd = find.byKey(const Key('link-add-organization'));
    expect(linkAdd, findsOneWidget);
    final linkText = tester.widget<Text>(
      find.descendant(of: linkAdd, matching: find.text('+ add')),
    );

    await _pump(
      tester,
      column: TableColumn('name', ColumnType.text),
      value: '',
    );
    final textAdd = find.text('+ add');
    expect(textAdd, findsOneWidget);
    final emptyText = tester.widget<Text>(textAdd);
    expect(linkText.style?.color, emptyText.style?.color);
  });

  testWidgets('fixed links cannot be removed', (tester) async {
    await _pump(
      tester,
      column: _orgs,
      value: _value,
      onChanged: (_) {},
      onPickLink: () async => null,
      fixedLinks: const {'o1'},
    );
    expect(find.byKey(const Key('link-remove-o1')), findsNothing);
    expect(find.byKey(const Key('link-remove-o2')), findsOneWidget);
  });

  testWidgets('read-only, locked, or unconfigured links have no controls', (
    tester,
  ) async {
    for (final options in <({bool readOnly, String? locked, bool picker})>[
      (readOnly: true, locked: null, picker: true),
      (readOnly: false, locked: 'Managed', picker: true),
      (readOnly: false, locked: null, picker: false),
    ]) {
      await _pump(
        tester,
        column: _orgs,
        value: _value,
        onChanged: (_) {},
        onPickLink: options.picker ? () async => null : null,
        readOnly: options.readOnly,
        lockedReason: options.locked,
      );
      expect(find.text('Acme'), findsOneWidget);
      expect(find.byKey(const Key('link-remove-o1')), findsNothing);
      expect(find.byKey(const Key('link-add-organization')), findsNothing);
    }

    await _pump(tester, column: _orgs, value: '');
    expect(find.text('+ add'), findsNothing);
  });

  testWidgets('link controls meet the minimum tap target', (tester) async {
    await _pump(
      tester,
      column: _orgs,
      value: _value,
      onChanged: (_) {},
      onPickLink: () async => null,
    );
    _expectTapSize(tester, find.byKey(const Key('link-remove-o1')));
    _expectTapSize(tester, find.byKey(const Key('link-remove-o2')));
    _expectTapSize(tester, find.byKey(const Key('link-add-organization')));
  });

  testWidgets('multi-select pills remain non-removable', (tester) async {
    await _pump(tester, column: _multi, value: 'Home, Work');
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Work'), findsOneWidget);
    expect(find.byKey(const Key('link-remove-Home')), findsNothing);
    expect(find.byKey(const Key('link-remove-Work')), findsNothing);
  });

  testWidgets('removable link pills stay compact with separate tap targets', (
    tester,
  ) async {
    var linkValue = _value;
    await tester.pumpWidget(
      _app(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: PropertyField(
                column: _orgs,
                value: linkValue,
                onChanged: (value) => linkValue = value,
                onPickLink: () async => null,
              ),
            ),
            Expanded(
              child: PropertyField(column: _multi, value: 'Home'),
            ),
          ],
        ),
      ),
    );

    Finder pillFor(String label) => find.ancestor(
      of: find.text(label),
      matching: find.byType(PropertyPill),
    );

    final linkPill = pillFor('Acme');
    final multiPill = pillFor('Home');
    expect(
      tester.getSize(linkPill).height,
      lessThanOrEqualTo(tester.getSize(multiPill).height + 4),
    );

    final firstRemove = find.byKey(const Key('link-remove-o1'));
    final secondRemove = find.byKey(const Key('link-remove-o2'));
    _expectTapSize(tester, firstRemove);
    _expectTapSize(tester, secondRemove);
    final firstPillRect = tester.getRect(pillFor('Acme'));
    final secondPillRect = tester.getRect(pillFor('Beta, Inc.'));
    expect(firstPillRect.overlaps(secondPillRect), isFalse);
    expect(
      tester.getRect(firstRemove).overlaps(tester.getRect(secondRemove)),
      isFalse,
    );

    final removeButton = tester.widget<IconButton>(firstRemove);
    expect(removeButton.iconSize, lessThanOrEqualTo(kIconSmall));

    await tester.tapAt(tester.getCenter(firstRemove));
    expect(linkValue, '[[o2|Beta, Inc.]]');
    await tester.pumpWidget(
      _app(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: PropertyField(
                column: _orgs,
                value: linkValue,
                onChanged: (value) => linkValue = value,
                onPickLink: () async => null,
              ),
            ),
            Expanded(
              child: PropertyField(column: _multi, value: 'Home'),
            ),
          ],
        ),
      ),
    );
    final remainingRemove = find.byKey(const Key('link-remove-o2'));
    _expectTapSize(tester, remainingRemove);
    await tester.tapAt(tester.getCenter(remainingRemove));
    expect(linkValue, '');
  });

  testWidgets('link remove target works 20 pixels above its icon', (
    tester,
  ) async {
    var linkValue = _value;
    await _pump(
      tester,
      column: _orgs,
      value: linkValue,
      onChanged: (value) => linkValue = value,
      onPickLink: () async => null,
    );

    final remove = find.byKey(const Key('link-remove-o1'));
    await tester.tapAt(
      tester.getCenter(remove) + const Offset(0, -20),
    );
    expect(linkValue, '[[o2|Beta, Inc.]]');
  });

  testWidgets('link remove target works 20 pixels below its icon', (
    tester,
  ) async {
    var linkValue = _value;
    await _pump(
      tester,
      column: _orgs,
      value: linkValue,
      onChanged: (value) => linkValue = value,
      onPickLink: () async => null,
    );

    final remove = find.byKey(const Key('link-remove-o1'));
    await tester.tapAt(
      tester.getCenter(remove) + const Offset(0, 20),
    );
    expect(linkValue, '[[o2|Beta, Inc.]]');
  });

  testWidgets('link remove target works 18 pixels to the right of its icon', (
    tester,
  ) async {
    var linkValue = _value;
    await _pump(
      tester,
      column: _orgs,
      value: linkValue,
      onChanged: (value) => linkValue = value,
      onPickLink: () async => null,
    );

    final remove = find.byKey(const Key('link-remove-o1'));
    await tester.tapAt(
      tester.getCenter(remove) + const Offset(18, 0),
    );
    expect(linkValue, '[[o2|Beta, Inc.]]');
  });

  testWidgets('tapping link pill text does not remove a link', (tester) async {
    var linkValue = _value;
    await _pump(
      tester,
      column: _orgs,
      value: linkValue,
      onChanged: (value) => linkValue = value,
      onPickLink: () async => null,
    );

    await tester.tap(find.text('Acme'));
    expect(linkValue, _value);
  });

  testWidgets('wrapped link pills remove their own links', (tester) async {
    var linkValue = _value;
    await tester.pumpWidget(
      _app(
        SizedBox(
          width: 140,
          child: PropertyField(
            column: _orgs,
            value: linkValue,
            onChanged: (value) => linkValue = value,
            onPickLink: () async => null,
          ),
        ),
      ),
    );

    final firstPill = find.ancestor(
      of: find.text('Acme'),
      matching: find.byType(PropertyPill),
    );
    final secondPill = find.ancestor(
      of: find.text('Beta, Inc.'),
      matching: find.byType(PropertyPill),
    );
    expect(
      tester.getTopLeft(firstPill).dy,
      lessThan(tester.getTopLeft(secondPill).dy),
    );

    await tester.tapAt(
      tester.getCenter(find.byKey(const Key('link-remove-o1'))),
    );
    expect(linkValue, '[[o2|Beta, Inc.]]');

    await tester.pumpWidget(
      _app(
        SizedBox(
          width: 140,
          child: PropertyField(
            column: _orgs,
            value: linkValue,
            onChanged: (value) => linkValue = value,
            onPickLink: () async => null,
          ),
        ),
      ),
    );
    await tester.tapAt(
      tester.getCenter(find.byKey(const Key('link-remove-o2'))),
    );
    expect(linkValue, '');
  });
}
