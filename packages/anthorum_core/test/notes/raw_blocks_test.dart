import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

/// Refuses to read one path.
class _Gone extends LocalVaultStorage {
  _Gone(super.root, this.path);
  final String path;

  @override
  Future<Uint8List> readBytes(String path) => path == this.path
      ? throw PathNotFoundException(path, const OSError())
      : super.readBytes(path);
}

void main() {
  group('sections and raw blocks (24.10)', () {
    test('a one-line raw block hides nothing after it', () {
      const source = '= A\n```sh ls```\n== Plan\nold\n== Next\nkeep\n';
      expect(noteSectionLevel(source, 'Plan'), 2);
      expect(
        replaceNoteSection(source, 'Plan', 'new'),
        '= A\n```sh ls```\n== Plan\n\nnew\n\n== Next\nkeep\n',
      );
    });

    test('a shorter fence inside a longer block does not close it', () {
      const block = '````\n```\n== Plan\n```\n````\n';
      expect(noteSectionLevel('= A\n$block', 'Plan'), isNull);
      expect(
        replaceNoteSection('$block== Plan\nold\n', 'Plan', 'new'),
        '$block== Plan\n\nnew\n',
      );
    });

    test('page parts follow the same rule', () {
      final parts = pageParts(
        '```sh ls```\n= One\n````\n```\n= No\n````\n= Two',
      );
      expect([for (final part in parts) part.heading], ['One', 'Two']);
    });
  });

  test('a dead link shown as an example is not repaired (24.3)', () {
    const link = '#tylog.ref-note("old")[Old]';
    final source =
        '#import "/_system/tylog.typ" as tylog\n'
        '#show: tylog.note.with(id: "a", title: "A")\n\n'
        'Write `$link` here.\n\n```\n$link\n```\n\n// $link\n\nLive: $link\n';
    final findings = pageFormatFindings(
      source,
      linkResolves: (_) => false,
      suggestTarget: (_) => 'new',
    ).where((finding) => finding.code == 'dangling-link');
    expect(
      [for (final finding in findings) finding.fix],
      ['Live: #tylog.ref-note("new")[Old]'],
    );
  });

  test('a copy gone since the scan does not stop the others (21.11)', () async {
    final root = await Directory.systemTemp.createTemp('duplicate_gone_');
    addTearDown(() => root.delete(recursive: true));
    const text =
        '#import "/_system/tylog.typ" as tylog\n'
        '#show: tylog.note.with(id: "x", title: "X")\n= X\n';
    final storage = LocalVaultStorage(root);
    for (final name in ['x', 'x 2', 'x 23']) {
      await storage.writeText('notes/$name.typ', text);
    }
    final index = await scanVaultStorage(storage);
    expect(await giveDuplicateIdsNewIds(_Gone(root, 'notes/x 2.typ'), index), [
      'notes/x 23.typ',
    ]);
  });
}
