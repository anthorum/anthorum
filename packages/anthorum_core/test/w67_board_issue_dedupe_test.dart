import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

NoteRef _note(String id, {String kind = 'note'}) => NoteRef(
  id: id,
  path: 'notes/$id.typ',
  title: id,
  outgoingLinks: const [],
  kind: kind,
);

IssueRef _issue(String marker, int line, {String path = 'daily/d.typ'}) =>
    IssueRef(
      notePath: path,
      line: line,
      text: '- line $line',
      projectId: 'p',
      marker: marker,
    );

void main() {
  test('one source line under two markers is one issue (W67.A1-4)', () {
    final notes = [_note('p', kind: 'project')];
    final index = VaultIndex(
      notesByPath: {for (final n in notes) n.path: n},
      backlinksByTarget: const {},
      issues: [_issue('tylog', 1), _issue('fixit', 1), _issue('fixit', 2)],
    );
    expect(boardCounts(index)['p']!.issues, 2);
    expect(issuesForEntity('p', index).map((i) => i.line).toList(), [1, 2]);
  });

  test('same line number in different notes stays separate', () {
    final notes = [_note('p', kind: 'project')];
    final index = VaultIndex(
      notesByPath: {for (final n in notes) n.path: n},
      backlinksByTarget: const {},
      issues: [
        _issue('a', 1),
        _issue('a', 1, path: 'daily/e.typ'),
      ],
    );
    expect(boardCounts(index)['p']!.issues, 2);
    expect(issuesForEntity('p', index), hasLength(2));
  });
}
