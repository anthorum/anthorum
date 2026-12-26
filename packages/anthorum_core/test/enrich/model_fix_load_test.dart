import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test('proposal paths use the SHA-1 of the UTF-8 note path', () {
    expect(
      modelFixProposalPath('notes/a.typ'),
      '_system/format/proposals/f461baa702a69ae6a2fed71a945358d78a294a41.json',
    );
    expect(
      modelFixProposalPath('daily/2026/11/2026-11-05.typ'),
      endsWith('f8f5b2e3aad9b7a072c05e99d1ff87dcda826eae.json'),
    );
  });

  test('loads a valid proposal as the corresponding model finding', () async {
    final root = await Directory.systemTemp.createTemp('model-fix-load');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    const source = 'first\nsecond\n- broken\n';
    final proposal = <String, Object?>{
      'schema': 1,
      'path': 'notes/a.typ',
      'line': 3,
      'original': '- broken',
      'fix': '- fixed',
      'error': 'unclosed delimiter',
      'model': 'm',
      'content_sha': 'sha',
      'at': 'now',
    };
    await storage.writeText(
      '_system/format/proposals/f461baa702a69ae6a2fed71a945358d78a294a41.json',
      jsonEncode(proposal),
    );

    final findings = await loadModelFixes(storage, 'notes/a.typ', source);
    final expected = modelFixFinding(source, proposal)!;
    expect(findings, hasLength(1));
    expect(findings.single.code, expected.code);
    expect(findings.single.line, expected.line);
    expect(findings.single.original, expected.original);
    expect(findings.single.fix, expected.fix);
  });

  test(
    'missing, malformed, mismatched and stale proposals are ignored',
    () async {
      final root = await Directory.systemTemp.createTemp('model-fix-load');
      addTearDown(() => root.delete(recursive: true));
      final storage = LocalVaultStorage(root);
      const proposalPath =
          '_system/format/proposals/f461baa702a69ae6a2fed71a945358d78a294a41.json';
      const source = 'first\nsecond\n- broken\n';
      expect(await loadModelFixes(storage, 'notes/a.typ', source), isEmpty);

      await storage.writeText(proposalPath, '{invalid');
      expect(await loadModelFixes(storage, 'notes/a.typ', source), isEmpty);
      await storage.writeText(proposalPath, '[]');
      expect(await loadModelFixes(storage, 'notes/a.typ', source), isEmpty);

      Map<String, Object?> proposal({
        String path = 'notes/a.typ',
        String original = '- broken',
      }) => {
        'schema': 1,
        'path': path,
        'line': 3,
        'original': original,
        'fix': '- fixed',
        'error': 'unclosed delimiter',
        'model': 'm',
        'content_sha': 'sha',
        'at': 'now',
      };
      await storage.writeText(
        proposalPath,
        jsonEncode(proposal(path: 'notes/other.typ')),
      );
      expect(await loadModelFixes(storage, 'notes/a.typ', source), isEmpty);
      await storage.writeText(
        proposalPath,
        jsonEncode(proposal(original: '- changed')),
      );
      expect(await loadModelFixes(storage, 'notes/a.typ', source), isEmpty);
    },
  );
}
