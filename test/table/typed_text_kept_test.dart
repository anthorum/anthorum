import 'package:anthorum_core/table.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/load_only_source.dart';

/// A table on disk: a save is refused when the disk changed since the load.
class _Disk extends LoadOnlySource {
  List<List<String>> rows = [
    ['Mara', 'mara@example.org', 'Lead'],
    ['Teo', 'teo@example.org', 'Designer'],
  ];
  List<String> paths = ['mara.typ', 'teo.typ'];
  Map<int, Map<int, String>> rich = const {};
  int version = 0;
  int _loaded = 0;
  bool failing = false;
  bool unreadable = false;
  bool file = false; // a CSV file: it can be saved as a copy
  final copies = <TableChanges>[];

  @override
  Future<String?> saveCopy(TableChanges changes) async {
    copies.add(changes);
    return 'copy.csv';
  }

  void outside(void Function() change) {
    change();
    version++;
  }

  @override
  Future<TableData> load() async {
    if (unreadable) throw const FormatException('No table');
    _loaded = version;
    return TableData(
      title: 'People',
      columns: const [
        TableColumn('Name', ColumnType.text),
        TableColumn('Email', ColumnType.email),
        TableColumn('Role', ColumnType.text),
      ],
      rows: [for (final row in rows) List.of(row)],
      rowPaths: List.of(paths),
      richSources: rich,
      fixedColumns: !file,
    );
  }

  @override
  Future<SaveResult> save(TableChanges changes) async {
    if (failing) return SaveResult.failed;
    if (_loaded != version) return SaveResult.changedOnDisk;
    changes.edited.forEach((row, values) => rows[row] = List.of(values));
    return SaveResult.saved;
  }
}

final _panel = find.byKey(const Key('record-side-panel'));
final _field = find.byKey(const Key('property-edit'));

late _Disk _disk;
late DatabaseController _controller;
late ValueNotifier<bool> _shown;

Future<void> _open(
  WidgetTester tester, {
  Size size = const Size(1280, 800),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  _controller = DatabaseController(_disk);
  await _controller.load();
  _shown = ValueNotifier(true);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ValueListenableBuilder(
          valueListenable: _shown,
          builder: (_, shown, _) => shown
              ? DatabaseScreen(
                  controller: _controller,
                  title: 'People',
                  icon: Icons.people,
                  initialLayout: ViewLayout.table,
                  onCopySaved: _disk.file ? (_) => _shown.value = false : null,
                )
              : const Text('Another page'),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// Opens the first person's record and types in the e-mail field.
Future<void> _type(WidgetTester tester, String text) async {
  await tester.tap(find.text('Mara'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('mara@example.org').last);
  await tester.pumpAndSettle();
  await tester.enterText(_field, text);
  await tester.pump();
}

/// The app goes to another page, and closes the table as it does.
Future<void> _leave(WidgetTester tester) async {
  _shown.value = false;
  await tester.pump();
  _controller.dispose();
  await tester.pumpAndSettle();
  expect(find.text('Another page'), findsOneWidget);
}

void main() {
  setUp(() => _disk = _Disk());

  testWidgets('text in an open field is saved when the screen is left', (
    tester,
  ) async {
    await _open(tester);
    await _type(tester, 'new@example.org');
    await _leave(tester);
    expect(_disk.rows.first[1], 'new@example.org');
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('text of a refused save is asked about after the screen', (
    tester,
  ) async {
    _disk.failing = true;
    await _open(tester);
    await _type(tester, 'new@example.org');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await _leave(tester);
    expect(find.text('Discard your changes?'), findsOneWidget);
    _disk.failing = false;
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(find.text('new@example.org'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(_disk.rows.first, ['Mara', 'new@example.org', 'Lead']);
  });

  testWidgets('text is on the clipboard when the table can not be read', (
    tester,
  ) async {
    Object? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') copied = call.arguments;
        return null;
      },
    );
    _disk.failing = true;
    await _open(tester);
    await _type(tester, 'new@example.org');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    _disk.unreadable = true;
    await _leave(tester);
    expect('$copied', contains('new@example.org'));
    // After the line about the first refused save.
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(
      find.text('Could not save. Your text is on the clipboard.'),
      findsOneWidget,
    );
  });

  testWidgets('leaving over an outside change keeps both', (tester) async {
    await _open(tester);
    await _type(tester, 'new@example.org');
    _disk.outside(() => _disk.rows[0][2] = 'Director');
    await _leave(tester);
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(_disk.rows.first, ['Mara', 'new@example.org', 'Director']);
  });

  testWidgets('nothing typed: leaving the screen asks and writes nothing', (
    tester,
  ) async {
    await _open(tester);
    await _type(tester, 'mara@example.org');
    await _leave(tester);
    expect(find.byType(AlertDialog), findsNothing);
  });

  for (final (name, size) in [
    ('panel', const Size(1280, 800)),
    ('sheet', const Size(400, 800)),
  ]) {
    testWidgets('text in an open field outlives its row ($name)', (
      tester,
    ) async {
      await _open(tester, size: size);
      await _type(tester, 'new@example.org');
      _disk.outside(() {
        _disk.rows.removeAt(0);
        _disk.paths.removeAt(0);
      });
      await _controller.reload();
      await tester.pumpAndSettle();
      expect(find.text('Discard your changes?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(find.text('new@example.org'), findsOneWidget);
    });
  }

  testWidgets('a vanished record closes itself, not the dialog over it', (
    tester,
  ) async {
    _disk.rich = const {
      0: {2: '*Lead*'},
    };
    await _open(tester, size: const Size(400, 800));
    await tester.tap(find.text('Mara'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lead').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('rich-cell-field')), '*Chief*');
    _disk.outside(() {
      _disk.rich = const {};
      _disk.rows.removeAt(0);
      _disk.paths.removeAt(0);
    });
    await _controller.reload();
    await tester.pumpAndSettle();
    expect(find.text('*Chief*'), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.textContaining('not in the table any more'), findsOneWidget);
    expect(_disk.rows, [
      ['Teo', 'teo@example.org', 'Designer'],
    ]);
  });

  for (final fromRecord in [true, false]) {
    testWidgets('Keep editing a rich cell writes only that cell '
        '(${fromRecord ? 'record' : 'grid'})', (tester) async {
      _disk.rich = const {
        0: {2: '*Lead*'},
      };
      await _open(tester);
      if (fromRecord) {
        await tester.tap(find.text('Mara'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(of: _panel, matching: find.text('Lead')),
        );
      } else {
        await tester.tap(find.text('Lead'), kind: PointerDeviceKind.mouse);
      }
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('rich-cell-field')),
        '*Chief*',
      );
      _disk.outside(() => _disk.rows[0][1] = 'other@example.org');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(_disk.rows.first, ['Mara', 'other@example.org', '*Chief*']);
      expect(find.byType(AlertDialog), findsNothing);
    });
  }

  testWidgets('a rich cell changed on both sides is said before it is saved', (
    tester,
  ) async {
    _disk.rich = const {
      0: {2: '*Lead*'},
    };
    await _open(tester);
    await tester.tap(find.text('Lead'), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('rich-cell-field')), '*Chief*');
    _disk.outside(() {
      _disk.rich = const {
        0: {2: '*Boss*'},
      };
      _disk.rows[0][2] = 'Boss';
    });
    await _controller.reload();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.textContaining('changed on the other device'), findsOneWidget);
    expect(_disk.rows.first[2], 'Boss');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(_disk.rows.first[2], '*Chief*');
  });

  testWidgets('Keep both writes nothing into the first table', (tester) async {
    _disk
      ..file = true
      ..paths = [];
    await _open(tester);
    await _type(tester, 'new@example.org');
    _disk.outside(() => _disk.rows[0][2] = 'Director');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep both'));
    await tester.pumpAndSettle();
    expect(find.text('Another page'), findsOneWidget);
    expect(_disk.copies.single.edited[0]![1], 'new@example.org');
    expect(find.byType(AlertDialog), findsNothing);
    expect(_disk.rows.first, ['Mara', 'mara@example.org', 'Director']);
  });

  for (final fromRecord in [true, false]) {
    testWidgets('a cell changed on both sides is said before it is replaced '
        '(${fromRecord ? 'record' : 'grid'})', (tester) async {
      await _open(tester);
      if (fromRecord) {
        await _type(tester, 'new@example.org');
      } else {
        await tester.tap(
          find.text('mara@example.org'),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('cell-edit')),
          'new@example.org',
        );
      }
      _disk.outside(() => _disk.rows[0][1] = 'other@example.org');
      await _controller.reload();
      await tester.pumpAndSettle();
      if (!fromRecord) {
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
      }
      expect(
        find.textContaining('Email is "other@example.org"'),
        findsOneWidget,
      );
      expect(find.text('new@example.org'), findsOneWidget);
      expect(_disk.rows.first[1], 'other@example.org');
      if (fromRecord) {
        await tester.testTextInput.receiveAction(TextInputAction.done);
      } else {
        await tester.tapAt(const Offset(5, 5));
      }
      await tester.pumpAndSettle();
      expect(_disk.rows.first[1], 'new@example.org');
      expect(find.textContaining('Changed on the other'), findsNothing);
    });
  }
}
