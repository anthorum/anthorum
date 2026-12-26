import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:anthorum_ui/table/quick_filters.dart';

class _Source implements TableSource {
  _Source({TableData? initial, this._settings = const TableSettings()})
    : _data = initial ?? _initialData();

  TableData _data;
  SaveResult nextResult = SaveResult.saved;
  final saveCalls = <TableChanges>[];
  int loadCalls = 0;
  Completer<TableData>? pendingLoad;
  bool throwOnSave = false;
  bool throwOnCopy = false;
  bool throwOnSettings = false;
  Completer<SaveResult>? pendingSave;
  TableSettings _settings;
  set settings(TableSettings value) => _settings = value;
  bool? _readOnly;
  bool get readOnly => _readOnly ?? _data.readOnly;
  set readOnly(bool value) => _readOnly = value;
  bool? _canDeleteRows;
  bool get canDeleteRows => _canDeleteRows ?? _data.canDeleteRows;
  set canDeleteRows(bool value) => _canDeleteRows = value;
  bool? _fixedColumns;
  bool get fixedColumns => _fixedColumns ?? _data.fixedColumns;
  set fixedColumns(bool value) => _fixedColumns = value;
  String? copyPath = '/copy.csv';
  final copyCalls = <TableChanges>[];
  final settingsCalls = <TableSettings>[];

  @override
  Future<TableData> load() async {
    loadCalls++;
    return pendingLoad == null ? _data : await pendingLoad!.future;
  }

  @override
  Future<SaveResult> save(TableChanges changes) async {
    saveCalls.add(changes);
    if (throwOnSave) throw StateError('save failed');
    final result = pendingSave == null ? nextResult : await pendingSave!.future;
    if (result == SaveResult.saved) {
      final rows = _data.rows.map(List<String>.of).toList();
      for (final entry in changes.edited.entries) {
        rows[entry.key] = List<String>.of(entry.value);
      }
      var columns = List<TableColumn>.of(_data.columns);
      if (changes.header != null) {
        columns = [
          for (final name in changes.header!)
            TableColumn(name, ColumnType.text),
        ];
      }
      for (final index
          in changes.deleted.toList()..sort((a, b) => b.compareTo(a))) {
        rows.removeAt(index);
      }
      rows.addAll(changes.added.map(List<String>.of));
      if (changes.allRows != null) {
        rows
          ..clear()
          ..addAll(changes.allRows!.map(List<String>.of));
      }
      _data = TableData(
        title: _data.title,
        columns: columns,
        rows: rows,
        lockedRows: _data.lockedRows,
      );
    }
    return result;
  }

  @override
  Future<String?> saveCopy(TableChanges changes) async {
    copyCalls.add(changes);
    if (throwOnCopy) throw StateError('copy failed');
    return copyPath;
  }

  @override
  TableSettings get settings => _settings;

  @override
  Future<void> saveSettings(TableSettings settings) async {
    settingsCalls.add(settings);
    _settings = settings;
    if (throwOnSettings) throw StateError('settings failed');
  }
}

TableData _initialData({Map<int, String> lockedRows = const {}}) => TableData(
  title: 'People',
  columns: const [
    TableColumn('Name', ColumnType.text),
    TableColumn('Qty', ColumnType.number),
    TableColumn('Status', ColumnType.select),
  ],
  rows: const [
    ['Ann', '10', 'open'],
    ['Bob', '2', 'done'],
    ['Cy', '30', 'open'],
  ],
  lockedRows: lockedRows,
);

void main() {
  group('quick filter', () {
    final now = DateTime.utc(2026, 12, 2);

    _Source source() => _Source(initial: _quickFilterData(now));

    test('computes chips from loaded data at the fixed clock time', () async {
      final controller = DatabaseController(source(), clock: () => now);
      expect(controller.quickFilters, isEmpty);
      await controller.load();

      final expected = quickFilters(controller.data!, now);
      expect(
        [
          for (final filter in controller.quickFilters)
            (filter.field, filter.label, filter.count),
        ],
        [
          for (final filter in expected)
            (filter.field, filter.label, filter.count),
        ],
      );
      expect(
        [for (final filter in controller.quickFilters) filter.label],
        ['Recent', 'No organization', 'No email'],
      );
      expect(
        [for (final filter in controller.quickFilters) filter.count],
        [2, 3, 1],
      );
    });

    test(
      'narrows rows, groups and board groups without changing the view',
      () async {
        final controller = DatabaseController(source(), clock: () => now);
        await controller.load();
        controller.setView(
          const DatabaseView(
            id: 'open',
            name: 'Open',
            filter: FilterCondition('Status', FilterOp.equals, 'open'),
            sort: [SortKey('Name')],
            group: 'Status',
          ),
        );
        controller.setSearch('a');
        final before = jsonEncode(controller.view.toJson());
        final missing = controller.quickFilters.firstWhere(
          (filter) => filter.field == 'organization',
        );
        var notifications = 0;
        controller.addListener(() => notifications++);

        controller.setQuickFilter(missing);

        expect(controller.quickFilter?.field, 'organization');
        expect(controller.rows.map((row) => controller.data!.rows[row][0]), [
          'Ada',
          'Cal',
        ]);
        expect(
          [for (final group in controller.groups) group.rows],
          [
            [1, 3],
          ],
        );
        expect(
          [for (final group in controller.boardGroups) group.rows],
          [
            [1, 3],
            [],
            [],
          ],
        );
        expect(notifications, 1);
        expect(jsonEncode(controller.view.toJson()), before);

        controller.setQuickFilter(null);
        expect(controller.quickFilter, isNull);
        expect(controller.rows.map((row) => controller.data!.rows[row][0]), [
          'Ada',
          'Cal',
        ]);
        expect(notifications, 2);
        expect(jsonEncode(controller.view.toJson()), before);
      },
    );

    test('changing view clears the automatic chip', () async {
      final controller = DatabaseController(source(), clock: () => now);
      await controller.load();
      controller.setQuickFilter(controller.quickFilters.last);
      controller.setView(const DatabaseView(id: 'other', name: 'Other'));
      expect(controller.quickFilter, isNull);
    });

    test('editing a gap updates rows and the automatic chip count', () async {
      final controller = DatabaseController(source(), clock: () => now);
      await controller.load();
      final missing = controller.quickFilters.firstWhere(
        (filter) => filter.field == 'organization',
      );
      final count = missing.count;
      controller.setQuickFilter(missing);

      expect(
        await controller.commitRow(0, ['Zed', '[[org|Northwind]]', '', 'open']),
        SaveResult.saved,
      );

      expect(controller.rows, isNot(contains(0)));
      expect(
        controller.quickFilters
            .firstWhere((filter) => filter.field == 'organization')
            .count,
        count - 1,
      );
    });
  });

  group('links-to preset', () {
    _Source source() => _Source(initial: _linksToData());

    test(
      'exposes and clears the links-to preset while keeping other view state',
      () async {
        final controller = DatabaseController(source());
        await controller.load();
        controller.showLinksTo('organization', 'o1', title: 'Acme');
        expect(controller.linksToPreset, (
          field: 'organization',
          id: 'o1',
          title: 'Acme',
        ));

        controller.setView(
          DatabaseView(
            id: controller.view.id,
            name: controller.view.name,
            filter: controller.view.filter,
            sort: const [SortKey('Name')],
          ),
        );
        controller.clearLinksTo();

        expect(controller.linksToPreset, isNull);
        expect(controller.rows, [1, 0, 2]);
        expect(controller.view.sort.single.field, 'Name');
      },
    );

    test('clearing keeps a search and notifies once', () async {
      final controller = DatabaseController(source());
      await controller.load();
      controller.showLinksTo('organization', 'o1', title: 'Acme');
      controller.setSearch('jun');
      var notifications = 0;
      controller.addListener(() => notifications++);

      controller.clearLinksTo();

      expect(notifications, 1);
      expect(controller.search, 'jun');
      expect(controller.rows.map((row) => controller.data!.rows[row][0]), [
        'Jun',
      ]);
    });

    test('a view without the links-to condition clears the preset', () async {
      final controller = DatabaseController(source());
      await controller.load();
      controller.showLinksTo('organization', 'o1', title: 'Acme');
      controller.setView(const DatabaseView(id: 'all', name: 'All'));
      expect(controller.linksToPreset, isNull);
    });

    test('filters visible rows and puts linksTo in the working view', () async {
      final controller = DatabaseController(source());
      await controller.load();

      controller.showLinksTo('organization', 'o1');

      expect(controller.rows.map((row) => controller.data!.rows[row][0]), [
        'Mara',
        'Jun',
      ]);
      expect(
        controller.view.filter?.toJson(),
        const FilterCondition('organization', FilterOp.linksTo, 'o1').toJson(),
      );
    });

    test('applies when called before load completes', () async {
      final dataSource = source();
      final pending = Completer<TableData>();
      dataSource.pendingLoad = pending;
      final controller = DatabaseController(dataSource);

      final loading = controller.load();
      controller.showLinksTo('organization', 'o1');
      pending.complete(_linksToData());
      await loading;

      expect(controller.rows.map((row) => controller.data!.rows[row][0]), [
        'Mara',
        'Jun',
      ]);
    });

    test('survives reload of the same controller', () async {
      final controller = DatabaseController(source());
      await controller.load();
      controller.showLinksTo('organization', 'o1');

      await controller.reload();

      expect(controller.rows.map((row) => controller.data!.rows[row][0]), [
        'Mara',
        'Jun',
      ]);
    });

    test(
      'keeps the preset through sorting and searching; clearing shows all',
      () async {
        final controller = DatabaseController(source());
        await controller.load();
        controller.showLinksTo('organization', 'o1');
        final filter = controller.view.filter!.toJson();

        controller.setView(
          DatabaseView(
            id: controller.view.id,
            name: controller.view.name,
            filter: controller.view.filter,
            sort: const [
              SortKey('Name'),
            ], // ascending: Jun before Mara (file order is Mara, Jun)
          ),
        );
        expect(controller.view.filter!.toJson(), filter);
        expect(controller.rows.map((row) => controller.data!.rows[row][0]), [
          'Jun',
          'Mara',
        ]);
        controller.setSearch('jun');
        expect(controller.view.filter!.toJson(), filter);
        expect(controller.rows.map((row) => controller.data!.rows[row][0]), [
          'Jun',
        ]);

        // This is the Display sheet's clear-filter operation: replace the view
        // with one whose filter is null.
        controller.setView(
          DatabaseView(
            id: controller.view.id,
            name: controller.view.name,
            sort: controller.view.sort,
          ),
        );
        controller.setSearch('');
        // All three rows, still sorted by Name (Jun, Mara, Teo).
        expect(controller.rows, [1, 0, 2]);
      },
    );

    test('notifies listeners once per call', () async {
      final controller = DatabaseController(source());
      await controller.load();
      var notifications = 0;
      controller.addListener(() => notifications++);

      controller.showLinksTo('organization', 'o1');
      expect(notifications, 1);
      controller.showLinksTo('organization', 'o1');
      expect(notifications, 2);
    });
  });

  group('board groups', () {
    _Source source() => _Source(
      initial: const TableData(
        title: 'Tasks',
        columns: [
          TableColumn('Name', ColumnType.text),
          TableColumn('Stage', ColumnType.select, options: ['A', 'B', 'C']),
        ],
        rows: [
          ['one', 'B'],
          ['two', 'B'],
          ['three', ''],
        ],
      ),
    );

    DatabaseView grouped({RowFilter? filter}) =>
        DatabaseView(id: 'g', name: 'G', group: 'Stage', filter: filter);

    test('every option is a group and No value is last', () async {
      final controller = DatabaseController(source());
      await controller.load();
      controller.setView(grouped());
      final groups = controller.boardGroups;
      expect([for (final g in groups) g.key], ['A', 'B', 'C', '']);
      expect(
        [for (final g in groups) g.rows],
        [
          <int>[],
          [0, 1],
          <int>[],
          [2],
        ],
      );
    });

    test('rows follow the search; the list is cached until a change', () async {
      final controller = DatabaseController(source());
      await controller.load();
      controller.setView(grouped());
      final first = controller.boardGroups;
      expect(identical(controller.boardGroups, first), isTrue);
      controller.setSearch('two');
      final searched = controller.boardGroups;
      expect(identical(searched, first), isFalse);
      expect(
        [for (final g in searched) g.rows],
        [
          <int>[],
          [1],
          <int>[],
          <int>[],
        ],
      );
      expect(identical(controller.boardGroups, searched), isTrue);
      controller.setSearch('');
      controller.setView(
        grouped(filter: const FilterCondition('Name', FilterOp.equals, 'one')),
      );
      expect(
        [for (final g in controller.boardGroups) g.rows.length],
        [0, 1, 0, 0],
      );
    });

    test('is empty without a group field', () async {
      final controller = DatabaseController(source());
      await controller.load();
      expect(controller.boardGroups, isEmpty);
    });
  });

  group('DatabaseController', () {
    test('keeps the row extras of the source', () async {
      final source = _Source(
        initial: TableData(
          title: 'People',
          columns: const [
            TableColumn('Name', ColumnType.text),
            TableColumn('part_of', ColumnType.entity, multiple: true),
          ],
          rows: const [
            ['Cy', '[[lab-1|Lab]]'],
            ['Di', ''],
          ],
          fixedLinks: const {
            0: {
              'part_of': {'lab-1'},
            },
          },
          rowModified: const [1000, null],
        ),
      );
      final controller = DatabaseController(source);
      await controller.load();
      expect(controller.data!.fixedLinks[0]!['part_of'], {'lab-1'});
      expect(controller.data!.rowModified, [1000, null]);
    });

    test('loads and notifies listeners', () async {
      final controller = DatabaseController(_Source());
      var notifications = 0;
      controller.addListener(() => notifications++);

      await controller.load();

      expect(controller.data!.rows, hasLength(3));
      expect(controller.rows, [0, 1, 2]);
      expect(controller.canUndo, isFalse);
      expect(controller.hasConflict, isFalse);
      expect(notifications, greaterThanOrEqualTo(1));
    });

    test('searches, filters, sorts, and groups rows', () async {
      final controller = DatabaseController(_Source());
      await controller.load();
      controller.setSearch('bob');
      expect(controller.rows, [1]);
      controller.setSearch('');
      controller.setView(
        const DatabaseView(
          id: 'v',
          name: 'V',
          filter: FilterCondition('Status', FilterOp.equals, 'open'),
          sort: [SortKey('Qty', ascending: false)],
        ),
      );
      expect(controller.rows, [2, 0]);
      // Groups keep the order of the view's own sort (Qty, high to low).
      controller.setView(
        const DatabaseView(
          id: 'g',
          name: 'G',
          group: 'Status',
          sort: [SortKey('Qty', ascending: false)],
        ),
      );
      expect(controller.groups.map((group) => group.name), ['done', 'open']);
      expect(controller.groups.map((group) => group.rows).toList(), [
        [1],
        [2, 0],
      ]);
    });

    test('memoises query computations until inputs or data change', () async {
      final source = _Source();
      final controller = DatabaseController(source);
      await controller.load();
      controller.rows;
      controller.rows;
      expect(controller.queryComputations, 1);
      controller.setSearch('x');
      controller.rows;
      expect(controller.queryComputations, 2);
      controller.setSearch('x');
      controller.rows;
      expect(controller.queryComputations, 2);
      await controller.commitRow(0, ['Ann', '11', 'open']);
      controller.rows;
      expect(controller.queryComputations, 3);
    });

    test('commits edits and skips identical values', () async {
      final source = _Source();
      final controller = DatabaseController(source);
      await controller.load();
      expect(
        await controller.commitRow(1, ['Bob', '3', 'done']),
        SaveResult.saved,
      );
      expect(source.saveCalls.single.edited, {
        1: ['Bob', '3', 'done'],
      });
      expect(controller.data!.rows[1], ['Bob', '3', 'done']);
      expect(controller.canUndo, isTrue);
      expect(
        await controller.commitRow(1, ['Bob', '3', 'done']),
        SaveResult.saved,
      );
      expect(source.saveCalls, hasLength(1));
      expect(controller.canUndo, isTrue);
    });

    test('undoes and restores multiple commits in reverse order', () async {
      final source = _Source();
      final controller = DatabaseController(source);
      await controller.load();
      await controller.commitRow(1, ['Bob', '3', 'done']);
      expect(await controller.undo(), SaveResult.saved);
      expect(source.saveCalls[1].edited, {
        1: ['Bob', '2', 'done'],
      });
      expect(controller.data!.rows[1], ['Bob', '2', 'done']);
      expect(controller.canUndo, isFalse);

      await controller.commitRow(0, ['Ann', '11', 'open']);
      await controller.commitRow(2, ['Cy', '31', 'open']);
      await controller.undo();
      await controller.undo();
      expect(controller.data!.rows, _initialData().rows);
    });

    test('tracks conflicts and reloads source data', () async {
      final source = _Source();
      final controller = DatabaseController(source);
      await controller.load();
      source.nextResult = SaveResult.changedOnDisk;
      expect(
        await controller.commitRow(0, ['Ann', '11', 'open']),
        SaveResult.changedOnDisk,
      );
      expect(controller.hasConflict, isTrue);
      expect(controller.data!.rows[0], ['Ann', '10', 'open']);
      expect(controller.canUndo, isFalse);
      controller.clearConflict();
      expect(controller.hasConflict, isFalse);
      source.nextResult = SaveResult.saved;
      await controller.commitRow(1, ['Bob', '3', 'done']);
      source.nextResult = SaveResult.changedOnDisk;
      await controller.reload();
      expect(controller.hasConflict, isFalse);
      expect(source.loadCalls, 2);
      expect(controller.canUndo, isFalse);
    });

    test('handles failed saves and retains undo after failed undo', () async {
      final source = _Source();
      final controller = DatabaseController(source);
      await controller.load();
      source.nextResult = SaveResult.failed;
      expect(
        await controller.commitRow(0, ['Ann', '11', 'open']),
        SaveResult.failed,
      );
      expect(controller.data!.rows[0], ['Ann', '10', 'open']);
      expect(controller.canUndo, isFalse);
      source.nextResult = SaveResult.saved;
      await controller.commitRow(0, ['Ann', '11', 'open']);
      source.nextResult = SaveResult.failed;
      expect(await controller.undo(), SaveResult.failed);
      expect(controller.canUndo, isTrue);
      source.nextResult = SaveResult.saved;
      source.throwOnSave = true;
      expect(
        await controller.commitRow(2, ['Cy', '31', 'open']),
        SaveResult.failed,
      );
    });

    test('guards invalid, locked, and concurrent commits', () async {
      final source = _Source(
        initial: _initialData(lockedRows: const {2: 'pack'}),
      );
      final controller = DatabaseController(source);
      await controller.load();
      expect(await controller.commitRow(9, ['x', 'x', 'x']), SaveResult.failed);
      expect(await controller.commitRow(0, ['Ann']), SaveResult.failed);
      expect(
        await controller.commitRow(2, ['Cy', '31', 'open']),
        SaveResult.readOnly,
      );
      expect(source.saveCalls, isEmpty);

      final pending = Completer<SaveResult>();
      // Hold the first source save open to verify the controller's busy guard.
      source.pendingSave = pending;
      final first = controller.commitRow(0, ['Ann', '11', 'open']);
      expect(controller.busy, isTrue);
      final second = controller.commitRow(1, ['Bob', '3', 'done']);
      expect(source.saveCalls, hasLength(1));
      pending.complete(SaveResult.saved);
      expect(await first, SaveResult.saved);
      expect(await second, SaveResult.saved);
      expect(source.saveCalls, hasLength(2));
      expect(controller.busy, isFalse);
    });

    test(
      'adds rows, skips empty rows, and rejects invalid or read-only adds',
      () async {
        final source = _Source(initial: _twoColumnData());
        final controller = DatabaseController(source);
        await controller.load();
        expect(await controller.addRow(['a3', 'b3']), SaveResult.saved);
        expect(source.saveCalls.single.added, [
          ['a3', 'b3'],
        ]);
        expect(controller.data!.rows, hasLength(3));
        expect(controller.rows, [0, 1, 2]);
        expect(await controller.addRow(['', '']), SaveResult.saved);
        expect(source.saveCalls, hasLength(1));
        expect(await controller.addRow(['wrong']), SaveResult.failed);
        final ro = DatabaseController(
          _Source(initial: _twoColumnData(readOnly: true)),
        );
        await ro.load();
        expect(await ro.addRow(['x', 'y']), SaveResult.readOnly);
      },
    );

    test('deletes rows and clears undo history', () async {
      final source = _Source(initial: _twoColumnData());
      final controller = DatabaseController(source);
      await controller.load();
      await controller.commitRow(0, ['changed', 'b1']);
      expect(await controller.deleteRow(0), SaveResult.saved);
      expect(source.saveCalls.last.deleted, {0});
      expect(controller.data!.rows, [
        ['a2', 'b2'],
      ]);
      expect(controller.canUndo, isFalse);
      expect(await controller.deleteRow(2), SaveResult.failed);
      expect(source.saveCalls, hasLength(2));
      final forbidden = DatabaseController(
        _Source(initial: _twoColumnData(canDeleteRows: false)),
      );
      await forbidden.load();
      expect(await forbidden.deleteRow(0), SaveResult.readOnly);
      final locked = DatabaseController(
        _Source(initial: _twoColumnData(lockedRows: const {0: 'locked'})),
      );
      await locked.load();
      expect(await locked.deleteRow(0), SaveResult.readOnly);
      final ro = DatabaseController(
        _Source(initial: _twoColumnData(readOnly: true)),
      );
      await ro.load();
      expect(await ro.deleteRow(0), SaveResult.readOnly);
    });

    test('renames columns with all rows and migrates sidecar keys', () async {
      final source = _Source(
        initial: _twoColumnData(),
        settings: const TableSettings(
          types: {'A': ColumnType.number},
          options: {
            'A': ['x'],
          },
          listColumns: ['A'],
          sortColumn: 'A',
          filters: {
            'A': ['x'],
          },
        ),
      );
      final controller = DatabaseController(source);
      await controller.load();
      expect(await controller.renameColumn(0, ' X '), SaveResult.saved);
      expect(source.saveCalls.single.header, ['X', 'B']);
      expect(source.saveCalls.single.allRows, [
        ['a1', 'b1'],
        ['a2', 'b2'],
      ]);
      expect(controller.data!.columns.first.name, 'X');
      expect(source.settingsCalls, hasLength(1));
      expect(source.settingsCalls.single.types, {'X': ColumnType.number});
      expect(source.settingsCalls.single.options, {
        'X': ['x'],
      });
      expect(source.settingsCalls.single.listColumns, ['X']);
      expect(source.settingsCalls.single.sortColumn, 'X');
      expect(source.settingsCalls.single.filters, {
        'X': ['x'],
      });
      expect(await controller.renameColumn(0, 'X'), SaveResult.saved);
      expect(await controller.renameColumn(0, '  '), SaveResult.failed);
      expect(await controller.renameColumn(0, 'B'), SaveResult.failed);
      expect(source.saveCalls, hasLength(1));
    });

    test('rename stays saved when settings persistence throws', () async {
      final source = _Source(
        initial: _twoColumnData(),
        settings: const TableSettings(types: {'A': ColumnType.number}),
      );
      final controller = DatabaseController(source);
      await controller.load();
      source.throwOnSettings = true;
      expect(await controller.renameColumn(0, 'X'), SaveResult.saved);
      expect(controller.data!.columns.first.name, 'X');
      expect(source.saveCalls.single.header, ['X', 'B']);
    });

    test('adds and deletes columns and clears undo history', () async {
      final source = _Source(initial: _twoColumnData());
      final controller = DatabaseController(source);
      await controller.load();
      await controller.commitRow(0, ['changed', 'b1']);
      expect(await controller.addColumn('C'), SaveResult.saved);
      expect(source.saveCalls.last.header, ['A', 'B', 'C']);
      expect(source.saveCalls.last.allRows, [
        ['changed', 'b1', ''],
        ['a2', 'b2', ''],
      ]);
      expect(controller.data!.columns.last.type, ColumnType.text);
      expect(controller.canUndo, isFalse);
      expect(await controller.addColumn('C'), SaveResult.failed);
      expect(await controller.addColumn(''), SaveResult.failed);
      expect(await controller.deleteColumn(0), SaveResult.saved);
      expect(source.saveCalls.last.header, ['B', 'C']);
      expect(controller.data!.columns, hasLength(2));
      expect(controller.canUndo, isFalse);
      final only = DatabaseController(
        _Source(
          initial: TableData(
            title: 'one',
            columns: const [TableColumn('A', ColumnType.text)],
            rows: const [
              ['x'],
            ],
          ),
        ),
      );
      await only.load();
      expect(await only.deleteColumn(0), SaveResult.failed);
    });

    test('deletes a column and saves the remaining rows', () async {
      final source = _Source(initial: _twoColumnData());
      final controller = DatabaseController(source);
      await controller.load();
      await controller.commitRow(0, ['changed', 'b1']);
      expect(await controller.deleteColumn(0), SaveResult.saved);
      expect(source.saveCalls.last.header, ['B']);
      expect(source.saveCalls.last.allRows, [
        ['b1'],
        ['b2'],
      ]);
      expect(controller.data!.columns, hasLength(1));
      expect(controller.data!.rows, [
        ['b1'],
        ['b2'],
      ]);
      expect(controller.canUndo, isFalse);
    });

    test(
      'guards fixed and read-only columns and changes types in settings',
      () async {
        final fixedSource = _Source(
          initial: _twoColumnData(fixedColumns: true),
        );
        final fixed = DatabaseController(fixedSource);
        await fixed.load();
        expect(await fixed.renameColumn(0, 'X'), SaveResult.readOnly);
        expect(await fixed.addColumn('C'), SaveResult.readOnly);
        expect(await fixed.deleteColumn(0), SaveResult.readOnly);
        expect(await fixed.setColumnType(0, ColumnType.number), isFalse);
        expect(fixedSource.saveCalls, isEmpty);
        expect(fixedSource.settingsCalls, isEmpty);
        final ro = DatabaseController(
          _Source(initial: _twoColumnData(readOnly: true)),
        );
        await ro.load();
        expect(await ro.renameColumn(0, 'X'), SaveResult.readOnly);
        expect(await ro.addColumn('C'), SaveResult.readOnly);
        expect(await ro.deleteColumn(0), SaveResult.readOnly);
        final typedSource = _Source(
          initial: _twoColumnData(),
          settings: const TableSettings(types: {'A': ColumnType.text}),
        );
        final typed = DatabaseController(typedSource);
        await typed.load();
        expect(await typed.setColumnType(1, ColumnType.number), isTrue);
        expect(typedSource.settingsCalls.single.types, {
          'A': ColumnType.text,
          'B': ColumnType.number,
        });
        expect(typed.data!.columns[1].type, ColumnType.number);
      },
    );

    test('loads short rows padded and commits the padded shape', () async {
      final controller = DatabaseController(
        _Source(
          initial: _twoColumnData(
            rows: const [
              ['a1', 'b1'],
              ['a2'],
            ],
          ),
        ),
      );
      await controller.load();
      expect(controller.data!.rows[1], ['a2', '']);
      expect(await controller.commitRow(1, ['a2', 'x']), SaveResult.saved);
    });

    test(
      'retains refused changes for Save as copy and clears them on resolution',
      () async {
        final source = _Source(initial: _twoColumnData());
        final controller = DatabaseController(source);
        await controller.load();
        source.nextResult = SaveResult.changedOnDisk;
        expect(await controller.addRow(['a3', 'b3']), SaveResult.changedOnDisk);
        expect(controller.hasConflict, isTrue);
        expect(controller.pendingChanges!.added, [
          ['a3', 'b3'],
        ]);
        expect(controller.data!.rows, [
          ['a1', 'b1'],
          ['a2', 'b2'],
        ]);
        expect(await controller.saveCopy(), '/copy.csv');
        expect(source.copyCalls.single.added, [
          ['a3', 'b3'],
        ]);
        expect(controller.hasConflict, isFalse);
        expect(controller.pendingChanges, isNull);
        expect(await controller.saveCopy(), isNull);
        expect(source.copyCalls, hasLength(1));

        source.nextResult = SaveResult.changedOnDisk;
        await controller.commitRow(0, ['changed', 'b1']);
        expect(controller.pendingChanges!.edited, {
          0: ['changed', 'b1'],
        });
        controller.clearConflict();
        expect(controller.pendingChanges, isNull);
        source.nextResult = SaveResult.changedOnDisk;
        await controller.renameColumn(0, 'X');
        expect(controller.pendingChanges!.header, ['X', 'B']);
        await controller.reload();
        expect(controller.pendingChanges, isNull);
        source.nextResult = SaveResult.changedOnDisk;
        await controller.deleteRow(0);
        expect(controller.pendingChanges!.deleted, {0});
        source.copyPath = null;
        expect(await controller.saveCopy(), isNull);
        expect(controller.pendingChanges!.deleted, {0});
        source.throwOnCopy = true;
        expect(await controller.saveCopy(), isNull);
      },
    );

    test(
      'missing brief cases: empty add, kept column type, no-call guards',
      () async {
        final empty = _Source(initial: _twoColumnData());
        final emptyController = DatabaseController(empty);
        await emptyController.load();
        expect(await emptyController.addRow(['', '']), SaveResult.saved);
        expect(emptyController.data!.rows, hasLength(2));
        expect(await emptyController.addRow(['wrong']), SaveResult.failed);
        expect(empty.saveCalls, isEmpty);

        final typed = _Source(
          initial: TableData(
            title: 'typed',
            columns: const [
              TableColumn('A', ColumnType.select, options: ['x']),
              TableColumn('B', ColumnType.text),
            ],
            rows: const [
              ['x', 'b1'],
            ],
          ),
        );
        final typedController = DatabaseController(typed);
        await typedController.load();
        expect(await typedController.renameColumn(0, 'X'), SaveResult.saved);
        final column = typedController.data!.columns.first;
        expect(column.name, 'X');
        expect(column.type, ColumnType.select);
        expect(column.options, ['x']);

        final only = _Source(
          initial: TableData(
            title: 'one',
            columns: const [TableColumn('A', ColumnType.text)],
            rows: const [
              ['x'],
            ],
          ),
        );
        final onlyController = DatabaseController(only);
        await onlyController.load();
        expect(await onlyController.deleteColumn(0), SaveResult.failed);
        expect(only.saveCalls, isEmpty);

        final readOnly = _Source(initial: _twoColumnData(readOnly: true));
        final readOnlyController = DatabaseController(readOnly);
        await readOnlyController.load();
        expect(
          await readOnlyController.renameColumn(0, 'X'),
          SaveResult.readOnly,
        );
        expect(await readOnlyController.addColumn('C'), SaveResult.readOnly);
        expect(await readOnlyController.deleteColumn(0), SaveResult.readOnly);
        expect(readOnly.saveCalls, isEmpty);
        expect(readOnly.settingsCalls, isEmpty);
      },
    );

    test('rejects concurrent structural saves while busy', () async {
      final source = _Source(initial: _twoColumnData());
      final controller = DatabaseController(source);
      await controller.load();
      source.pendingSave = Completer<SaveResult>();
      final first = controller.addRow(['a3', 'b3']);
      expect(await controller.deleteRow(0), SaveResult.failed);
      expect(await controller.renameColumn(0, 'X'), SaveResult.failed);
      expect(await controller.addColumn('C'), SaveResult.failed);
      expect(await controller.deleteColumn(0), SaveResult.failed);
      expect(await controller.setColumnType(0, ColumnType.number), isFalse);
      expect(source.saveCalls, hasLength(1));
      source.pendingSave!.complete(SaveResult.saved);
      await first;
    });
  });
}

TableData _linksToData() => TableData(
  title: 'Organizations',
  columns: const [
    TableColumn('Name', ColumnType.text),
    TableColumn('organization', ColumnType.entity, multiple: true),
  ],
  rows: const [
    ['Mara', '[[o1|Acme]]'],
    ['Jun', '[[o2|Beta]], [[o1|Acme]]'],
    ['Teo', ''],
  ],
);

TableData _quickFilterData(DateTime now) => TableData(
  title: 'People',
  columns: const [
    TableColumn('Name', ColumnType.text),
    TableColumn('organization', ColumnType.entity, label: 'Organization'),
    TableColumn('Email', ColumnType.email),
    TableColumn('Status', ColumnType.select, options: ['open', 'done']),
  ],
  rows: const [
    ['Zed', '', 'zed@zed.org', 'open'],
    ['Ada', '', '', 'open'],
    ['Bob', '[[org|Northwind]]', 'bob@example.org', 'done'],
    ['Cal', '', 'cal@example.org', 'open'],
    ['Dee', '[[org|Northwind]]', 'dee@example.org', 'done'],
  ],
  rowModified: [
    now.subtract(const Duration(days: 2)).millisecondsSinceEpoch,
    now.subtract(const Duration(days: 8)).millisecondsSinceEpoch,
    now.subtract(const Duration(days: 1)).millisecondsSinceEpoch,
    null,
    null,
  ],
);

TableData _twoColumnData({
  List<List<String>> rows = const [
    ['a1', 'b1'],
    ['a2', 'b2'],
  ],
  bool readOnly = false,
  bool canDeleteRows = true,
  bool fixedColumns = false,
  Map<int, String> lockedRows = const {},
}) => TableData(
  title: 'Two',
  columns: const [
    TableColumn('A', ColumnType.text),
    TableColumn('B', ColumnType.text),
  ],
  rows: rows,
  readOnly: readOnly,
  canDeleteRows: canDeleteRows,
  fixedColumns: fixedColumns,
  lockedRows: lockedRows,
);
