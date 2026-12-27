import 'dart:collection';

import 'package:anthorum/github/send_issue.dart';
import 'package:anthorum/index_views.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';

/// Counts the walks over all notes.
class _Notes extends MapBase<String, NoteRef> {
  final _of = <String, NoteRef>{};
  var walks = 0;
  @override
  NoteRef? operator [](Object? key) => _of[key];
  @override
  void operator []=(String key, NoteRef value) => _of[key] = value;
  @override
  NoteRef? remove(Object? key) => _of.remove(key);
  @override
  void clear() => _of.clear();
  @override
  Iterable<String> get keys {
    walks++;
    return _of.keys;
  }
}

NoteRef _note(
  String id, {
  String? repo,
  List<String> aliases = const [],
  List<String> partOf = const [],
}) => NoteRef(
  id: id,
  path: 'notes/$id.typ',
  title: 'Title $id',
  aliases: aliases,
  partOf: partOf,
  properties: {'github': ?repo},
  outgoingLinks: const [],
);

IssueRef _issue(String project) => IssueRef(
  notePath: 'notes/log.typ',
  line: 1,
  text: 'Broken',
  marker: 'bug',
  projectId: project,
);

void main() {
  test('the cards of a board walk the notes once', () {
    final notes = _Notes();
    for (final note in [
      _note('app', repo: 'example/app', aliases: ['The app']),
      _note('part', partOf: ['Title app']),
      _note('alone'),
    ]) {
      notes[note.path] = note;
    }
    final index = VaultIndex(notesByPath: notes, backlinksByTarget: {});
    expect(
      [
        for (final project in ['app', 'The app', 'part', 'alone', 'none'])
          issueGithubRepo(_issue(project), index),
      ],
      ['example/app', 'example/app', 'example/app', null, null],
    );
    expect(notes.walks, 1);
    // A repository written in the page counts after the next scan.
    notes['notes/alone.typ'] = _note('alone', repo: 'example/alone');
    index.viewsChanged();
    expect(issueGithubRepo(_issue('alone'), index), 'example/alone');
  });
}
