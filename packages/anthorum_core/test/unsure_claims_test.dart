import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

Claim _c(String sure, String by, {List<String>? maybe, String? quote}) => Claim(
  s: 'paper',
  r: 'mentions',
  o: sure == 'ambiguous' ? '?Ada' : 'ada',
  src: ClaimSource(id: 'paper', line: 3, quote: quote),
  by: by,
  sure: sure,
  why: sure == 'extracted' ? null : 'unsure',
  maybe: maybe,
  at: '2026-12-21',
);

void main() {
  test('held and model-ambiguous claims wait in Problems (GF.6)', () {
    final index = VaultIndex(
      notesByPath: {
        'notes/paper.typ': const NoteRef(
          id: 'paper',
          path: 'notes/paper.typ',
          title: 'Paper',
          outgoingLinks: [],
        ),
      },
      backlinksByTarget: const {},
    );
    final rows = unsureClaimProblems([
      (file: 'f', claim: _c('extracted', 'model:x')),
      (file: 'f', claim: _c('held', 'model:x', quote: 'Ada said')),
      (file: 'f', claim: _c('ambiguous', 'model:x', maybe: ['ada-1', 'ada-2'])),
      (file: 'f', claim: _c('ambiguous', 'parser:repo-map@4', maybe: ['a'])),
    ], index: index);
    expect(rows.map((p) => p.code), ['unsure-claim', 'unsure-claim']);
    expect(rows.first.subject, 'notes/paper.typ');
    expect(rows.first.fix, 'Held · model:x · unsure · “Ada said” · line 3');
    expect(rows.last.fix, startsWith('Could be ada-1, ada-2 · model:x'));
    expect(problemTitles, contains('unsure-claim'));
  });

  test('no claim files: no rows', () async {
    final dir = await Directory.systemTemp.createTemp('unsure_claims_');
    addTearDown(() => dir.delete(recursive: true));
    expect(
      unsureClaimProblems(await readVaultClaims(LocalVaultStorage(dir))),
      isEmpty,
    );
  });
}
