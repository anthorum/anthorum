import 'dart:async';
import 'dart:io' show FileSystemException;
import 'dart:isolate';

import 'package:anthorum_core/anthorum_core.dart'
    show bookPage, HighlightedBook;
import 'package:anthorum_core/book_import.dart'
    show BookPages, BookProblem, bookPages, pagesOnPage, readBook;
import 'package:anthorum_core/helper_name.dart';
import 'package:anthorum_core/values.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart'
    show PdfDocument, PdfException, pdfrxFlutterInitialize;

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/dialogs.dart';
import 'package:anthorum_ui/ds/snack.dart';

import '../free_asset.dart';
import '../import/kept_book.dart';
import '../import/outside_file.dart';
import '../import/readable_files.dart';
import '../import_error.dart';

import 'package:anthorum_core/models.dart';

import '../pdf/paper_link.dart';
import '../pdf/pdf_convert.dart';
import '../play_build.dart';
import '../scanner.dart';
import '../vault.dart';
import '../vault_registry.dart';
import '../widgets/outside_reader.dart';
import 'highlights_flow.dart';
import 'home_flow.dart';
import 'paper_page.dart';
import '../write_turns.dart';

/// What [BookImportFlow] needs from the home screen besides [HomeHost].
abstract interface class BookImportHost implements HomeHost {
  Future<void> logReading(
    String title, {
    String? rating,
    String? url,
    String verb,
  });

  Future<String> newBookPage(Vault opened, HighlightedBook book, String source);

  /// The import of a highlights file picked under "Book or PDF".
  Future<void> importHighlights({({String name, Uint8List bytes})? picked});

  Future<void> switchVault(VaultEntry entry);
}

const _highlightEndings = ['txt', 'json', 'csv'];

/// Books and PDFs as pages (ID.48). The formats are read in
/// `anthorum_core/book_import.dart`, a PDF in `pdf/pdf_convert.dart`.
class BookImportFlow extends HomeFlow<BookImportHost> {
  BookImportFlow(super.home);

  /// "Book or PDF" of the Library's New, in every vault: the file opens for
  /// reading, and a file of highlights becomes pages.
  Future<void> importBookFile() async {
    final opened = vault;
    if (opened == null) return;
    final highlights = extensionOffered('highlights');
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: [
        ...readableExtensions,
        'zip',
        if (highlights) ..._highlightEndings,
      ],
    );
    if (picked.isEmpty || !mounted || vault != opened) return;
    final file = picked.first;
    final ending = file.name.split('.').last.toLowerCase();
    try {
      if (await file.length() > maxOutsideBytes) {
        throw BookProblem('${file.name} is too large to open.');
      }
      final bytes = await file.readAsBytes();
      if (!context.mounted || vault != opened) return;
      if (highlights && _highlightEndings.contains(ending)) {
        await home.importHighlights(picked: (name: file.name, bytes: bytes));
        return;
      }
      _read(OutsideFile(file.name, bytes));
    } on BookProblem catch (problem) {
      if (context.mounted) showSnack(context, problem.message);
    } catch (error, stack) {
      failed('open the file', error, stack);
    }
  }

  /// A file the system asked Anthorum to open, when it is a book or a PDF by
  /// its name. False leaves it to the caller.
  Future<bool> takeFile(String path) async {
    if (readableExtension(path) == null) return false;
    await openOutsideFile(path);
    return true;
  }

  /// The same for a share from another app. [aside] has the phone keep the
  /// share and gives what ends that: the file being kept in a vault, or the
  /// reader closed. A file that can't be opened is not taken, and [why] says
  /// it to the person, who can still attach it.
  Future<({bool taken, String? why})> takeShared(
    Map<String, String> data,
    VoidCallback Function() aside,
  ) async {
    final path = data['path'];
    final name = data['name'] ?? path?.split('/').last;
    if (path == null || readableExtension(name!, data['mime']) == null) {
      return (taken: false, why: null);
    }
    final OutsideFile file;
    try {
      file = await readOutsideFile(path, name: name, mime: data['mime']);
    } on BookProblem catch (problem) {
      return (taken: false, why: problem.message);
    } on FileSystemException catch (error, stack) {
      unawaited(AppLog.instance?.record('read a shared file', error, stack));
      return (taken: false, why: '$name could not be read.');
    }
    if (!context.mounted) return (taken: false, why: null);
    final read = Completer<String?>();
    VoidCallback? release;
    Future<void>? keeping;
    var over = false, failed = false;
    void end() {
      over = true;
      release?.call();
      release = null;
    }

    final navigator = Navigator.of(context);
    final route = _reader(
      file,
      onRead: (problem) {
        if (!read.isCompleted) read.complete(problem);
      },
      onKept: end,
      onKeeping: (work) => keeping = work.then((kept) {
        if (kept == false) failed = true;
      }),
    );
    unawaited(
      navigator.push<void>(route).then((_) async {
        // Closed by the person, perhaps while it was still opening.
        if (!read.isCompleted) read.complete(null);
        // Or while it was still being kept.
        await keeping;
        // Not in a vault though the person wanted it: the phone has it again
        // at the next start.
        if (!failed) end();
      }),
    );
    // Until then the phone has the share as one without an answer.
    if (await read.future case final why?) {
      if (route.isActive) navigator.removeRoute(route);
      return (taken: false, why: why);
    }
    release = aside();
    if (over) end();
    return (taken: true, why: null);
  }

  /// Opens a file from outside for reading; nothing is written.
  Future<void> openOutsideFile(
    String path, {
    String? name,
    String? mime,
  }) async {
    try {
      final file = await readOutsideFile(path, name: name, mime: mime);
      if (context.mounted) _read(file);
    } on BookProblem catch (problem) {
      if (context.mounted) showSnack(context, problem.message);
    }
  }

  void _read(OutsideFile file) =>
      unawaited(Navigator.of(context).push<void>(_reader(file)));

  Route<void> _reader(
    OutsideFile file, {
    void Function(String? problem)? onRead,
    VoidCallback? onKept,
    void Function(Future<bool?> keeping)? onKeeping,
  }) {
    // Null when the person said no after all.
    Future<bool> told(Future<bool?> keeping) async {
      onKeeping?.call(keeping);
      final kept = await keeping ?? false;
      if (kept) onKept?.call();
      return kept;
    }

    return MaterialPageRoute(
      builder: (_) => OutsideReaderScreen(
        file: file,
        places: [
          for (final entry in vaultRegistry?.entries ?? const <VaultEntry>[])
            (id: entry.id, name: entry.name),
        ],
        place: vaultRegistry?.activeId,
        onRead: onRead,
        onKeep: (id) => told(_keep(file, id)),
        onTurnIntoPages: (id, close) => told(
          _turnIntoPages(file, id, () {
            // The reader makes room for the pages, which are there.
            onKept?.call();
            close();
          }),
        ),
      ),
    );
  }

  /// The vault [id], opened if another one is; null when it did not open or
  /// the person may only read it, which is said.
  Future<Vault?> _useVault(String id) async {
    final entry = vaultRegistry?.entries.where((e) => e.id == id).firstOrNull;
    if (entry == null) return null;
    if (vaultRegistry!.activeId != id) await home.switchVault(entry);
    if (!mounted || vaultRegistry?.activeId != id) return null;
    if (dirty && !await save(syncAfter: false)) return null;
    // A share stays with the phone then: nothing is kept.
    if (!context.mounted || toldReader(context, workspace)) return null;
    return vault;
  }

  Future<bool> _keep(OutsideFile file, String id) async {
    try {
      final opened = await _useVault(id);
      if (opened == null) return false;
      if (file.isPdf) {
        await _keepPdf(opened, file);
      } else {
        await _keepBook(opened, file);
      }
      queueCloudSync();
      return true;
    } on BookProblem catch (problem) {
      if (context.mounted) showSnack(context, problem.message);
    } catch (error, stack) {
      failed('keep ${file.name}', error, stack);
    }
    return false;
  }

  /// The PDF and its paper page, whose path this gives. The same file again
  /// finds both.
  Future<String> _keepPdf(Vault opened, OutsideFile file) async {
    final path = await writeFreeAsset(
      opened.storage,
      (number) =>
          'assets/books/${file.stem}${number == 1 ? '' : ' ($number)'}.pdf',
      file.bytes,
    );
    _stillIn(opened);
    await workspace.refreshIndex(updateStatus: false, always: true);
    _stillIn(opened);
    final existing = paperPagesForPdf(index!, path);
    if (existing.isNotEmpty) return existing.first.path;
    final page = await createPaperPage(workspace, opened, path);
    await workspace.refreshIndex(updateStatus: false, always: true);
    return page;
  }

  /// The index and the pages are those of the vault open now: stops when that
  /// is not [opened] any more.
  void _stillIn(Vault opened) {
    if (vault != opened) {
      throw const BookProblem('Not kept: another box was opened meanwhile.');
    }
  }

  /// The e-book's file on a page of its own, not turned into pages.
  Future<void> _keepBook(Vault opened, OutsideFile file) async {
    final pages = await _readBook(file.bytes, file.name);
    _stillIn(opened);
    final original = await writeFreeAsset(
      opened.storage,
      (number) => numberedPath(pages.originalPath(file.extension), number),
      file.bytes,
    );
    _stillIn(opened);
    await workspace.refreshIndex(updateStatus: false, always: true);
    _stillIn(opened);
    final book = HighlightedBook(pages.source.title, pages.source.author);
    final (pages: kept, page: found) = await _pageFor(opened, pages);
    _stillIn(opened);
    var page = found?.path;
    if (page == null) {
      page = await home.newBookPage(
        opened,
        book,
        keptBookSource(kept, null, original),
      );
      // The page is there; only the index of the other vault has no use for it.
      if (vault != opened) return;
      await workspace.persistCreatedNote(page);
      workspace.recentNotePaths[kept.id] = page;
    } else if (!await workspace.mutateNote(
      page,
      (current) => keptBookSource(kept, current, original),
    )) {
      throw StateError('${book.title} could not be saved');
    }
    await workspace.refreshIndex(updateStatus: false, always: true);
  }

  /// Whether it is kept; null when the person said no to the pages.
  Future<bool?> _turnIntoPages(
    OutsideFile file,
    String id,
    VoidCallback closeReader,
  ) async {
    PdfDocument? document;
    try {
      final opened = await _useVault(id);
      if (opened == null) return false;
      // A vault just opened may still be listing its pages: without them a
      // book would get a second page.
      await workspace.refreshIndex(updateStatus: false, always: true);
      if (!file.isPdf) {
        return await _importBook(opened, file, beforeOpen: closeReader);
      }
      final path = await _keepPdf(opened, file);
      queueCloudSync();
      final source = await opened.readText(path);
      final paper = scanNote(path, source);
      if (source.contains(typstString('${paper.id}-001'))) {
        closeReader();
        await openPath(path);
        return true;
      }
      try {
        await pdfrxFlutterInitialize();
        document = await PdfDocument.openData(file.bytes);
      } on PdfException {
        // A password, mostly: the reader asks for it, this does not.
      }
      if (!context.mounted || vault != opened) return true;
      if (document == null || !(document.permissions?.allowsCopying ?? true)) {
        showSnack(
          context,
          'This PDF is protected, so it can\'t be turned into pages. It is '
          'kept as it is.',
        );
        return true;
      }
      await convertPdfFile(paper, document, closeReader: closeReader);
      return true;
    } on BookProblem catch (problem) {
      if (context.mounted) showSnack(context, problem.message);
    } catch (error, stack) {
      failed('turn ${file.name} into pages', error, stack);
    } finally {
      unawaited(document?.dispose());
    }
    return false;
  }

  /// The page that has the title of [pages] and is not another book's, and
  /// the pages as they go on it.
  Future<({BookPages pages, NoteRef? page})> _pageFor(
    Vault opened,
    BookPages pages,
  ) async {
    final source = pages.source;
    final book = HighlightedBook(source.title, source.author);
    final notes = [...index?.notes ?? const <NoteRef>[]];
    while (true) {
      final page = bookPage(notes, book);
      if (page == null || source.author.isNotEmpty) {
        return (pages: pages, page: page);
      }
      final on = pagesOnPage(source, pages, await opened.readText(page.path));
      if (on != null) return (pages: on, page: page);
      notes.remove(page);
    }
  }

  Future<bool?> _importBook(
    Vault opened,
    OutsideFile file, {
    VoidCallback? beforeOpen,
  }) => _addBook(opened, file.name, (progress) async {
    final (:pages, :page) = await _pageFor(
      opened,
      await _readBook(file.bytes, file.name),
    );
    return (
      pages: pages,
      page: page,
      original: (path: pages.originalPath(file.extension), bytes: file.bytes),
    );
  }, beforeOpen: beforeOpen);

  /// Turns the PDF of [paper] into pages below it. The PDF stays as it is.
  Future<bool> convertPdfFile(
    NoteRef paper,
    PdfDocument document, {
    required VoidCallback closeReader,
  }) async {
    if (toldReader(context, workspace)) return false;
    final opened = vault!;
    final written = await _addBook(
      opened,
      paper.title,
      (progress) async => (
        pages: await convertPdf(
          document,
          title: paper.title,
          id: paper.id,
          onPage: (page, pages) => progress.value = 'Page $page of $pages',
        ),
        page: paper,
        original: null,
      ),
      verb: 'Convert',
      beforeOpen: closeReader,
      check:
          'Tables and drawings can come out wrong: '
          'compare them with the PDF, which stays as it is.',
    );
    return written ?? false;
  }

  /// Reads a book with [read] behind a progress dialog, asks, and writes its
  /// pages. Whether they were written; null when the person said no.
  Future<bool?> _addBook(
    Vault opened,
    String name,
    Future<
      ({
        BookPages pages,
        NoteRef? page,
        ({String path, Uint8List bytes})? original,
      })
    >
    Function(ValueNotifier<String> progress)
    read, {
    String verb = 'Import',
    String? check,
    VoidCallback? beforeOpen,
  }) async {
    final progress = ValueNotifier('Reading $name');
    final navigator = Navigator.of(context, rootNavigator: true);
    Route<void>? waiting;
    // Its own dialog only: a reader may have opened over it meanwhile.
    void close() {
      final route = waiting;
      waiting = null;
      if (route != null && route.isActive) navigator.removeRoute(route);
    }

    void wait() {
      unawaited(
        navigator.push(
          // No frame: progress only: it closes by itself when the work ends
          waiting = DialogRoute<void>(
            context: context,
            themes: InheritedTheme.capture(
              from: context,
              to: navigator.context,
            ),
            barrierDismissible: false,
            builder: (context) => PopScope(
              canPop: false,
              child: AlertDialog(
                title: Text('${verb}ing'),
                content: ValueListenableBuilder<String>(
                  valueListenable: progress,
                  builder: (context, message, _) => Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const LinearProgressIndicator(),
                      const SizedBox(height: kSpace16),
                      Text(message),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    wait();
    try {
      final (:pages, :page, :original) = await read(progress);
      close();
      if (!context.mounted || vault != opened) return false;
      final pagePath = page?.path;
      final source = pagePath == null ? null : await opened.readText(pagePath);
      if (!context.mounted || vault != opened) return false;
      final first = pages.chapters.first.id;
      if (source != null && source.contains(typstString(first))) {
        showSnack(context, '${pages.source.title} is in your pages already');
        beforeOpen?.call();
        await openPath(pagePath!);
        return false;
      }
      final title = pages.source.title;
      final left = [
        if (pages.left > 0)
          ' ${counted(pages.left, 'picture')} of a kind the app can\'t '
              'show ${pages.left == 1 ? 'is' : 'are'} left out.',
        if (pages.tooLarge.isNotEmpty)
          ' Too large (over 50 MB) and left out: '
              '${pages.tooLarge.join(', ')}.',
      ].join();
      // The question names where the pages go (NU.5, NU.12).
      final place = vaultRegistry?.active.name;
      final confirmed = await showConfirmDialog(
        context,
        title: '$verb “$title”?',
        message:
            '${counted(pages.chapters.length, 'page')} in '
            '${place == null ? 'Pages' : '“$place”'}'
            '${pages.pictures.isEmpty ? '' : ' with ${counted(pages.pictures.length, 'picture')}'}'
            '${page == null ? '' : ', listed on “${page.title}”'}.'
            '$left${check == null ? '' : ' $check'}',
        confirmLabel: verb,
        confirmKey: const ValueKey('book-import-confirm'),
      );
      if (!context.mounted || vault != opened) return false;
      if (!confirmed) return null;

      progress.value = 'Writing pages';
      wait();
      // An import of another edition that was cut off left its own files, and
      // pages that show them.
      final moved = <String, String>{};
      for (final MapEntry(key: path, value: bytes) in [
        ...pages.pictures.entries,
        if (original != null) MapEntry(original.path, original.bytes),
      ]) {
        final free = await writeFreeAsset(
          opened.storage,
          (number) => numberedPath(path, number),
          bytes,
        );
        if (free != path) moved[path] = free;
      }
      String placed(String source) => withMovedPaths(source, moved);
      final kept = original == null
          ? null
          : moved[original.path] ?? original.path;
      final folder = await _bookFolder(opened, pages);
      final parentId = page?.id ?? pages.id;
      final parentTitle = page?.title ?? title;
      for (var i = 0; i < pages.chapters.length; i++) {
        progress.value = 'Page ${i + 1} of ${pages.chapters.length}';
        final path = await _saveChapter(
          opened,
          '$folder/${pages.chapterFile(i)}',
          placed(pages.chapterSource(i, parentId, parentTitle)),
          (source) => pages.isChapter(source, i),
        );
        await workspace.persistCreatedNote(path);
        workspace.recentNotePaths[pages.chapters[i].id] = path;
        if (vault != opened) return false;
      }
      // Last, so that an import that was cut off can be done again.
      final String bookPath;
      if (pagePath == null) {
        bookPath = await home.newBookPage(
          opened,
          HighlightedBook(title, pages.source.author),
          pages.bookSource(null, original: kept, place: placed),
        );
        await workspace.persistCreatedNote(bookPath);
        workspace.recentNotePaths[pages.id] = bookPath;
      } else {
        bookPath = pagePath;
        final saved = await workspace.mutateNote(
          bookPath,
          (current) => pages.bookSource(current, original: kept, place: placed),
        );
        if (!saved) throw StateError('${page!.title} could not be saved');
      }
      if (page == null) await home.logReading(title, verb: 'Added');
      await workspace.refreshIndex(updateStatus: false, always: true);
      queueCloudSync();
      close();
      if (!context.mounted || vault != opened) return true;
      beforeOpen?.call();
      await openPath(bookPath);
      return true;
    } on BookProblem catch (problem) {
      close();
      if (context.mounted) showSnack(context, problem.message);
    } catch (error, stack) {
      close();
      unawaited(AppLog.instance?.record('book-import', error, stack));
      if (context.mounted) {
        showSnack(context, 'Could not import $name. ${importErrorText(error)}');
      }
    } finally {
      close();
      progress.dispose();
    }
    return false;
  }

  /// Writes [source] at [path], or beside it when another page has that name.
  /// A page of an earlier import stays: it may hold the reader's own words.
  Future<String> _saveChapter(
    Vault opened,
    String path,
    String source,
    bool Function(String source) isChapter,
  ) async {
    final stem = path.substring(0, path.length - '.typ'.length);
    for (var number = 1; ; number++) {
      final free = number == 1 ? path : '$stem ($number).typ';
      if (await createInTurn(
            opened.storage,
            free,
            () => opened.saveNote(free, source),
          ) ||
          isChapter(await opened.readText(free))) {
        return free;
      }
    }
  }

  /// A folder for the chapters: new, or the one an import of the same book
  /// left behind when it was cut off.
  Future<String> _bookFolder(Vault opened, BookPages pages) async {
    for (var number = 1; ; number++) {
      final folder =
          'notes/books/${pages.folderName}${number == 1 ? '' : ' ($number)'}';
      final lower = '${folder.toLowerCase()}/';
      final first = '$folder/${pages.chapterFile(0)}';
      if (await opened.exists(first)) {
        if (pages.isChapter(await opened.readText(first), 0)) return folder;
        continue;
      }
      if (!(index?.notes ?? const <NoteRef>[]).any(
        (note) => note.path.toLowerCase().startsWith(lower),
      )) {
        return folder;
      }
    }
  }
}

// On its own, so that the isolate gets only what it names.
Future<BookPages> _readBook(Uint8List bytes, String name) {
  // An isolate starts with the helper's old name.
  final helper = helperName;
  return Isolate.run(() {
    helperName = helper;
    return bookPages(readBook(bytes, name));
  });
}
