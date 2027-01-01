part of 'workspace_controller.dart';

extension _WorkspaceHeal on WorkspaceController {
  Future<({List<HealCard> cards, List<HealRecord> recent, String? refused})>
  _loadHealCards(DateTime? now) async {
    const empty = (cards: <HealCard>[], recent: <HealRecord>[], refused: null);
    final opened = vault;
    final current = index;
    // Who only reads the shared vault can repair nothing in it.
    if (opened == null || current == null || groupReadOnly) return empty;
    final clock = now ?? DateTime.now();
    final ledger = await loadHealLedger(opened.storage, now: clock);
    final recent = recentHeals(ledger, clock);
    final device = deviceId ?? 'unknown';
    var records = <HealRecord>[];
    String? refused;
    try {
      records = await askForOutsideText(
        opened.storage,
        await detectHeal(
          current,
          opened.readText,
          ledger,
          now: clock,
          device: device,
          redirects: await loadRedirects(opened.storage),
          looks: _healLooks[opened] ??= HealLooks(),
        ),
      );
    } on HealRefused catch (error) {
      refused = error.reason;
    }
    final stopped = stoppedHealChecks(
      healChecks(
        ledger,
        await loadDecisions(opened.storage, includeEnrichment: false),
      ),
    );
    records = [
      ...records,
      ...await openPageCards(
        opened.storage,
        ledger,
        now: clock,
        device: device,
        stopped: stopped,
      ),
    ];
    final sources = <String, String>{};
    final cards = <HealCard>[];
    for (final record in records) {
      if (record.tier != 2 ||
          ledger.blocks(record.id) ||
          stopped.contains(record.detector)) {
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
      cards.add(
        HealCard(
          record,
          preview.before,
          preview.after,
          examples: healExamples(source, record),
        ),
      );
    }
    return (cards: cards, recent: recent, refused: refused);
  }

  Future<HealOutcome> _acceptHealCards(
    List<HealCard> cards,
    DateTime? now,
  ) async {
    final opened = vault;
    if (opened == null) return HealOutcome.failed;
    var result = HealOutcome.done;
    var changed = false;
    // Two repairs of one page were found in the same text: what the first
    // moved, the second must know.
    final moved = <String, List<(int, int)>>{};
    for (final card in cards) {
      final record = card.record.copyWith(
        edits: [
          for (final edit in card.record.edits)
            HealEdit(
              path: edit.path,
              start: (moved[edit.path] ?? const []).fold(
                edit.start,
                (at, move) => move.$1 < edit.start ? at + move.$2 : at,
              ),
              before: edit.before,
              after: edit.after,
            ),
        ],
      );
      final outcome = await applyHealRecord(
        record,
        read: (path) => _healRead(opened, path),
        write: (path, transform) => _healWrite(opened, path, transform),
        append: (rows) => _appendHeal(opened, rows),
        status: 'accepted',
        device: deviceId ?? 'unknown',
        now: now ?? DateTime.now(),
      );
      if (outcome == HealOutcome.done) {
        changed = true;
        for (final edit in card.record.edits) {
          (moved[edit.path] ??= []).add((
            edit.start,
            edit.after.length - edit.before.length,
          ));
        }
      } else if (result != HealOutcome.failed) {
        result = outcome;
      }
    }
    // Also for a page that changed since: the next look finds what it needs now.
    if (changed || result == HealOutcome.outdated) {
      await refreshIndex(always: true);
    }
    return result;
  }

  Future<HealOutcome> _undoHealFix(HealRecord record, DateTime? now) async {
    final opened = vault;
    if (opened == null) return HealOutcome.failed;
    final outcome = await undoHealRecord(
      record,
      read: (path) => _healRead(opened, path),
      write: (path, transform) => _healWrite(opened, path, transform),
      append: (rows) => _appendHeal(opened, rows),
      device: deviceId ?? 'unknown',
      now: now ?? DateTime.now(),
    );
    if (outcome == HealOutcome.done) await refreshIndex(always: true);
    return outcome;
  }

  Future<void> _declineHealCards(
    List<HealCard> cards,
    String status,
    DateTime? now,
  ) async {
    final opened = vault;
    if (opened == null) return;
    // One answer, one time (`healChecks` counts it once).
    final at = now ?? DateTime.now();
    for (final card in cards) {
      await declineHealRecord(
        card.record,
        (rows) => _appendHeal(opened, rows),
        status: status,
        device: deviceId ?? 'unknown',
        now: at,
      );
    }
  }

  Future<void> _neverAskHeal(String detector, DateTime? now) async {
    final opened = vault;
    if (opened == null) return;
    await silenceHealCheck(
      opened.storage,
      detector,
      device: deviceId ?? 'unknown',
      now: now ?? DateTime.now(),
    );
  }

  /// Whether [path] is open here with text that its file does not have yet.
  bool _heldInEditor(Vault opened, String path) =>
      dirty && note == path && !noteIsExtension && identical(vault, opened);

  /// The page as a repair finds it: a refused save leaves the repair in the
  /// editor, which saves again by itself, so that text counts and not the file.
  Future<String?> _healRead(Vault opened, String path) async =>
      _heldInEditor(opened, path)
      ? source
      : await opened.storage.exists(path)
      ? opened.readText(path)
      : null;

  /// A create record writes a new file and never overwrites; everything else goes through [mutateNote].
  Future<bool> _healWrite(
    Vault opened,
    String path,
    String Function(String current) transform, {
    String? program,
  }) async {
    if (_heldInEditor(opened, path) || await opened.storage.exists(path)) {
      return _healMutate(path, transform, program);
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
    } catch (error, stack) {
      AppLog.instance?.record('repair a page', error, stack);
      return false;
    }
    return _healMutate(path, transform, program);
  }

  /// The repair itself only says that it failed: the reason goes to the log.
  Future<bool> _healMutate(
    String path,
    String Function(String current) transform,
    String? program,
  ) async {
    try {
      return await mutateNote(path, transform, program: program);
    } catch (error, stack) {
      AppLog.instance?.record('repair a page', error, stack);
      rethrow;
    }
  }

  Future<void> _appendHeal(Vault opened, List<HealRecord> rows) async {
    try {
      await appendHealRecords(opened.storage, deviceId ?? 'unknown', rows);
    } catch (error, stack) {
      AppLog.instance?.record('repair log', error, stack);
      rethrow;
    }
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
    // Who only reads the shared vault changes none of its pages.
    if (groupReadOnly) return 0;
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
    final fixed = await _repairTier1(opened, current, me, clock, onPhone);
    // After the repairs: a card is tied to the text of its page.
    if (!onPhone) await _checkPages(opened, clock);
    return fixed;
  }

  /// Pages Typst can't compile, on a computer whose app stays open. Never while
  /// the person types. Comes back by itself: an idle vault starts no run.
  Future<void> _checkPages(Vault opened, DateTime clock) async {
    final storage = opened.storage;
    if (_disposed || storage is! LocalVaultStorage) return;
    _pageCheckTimer?.cancel();
    _pageCheckTimer = Timer(
      const Duration(minutes: 16),
      () => unawaited(healTier1IfDue().then<void>((_) {}, onError: (_, _) {})),
    );
    final edited = lastEditAt;
    if (dirty ||
        (edited != null &&
            _now().difference(edited) < const Duration(minutes: 1))) {
      return;
    }
    final paused = _pageChecksPausedUntil;
    if (paused != null && clock.isBefore(paused)) return;
    try {
      final looked = await checkDuePages(storage.syncIdentity, now: clock);
      if (looked == null || _disposed) return;
      // No Typst here: not every page is read again each quarter of an hour.
      if (!looked.typst) {
        _pageChecksPausedUntil = clock.add(const Duration(hours: 20));
      }
      if (looked.cards > 0) lessonsChanged();
    } catch (error, stack) {
      AppLog.instance?.record('page check', error, stack);
    }
  }

  Future<int> _repairTier1(
    Vault opened,
    VaultIndex current,
    String me,
    DateTime clock,
    bool onPhone,
  ) async {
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
          by: 'app',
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
          looks: _healLooks[opened] ??= HealLooks(),
          // The other checks walk the whole vault: too heavy for a phone.
          levels: onPhone ? const {HealLevel.source} : null,
        ),
      );
    } on HealRefused catch (error) {
      await logRun(refused: error.reason);
      return 0;
    }
    Future<String?> read(String path) => _healRead(opened, path);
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
    // Held in the editor after a refused save: the index can't judge it yet.
    applied.removeWhere((r) => _heldInEditor(opened, r.edits.first.path));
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
