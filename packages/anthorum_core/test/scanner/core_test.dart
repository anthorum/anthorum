import 'dart:async';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/timing.dart';

void main() {
  test('Format v1 and legacy records decode to the same values', () {
    final v1 = decodeAnthorumMetadataRecords(const [
      TypstMetadataRecord(
        label: '<tylog-note>',
        value: {'schema': 1, 'entity': 'note', 'id': 'n1', 'title': 'Note'},
      ),
      TypstMetadataRecord(
        label: '<tylog-tag>',
        value: {'schema': 1, 'entity': 'tag', 'name': 'core'},
      ),
    ]);
    final legacy = decodeAnthorumMetadataRecords(const [
      TypstMetadataRecord(
        label: '<tylog-note>',
        value: {'id': 'n1', 'title': 'Note'},
      ),
      TypstMetadataRecord(label: '<tylog-tag>', value: 'core'),
    ]);

    expect(v1.note?['id'], legacy.note?['id']);
    expect(v1.tags, legacy.tags);
  });

  test('records of the published anthorum package read like the vault ones', () {
    final decoded = decodeAnthorumMetadataRecords(const [
      TypstMetadataRecord(
        label: '<anthorum-note>',
        value: {
          'schema': 1,
          'entity': 'note',
          'id': 'n1',
          'title': 'Note',
          'kind': 'note',
        },
      ),
      TypstMetadataRecord(
        label: '<anthorum-link>',
        value: {'schema': 1, 'entity': 'link', 'target': 'n2'},
      ),
      TypstMetadataRecord(
        label: '<anthorum-task>',
        value: {'schema': 1, 'entity': 'task', 'id': 't1', 'text': ''},
      ),
    ]);

    expect(decoded.note?['id'], 'n1');
    expect(decoded.links, ['n2']);
    expect(decoded.tasks.single['id'], 't1');
    // Checked like any other record: a task without text is a problem.
    expect(
      decoded.problems.map((problem) => problem.code),
      contains('invalid-metadata-required-field'),
    );
  });

  test(
    'scanVaultStorage queries once and matches fallback index content',
    () async {
      final root = await Directory.systemTemp.createTemp('anthorum_core_scan_');
      addTearDown(() => root.delete(recursive: true));
      final storage = LocalVaultStorage(root);
      await storage.writeText(
        'notes/a.typ',
        '''#show: tylog.note.with(id: "a", title: "A", tags: ("core",))
#tylog.ref-note("b")[B]
''',
      );
      await storage.writeText(
        'notes/b.typ',
        '#show: tylog.note.with(id: "b", title: "B")',
      );
      final inspector = _SourceInspector();

      final inspected = await scanVaultStorage(storage, inspector: inspector);
      final fallback = await scanVaultStorage(storage);

      expect(inspector.calls, 2);
      expect(inspected.backlinksByTarget, fallback.backlinksByTarget);
      expect(_stableNotes(inspected), _stableNotes(fallback));
    },
  );

  test('fallback note preserves custom header properties', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_core_props_');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    await storage.writeText('notes/entity.typ', '''#show: tylog.note.with(
  id: "entity",
  title: "Entity",
  properties: ("email": "a@b.com", "rating": "4"),
)''');

    final index = await scanVaultStorage(storage);

    final note = index.notes.singleWhere(
      (note) => note.path == 'notes/entity.typ',
    );
    expect(note.properties['email'], 'a@b.com');
    expect(note.properties['rating'], '4');
  });

  test('failed inspection retains task custom properties', () async {
    final root = await Directory('.dart_tool').createTemp('task-properties-');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    await storage.writeText(
      'notes/a.typ',
      '#show: tylog.note.with(id: "a", title: "A")\n'
          '#tylog.task(id: "t", text: "Call", properties: (owner: "Ada", "estimate": 3, enabled: true,))',
    );
    final index = await scanVaultStorage(
      storage,
      inspector: _FailingInspector(),
    );
    expect(index.tasks.single.properties, {
      'owner': 'Ada',
      'estimate': 3,
      'enabled': true,
    });
  });

  test('inspector failure warns and retains fallback backlinks', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_core_bad_');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    await storage.writeText(
      'notes/bad.typ',
      '#show: tylog.note.with(id: "bad", title: "Bad"\n'
          '#tylog.ref-note("target")[Target]',
    );

    final index = await scanVaultStorage(
      storage,
      inspector: _FailingInspector(),
    );

    expect(index.notes.single.metadataSource, 'fallback-inspected');
    expect(index.notes.single.outgoingLinks, ['target']);
    final problem = index.problems.singleWhere(
      (problem) => problem.code == 'metadata-query-failed',
    );
    expect(problem.message, "A page's formatting couldn't be read.");
    expect(
      problem.detail,
      'Typst metadata query failed: Bad state: fixture does not compile',
    );
    expect(
      VaultIndex.fromJson(index.toJson()).problems
          .singleWhere((problem) => problem.code == 'metadata-query-failed')
          .detail,
      problem.detail,
    );
  });

  test(
    'a single hung note times out but does not poison later notes',
    () async {
      final root = await Directory.systemTemp.createTemp('anthorum_core_hang_');
      final previousTimeout = typstInspectTimeout;
      typstInspectTimeout = const Duration(milliseconds: 100);
      addTearDown(() async {
        typstInspectTimeout = previousTimeout;
        await root.delete(recursive: true);
      });
      final storage = LocalVaultStorage(root);
      await storage.writeText(
        'notes/poison.typ',
        '#show: tylog.note.with(id: "poison", title: "Poison")',
      );
      await storage.writeText(
        'notes/fine.typ',
        '#show: tylog.note.with(id: "fine", title: "Fine")',
      );
      // Sorted after poison.typ: a lone transient timeout must not poison
      // the rest of the pass — this note should still be queried
      // successfully by the delegate.
      await storage.writeText(
        'notes/z-after.typ',
        '#show: tylog.note.with(id: "z", title: "After")',
      );
      final inspector = _HangingInspector('notes/poison.typ');

      final index = await scanVaultStorage(
        storage,
        inspector: inspector,
      ).timeout(const Duration(seconds: 10));

      expect(index.notes, hasLength(3));
      expect(
        index.problems
            .where((problem) => problem.code == 'metadata-query-failed')
            .map((problem) => problem.subject),
        ['notes/poison.typ'],
      );
      // All three notes went through the inspector: one timeout does not
      // drop it for the rest of the pass.
      expect(inspector.queried, [
        'notes/fine.typ',
        'notes/poison.typ',
        'notes/z-after.typ',
      ]);
      // z-after.typ was queried successfully by the delegate, so it is
      // neither a fallback note nor a failed query.
      expect(
        index.problems.where(
          (problem) => problem.subject == 'notes/z-after.typ',
        ),
        isEmpty,
      );
    },
  );

  test('sustained consecutive timeouts still abandon the worker for the rest '
      'of the pass', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_core_wedge_');
    final previousTimeout = typstInspectTimeout;
    final previousMaxConsecutive = maxConsecutiveInspectTimeouts;
    typstInspectTimeout = const Duration(milliseconds: 100);
    maxConsecutiveInspectTimeouts = 2;
    addTearDown(() async {
      typstInspectTimeout = previousTimeout;
      maxConsecutiveInspectTimeouts = previousMaxConsecutive;
      await root.delete(recursive: true);
    });
    final storage = LocalVaultStorage(root);
    for (var i = 0; i < 4; i++) {
      await storage.writeText(
        'notes/n$i.typ',
        '#show: tylog.note.with(id: "n$i", title: "N$i")',
      );
    }
    // Hangs on every note: with the threshold at 2, the first two notes
    // each record their own timeout before the worker is abandoned; the
    // remaining notes then fall back without ever being queried.
    final inspector = _HangingInspector('', matchAll: true);

    final index = await scanVaultStorage(
      storage,
      inspector: inspector,
    ).timeout(const Duration(seconds: 10));

    expect(index.notes, hasLength(4));
    expect(
      index.problems.where(
        (problem) => problem.code == 'metadata-query-failed',
      ),
      isNotEmpty,
    );
    expect(
      index.problems.where((problem) => problem.code == 'metadata-fallback'),
      isNotEmpty,
    );
  });

  test(
    'a wedged recoverable worker is rebuilt so the rest of the pass is queried',
    () async {
      final root = await Directory.systemTemp.createTemp('anthorum_core_recov_');
      final previousTimeout = typstInspectTimeout;
      final previousMaxConsecutive = maxConsecutiveInspectTimeouts;
      typstInspectTimeout = const Duration(milliseconds: 100);
      maxConsecutiveInspectTimeouts = 2;
      addTearDown(() async {
        typstInspectTimeout = previousTimeout;
        maxConsecutiveInspectTimeouts = previousMaxConsecutive;
        await root.delete(recursive: true);
      });
      final storage = LocalVaultStorage(root);
      for (var i = 0; i < 4; i++) {
        await storage.writeText(
          'notes/n$i.typ',
          '#show: tylog.note.with(id: "n$i", title: "N$i")',
        );
      }
      // Wedges until recovery: n0/n1 time out (threshold 2), then the worker
      // is rebuilt once and n2/n3 query cleanly — no more fallbacks after the
      // wedge, unlike the non-recoverable case which strands the whole tail.
      final inspector = _RecoverableHangingInspector();

      final index = await scanVaultStorage(
        storage,
        inspector: inspector,
      ).timeout(const Duration(seconds: 10));

      expect(inspector.recoverCount, 1);
      // The two tail notes recovered — queried, not fallback.
      final tailProblems = index.problems
          .where(
            (p) => p.subject == 'notes/n2.typ' || p.subject == 'notes/n3.typ',
          )
          .toList();
      expect(tailProblems, isEmpty);
      // Only the two pre-recovery notes remained as query failures.
      expect(
        index.problems.where((p) => p.code == 'metadata-query-failed'),
        hasLength(2),
      );
    },
  );

  test(
    'a fallback note is re-inspected once a healthy inspector is available',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'anthorum_core_reinspect_',
      );
      final previousTimeout = typstInspectTimeout;
      final previousMaxConsecutive = maxConsecutiveInspectTimeouts;
      typstInspectTimeout = const Duration(milliseconds: 100);
      // A single timeout must still be able to wedge the worker for a whole
      // pass (the scenario this test cares about), so drop the threshold to
      // 1 rather than relying on several consecutive timeouts.
      maxConsecutiveInspectTimeouts = 1;
      addTearDown(() async {
        typstInspectTimeout = previousTimeout;
        maxConsecutiveInspectTimeouts = previousMaxConsecutive;
        await root.delete(recursive: true);
      });
      final storage = LocalVaultStorage(root);
      await storage.writeText(
        'notes/poison.typ',
        '#show: tylog.note.with(id: "poison", title: "Poison")',
      );
      // Sorted after poison.typ: the dead-inspector shortcut skips a real
      // query and falls back to legacy parsing, recording the flood-causing
      // 'metadata-fallback' problem this fix is about.
      await storage.writeText(
        'notes/z-after.typ',
        '#show: tylog.note.with(id: "z", title: "After")',
      );

      final first = await scanVaultStorage(
        storage,
        inspector: _HangingInspector('notes/poison.typ'),
      ).timeout(const Duration(seconds: 10));
      expect(
        first.problems
            .where((problem) => problem.code == 'metadata-fallback')
            .map((problem) => problem.subject),
        contains('notes/z-after.typ'),
      );

      // Same fingerprints (files untouched) but this pass's inspector is
      // healthy — the uninspected cached fallback note must not shortcut past
      // it. The poison note is retried too: it hung because the *worker* hung,
      // and that is exactly the case a permanent marker would have made
      // permanent. Both recover in one pass.
      final healthyInspector = _SourceInspector();
      final second = await scanVaultStorage(
        storage,
        inspector: healthyInspector,
        previous: first,
      );

      expect(healthyInspector.calls, 2);
      expect(
        second.problems.where((problem) => problem.code == 'metadata-fallback'),
        isEmpty,
      );
    },
  );

  test(
    'a note with no managed header is not a failure, and is not retried',
    () async {
      // Six of the seven fallbacks in the real vault are hand-written dailies:
      // the query ran, succeeded, and found no metadata because there is none to
      // find. Marking that the same way as a *failed* inspection would have the
      // retry recompile them on every scan forever, for an answer that cannot
      // change while the bytes do not.
      final root = await Directory.systemTemp.createTemp('anthorum_core_bare_');
      addTearDown(() => root.delete(recursive: true));
      final storage = LocalVaultStorage(root);
      await storage.writeText('daily/2026-08-20.typ', 'a hand-written day\n');

      final inspector = _EmptyInspector();
      final first = await scanVaultStorage(storage, inspector: inspector);
      expect(inspector.calls, 1);
      expect(first.notes.single.metadataSource, 'no-metadata');

      final second = _EmptyInspector();
      await scanVaultStorage(storage, inspector: second, previous: first);
      expect(second.calls, 0, reason: 'nothing to learn from asking again');
    },
  );

  test('a failed inspection is retried, so it is not permanent', () async {
    // The marker was written to mean "try again", and nothing consumed it: a
    // note the engine failed on once - a wedged worker, a timeout under load -
    // stayed a fallback until someone edited it or rebuilt the index by hand.
    final root = await Directory.systemTemp.createTemp(
      'anthorum_core_inspected_fallback_',
    );
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    await storage.writeText(
      'notes/a.typ',
      '#show: tylog.note.with(id: "a", title: "A")',
    );
    final first = await scanVaultStorage(
      storage,
      inspector: _FailingInspector(),
    );
    expect(first.notes.single.metadataSource, 'fallback-inspected');

    final healthyInspector = _SourceInspector();
    final second = await scanVaultStorage(
      storage,
      inspector: healthyInspector,
      previous: first,
    );

    expect(healthyInspector.calls, 1, reason: 'the same bytes are retried');
    expect(second.notes.single.metadataSource, 'typst-query');
    expect(
      second.problems.where((problem) => problem.code == 'metadata-fallback'),
      isEmpty,
      reason: 'and the problem it raised is gone',
    );
  });

  test('`properties: ()` is an empty list in Typst, and means none', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_core_empty_');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    await storage.writeText(
      'notes/a.typ',
      '#show: tylog.note.with(id: "a", title: "A", properties: ())',
    );
    final index = await scanVaultStorage(
      storage,
      inspector: _EmptyPropertiesInspector(),
    );
    expect(index.notes.single.metadataSource, 'typst-query');
    expect(index.notes.single.properties, isEmpty);
    expect(index.problems, isEmpty);
  });

  test('a peer\'s failed inspection is not adopted as this device\'s', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_core_donor_fail_');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    await storage.writeText(
      'notes/a.typ',
      '#show: tylog.note.with(id: "a", title: "A")',
    );
    final peer = await scanVaultStorage(storage, inspector: _FailingInspector());
    expect(peer.notes.single.metadataSource, 'fallback-inspected');

    final healthy = _SourceInspector();
    final index = await scanVaultStorage(
      storage,
      inspector: healthy,
      donor: peer,
    );

    expect(healthy.calls, 1);
    expect(index.notes.single.metadataSource, 'typst-query');
    expect(index.problems.where((p) => p.code == 'metadata-fallback'), isEmpty);
  });

  test('a link to a calendar event note resolves', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_core_events_');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    await storage.writeText(
      'events/2026/11/e1.typ',
      '#show: tylog.note.with(id: "e1", title: "Class", kind: "event")',
    );
    await storage.writeText(
      'daily/2026/11/2026-11-30.typ',
      '#show: tylog.note.with(id: "2026-11-30", title: "Day")\n'
          '#tylog.ref-note("e1")[Class]',
    );
    final index = await scanVaultStorage(storage, inspector: _SourceInspector());
    expect(index.problems.where((p) => p.code == 'broken-link'), isEmpty);
  });

  test(
    'but only a few per scan, so a broken vault cannot pin the CPU',
    () async {
      // The reason it was never retried at all: a vault with hundreds of
      // genuinely broken notes would spend the whole budget recompiling them
      // every scan and never upgrade a never-inspected one. The retry gets its
      // own small slice instead of the whole cap.
      final root = await Directory.systemTemp.createTemp(
        'anthorum_core_retry_cap_',
      );
      addTearDown(() => root.delete(recursive: true));
      final storage = LocalVaultStorage(root);
      for (var i = 0; i < maxFailedReinspectionsPerScan + 4; i++) {
        await storage.writeText(
          'notes/n$i.typ',
          '#show: tylog.note.with(id: "n$i", title: "N$i")',
        );
      }

      final first = await scanVaultStorage(
        storage,
        inspector: _FailingInspector(),
      );
      expect(
        first.notes.every((n) => n.metadataSource == 'fallback-inspected'),
        isTrue,
      );

      final healthy = _SourceInspector();
      final second = await scanVaultStorage(
        storage,
        inspector: healthy,
        previous: first,
      );

      expect(healthy.calls, maxFailedReinspectionsPerScan);
      expect(
        second.notes.where((n) => n.metadataSource == 'typst-query'),
        hasLength(maxFailedReinspectionsPerScan),
        reason: 'the rest wait for the next scan',
      );
    },
  );

  test('editing an inspected fallback triggers a fresh inspection', () async {
    final root = await Directory.systemTemp.createTemp(
      'anthorum_core_edited_inspected_fallback_',
    );
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    await storage.writeText(
      'notes/a.typ',
      '#show: tylog.note.with(id: "a", title: "A")',
    );
    final first = await scanVaultStorage(storage, inspector: _EmptyInspector());
    await storage.writeText(
      'notes/a.typ',
      '#show: tylog.note.with(id: "a", title: "Changed")',
    );
    final healthyInspector = _SourceInspector();

    final second = await scanVaultStorage(
      storage,
      inspector: healthyInspector,
      previous: first,
    );

    expect(healthyInspector.calls, 1);
    expect(second.notes.single.title, 'Changed');
    expect(second.notes.single.metadataSource, 'typst-query');
  });

  test('inspection files exclude other note sources', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_core_files_');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    await storage.writeText(
      'notes/a.typ',
      '#show: tylog.note.with(id: "a", title: "A")',
    );
    await storage.writeText(
      'articles/big.typ',
      '#show: tylog.note.with(id: "big", title: "Big")',
    );
    await storage.writeText('_system/tylog.typ', '// helper');
    await storage.writeBytes('files/photo.jpg', [1, 2, 3]);
    final inspector = _FileCapturingInspector();

    await scanVaultStorage(storage, inspector: inspector);

    expect(inspector.fileKeys, contains('_system/tylog.typ'));
    expect(inspector.fileKeys, contains('files/photo.jpg'));
    expect(inspector.fileKeys, isNot(contains('notes/a.typ')));
    expect(inspector.fileKeys, isNot(contains('articles/big.typ')));
  });

  test('fallback re-inspection is capped per scan', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_core_cap_');
    final previousCap = maxMetadataReinspectionsPerScan;
    maxMetadataReinspectionsPerScan = 2;
    addTearDown(() async {
      maxMetadataReinspectionsPerScan = previousCap;
      await root.delete(recursive: true);
    });
    final storage = LocalVaultStorage(root);
    for (var index = 0; index < 4; index++) {
      await storage.writeText(
        'notes/n$index.typ',
        '#show: tylog.note.with(id: "n$index", title: "N$index")',
      );
    }
    // First scan without an inspector: everything lands as fallback.
    final first = await scanVaultStorage(storage);
    // Second scan with a healthy inspector: only the cap's worth of notes
    // may be re-inspected; the rest stay cached fallbacks for later scans.
    final inspector = _SourceInspector();
    final second = await scanVaultStorage(
      storage,
      inspector: inspector,
      previous: first,
    );

    expect(inspector.calls, 2);
    expect(
      second.problems.where((p) => p.code == 'metadata-fallback'),
      hasLength(2),
    );
  });

  test('local storage rejects traversal', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_core_paths_');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);

    expect(() => storage.writeText('../outside', 'no'), throwsArgumentError);
    expect(await File('${root.parent.path}/outside').exists(), isFalse);
  });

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

  group('stripLogseqNoise', () {
    // A CLOCK: record is the user's time tracking. This runs from a one-tap
    // Settings action and saveNote makes it permanent, so a drawer holding any
    // is left completely alone rather than risk an unrecoverable delete.
    test('a drawer holding time records is preserved untouched', () {
      const source =
          '= Day\n'
          '\n'
          '- #tylog.task(id: "t1", text: "Ship it", status: "done")\n'
          ':LOGBOOK:\n'
          'CLOCK: [2025-12-25 Thu 12:33:43]--[2025-12-27 Sat 09:15:31]\n'
          ':END:\n'
          '- Real content\n'
          '-\n';

      final stripped = stripLogseqNoise(source);

      expect(stripped, contains('CLOCK:'));
      expect(stripped, contains(':LOGBOOK:'));
      expect(stripped, contains('Real content'));
      // The trailing empty block is still cleaned.
      expect(stripped.trimRight(), endsWith('- Real content'));
    });

    test('an empty drawer with no time records is still cleaned', () {
      const source =
          '- one\n'
          ':LOGBOOK:\n'
          '- State "DONE" from "LATER" [2023-10-01 Sun]\n'
          ':END:\n'
          '- two\n';

      final stripped = stripLogseqNoise(source);

      expect(stripped, isNot(contains('LOGBOOK')));
      expect(stripped, isNot(contains('State "DONE"')));
      expect(stripped, contains('one'));
      expect(stripped, contains('two'));
    });

    test('an interior empty bullet is deliberate spacing and stays', () {
      const source = '- one\n-\n- two\n';
      expect(stripLogseqNoise(source), source);
    });

    test('unbalanced drawers never swallow content', () {
      const source = '- before\n:END:\n- middle\n:LOGBOOK:\n- after\n';

      final stripped = stripLogseqNoise(source);

      expect(stripped, contains('before'));
      expect(stripped, contains('middle'));
      expect(stripped, contains('after'));
      expect(stripped, isNot(contains(':END:')));
    });

    test('is idempotent, and identical when there is nothing to strip', () {
      const clean = '= Note\n\n- one\n- two\n';
      expect(stripLogseqNoise(clean), same(clean));

      const dirty = '- a\n:LOGBOOK:\n:END:\n- b\n';
      final once = stripLogseqNoise(dirty);
      expect(stripLogseqNoise(once), same(once));
    });
  });
  group('a page the engine did not get to the end of', () {
    const heavy = 'notes/heavy.typ';
    late Directory root;
    late LocalVaultStorage storage;

    PageReads reads() => PageReads(storage, after: Duration.zero);

    Future<void> page(String path, String id, String text) => storage.writeText(
      path,
      '#show: tylog.note.with(id: "$id", title: "$id")\n$text',
    );

    setUp(() async {
      root = await Directory.systemTemp.createTemp('anthorum_core_reads_');
      storage = LocalVaultStorage(root);
      await page('notes/a.typ', 'a', 'first');
      await page(heavy, 'heavy', 'quincunx');
      await page('notes/z.typ', 'z', 'last');
    });

    tearDown(() => root.delete(recursive: true));

    /// Waits for [inspector] to reach [heavy], and for the note of it.
    Future<void> reading(_HangingInspector inspector) async {
      while (!inspector.queried.contains(heavy)) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }

    /// A run that ends while [heavy] is being read: the scan is left as it is.
    Future<PageReads> endWhileReading() async {
      final inspector = _HangingInspector(heavy);
      final pageReads = reads();
      unawaited(
        scanVaultStorage(storage, inspector: inspector, pageReads: pageReads),
      );
      await reading(inspector);
      return pageReads;
    }

    Future<(VaultIndex, List<String>)> scan([VaultIndex? previous]) async {
      final inspector = _HangingInspector('');
      final index = await scanVaultStorage(
        storage,
        inspector: inspector,
        previous: previous,
        pageReads: reads(),
      );
      return (index, inspector.queried);
    }

    Iterable<String> skipped(VaultIndex index) => index.problems
        .where((problem) => problem.code == 'metadata-query-skipped')
        .map((problem) => problem.subject);

    test('twice: it is read as text and named, the others as before', () async {
      await endWhileReading();
      await endWhileReading();

      final (index, queried) = await scan();

      expect(queried, ['notes/a.typ', 'notes/z.typ']);
      expect(index.notes, hasLength(3));
      expect(skipped(index), [heavy]);
      final search = await PkmsSearchIndex.buildStorage(storage, index);
      expect(search.search('quincunx').map((found) => found.path), [heavy]);

      final (again, reread) = await scan(index);
      expect(reread, isEmpty);
      expect(skipped(again), [heavy]);
    });

    test('once: it is read again', () async {
      await endWhileReading();

      final (index, queried) = await scan();

      expect(queried, contains(heavy));
      expect(skipped(index), isEmpty);
    });

    test('changed text is read again', () async {
      await endWhileReading();
      await endWhileReading();
      final (index, _) = await scan();
      await page(heavy, 'heavy', 'shorter');

      final (after, queried) = await scan(index);

      expect(queried, [heavy]);
      expect(skipped(after), isEmpty);
    });

    test('a read to the end clears the count', () async {
      await endWhileReading();
      await scan();
      await endWhileReading();

      final (_, queried) = await scan();

      expect(queried, contains(heavy));
    });

    test('Try again reads it again', () async {
      await endWhileReading();
      await endWhileReading();
      final (index, _) = await scan();

      await PageReads(storage, counts: false).retry([heavy]);
      final (after, queried) = await scan(index);

      expect(queried, [heavy]);
      expect(skipped(after), isEmpty);
    });

    test('a normal quit in the middle counts nothing', () async {
      await (await endWhileReading()).quit();
      await (await endWhileReading()).quit();

      final (_, queried) = await scan();

      expect(queried, contains(heavy));
    });

    test('a run that only reads the list writes no note', () async {
      final inspector = _HangingInspector(heavy);
      unawaited(
        scanVaultStorage(
          storage,
          inspector: inspector,
          pageReads: PageReads(storage, counts: false, after: Duration.zero),
        ),
      );
      await reading(inspector);

      expect(await storage.exists(PageReads.path), isFalse);
    });

    test('a read that only ran past its time stays noted', () async {
      final previousTimeout = typstInspectTimeout;
      typstInspectTimeout = const Duration(milliseconds: 100);
      addTearDown(() => typstInspectTimeout = previousTimeout);

      await scanVaultStorage(
        storage,
        inspector: _HangingInspector(heavy),
        pageReads: reads(),
      );

      expect(await storage.readText(PageReads.path), contains(heavy));
    });

    test('a list that cannot be read changes nothing', () async {
      await storage.writeText(PageReads.path, 'not json');

      final (index, queried) = await scan();

      expect(queried, hasLength(3));
      expect(skipped(index), isEmpty);
    });

    test('quick pages write nothing', () async {
      await scanVaultStorage(
        storage,
        inspector: _SourceInspector(),
        pageReads: PageReads(storage),
      );

      expect(await storage.exists(PageReads.path), isFalse);
    });
  });
}

class _EmptyPropertiesInspector implements TypstInspector {
  @override
  Future<List<TypstMetadataRecord>> inspect(TypstDocumentInput input) async =>
      const [
        TypstMetadataRecord(
          label: '<tylog-note>',
          value: {
            'schema': 1,
            'entity': 'note',
            'id': 'a',
            'title': 'A',
            'kind': 'note',
            'properties': <Object?>[],
          },
        ),
      ];
}

class _SourceInspector implements TypstInspector {
  int calls = 0;

  @override
  Future<List<TypstMetadataRecord>> inspect(TypstDocumentInput input) async {
    calls++;
    final note = scanNote(input.path, input.source);
    return [
      TypstMetadataRecord(
        label: '<tylog-note>',
        value: {
          'schema': 1,
          'entity': 'note',
          'id': note.id,
          'title': note.title,
          'kind': note.kind,
          'tags': note.tags,
          'aliases': note.aliases,
          'properties': note.properties,
        },
      ),
      for (final target in note.outgoingLinks)
        TypstMetadataRecord(
          label: '<tylog-link>',
          value: {'schema': 1, 'entity': 'link', 'target': target},
        ),
    ];
  }
}

class _FailingInspector implements TypstInspector {
  @override
  Future<List<TypstMetadataRecord>> inspect(TypstDocumentInput input) =>
      throw StateError('fixture does not compile');
}

class _EmptyInspector implements TypstInspector {
  int calls = 0;

  @override
  Future<List<TypstMetadataRecord>> inspect(TypstDocumentInput input) async {
    calls++;
    return const [];
  }
}

Map<String, Object?> _stableNotes(VaultIndex index) => {
  for (final note in index.notes)
    note.path: {
      'id': note.id,
      'title': note.title,
      'kind': note.kind,
      'tags': note.tags,
      'aliases': note.aliases,
      'links': note.outgoingLinks,
      'attachments': note.attachments.map((item) => item.toJson()).toList(),
    },
};

class _HangingInspector implements TypstInspector {
  _HangingInspector(this.hangOn, {this.matchAll = false});
  final String hangOn;
  // When true, every query hangs regardless of [hangOn] — simulates a
  // worker that is wedged outright rather than choking on one note.
  final bool matchAll;
  final queried = <String>[];
  final _delegate = _SourceInspector();

  @override
  Future<List<TypstMetadataRecord>> inspect(TypstDocumentInput input) {
    queried.add(input.path);
    if (matchAll || input.path == hangOn) {
      // Simulates a Typst compile that never terminates.
      return Completer<List<TypstMetadataRecord>>().future;
    }
    return _delegate.inspect(input);
  }
}

class _FileCapturingInspector implements TypstInspector {
  final fileKeys = <String>{};
  final _delegate = _SourceInspector();

  @override
  Future<List<TypstMetadataRecord>> inspect(TypstDocumentInput input) {
    fileKeys.addAll(input.files.keys);
    return _delegate.inspect(input);
  }
}

/// Hangs on every query until [recover] is called, then delegates normally —
/// modelling the device inspector whose wedged native engine is cleared by
/// swapping in a fresh one.
class _RecoverableHangingInspector
    implements TypstInspector, RecoverableInspector {
  bool wedged = true;
  int recoverCount = 0;
  final queried = <String>[];
  final _delegate = _SourceInspector();

  @override
  Future<List<TypstMetadataRecord>> inspect(TypstDocumentInput input) {
    queried.add(input.path);
    if (wedged) return Completer<List<TypstMetadataRecord>>().future;
    return _delegate.inspect(input);
  }

  @override
  Future<void> recover() async {
    recoverCount++;
    wedged = false;
  }
}
