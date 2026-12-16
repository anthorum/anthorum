import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/database_board.dart';
import 'package:anthorum/widgets/ds/property_pill.dart';
import 'package:anthorum/widgets/ds/record_card.dart';
import 'package:anthorum_core/table.dart';

const _name = TableColumn('Name', ColumnType.text);
const _role = TableColumn(
  'Role',
  ColumnType.select,
  options: ['Engineer', 'Editor in chief'],
);
const _email = TableColumn('Email', ColumnType.email);
const _longEmail = 'a.wojciechowska-lindqvist@example.net';
const _shortEmail = 'ines@example.org';
const _data = TableData(
  title: 'People',
  columns: [_name, _role, _email],
  rows: [
    ['Dr. Wojciechowska', 'Editor in chief', _longEmail],
    ['Ines Okafor', 'Engineer', _shortEmail],
  ],
);

Future<void> _pumpBoard(WidgetTester tester) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      // The test font (Ahem) is about twice as wide as a real one; scale it
      // down so a 16-character email fits one line as it does on a phone.
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: const TextScaler.linear(0.55)),
        child: child!,
      ),
      home: Scaffold(
        body: DatabaseBoard(
          data: _data,
          groups: const [
            RowGroup('Press', [0, 1], key: 'press'),
          ],
          fields: const [_role, _email],
          onOpen: (_) {},
        ),
      ),
    ),
  );
}

Finder _inCard(int row, Finder matching) => find.descendant(
  of: find.byKey(Key('board-card-press-$row')),
  matching: matching,
);

/// One rect per visual line of [paragraph] (boxes of one line are merged).
List<Rect> _lineBoxes(RenderParagraph paragraph, int length) {
  final lines = <Rect>[];
  for (final box in paragraph.getBoxesForSelection(
    TextSelection(baseOffset: 0, extentOffset: length),
  )) {
    final rect = box.toRect();
    final i = lines.indexWhere((l) => (l.center.dy - rect.center.dy).abs() < 2);
    if (i < 0) {
      lines.add(rect);
    } else {
      lines[i] = lines[i].expandToInclude(rect);
    }
  }
  return lines;
}

void main() {
  testWidgets('board labels sit above their values', (tester) async {
    await _pumpBoard(tester);
    final role = _inCard(1, find.text('Role'));
    final engineer = _inCard(1, find.byType(PropertyPill));
    final email = _inCard(1, find.text('Email'));
    final value = _inCard(1, find.text(_shortEmail));

    expect(
      tester.getBottomLeft(role).dy,
      lessThanOrEqualTo(tester.getTopLeft(engineer).dy),
    );
    expect(
      tester.getBottomLeft(email).dy,
      lessThanOrEqualTo(tester.getTopLeft(value).dy),
    );
  });

  testWidgets('board values start under the field icon', (tester) async {
    await _pumpBoard(tester);
    final icon = _inCard(1, find.byIcon(Icons.mail));
    final value = _inCard(1, find.text(_shortEmail));

    expect(tester.getTopLeft(value).dx, closeTo(tester.getTopLeft(icon).dx, 1));
  });

  testWidgets('board labels use regular weight', (tester) async {
    await _pumpBoard(tester);
    for (final label in ['Role', 'Email']) {
      expect(
        tester.widget<Text>(_inCard(1, find.text(label))).style?.fontWeight,
        FontWeight.w400,
        reason: '$label label should have regular weight',
      );
    }
  });

  testWidgets('short board email fits on one line', (tester) async {
    await _pumpBoard(tester);
    final paragraph = tester.renderObject<RenderParagraph>(
      _inCard(1, find.text(_shortEmail)),
    );

    expect(_lineBoxes(paragraph, _shortEmail.length).length, 1);
  });

  testWidgets(
    'long board email wraps at word boundaries in at most two lines',
    (tester) async {
      await _pumpBoard(tester);
      final paragraph = tester.renderObject<RenderParagraph>(
        _inCard(0, find.text(_longEmail)),
      );
      final lines = _lineBoxes(paragraph, _longEmail.length);
      for (final line in lines) {
        final end = paragraph
            .getPositionForOffset(Offset(line.right + 1, line.center.dy))
            .offset;
        expect(
          end == _longEmail.length ||
              (end > 0 &&
                  (_longEmail[end - 1] == '-' || _longEmail[end - 1] == ' ')),
          isTrue,
          reason: 'Line ending at $end must not break inside a word',
        );
      }
      expect(lines.length, lessThanOrEqualTo(2));
    },
  );

  testWidgets('standalone record cards keep labels beside values', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 360,
              child: RecordCard(
                title: 'Ines Okafor',
                fields: const [
                  (column: _role, value: 'Engineer'),
                  (column: _email, value: _shortEmail),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final role = find.text('Role');
    final engineer = find.byType(PropertyPill);

    expect(
      (tester.getCenter(role).dy - tester.getCenter(engineer).dy).abs(),
      lessThan(4),
    );
    expect(
      tester.getTopLeft(role).dx,
      lessThan(tester.getTopLeft(engineer).dx),
    );
  });
}
