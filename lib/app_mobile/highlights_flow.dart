part of '../app_mobile.dart';

String _counted(int count, String noun) =>
    '$count $noun${count == 1 ? '' : 's'}';

/// Book highlights (ID.44): a reader's export becomes one page per book. The
/// reading and merging rules are in `anthorum_core/highlights_import.dart`.
extension _HighlightsFlow on _HomeScreenState {
  Future<void> _importHighlights() async {
    final opened = vault;
    if (opened == null) return;
    // Without the list of notes every book would get a second page.
    if (index == null) {
      showSnack(
        context,
        'Your pages are still loading. Try again in a moment.',
      );
      return;
    }
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['txt', 'json', 'csv'],
    );
    if (picked.isEmpty || !mounted || vault != opened) return;
    try {
      await _importHighlightsFrom(opened, picked.first);
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('highlights-import', error, stack));
      if (mounted) {
        showSnack(
          context,
          'Could not import the highlights. ${importErrorText(error)}',
        );
      }
    }
  }

  Future<void> _importHighlightsFrom(Vault opened, PlatformFile picked) async {
    final HighlightsFile file;
    try {
      file = parseHighlights(
        utf8.decode(await picked.readAsBytes(), allowMalformed: true),
      );
    } on FormatException {
      if (mounted) showSnack(context, 'No highlights found in ${picked.name}');
      return;
    }
    if (dirty && !await _save(syncAfter: false)) return;
    if (!mounted || vault != opened) return;

    // Count first: an old Kindle holds hundreds of books, and pages can't be
    // taken back in one step.
    final notes = index?.notes ?? const <NoteRef>[];
    final plan = <({HighlightedBook book, String? path, Set<String> seen})>[];
    var highlights = 0, pages = 0;
    for (final book in file.books) {
      final seenPath = highlightsSeenPath(book.id);
      final path =
          bookPage(notes, book)?.path ?? workspace.recentNotePaths[book.id];
      final page = path != null && await opened.exists(path) ? path : null;
      final seen = await opened.storage.exists(seenPath)
          ? readHighlightsSeen(await opened.storage.readText(seenPath))
          : <String>{};
      final added = addHighlights(
        page == null ? null : await opened.readText(page),
        book,
        seen,
      ).added;
      if (added == 0) continue;
      highlights += added;
      if (page == null) pages++;
      plan.add((book: book, path: page, seen: seen));
    }
    if (!mounted || vault != opened) return;
    final cut = file.cut == 0
        ? ''
        : ' ${_counted(file.cut, 'passage')} left out: the book\'s copying '
              'limit was reached.';
    if (plan.isEmpty) {
      showSnack(
        context,
        file.books.isEmpty
            ? 'No highlights found in ${picked.name}'
            : 'Nothing new: these highlights are in your pages already.$cut',
      );
      return;
    }
    final confirmed = await showConfirmDialog(
      context,
      title: 'Import ${_counted(highlights, 'highlight')}?',
      message:
          'From ${_counted(plan.length, 'book')}, '
          '${pages == 0 ? 'added to their pages' : '${_counted(pages, 'new page')} in Pages'}.'
          '$cut',
      confirmLabel: 'Import',
      confirmKey: const ValueKey('highlights-import-confirm'),
    );
    if (!confirmed || !mounted || vault != opened) return;

    for (final (:book, :path, :seen) in plan) {
      var after = seen;
      if (path == null) {
        final page = addHighlights(null, book, seen);
        after = page.seen;
        final created = await _newBookPath(opened, book);
        await opened.saveNote(created, page.source);
        await workspace.persistCreatedNote(created);
        workspace.recentNotePaths[book.id] = created;
      } else {
        // Its text may have changed while the question was open.
        final saved = await workspace.mutateNote(path, (current) {
          final page = addHighlights(current, book, seen);
          after = page.seen;
          return page.source;
        });
        if (!saved) throw StateError('${book.title} could not be saved');
      }
      await opened.storage.writeText(
        highlightsSeenPath(book.id),
        writeHighlightsSeen(after),
      );
      if (vault != opened) return;
    }
    // The day's Reading list names the books, not a whole library.
    if (plan.length <= kAddedBulkLimit) {
      for (final (:book, path: _, seen: _) in plan) {
        await _logReading(book.title, verb: 'Highlights');
      }
    }
    await workspace.refreshIndex(updateStatus: false, always: true);
    _queueCloudSync();
    if (!mounted) return;
    showSnack(
      context,
      '${_counted(highlights, 'highlight')} from '
      '${_counted(plan.length, 'book')} added',
    );
  }

  /// A free file name for [book], also when only its case differs.
  Future<String> _newBookPath(Vault opened, HighlightedBook book) async {
    final stem = 'notes/${exportFileStem(book.title, fallback: book.id)}';
    final taken = {
      for (final note in index?.notes ?? const <NoteRef>[])
        note.path.toLowerCase(),
    };
    for (var number = 1; ; number++) {
      final path = number == 1 ? '$stem.typ' : '$stem ($number).typ';
      if (!taken.contains(path.toLowerCase()) && !await opened.exists(path)) {
        return path;
      }
    }
  }
}
