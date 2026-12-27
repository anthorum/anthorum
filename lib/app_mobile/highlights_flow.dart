import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart'
    show
        addHighlights,
        bookPage,
        HighlightedBook,
        HighlightsFile,
        highlightsSeenPath,
        parseHighlights,
        readHighlightsSeen,
        writeHighlightsSeen;
import 'package:anthorum_core/safe_file_name.dart' show exportFileStem;
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/dialogs.dart';
import 'package:anthorum_ui/ds/snack.dart';
import '../write_turns.dart' show createInTurn;
import '../import_error.dart';
import 'package:anthorum_core/models.dart';
import '../reading_log.dart';
import '../vault.dart';
import 'home_flow.dart';

String counted(int count, String noun) =>
    '$count $noun${count == 1 ? '' : 's'}';

/// What [HighlightsFlow] needs from the home screen besides [HomeHost].
abstract interface class HighlightsHost implements HomeHost {
  Future<void> logReading(
    String title, {
    String? rating,
    String? url,
    String verb,
  });
}

/// Book highlights (ID.44): a reader's export becomes one page per book. The
/// reading and merging rules are in `anthorum_core/highlights_import.dart`.
class HighlightsFlow extends HomeFlow<HighlightsHost> {
  HighlightsFlow(super.home);

  /// [picked] is a file chosen already, from "Book or PDF" of the Library.
  Future<void> importHighlights({
    ({String name, Uint8List bytes})? picked,
  }) async {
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
    try {
      var file = picked;
      if (file == null) {
        final chosen = await FilePicker.pickFiles(
          type: FileType.custom,
          allowedExtensions: const ['txt', 'json', 'csv'],
        );
        if (chosen.isEmpty) return;
        file = (
          name: chosen.first.name,
          bytes: await chosen.first.readAsBytes(),
        );
      }
      if (!context.mounted || vault != opened) return;
      await _importHighlightsFrom(opened, file);
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('highlights-import', error, stack));
      if (context.mounted) {
        showSnack(
          context,
          'Could not import the highlights. ${importErrorText(error)}',
        );
      }
    }
  }

  Future<void> _importHighlightsFrom(
    Vault opened,
    ({String name, Uint8List bytes}) picked,
  ) async {
    final HighlightsFile file;
    try {
      file = parseHighlights(utf8.decode(picked.bytes, allowMalformed: true));
    } on FormatException {
      if (context.mounted) {
        showSnack(
          context,
          '${picked.name} is damaged or is not an export of highlights',
        );
      }
      return;
    }
    if (dirty && !await save(syncAfter: false)) return;
    if (!context.mounted || vault != opened) return;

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
    if (!context.mounted || vault != opened) return;
    final cut = file.cut == 0
        ? ''
        : ' ${counted(file.cut, 'passage')} left out: the book\'s copying '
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
      title: 'Import ${counted(highlights, 'highlight')}?',
      message:
          'From ${counted(plan.length, 'book')}, '
          '${pages == 0 ? 'added to their pages' : '${counted(pages, 'new page')} in Pages'}.'
          '$cut',
      confirmLabel: 'Import',
      confirmKey: const ValueKey('highlights-import-confirm'),
    );
    if (!confirmed || !context.mounted || vault != opened) return;

    for (final (:book, :path, :seen) in plan) {
      var after = seen;
      if (path == null) {
        final page = addHighlights(null, book, seen);
        after = page.seen;
        final created = await newBookPage(opened, book, page.source);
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
        await home.logReading(book.title, verb: 'Highlights');
      }
    }
    await workspace.refreshIndex(updateStatus: false, always: true);
    queueCloudSync();
    if (!context.mounted) return;
    showSnack(
      context,
      '${counted(highlights, 'highlight')} from '
      '${counted(plan.length, 'book')} added',
    );
  }

  /// Makes the page of [book] with [source] under a free file name, also when
  /// only its case differs, and gives its path.
  Future<String> newBookPage(
    Vault opened,
    HighlightedBook book,
    String source,
  ) async {
    final stem = 'notes/${exportFileStem(book.title, fallback: book.id)}';
    final taken = {
      for (final note in index?.notes ?? const <NoteRef>[])
        note.path.toLowerCase(),
    };
    for (var number = 1; ; number++) {
      final path = number == 1 ? '$stem.typ' : '$stem ($number).typ';
      if (!taken.contains(path.toLowerCase()) &&
          await createInTurn(
            opened.storage,
            path,
            () => opened.saveNote(path, source),
          )) {
        return path;
      }
    }
  }
}
