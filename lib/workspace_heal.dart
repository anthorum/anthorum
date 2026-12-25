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
    final recent = ledger.latest.values.where((r) {
      final at = DateTime.tryParse(r.at);
      return r.status == 'applied' &&
          at != null &&
          clock.difference(at) <= const Duration(days: 30);
    }).toList()..sort((a, b) => b.at.compareTo(a.at));
    List<HealRecord> records;
    try {
      records = await detectHeal(
        current,
        opened.readText,
        ledger,
        now: clock,
        device: deviceId ?? 'unknown',
        redirects: await loadRedirects(opened.storage),
      );
    } on HealRefused catch (error) {
      return (cards: <HealCard>[], recent: recent, refused: error.reason);
    }
    final sources = <String, String>{};
    final cards = <HealCard>[];
    for (final record in records) {
      if (record.tier != 2 || ledger.blocks(record.id)) continue;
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
    String Function(String current) transform,
  ) async {
    if (await opened.storage.exists(path)) return mutateNote(path, transform);
    try {
      final slash = path.lastIndexOf('/');
      if (slash > 0) {
        await opened.storage.createDirectory(path.substring(0, slash));
      }
      await opened.storage.writeText(path, transform(''));
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _appendHeal(Vault opened, List<HealRecord> rows) async {
    try {
      await appendHealRecords(opened.storage, deviceId ?? 'unknown', rows);
    } catch (_) {
      // Ledger logging is best effort and must not fail the user operation.
    }
  }

  Future<int> _healTier1IfDue(DateTime? now, String? host) async {
    final opened = vault;
    final current = index;
    if (Platform.isAndroid ||
        Platform.isIOS ||
        opened == null ||
        current == null) {
      return 0;
    }
    final clock = now ?? DateTime.now();
    final last = _lastHealRunAt;
    if (last != null && clock.difference(last) < const Duration(minutes: 15)) {
      return 0;
    }
    if (await readHealer(opened.storage) != (host ?? healHost())) return 0;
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
          host: host ?? healHost(),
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
      records = await detectHeal(
        current,
        opened.readText,
        await loadHealLedger(opened.storage, now: clock),
        now: clock,
        device: deviceId ?? 'unknown',
        redirects: await loadRedirects(opened.storage),
      );
    } on HealRefused catch (error) {
      await logRun(refused: error.reason);
      return 0;
    }
    Future<String?> read(String path) async =>
        await opened.storage.exists(path) ? opened.readText(path) : null;
    final applied = <HealRecord>[];
    for (final record in records.where((r) => r.tier == 1)) {
      HealRecord? row;
      final outcome = await applyHealRecord(
        record,
        read: read,
        write: (path, transform) => _healWrite(opened, path, transform),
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
          write: (path, transform) => _healWrite(opened, path, transform),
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
