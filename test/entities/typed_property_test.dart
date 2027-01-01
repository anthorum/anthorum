import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/table/typed_property.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

void main() {
  const path = 'notes/test.typ';

  String note(Map<String, Object?> properties) => replaceNoteHeader(
    '#let body = "unchanged"',
    NoteMetadataDraft(
      id: 'test',
      title: 'Test',
      kind: 'note',
      properties: properties,
    ),
  );

  Future<void> expectValidTypst(String source) async {
    final dir = await Directory.systemTemp.createTemp('typed_property_');
    addTearDown(() => deleteTempDir(dir));
    await Directory('${dir.path}/_system').create();
    await File('typst/tylog/lib.typ').copy('${dir.path}/_system/tylog.typ');
    await File('${dir.path}/a.typ').writeAsString(
      '#import "/_system/tylog.typ" as tylog\n$source',
    );
    final result = await Process.run('typst', [
      'compile', '--root', dir.path, '${dir.path}/a.typ', '${dir.path}/a.pdf',
    ]);
    expect(result.exitCode, 0, reason: result.stderr.toString());
  }

  test('writes a number and leaves every other source character unchanged', () async {
    final source = note({'year': 2024, 'title_extra': 'kept'});
    final changed = applyTypedProperty(
      source, path, const TableColumn('year', ColumnType.number), '2025',
    );
    expect(changed, source.replaceFirst('"year": 2024', '"year": 2025'));
    expect(scanNote(path, changed).properties['year'], 2025);
    await expectValidTypst(changed);
  });

  test('the short page of a project in its own box is locked in a table', () {
    String? lock(Map<String, Object?> properties) =>
        noteLockReason(scanNote(path, note(properties)), const {});
    expect(lock({'own_vault': 'shed-1'}), 'own-box');
    expect(lock({'year': 2024}), isNull);
  });

  test('writes a multi-select value as a list', () async {
    final changed = applyTypedProperty(
      note({'tags': ['a', 'b']}), path,
      const TableColumn('tags', ColumnType.multiSelect, multiple: true), 'a, c',
    );
    expect(scanNote(path, changed).properties['tags'], ['a', 'c']);
    await expectValidTypst(changed);
  });

  test('writes checkbox as boolean false', () async {
    final changed = applyTypedProperty(
      note({'enabled': true}), path,
      const TableColumn('enabled', ColumnType.checkbox), 'false',
    );
    expect(scanNote(path, changed).properties['enabled'], false);
    await expectValidTypst(changed);
  });

  test('empty text removes the property and keeps others', () async {
    final changed = applyTypedProperty(
      note({'remove_me': 'old', 'keep': 'yes'}), path,
      const TableColumn('remove_me', ColumnType.text), '',
    );
    expect(scanNote(path, changed).properties, {'keep': 'yes'});
    await expectValidTypst(changed);
  });

  test('adds a missing text property as a string', () async {
    final changed = applyTypedProperty(
      note({'keep': 'yes'}), path,
      const TableColumn('new_value', ColumnType.text), 'hello',
    );
    expect(scanNote(path, changed).properties['new_value'], 'hello');
    await expectValidTypst(changed);
  });

  test('does not change read-only columns', () {
    final source = note({'year': 2024});
    expect(
      applyTypedProperty(
        source, path,
        const TableColumn('year', ColumnType.number, readOnly: true), '2025',
      ),
      source,
    );
  });

  test('a list keeps the values the field did not show yet', () {
    const source =
        '#show: tylog.note.with(id: "a", title: "A", kind: "person", '
        'properties: ("langs": ("en", "pt",),))\n';
    const column = TableColumn('langs', ColumnType.multiSelect, multiple: true);
    List<Object?> langs(String before, String after) =>
        scanNote(
              'notes/a.typ',
              applyListChange(source, 'notes/a.typ', column, before, after),
            ).properties['langs']
            as List<Object?>;

    expect(langs('en', 'en, de'), ['en', 'pt', 'de']);
    expect(langs('en', ''), ['pt']);
    expect(langs('en, pt', 'pt'), ['pt']);
  });
}
