import 'dart:io';
import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test(
    'code lines and a project matching itself are not issues (W67.A1-1)',
    () async {
      final dir = await Directory.systemTemp.createTemp('issue-classifier');
      addTearDown(() => dir.delete(recursive: true));
      final storage = LocalVaultStorage(dir);
      await storage.writeText(
        '_system/settings/ai.json',
        '{"tasks":{"enrich":{"markers":["tylog","fixit"]}}}',
      );
      await storage.writeText(
        'notes/tylog.typ',
        '#show: tylog.note.with(id: "tylog", title: "TyLog", kind: "project")',
      );
      await storage.writeText(
        'notes/fixit.typ',
        '#show: tylog.note.with(id: "fixit", title: "fixit")',
      );
      await storage.writeText(
        'daily/2026-01-01.typ',
        '#import "/_system/tylog.typ" as tylog\n'
            '- #tylog.task(id: "x", text: "t")\n'
            '- Just TyLog thing\n'
            '- #tylog.ref-note("tylog")[TyLog] #tylog.ref-note("fixit")[fixit] broke\n'
            '- fixit TyLog crashes\n',
      );
      final index = await scanVaultStorage(storage);
      expect(
        index.issues
            .map((i) => '${i.line}:${i.marker}:${i.projectId}')
            .toList(),
        ['4:fixit:tylog', '5:fixit:tylog'],
      );
    },
  );
}
