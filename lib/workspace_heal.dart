part of 'workspace_controller.dart';

extension _WorkspaceHeal on WorkspaceController {
  Future<({List<HealCard> cards, List<HealRecord> recent, String? refused})>
  _loadHealCards(DateTime? now) async {
    const empty = (cards: <HealCard>[], recent: <HealRecord>[], refused: null);
    final opened = vault;
    final current = index;
    if (opened == null || current == null) return empty;
    final clock = now ?? DateTime.now();
    final ledger = await loadHealLedger(opened.storage, now: clock);
    final recent = recentHeals(ledger, clock);
    List<HealRecord> records;
    try {
      records = await askForOutsideText(
        opened.storage,
        await detectHeal(
          current,
          opened.readText,
          ledger,
          now: clock,
          device: deviceId ?? 'unknown',
          redirects: await loadRedirects(opened.storage),
        ),
      );
    } on HealRefused catch (error) {
      return (cards: <HealCard>[], recent: recent, refused: error.reason);
    }
    final checks = healChecks(
      ledger,
      await loadDecisions(opened.storage, includeEnrichment: false),
    );
    final sources = <String, String>{};
    final cards = <HealCard>[];
    for (final record in records) {
      if (record.tier != 2 ||
          ledger.blocks(record.id) ||
          (checks[record.detector]?.stopped ?? false)) {
        continue;
      }
      final path = record.edits.isEmpty ? null : record.edits.first.path;
      var source = '';
      if (path != null) {
        final cached = sources[path];
        if (cached != null) {
          source = cached;
        } else if (await opened.storage.exists(path)) {
          source = sources[path] = await opened.readText(path);
        }
      }
      final preview = healPreview(source, record);
      cards.add(HealCard(record, preview.before, preview.after));
    }
    return (cards: cards, recent: recent, refused: null);
  }

  Future<HealOutcome> _acceptHealCard(HealCard card, DateTime? now) async {
    final opened = vault;
    if (opened == null) return HealOutcome.failed;
    final outcome = await applyHealRecord(
      card.record,
      read: (path) async =>
          await opened.storage.exists(path) ? opened.readText(path) : null,
      write: (path, transform) => _healWrite(opened, path, transform),
      append: (rows) => _appendHeal(opened, rows),
      status: 'accepted',
      device: deviceId ?? 'unknown',
      now: now ?? DateTime.now(),
    );
    if (outcome == HealOutcome.done) await refreshIndex(always: true);
    return outcome;
  }

  Future<HealOutcome> _undoHealFix(HealRecord record, DateTime? now) async {
    final opened = vault;
    if (opened == null) return HealOutcome.failed;
    final outcome = await undoHealRecord(
      record,
      read: (path) async =>
          await opened.storage.exists(path) ? opened.readText(path) : null,
      write: (path, transform) => _healWrite(opened, path, transform),
      append: (rows) => _appendHeal(opened, rows),
      device: deviceId ?? 'unknown',
      now: now ?? DateTime.now(),
    );
    if (outcome == HealOutcome.done) await refreshIndex(always: true);
    return outcome;
  }

  Future<void> _declineHealCard(HealCard card, String status, DateTime? now) {
    final opened = vault;
    if (opened == null) return Future<void>.value();
    return declineHealRecord(
      card.record,
      (rows) => _appendHeal(opened, rows),
      status: status,
      device: deviceId ?? 'unknown',
      now: now ?? DateTime.now(),
    );
  }

  /// A create record writes a new file and never overwrites; everything else goes through [mutateNote].
  Future<bool> _healWrite(
    Vault opened,
    String path,
    String Function(String current) transform, {
    String? program,
  }) async {
    if (await opened.storage.exists(path)) {
      return mutateNote(path, transform, program: program);
    }
    try {
      final slash = path.lastIndexOf('/');
      if (slash > 0) {
        await opened.storage.createDirectory(path.substring(0, slash));
      }
      if (await createInTurn(
        opened.storage,
        path,
        () => opened.storage.writeText(path, transform('')),
      )) {
        return true;
      }
    } catch (_) {
      return false;
    }
    return mutateNote(path, transform, program: program);
  }

  Future<void> _appendHeal(Vault opened, List<HealRecord> rows) async {
    try {
      await appendHealRecords(opened.storage, deviceId ?? 'unknown', rows);
    } catch (error, stack) {
      AppLog.instance?.record('repair log', error, stack);
      rethrow;
    }
  }

  /// The formatting fixes the owner chose on one page, as repair records:
  /// logged first, so each can be undone. Null when the page was not saved,
  /// else how many still fitted.
  Future<int?> _applyFormatFixes(
    String path,
    List<PageFormatFinding> findings,
    DateTime? now,
  ) async {
    final opened = vault;
    if (opened == null) return null;
    final at = (now ?? DateTime.now()).toIso8601String();
    final source = await readNote(path);
    final fits = [
      for (final f in findings)
        if (formatEdit(path, source, f) != null) f,
    ];
    if (fits.isEmpty) return 0;
    final after = healSha(applyPageFixes(source, fits).$1);
    final rows = [
      for (final f in fits)
        HealRecord.proposed(
          detector: formatDetectorOf(f),
          tier: formatDetectorTier[formatDetectorOf(f)] ?? 2,
          at: at,
          device: deviceId ?? 'unknown',
          subject: path,
          edits: [formatEdit(path, source, f)!],
          evidence: {'problem': f.code, 'by': 'heal/1'},
        ).copyWith(
          status: 'accepted',
          shaBefore: {path: healSha(source)},
          shaAfter: {path: after},
        ),
    ];
    try {
      await _appendHeal(opened, rows);
    } on Object {
      return null; // Not written down, so it could not be undone.
    }
    var stale = const <PageFormatFinding>[];
    final saved = await mutateNote(path, (current) {
      stale = [
        for (final f in fits)
          if (applyPageFix(current, f) == null) f,
      ];
      return applyPageFixes(current, fits).$1;
    });
    // Written down before the page changed: take back what did not happen.
    final notDone = [
      for (final (i, row) in rows.indexed)
        if (!saved || stale.contains(fits[i]))
          row.copyWith(
            status: 'reverted',
            evidence: {...row.evidence, 'reason': 'write-failed'},
          ),
    ];
    if (notDone.isNotEmpty) {
      await _appendHeal(opened, notDone).onError((_, _) {});
    }
    return saved ? fits.length - stale.length : null;
  }

  Future<int> _healTier1IfDue(DateTime? now, String? host, bool? phone) async {
    final opened = vault;
    final current = index;
    if (opened == null || current == null) return 0;
    final onPhone = phone ?? WorkspaceController.isPhoneHealer;
    final me = host ?? healerHost;
    if (me == null) return 0;
    final clock = now ?? DateTime.now();
    final last = _lastHealRunAt;
    if (last != null && clock.difference(last) < const Duration(minutes: 15)) {
      return 0;
    }
    // One healer per vault, so no two devices fix the same thing.
    final mine = onPhone
        ? await phoneMayHeal(
            opened.storage,
            device: me,
            name: deviceName ?? 'Phone',
            now: clock,
            syncs: cloud?.isReady ?? false,
            syncedAt: lastSyncAt,
          )
        : await readHealer(opened.storage) == me;
    if (!mine) return 0;
    _lastHealRunAt = clock;
    Future<void> logRun({
      int found = 0,
      int applied = 0,
      int undone = 0,
      String? refused,
    }) async {
      try {
        await writeHealRun(
          opened.storage,
          host: me,
          now: clock,
          found: found,
          applied: applied,
          undone: undone,
          refused: refused,
        );
      } catch (_) {
        // Like the ledger: best effort.
      }
    }

    final List<HealRecord> records;
    try {
      records = await askForOutsideText(
        opened.storage,
        await detectHeal(
          current,
          opened.readText,
          await loadHealLedger(opened.storage, now: clock),
          now: clock,
          device: deviceId ?? 'unknown',
          redirects: await loadRedirects(opened.storage),
          // The other checks walk the whole vault: too heavy for a phone.
          levels: onPhone ? const {HealLevel.source} : null,
        ),
      );
    } on HealRefused catch (error) {
      await logRun(refused: error.reason);
      return 0;
    }
    Future<String?> read(String path) async =>
        await opened.storage.exists(path) ? opened.readText(path) : null;
    final applied = <HealRecord>[];
    // Last text first, so one fix does not move the next. Formatting on the
    // open page waits: the owner may still be typing the line.
    final due = [
      for (final r in records)
        if (r.tier == 1 &&
            r.edits.isNotEmpty &&
            !(formatDetectorTier.containsKey(r.detector) && r.subject == note))
          r,
    ]..sort((a, b) => b.edits.first.start.compareTo(a.edits.first.start));
    for (final record in due) {
      HealRecord? row;
      final outcome = await applyHealRecord(
        record,
        read: read,
        write: (path, transform) =>
            _healWrite(opened, path, transform, program: 'repair'),
        append: (rows) async {
          await _appendHeal(opened, rows);
          for (final r in rows) {
            if (r.status == 'applied') row = r;
          }
        },
        status: 'applied',
        device: deviceId ?? 'unknown',
        now: clock,
      );
      if (outcome == HealOutcome.done && row != null) applied.add(row!);
    }
    if (applied.isEmpty) {
      await logRun(found: records.length);
      return 0;
    }
    // The CLI's safety net, in the app: a run that leaves more broken links,
    // or more problems on a page it touched, is undone as a whole.
    final touched = {for (final r in applied) ...r.edits.map((e) => e.path)};
    bool isLink(PkmsProblem p) =>
        p.code == 'broken-link' || p.code == 'ambiguous-link';
    int broken(VaultIndex i) => i.problems.where(isLink).length;
    int onTouched(VaultIndex i) => i.problems
        .where((p) => !isLink(p) && touched.contains(p.subject))
        .length;
    // Counted now: the refresh updates the index object in place.
    final brokenBefore = broken(current);
    final touchedBefore = onTouched(current);
    await refreshIndex(always: true);
    final after = index;
    if (after != null &&
        (broken(after) > brokenBefore || onTouched(after) > touchedBefore)) {
      for (final record in applied.reversed) {
        await undoHealRecord(
          record,
          read: read,
          write: (path, transform) =>
              _healWrite(opened, path, transform, program: 'repair'),
          append: (rows) => _appendHeal(opened, rows),
          device: deviceId ?? 'unknown',
          now: clock,
        );
      }
      await refreshIndex(always: true);
      await logRun(found: records.length, undone: applied.length);
      return 0;
    }
    await logRun(found: records.length, applied: applied.length);
    return applied.length;
  }
}
