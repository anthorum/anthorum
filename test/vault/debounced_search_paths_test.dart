import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_ui/ds/debounced_search_paths.dart';

void main() {
  testWidgets('a late answer to an older query is dropped', (tester) async {
    final answers = <String, Completer<Set<String>>>{};
    var changes = 0;
    final search = DebouncedSearchPaths(
      search: (query) => (answers[query] = Completer()).future,
      onChanged: () => changes++,
    );
    addTearDown(search.dispose);

    search.update('no');
    search.update(' note ');
    await tester.pump(const Duration(milliseconds: 250));
    expect(answers.keys, ['note']); // one question per pause in typing

    search.update('notebook');
    await tester.pump(const Duration(milliseconds: 250));
    answers['notebook']!.complete({'notes/new.typ'});
    await tester.pump();
    expect(search.paths, {'notes/new.typ'});
    answers['note']!.complete({'notes/old.typ'});
    await tester.pump();
    expect(search.paths, {'notes/new.typ'});
    expect(changes, 1);

    // The hits of another query are wrong for this one.
    search.update('broken');
    await tester.pump(const Duration(milliseconds: 250));
    answers['broken']!.completeError(StateError('stopped'));
    await tester.pump();
    expect(search.paths, isEmpty);
    expect(changes, 2);

    // An empty field clears them too.
    search.update('note');
    await tester.pump(const Duration(milliseconds: 250));
    answers['note']!.complete({'notes/old.typ'});
    await tester.pump();
    search.update('');
    expect(search.paths, isEmpty);
    expect(changes, 4);
  });
}
