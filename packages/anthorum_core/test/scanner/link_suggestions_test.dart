import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';
import '../support/timing.dart';

void main() {
    test(
    'suggestLinkTargets matches tags/citations/properties against note ids and titles',
    () {
      final index = VaultIndex(
        notesByPath: {
          'articles/new.typ': const NoteRef(
            id: 'md-new',
            path: 'articles/new.typ',
            title: 'New import',
            outgoingLinks: [],
            tags: ['PKM'],
            citations: ['old'],
            properties: {'related': 'Related Target'},
          ),
          'notes/pkm.typ': const NoteRef(
            id: 'PKM',
            path: 'notes/pkm.typ',
            title: 'PKM Concept',
            outgoingLinks: [],
          ),
          'articles/old.typ': const NoteRef(
            id: 'old',
            path: 'articles/old.typ',
            title: 'Old Note',
            outgoingLinks: [],
          ),
          'notes/related-target.typ': const NoteRef(
            id: 'related-target',
            path: 'notes/related-target.typ',
            title: 'Related Target',
            outgoingLinks: [],
          ),
          'notes/unrelated.typ': const NoteRef(
            id: 'unrelated',
            path: 'notes/unrelated.typ',
            title: 'Unrelated',
            outgoingLinks: [],
          ),
        },
        backlinksByTarget: const {},
      );

      final note = index.notesByPath['articles/new.typ']!;
      final targets = suggestLinkTargets(note, index);

      expect(targets, [
        'articles/old.typ',
        'notes/pkm.typ',
        'notes/related-target.typ',
      ]);
    },
  );

  test('suggestLinkTargets never suggests the note itself', () {
    final index = VaultIndex(
      notesByPath: {
        'articles/a.typ': const NoteRef(
          id: 'a',
          path: 'articles/a.typ',
          title: 'A',
          outgoingLinks: [],
          tags: ['a'],
        ),
      },
      backlinksByTarget: const {},
    );

    final note = index.notesByPath['articles/a.typ']!;
    expect(suggestLinkTargets(note, index), isEmpty);
  });

  test(
    'local graph includes pending links without duplicating accepted links',
    () {
      final index = VaultIndex(
        notesByPath: {
          for (final path in ['a.typ', 'b.typ', 'c.typ'])
            path: NoteRef(
              id: path,
              path: path,
              title: path,
              outgoingLinks: path == 'a.typ' ? ['b.typ'] : const [],
            ),
        },
        backlinksByTarget: const {
          'b.typ': ['a.typ'],
        },
      );
      final graph = buildLocalNoteGraph(
        index,
        'a.typ',
        pending: const [('a.typ', 'c.typ')],
      );
      expect(
        graph.edges.singleWhere((edge) => edge.to == 'c.typ').status,
        KnowledgeStatus.proposed,
      );
      final withAccepted = buildLocalNoteGraph(
        index,
        'a.typ',
        pending: const [('a.typ', 'b.typ')],
      );
      expect(
        withAccepted.edges.where((edge) => edge.to == 'b.typ'),
        hasLength(1),
      );
    },
  );

  test('batch suggestions match the per-note results', () {
    // Correctness half: sharing a resolver must not change what is suggested.
    const count = 50;
    final index = VaultIndex(
      notesByPath: {
        for (var i = 0; i < count; i++)
          'notes/n$i.typ': NoteRef(
            id: 'n$i',
            path: 'notes/n$i.typ',
            title: 'Note $i',
            outgoingLinks: const [],
            tags: ['n${(i + 1) % count}', 'Note ${(i + 2) % count}'],
          ),
      },
      backlinksByTarget: const {},
    );

    expect(suggestLinkTargetsForNotes(index.notes, index), {
      for (final note in index.notes)
        note.path: suggestLinkTargets(note, index),
    });
  });

  test('suggesting links for a whole vault stays linear', () {
    // Relink vault and the post-import auto-linker both used to loop over
    // suggestLinkTargets, which builds a whole-vault LinkResolver per call —
    // quadratic. On a real 1700-article vault that was ~1700 rebuilds of the same
    // four maps, tens of seconds of frozen UI for one menu tap.
    //
    // Sized so the margin is enormous rather than marginal, because a budget is
    // only as good as its separation: measured on a fast laptop the batch form
    // takes ~4 ms here while the per-note loop takes ~15 s. A 3 s budget is
    // ~1000x above linear and ~5x below quadratic, so neither faster hardware nor
    // a slow CI box can flip the verdict. (An earlier version used 2000 notes and
    // 5 s, which the quadratic form passed in 1.5 s on this machine — the ratio,
    // not the wall clock, is what has to be unambiguous.)
    const count = 6000;
    final index = VaultIndex(
      notesByPath: {
        for (var i = 0; i < count; i++)
          'notes/n$i.typ': NoteRef(
            id: 'n$i',
            path: 'notes/n$i.typ',
            title: 'Note $i',
            outgoingLinks: const [],
            // Points at its neighbour, so every note resolves to real work
            // rather than missing the maps entirely.
            tags: ['n${(i + 1) % count}'],
          ),
      },
      backlinksByTarget: const {},
    );

    final stopwatch = Stopwatch()..start();
    final suggestions = suggestLinkTargetsForNotes(index.notes, index);
    stopwatch.stop();

    expect(suggestions, hasLength(count));
    expect(suggestions['notes/n0.typ'], ['notes/n1.typ']);
    expect(stopwatch.elapsed, lessThan(timeLimit(const Duration(seconds: 3))));
  });
}
