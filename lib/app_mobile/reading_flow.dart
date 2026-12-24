part of '../app_mobile.dart';

extension _ReadingFlow on _HomeScreenState {
  Future<void> _logNewArticles() async {
    final entry = _activeRegistryEntry;
    final scanned = vault;
    if (scanned == null ||
        index == null ||
        workspace.awaitingIndex ||
        entry == null ||
        _loggingArticles) {
      return;
    }
    final stamp = (scanned, entry.id, workspace.indexRevision);
    // Same vault and index revision as the last finished scan: nothing to do.
    if (_articlesLoggedAt == stamp) return;
    _loggingArticles = true;
    try {
      final result = firstSeenArticles(
        index!.notesByPath.values,
        entry.seenArticles?.toSet(),
      );
      if (result.changed) {
        // The vault may have been switched while this scan ran.
        if (!identical(vault, scanned) ||
            _activeRegistryEntry?.id != entry.id) {
          return;
        }
        await vaultRegistry!.recordSeenArticles(entry, result.seen);
        // Only desktops write "Added". A new article reaches every device, and
        // two devices writing the same daily between syncs make a conflict that
        // suspends auto-sync. Phones just remember what they have seen.
        //
        // More than kAddedBulkLimit new articles at once is a device catching
        // up by sync (the Studio after 10 days wrote "- Added: 85 articles"
        // into that day's daily, AU.8): they were not added today, so they
        // are only remembered.
        if (!(Platform.isAndroid || Platform.isIOS)) {
          for (final title in result.titles) {
            await _logReading(title, verb: 'Added');
          }
        }
      }
      _articlesLoggedAt = stamp;
    } finally {
      _loggingArticles = false;
    }
  }

  Future<void> _updateReadingPreferences(
    double fontScale,
    bool nightMode,
  ) async {
    final registry = vaultRegistry;
    if (registry == null) return;
    await registry.updateReadingPreferences(
      fontScale: fontScale,
      nightMode: nightMode,
    );
  }

  /// Mirrors this device's recents/progress into the vault at
  /// `_system/reading/<deviceId>.json` so it syncs across devices. Best
  /// effort — vaults.json stays the offline source of truth for this device.
  Future<void> _writeReadingFile() async {
    final v = vault;
    final entry = _activeRegistryEntry;
    final id = vaultRegistry?.deviceId;
    if (v == null || entry == null || id == null || id.isEmpty) return;
    try {
      await v.storage.writeText(
        '_system/reading/$id.json',
        jsonEncode({
          'schema': 1,
          'recent': [for (final r in entry.recent) r.toJson()],
        }),
      );
    } catch (error, stack) {
      // Cross-device progress is lost without a trace otherwise (#45).
      unawaited(AppLog.instance?.record('reading-progress', error, stack));
    }
  }

  /// Cross-device recents: the synced merged view overlaid by this device's
  /// in-memory registry (registry wins ties, so the local session stays
  /// authoritative). Degrades to exactly the registry list when no reading
  /// files exist in the vault.
  List<RecentNote> _mergedRecent() {
    final byPath = {for (final r in workspace.mergedReading) r.path: r};
    for (final r in _activeRegistryEntry?.recent ?? const <RecentNote>[]) {
      final existing = byPath[r.path];
      if (existing == null || !r.openedAt.isBefore(existing.openedAt)) {
        byPath[r.path] = r;
      }
    }
    return byPath.values.toList()
      ..sort((a, b) => b.openedAt.compareTo(a.openedAt));
  }

  Future<void> _recordReadingProgress(String path, double progress) async {
    final entry = _activeRegistryEntry;
    if (entry == null) return;
    await vaultRegistry!.recordProgress(entry, path, progress);
    unawaited(_writeReadingFile());
    if (progress < 0.98) return;
    // Finishing an article marks it read; richer custom statuses
    // (e.g. "summarized") are left alone.
    final finished = index?.notesByPath[path];
    final status = finished?.properties['status'] as String?;
    if (finished != null &&
        finished.kind == 'article' &&
        (status == null || status == 'unread' || status == 'reading')) {
      await _logReading(finished.title);
      await _setReadStatus(finished, 'read');
      await _setNoteProperty(finished, 'finished', isoDay(DateTime.now()));
    }
  }

  /// Appends a reading-log line to today's daily note so "what I read"
  /// survives even after the article file itself is deleted. Plain text on
  /// purpose — a link would dangle once the article is gone.
  Future<void> _logReading(
    String title, {
    String? rating,
    String? url,
    String verb = 'Read',
  }) async {
    final v = vault;
    if (v == null || title.trim().isEmpty) return;
    try {
      final dayPath = await workspace.ensureTodayNote();
      final safeTitle = escapeMarkup(title.trim());
      final line = readingLogLine(
        safeTitle,
        rating: rating,
        url: url,
        verb: verb,
      );
      // The daily note may be the currently-open (possibly dirty) document;
      // writing to disk behind the editor's back would be clobbered by the
      // next autosave, so route through the editor buffer in that case.
      final isOpen = note == dayPath;
      String apply(String current) =>
          applyReadingLog(current, safeTitle, line, rated: rating != null);
      if (isOpen) {
        final source = _currentSource();
        final updated = apply(source);
        if (updated == source) return; // already logged today
        _loadSource(updated);
        _queueAutosave();
      } else {
        // Transform the note's current text: a pre-read snapshot would drop
        // anything written to the day note in between.
        await workspace.mutateNote(dayPath, apply);
      }
    } catch (_) {
      // Logging must never break the reading/rating flow.
    }
  }

  /// Logs a kanban "+" task on today's page: the task stays in the entity
  /// note, the day gets one line linking it (W66.N24, Q5).
  Future<void> _logBoardTask(NoteRef entity, String text) async {
    if (vault == null || entity.id.isEmpty) return;
    try {
      final dayPath = await workspace.ensureTodayNote();
      final line = boardTaskLogLine(entity.id, entity.title, text);
      String apply(String current) {
        final sep = current.isEmpty || current.endsWith('\n') ? '' : '\n';
        return '$current$sep$line\n';
      }

      if (note == dayPath) {
        _loadSource(apply(_currentSource()));
        _queueAutosave();
      } else {
        await workspace.mutateNote(dayPath, apply);
      }
    } catch (_) {
      // Logging must never undo the saved task.
    }
  }

  List<String> _recentPaths() =>
      [for (final r in _mergedRecent()) r.path].take(30).toList();

  List<(NoteRef note, double progress)> _recentNotes() {
    final notesByPath = index?.notesByPath;
    if (notesByPath == null) return const [];
    final result = <(NoteRef, double)>[];
    for (final recent in _mergedRecent()) {
      if (recent.progress >= 0.98) continue; // finished — nothing to continue
      final note = notesByPath[recent.path];
      if (note == null) continue;
      if (!continueReadingEligible(note) ||
          !workspace.shows(Surface.todayContinueReading)) {
        continue;
      }
      result.add((note, recent.progress));
      if (result.length == 8) break;
    }
    return result;
  }

  /// Opens [path] straight into reading mode (the shelf/rail "resume" tap).
  void _readPath(String path) {
    final fromList = mode == 'library' || mode == 'graph' || mode == 'database';
    unawaited(
      _openNote(path).then((opened) {
        if (!mounted || !opened) return;
        if (fromList ||
            (_backViews.isNotEmpty && _backViews.last.mode == 'today')) {
          _rebuild(() => mode = 'read');
        } else {
          _enterView('read');
        }
      }),
    );
  }

  /// Deletes a regular page after a confirm that says how many pages link
  /// to it (AU.4). Moves the editor to Today first, like [_deleteArticle].
  Future<void> _deletePage(NoteRef ref) async {
    if (vault == null || !canDeletePage(ref.path)) return;
    final linking = {
      ...?index?.backlinksByTarget[ref.path],
    }.where((path) => path != ref.path).length;
    final confirmed = await confirmDeletePage(
      context,
      ref.title,
      linking: linking,
    );
    if (!confirmed || !mounted) return;
    if (note == ref.path && !await _openToday()) {
      if (mounted) showSnack(context, 'Could not save the open page.');
      return;
    }
    try {
      if (!await workspace.deleteNote(ref.path)) {
        throw StateError('The page changed while it was being deleted');
      }
    } catch (error) {
      if (mounted) showSnack(context, 'Could not delete ${ref.title}: $error');
      return;
    }
    if (mounted) showSnack(context, 'Deleted ${ref.title}');
  }

  Future<void> _deleteArticle(NoteRef ref, {bool logDeleted = true}) async {
    final v = vault;
    if (v == null) return;
    final confirmed = await confirmDeleteLibraryItem(
      context,
      ref.title,
      screenshot: ref.kind == 'screenshot',
    );
    if (!confirmed || !mounted) return;
    if (note == ref.path) {
      // Move the editor off the doomed file first, so a dirty autosave
      // can't resurrect it; then return to the library shelf.
      if (!await _openToday()) {
        if (mounted) showSnack(context, 'Could not save the open article.');
        return;
      }
      if (mounted) {
        _backViews.clear();
        _rebuild(() {
          primaryDestination = 2;
          mode = 'library';
        });
      }
    }
    try {
      if (!await workspace.deleteNote(ref.path)) {
        throw StateError('The article changed while it was being deleted');
      }
    } catch (error) {
      if (mounted) showSnack(context, 'Could not delete ${ref.title}: $error');
      return;
    }
    if (ref.kind == 'screenshot') {
      if (screenshotAssetPath(ref) case final picture?) {
        unawaited(_dropPicture(v, picture));
      }
    }
    if (logDeleted && ref.kind == 'article') {
      await _logReading(ref.title, verb: 'Deleted');
    }
    if (mounted) showSnack(context, 'Deleted ${ref.title}');
  }

  /// Deletes the picture of a deleted screenshot when nothing else shows it.
  /// Several deletes in a row share one look through the pages.
  Future<void> _dropPicture(Vault opened, String picture) async {
    if (!identical(_picturesVault, opened)) {
      _picturesVault = opened;
      _picturesToDrop.clear();
    }
    _picturesToDrop.add(picture);
    if (_droppingPictures) return;
    _droppingPictures = true;
    try {
      while (_picturesToDrop.isNotEmpty) {
        final storage = _picturesVault!.storage;
        final batch = {..._picturesToDrop};
        _picturesToDrop.clear();
        // Text typed but not saved yet can show the picture too.
        batch.removeWhere(
          (path) =>
              _currentSource().contains(path.split('/').last.split('.').first),
        );
        await deleteUnusedPictures(
          storage,
          batch,
          stillWanted: () => mounted && identical(vault?.storage, storage),
        );
      }
    } catch (error) {
      // The file only takes space; the screenshot itself is gone.
      debugPrint('Could not delete an unused picture: $error');
    } finally {
      _droppingPictures = false;
    }
  }

  Future<void> _rateArticle(String path, String value) async {
    if (vault == null) return;
    try {
      final updated = await workspace.mutateNote(
        path,
        (source) => replaceNoteProperty(source, 'rating', value),
      );
      if (!updated) {
        if (mounted) {
          showSnack(context, 'Could not rate that article: the vault changed.');
        }
        return;
      }
    } on StateError catch (error) {
      if (mounted) {
        showSnack(context, 'Could not rate that article: ${error.message}');
      }
      return;
    } catch (error) {
      if (mounted) showSnack(context, 'Could not rate that article: $error');
      return;
    }
    final rated = index?.notesByPath[path];
    if (rated != null) {
      await _logReading(
        rated.title,
        rating: value,
        url: rated.properties['url'] as String?,
      );
    }
    if (value != 'shit' || !mounted) return;
    if (rated != null) {
      final url = rated.properties['url'] as String?;
      if (url != null && url.isNotEmpty) {
        try {
          final storage = vault!.storage;
          const directory = '_system/settings';
          if (!await storage.exists(directory)) {
            await storage.createDirectory(directory);
          }
          final line =
              '${jsonEncode({'ts': DateTime.now().toUtc().toIso8601String(), 'url': url, 'host': Uri.tryParse(url)?.host ?? '', 'reason': 'user-junk'})}\n';
          await storage.appendBytes(
            '$directory/junk-urls.jsonl',
            utf8.encode(line),
          );
        } catch (error) {
          debugPrint('Could not record junk URL: $error');
        }
      }
      await _deleteArticle(rated, logDeleted: false);
    }
  }
}
