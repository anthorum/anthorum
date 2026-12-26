import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/typst_compile.dart';

String note(Map<String, Object?> properties) => replaceNoteHeader(
  '',
  NoteMetadataDraft(
    id: 'p1',
    title: 'Mara',
    kind: 'person',
    properties: properties,
  ),
);

void main() {
  const titles = [
    'Northwind Labs',
    'Smith, John | News',
    'Say "hi" \\ now',
    'A [x] the `ls` tool // end',
  ];

  for (final title in titles) {
    final value = [entityLinkText('org1', title)];
    final source = note({'organization': value});

    testWidgets('list link compiles: $title', (tester) async {
      await expectTypstCompiles(tester, source);
    });

    test('list link scans to its id: $title', () {
      final links = scanNote('notes/mara.typ', source).outgoingLinks;
      expect(links, contains('org1'));
      expect(links.where((link) => link.startsWith('org1')), ['org1']);
    });

    test('list link survives the header reader: $title', () {
      expect(
        scanNote('notes/mara.typ', source).properties['organization'],
        value,
      );
    });

    test('formatter preserves the header link: $title', () {
      final findings = pageFormatFindings(source, suggestTarget: (_) => 'zz');
      final formatted = applyPageFixes(source, findings).$1;
      final end = source.indexOf('\n)') + 2;
      expect(end, greaterThan(1));
      expect(formatted.substring(0, end), source.substring(0, end));
    });
  }

  testWidgets('single-value link compiles and survives scanning', (
    tester,
  ) async {
    final value = entityLinkText('org1', 'Northwind Labs');
    final source = note({'employer': value});
    await expectTypstCompiles(tester, source);
    final scanned = scanNote('notes/mara.typ', source);
    expect(scanned.outgoingLinks, contains('org1'));
    expect(scanned.outgoingLinks.where((link) => link.startsWith('org1')), [
      'org1',
    ]);
    expect(scanned.properties['employer'], value);
  });

  testWidgets('adding multiple links preserves original lines', (tester) async {
    // The header keeps all properties on one line, so that line changes and
    // every other line must stay as it was.
    final source = note({'email': 'mara@example.org'});
    final result = replaceNoteProperty(
      source,
      'organization',
      storedValue(
        '[[org1|Northwind Labs]], [[org2|Harbor Press]]',
        const TableColumn('organization', ColumnType.entity, multiple: true),
      ),
    );
    await expectTypstCompiles(tester, result);
    expect(
      scanNote('notes/mara.typ', result).outgoingLinks,
      containsAll(['org1', 'org2']),
    );
    final before = source.split('\n');
    final after = result.split('\n');
    expect(after.length, before.length);
    for (var i = 0; i < before.length; i++) {
      if (before[i].trimLeft().startsWith('properties:')) {
        expect(after[i], contains('"email": "mara@example.org"'));
        expect(after[i], contains('"[[org1|Northwind Labs]]"'));
        expect(after[i], contains('"[[org2|Harbor Press]]"'));
      } else {
        expect(after[i], before[i], reason: 'line ${i + 1} changed');
      }
    }
  });
}
