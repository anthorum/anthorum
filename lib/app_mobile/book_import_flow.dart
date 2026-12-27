import 'dart:async';
import 'dart:isolate';

import 'package:anthorum_core/anthorum_core.dart'
    show bookPage, HighlightedBook;
import 'package:anthorum_core/book_import.dart'
    show BookPages, BookProblem, bookFileExtensions, bookPages, readBook;
import 'package:anthorum_core/helper_name.dart';
import 'package:anthorum_core/safe_file_name.dart' show exportFileStem;
import 'package:anthorum_core/values.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' show PdfDocument;

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/dialogs.dart';
import 'package:anthorum_ui/ds/snack.dart';
import '../free_asset.dart';
import '../import_error.dart';
import 'package:anthorum_core/models.dart';
import '../pdf/pdf_convert.dart';
import '../scanner.dart';
import 'package:anthorum_ui/surfaces.dart';
import '../vault.dart';
import 'highlights_flow.dart';
import 'home_flow.dart';
import '../write_turns.dart';

/// What [BookImportFlow] needs from the home screen besides [HomeHost].
abstract interface class BookImportHost implements HomeHost {
  Future<void> logReading(
    String title, {
    String? rating,
    String? url,
    String verb,
  });

  Future<String> newBookPath(Vault opened, HighlightedBook book);

  Future<void> openAttachment(
    String path, {
    Passage? initialPassage,
    bool asPaper,
    bool createPaper,
  });
}

/// Books and PDFs as pages (ID.48). The formats are read in
/// `anthorum_core/book_import.dart`, a PDF in `pdf/pdf_convert.dart`.
class BookImportFlow extends HomeFlow<BookImportHost> {
  BookImportFlow(super.home);

  bool get bookImportOn => workspace.shows(Surface.createBook);

  Future<void> importBookFile() async {
    final opened = vault;
    if (opened == null) return;
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const [...bookFileExtensions, 'zip', 'pdf'],
    );
    if (picked.isEmpty || !mounted || vault != opened) return;
    final file = picked.first;
    if (dirty && !await save(syncAfter: false)) return;
    if (!mounted || vault != opened) return;
    if (file.name.toLowerCase().endsWith('.pdf')) {
      await _importPdf(opened, file);
      return;
    }
    await _addBook(opened, file.name, (progress) async {
      final bytes = await file.readAsBytes();
      final pages = await _readBook(bytes, file.name);
      final extension = file.name.toLowerCase().endsWith('.fb2.zip')
          ? 'fb2.zip'
          : file.name.split('.').last.toLowerCase();
      return (
        pages: pages,
        page: bookPage(
          index?.notes ?? const [],
          HighlightedBook(pages.source.title, pages.source.author),
        ),
        original: (path: pages.originalPath(extension), bytes: bytes),
      );
    });
  }

  /// Keeps [file] in the vault on a paper page of its own and opens it there;
  /// the reader then offers to convert it.
  Future<void> _importPdf(Vault opened, PlatformFile file) async {
    try {
      final bytes = await file.readAsBytes();
      if (!await isReadablePdf(bytes)) {
        if (context.mounted) {
          showSnack(
            context,
            '${file.name} can\'t be opened as a PDF. The file may be damaged.',
          );
        }
        return;
      }
      if (!context.mounted || vault != opened) return;
      final stem = exportFileStem(
        file.name.replaceFirst(RegExp(r'\.pdf$', caseSensitive: false), ''),
        fallback: 'document',
      );
      // The same file again opens the one that is there.
      final path = await writeFreeAsset(
        opened.storage,
        (number) => 'assets/books/$stem${number == 1 ? '' : ' ($number)'}.pdf',
        bytes,
      );
      queueCloudSync();
      if (!context.mounted || vault != opened) return;
      await home.openAttachment(path, createPaper: true);
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('book-import', error, stack));
      if (context.mounted) {
        showSnack(
          context,
          'Could not import ${file.name}. ${importErrorText(error)}',
        );
      }
    }
  }

  /// Turns the PDF of [paper] into pages below it. The PDF stays as it is.
  Future<bool> convertPdfFile(
    NoteRef paper,
    PdfDocument document, {
    required VoidCallback closeReader,
  }) {
    final opened = vault!;
    return _addBook(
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
  }

  /// Reads a book with [read] behind a progress dialog, asks, and writes its
  /// pages. Whether they were written.
  Future<bool> _addBook(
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
    var waiting = true;
    void close() {
      if (!waiting) return;
      waiting = false;
      if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
    }

    void wait() {
      waiting = true;
      unawaited(
        showDialog<void>(
          context: context,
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
      final left = pages.left == 0
          ? ''
          : ' ${counted(pages.left, 'picture')} of a kind the app can\'t '
                'show ${pages.left == 1 ? 'is' : 'are'} left out.';
      final confirmed = await showConfirmDialog(
        context,
        title: '$verb “$title”?',
        message:
            '${counted(pages.chapters.length, 'page')} in Pages'
            '${pages.pictures.isEmpty ? '' : ' with ${counted(pages.pictures.length, 'picture')}'}'
            '${page == null ? '' : ', listed on “${page.title}”'}.'
            '$left${check == null ? '' : ' $check'}',
        confirmLabel: verb,
        confirmKey: const ValueKey('book-import-confirm'),
      );
      if (!confirmed || !context.mounted || vault != opened) return false;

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
      String placed(String source) => moved.entries.fold(
        source,
        (text, entry) => text.replaceAll('/${entry.key}"', '/${entry.value}"'),
      );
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
        bookPath = await home.newBookPath(
          opened,
          HighlightedBook(title, pages.source.author),
        );
        await opened.saveNote(
          bookPath,
          placed(pages.bookSource(null, original: kept)),
        );
        await workspace.persistCreatedNote(bookPath);
        workspace.recentNotePaths[pages.id] = bookPath;
      } else {
        bookPath = pagePath;
        final saved = await workspace.mutateNote(
          bookPath,
          (current) => placed(pages.bookSource(current, original: kept)),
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
