import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'support/inspectors.dart';

void main() {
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
      final inspector = SourceInspector();

      final inspected = await scanVaultStorage(storage, inspector: inspector);
      final fallback = await scanVaultStorage(storage);

      expect(inspector.calls, 2);
      expect(inspected.backlinksByTarget, fallback.backlinksByTarget);
      expect(_stableNotes(inspected), _stableNotes(fallback));
    },
  );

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
      inspector: FailingInspector(),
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
      final healthyInspector = SourceInspector();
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
      inspector: FailingInspector(),
    );
    expect(first.notes.single.metadataSource, 'fallback-inspected');

    final healthyInspector = SourceInspector();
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

  test('a peer\'s failed inspection is not adopted as this device\'s', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_core_donor_fail_');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    await storage.writeText(
      'notes/a.typ',
      '#show: tylog.note.with(id: "a", title: "A")',
    );
    final peer = await scanVaultStorage(storage, inspector: FailingInspector());
    expect(peer.notes.single.metadataSource, 'fallback-inspected');

    final healthy = SourceInspector();
    final index = await scanVaultStorage(
      storage,
      inspector: healthy,
      donor: peer,
    );

    expect(healthy.calls, 1);
    expect(index.notes.single.metadataSource, 'typst-query');
    expect(index.problems.where((p) => p.code == 'metadata-fallback'), isEmpty);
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
        inspector: FailingInspector(),
      );
      expect(
        first.notes.every((n) => n.metadataSource == 'fallback-inspected'),
        isTrue,
      );

      final healthy = SourceInspector();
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
    final healthyInspector = SourceInspector();

    final second = await scanVaultStorage(
      storage,
      inspector: healthyInspector,
      previous: first,
    );

    expect(healthyInspector.calls, 1);
    expect(second.notes.single.title, 'Changed');
    expect(second.notes.single.metadataSource, 'typst-query');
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
    final inspector = SourceInspector();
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
      // The note is written beside the read: on a busy machine that takes
      // longer than any fixed wait.
      bool noted(String text) =>
          ((jsonDecode(text) as Map)['reading'] as Map).containsKey(heavy);
      while (!await storage.exists(PageReads.path) ||
          !noted(await storage.readText(PageReads.path))) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await pageReads.written;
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
        inspector: SourceInspector(),
        pageReads: PageReads(storage),
      );

      expect(await storage.exists(PageReads.path), isFalse);
    });
  });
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
  final _delegate = SourceInspector();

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

/// Hangs on every query until [recover] is called, then delegates normally —
/// modelling the device inspector whose wedged native engine is cleared by
/// swapping in a fresh one.
class _RecoverableHangingInspector
    implements TypstInspector, RecoverableInspector {
  bool wedged = true;
  int recoverCount = 0;
  final queried = <String>[];
  final _delegate = SourceInspector();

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
