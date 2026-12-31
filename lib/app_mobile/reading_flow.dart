import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/book_import.dart' show chapterKind;
import 'package:anthorum_core/values.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/remove_asks.dart';
import 'package:anthorum_ui/ds/snack.dart';
import '../book_progress.dart';
import '../incoming_day.dart';
import '../index_views.dart';
import 'package:anthorum_core/models.dart';
import '../reading_log.dart';
import '../scanner.dart';
import '../things.dart';
import 'package:anthorum_ui/surfaces.dart';
import '../unused_pictures.dart';
import '../vault.dart';
import '../vault_bin.dart' show deletedKeptDays;
import '../vault_registry.dart';
import '../widgets/work_surface.dart';
import 'back_view.dart';
import 'home_flow.dart';
import 'note_text.dart';

/// What [ReadingFlow] needs from the home screen besides [HomeHost].
abstract interface class ReadingHost implements HomeHost {
  String get deviceId;
  VaultEntry? get activeRegistryEntry;

  List<BackView> get backViews;

  void enterView(String next);

  void loadSource(String source);

  String get mode;

  set mode(String value);

  Future<bool> openNote(
    String path, {
    String? heading,
    String? passage,
    int? generation,
    bool rememberView,
    String? searchQuery,
    int? searchOffset,
  });

  Future<bool> openToday();

  int get primaryDestination;

  set primaryDestination(int value);

  void queueAutosave();

  Future<void> setNoteProperty(NoteRef note, String name, String value);

  Future<void> setReadStatus(NoteRef note, String status);
}

/// Reading list, reading log and the removal of pages.
class ReadingFlow extends HomeFlow<ReadingHost> {
  ReadingFlow(super.home);

  /// Pictures of deleted screenshots, waiting for [_dropPicture].
  final _picturesToDrop = <String>{};

  Vault? _picturesVault;

  bool _droppingPictures = false;

  bool _loggingArticles = false;

  (Vault?, String, int)? _articlesLoggedAt;

  Future<void> logNewArticles() async {
    final entry = home.activeRegistryEntry;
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
            home.activeRegistryEntry?.id != entry.id) {
          return;
        }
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
            // Tried again at the next scan; a title is logged once a day.
            if (!await logReading(title, verb: 'Added')) return;
          }
        }
        await vaultRegistry!.recordSeenArticles(entry, result.seen);
      }
      _articlesLoggedAt = stamp;
    } finally {
      _loggingArticles = false;
    }
  }

  Future<void> updateReadingPreferences(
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
  Future<void> writeReadingFile() async {
    final v = vault;
    final entry = home.activeRegistryEntry;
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
  List<RecentNote> mergedRecent() {
    final byPath = {for (final r in workspace.mergedReading) r.path: r};
    for (final r in home.activeRegistryEntry?.recent ?? const <RecentNote>[]) {
      final existing = byPath[r.path];
      byPath[r.path] = existing == null ? r : r.merge(existing);
    }
    return byPath.values.toList()
      ..sort((a, b) => b.openedAt.compareTo(a.openedAt));
  }

  Future<void> recordReadingProgress(String path, double progress) async {
    final entry = home.activeRegistryEntry;
    if (entry == null) return;
    await vaultRegistry!.recordProgress(entry, path, progress);
    unawaited(writeReadingFile());
    if (progress < RecentNote.doneAt) return;
    // Finishing an article marks it read; richer custom statuses
    // (e.g. "summarized") are left alone.
    final finished = index?.notesByPath[path];
    final status = finished?.properties['status'] as String?;
    if (finished != null &&
        finished.kind == 'article' &&
        (status == null || status == 'unread' || status == 'reading')) {
      await logReading(finished.title);
      await home.setReadStatus(finished, 'read');
      await home.setNoteProperty(finished, 'finished', isoDay(DateTime.now()));
    }
  }

  /// Appends a reading-log line to today's daily note so "what I read"
  /// survives even after the article file itself is deleted. Plain text on
  /// purpose — a link would dangle once the article is gone.
  /// False when the line could not be written.
  Future<bool> logReading(
    String title, {
    String? rating,
    String? url,
    String verb = 'Read',
  }) async {
    final v = vault;
    if (v == null || title.trim().isEmpty) return true;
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
        final source = currentSource();
        final updated = apply(source);
        if (updated == source) return true; // already logged today
        home.loadSource(updated);
        home.queueAutosave();
        // The scan forgets an added article once it is logged: only a line on
        // the disk counts.
        if (verb == 'Added') return await workspace.save();
      } else {
        // Transform the note's current text: a pre-read snapshot would drop
        // anything written to the day note in between.
        return await workspace.mutateNote(dayPath, apply);
      }
      return true;
    } catch (error, stack) {
      // Logging must never break the reading/rating flow.
      unawaited(AppLog.instance?.record('reading-log', error, stack));
      return false;
    }
  }

  /// Logs a kanban "+" task on today's page: the task stays in the entity
  /// note, the day gets one line linking it (W66.N24, Q5).
  Future<void> logBoardTask(NoteRef entity, String text) async {
    if (vault == null || entity.id.isEmpty) return;
    try {
      final dayPath = await workspace.ensureTodayNote();
      final line = boardTaskLogLine(entity.id, entity.title, text);
      String apply(String current) {
        final sep = current.isEmpty || current.endsWith('\n') ? '' : '\n';
        return '$current$sep$line\n';
      }

      if (note == dayPath) {
        home.loadSource(apply(currentSource()));
        home.queueAutosave();
      } else {
        await workspace.mutateNote(dayPath, apply);
      }
    } catch (error, stack) {
      // Logging must never undo the saved task.
      unawaited(AppLog.instance?.record('board-log', error, stack));
    }
  }

  List<String> recentPaths() =>
      [for (final r in mergedRecent()) r.path].take(30).toList();

  List<(NoteRef note, double progress)> recentNotes() {
    final notesByPath = index?.notesByPath;
    if (notesByPath == null || !workspace.shows(Surface.todayContinueReading)) {
      return const [];
    }
    final result = <(NoteRef, double)>[];
    final books = <String>{};
    for (final recent in mergedRecent()) {
      final note = notesByPath[recent.path];
      if (note == null) continue;
      if (note.kind == chapterKind) {
        // One row for a book, however many of its chapters are open.
        final book = bookOf(note);
        if (book == null || !books.add(book.path)) continue;
        final progress = progressOf(book)!;
        if (progress.done || progress.fraction == 0) continue;
        result.add((book, progress.fraction));
        if (result.length == 8) break;
        continue;
      }
      if (recent.progress >= RecentNote.doneAt) continue; // nothing to continue
      if (!continueReadingEligible(note)) {
        continue;
      }
      result.add((note, recent.progress));
      if (result.length == 8) break;
    }
    return result;
  }

  Things? get _things => index?.view('books', () => Things(index!.notesView));

  /// The book that [chapter] is a part of.
  NoteRef? bookOf(NoteRef chapter) {
    final things = _things;
    return [
      for (final id in chapter.partOf) ?things?.byId[id],
    ].where(things!.isBook).firstOrNull;
  }

  /// How far [note] is read; null for a page that is not a book with chapters.
  BookProgress? progressOf(NoteRef note) {
    final things = _things;
    if (things == null) return null;
    final chapters = BookProgress.chaptersOf(things, note);
    return chapters.isEmpty ? null : BookProgress(chapters, mergedRecent());
  }

  /// The open chapter's place in its book, for the reader: "Chapter 7 of 40"
  /// and the way to the next one (null at the end of the book).
  ({String title, VoidCallback? onNext})? chapterPlace(NoteRef? note) {
    if (note == null || note.kind != chapterKind) return null;
    final book = bookOf(note);
    if (book == null) return null;
    final chapters = BookProgress.chaptersOf(_things!, book);
    final at = chapters.indexWhere((chapter) => chapter.path == note.path);
    if (at < 0) return null;
    return (
      title: 'Chapter ${at + 1} of ${chapters.length}',
      onNext: at + 1 == chapters.length
          ? null
          : () => readChapter(chapters[at + 1].path),
    );
  }

  /// Opens a chapter for reading. Back leads to where the reading began, not
  /// through every chapter.
  void readChapter(String path) {
    unawaited(
      home.openNote(path, rememberView: home.mode != 'read').then((opened) {
        if (mounted && opened) rebuild(() => home.mode = 'read');
      }),
    );
  }

  /// Opens [path] straight into reading mode (the shelf/rail "resume" tap); a
  /// book opens at the chapter it was left in.
  void readPath(String path) {
    final page = index?.notesByPath[path];
    final book = page == null ? null : progressOf(page);
    if (book != null) {
      return readChapter((book.next ?? book.chapters.first).path);
    }
    final fromList =
        home.mode == 'library' ||
        home.mode == 'graph' ||
        home.mode == 'database';
    unawaited(
      home.openNote(path).then((opened) {
        if (!mounted || !opened) return;
        if (fromList ||
            (home.backViews.isNotEmpty &&
                home.backViews.last.mode == 'today')) {
          rebuild(() => home.mode = 'read');
        } else {
          home.enterView('read');
        }
      }),
    );
  }

  /// Deletes a regular page after a confirm that says how many pages link
  /// to it (AU.4). Moves the editor to Today first, like [deleteArticle].
  Future<void> deletePage(NoteRef ref) async {
    if (vault == null || !canDeletePage(ref)) return;
    final messenger = ScaffoldMessenger.of(context);
    final linking = {
      ...?index?.backlinksByTarget[ref.path],
    }.where((path) => path != ref.path).length;
    var seen = await _textOf(ref.path);
    if (!context.mounted) return;
    final confirmed = await confirmDeletePage(
      context,
      ref.title,
      linking: linking,
      keptDays: seen == null ? null : deletedKeptDays,
    );
    if (!confirmed || !context.mounted) return;
    final wasOpen = note == ref.path;
    if (wasOpen && !await home.openToday()) {
      if (context.mounted) showSnack(context, 'Could not save the open page.');
      return;
    }
    if (wasOpen) seen = await _textOf(ref.path);
    if (!context.mounted) return;
    await _delete(ref, seen, messenger);
  }

  /// Deletes the page [ref] that reads [seen], with [undo]; one that can't be
  /// read goes without a copy. False when it stays: the person is told why.
  Future<bool> _delete(
    NoteRef ref,
    String? seen,
    ScaffoldMessengerState messenger, {
    bool undo = true,
  }) async {
    if (undo && seen != null) {
      return deletePageWithUndo(
        context,
        workspace,
        ref,
        seen: seen,
        device: home.deviceId,
      );
    }
    try {
      if (!await workspace.deleteNote(ref.path, over: seen)) {
        throw StateError('The page changed while it was being deleted');
      }
    } catch (error, stack) {
      showError(messenger, 'delete ${ref.title}', error, stack: stack);
      return false;
    }
    if (context.mounted) showSnack(context, 'Deleted ${ref.title}');
    return true;
  }

  /// The page as it is before the question: other text by the time it is
  /// answered stays. Null for a page that can't be read, which may still go.
  Future<String?> _textOf(String path) async {
    try {
      return await vault?.readText(path);
    } on Object {
      return null;
    }
  }

  Future<void> deleteArticle(NoteRef ref, {bool logDeleted = true}) async {
    final v = vault;
    if (v == null) return;
    final messenger = ScaffoldMessenger.of(context);
    var seen = await _textOf(ref.path);
    if (!context.mounted) return;
    final confirmed = await confirmDeleteLibraryItem(
      context,
      ref.title,
      screenshot: ref.kind == 'screenshot',
      keptDays: seen == null ? null : deletedKeptDays,
    );
    if (!confirmed || !context.mounted) return;
    if (note == ref.path) {
      // Move the editor off the doomed file first, so a dirty autosave
      // can't resurrect it; then return to the library shelf.
      if (!await home.openToday()) {
        if (context.mounted) {
          showSnack(context, 'Could not save the open article.');
        }
        return;
      }
      seen = await _textOf(ref.path);
      if (context.mounted) {
        home.backViews.clear();
        rebuild(() {
          home.primaryDestination = 2;
          home.mode = 'library';
        });
      }
    }
    if (!context.mounted) return;
    // A screenshot's picture goes too, so there is nothing to undo to.
    if (!await _delete(ref, seen, messenger, undo: ref.kind != 'screenshot')) {
      return;
    }
    if (ref.kind == 'screenshot') {
      if (screenshotAssetPath(ref) case final picture?) {
        unawaited(_dropPicture(v, picture));
      }
    }
    if (logDeleted && ref.kind == 'article') {
      await logReading(ref.title, verb: 'Deleted');
    }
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
        await deleteUnusedPictures(
          storage,
          batch,
          // Text typed but not saved yet can show the picture too.
          shown: (path) =>
              currentSource().contains(path.split('/').last.split('.').first),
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

  Future<void> rateArticle(String path, String value) async {
    if (vault == null ||
        !await guarded(
          context,
          'rate that article',
          () => workspace.mutateNote(
            path,
            (source) => replaceNoteProperty(source, 'rating', value),
          ),
        )) {
      return;
    }
    final rated = index?.notesByPath[path];
    if (rated != null) {
      await logReading(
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
      await deleteArticle(rated, logDeleted: false);
    }
  }
}
