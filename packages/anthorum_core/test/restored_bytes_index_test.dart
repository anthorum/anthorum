import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/maintenance.dart';
import 'package:anthorum_core/scanner.dart';
import 'package:anthorum_core/storage.dart';

/// Reads `part_of` from the header text, like the Typst query would.
class _HeaderInspector implements TypstInspector {
  @override
  Future<List<TypstMetadataRecord>> inspect(TypstDocumentInput input) async {
    final m = RegExp(r'"part_of": \(([^)]*)\)').firstMatch(input.source);
    final ids = m == null
        ? <String>[]
        : RegExp(
            r'"([^"]+)"',
          ).allMatches(m.group(1)!).map((x) => x.group(1)!).toList();
    return [
      TypstMetadataRecord(
        label: '<tylog-note>',
        value: {
          'schema': 1,
          'entity': 'note',
          'id': 'p1',
          'title': 'Person',
          'kind': 'person',
          'properties': <String, Object?>{'part_of': ids},
        },
      ),
    ];
  }
}

String _note(String partOf) =>
    '#import "/_system/tylog.typ" as tylog\n// properties: ("part_of": ($partOf),)\n= Person\n';

void main() {
  for (final sameClock in [false, true]) {
    test(
      'a write that restores earlier bytes is indexed (same mtime: $sameClock)',
      () async {
        final root = await Directory.systemTemp.createTemp('anthorum_restore_');
        addTearDown(() => root.delete(recursive: true));
        final storage = LocalVaultStorage(root);
        final maintenance = VaultMaintenance(storage);
        final inspector = _HeaderInspector();
        const path = 'notes/p1.typ';
        final t0 = DateTime.utc(2026, 12, 2, 10, 0, 0);

        Future<List<String>> write(String partOf, int seconds) async {
          await storage.writeText(path, _note(partOf));
          await File(
            '${root.path}/$path',
          ).setLastModified(t0.add(Duration(seconds: sameClock ? 0 : seconds)));
          // markLocallyWritten: the app always lists the path as stale.
          final index = await maintenance.buildIndex(
            inspector: inspector,
            deviceId: 'dev',
            stale: {path},
          );
          return index.notesByPath[path]!.partOf;
        }

        expect(await write('"org-06",', 0), ['org-06']);
        expect(await write('"org-06", "org-01",', 30), ['org-06', 'org-01']);
        expect(await write('"org-06",', 60), ['org-06']);
      },
    );
  }
}
