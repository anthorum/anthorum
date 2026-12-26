part of '../app_mobile.dart';

/// Books and PDFs as pages (ID.48). The formats are read in
/// `anthorum_core/book_import.dart`, a PDF in `pdf/pdf_convert.dart`.
extension _BookImportFlow on _HomeScreenState {
  bool get _bookImportOn => workspace.shows(Surface.createBook);

  Future<void> _importBook() async {
    final opened = vault;
    if (opened == null) return;
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const [...bookFileExtensions, 'zip', 'pdf'],
    );
    if (picked.isEmpty || !mounted || vault != opened) return;
    final file = picked.first;
    if (dirty && !await _save(syncAfter: false)) return;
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
        if (mounted) {
          showSnack(
            context,
            '${file.name} can\'t be opened as a PDF. The file may be damaged.',
          );
        }
        return;
      }
      if (!mounted || vault != opened) return;
      final stem = exportFileStem(
        file.name.replaceFirst(RegExp(r'\.pdf$', caseSensitive: false), ''),
        fallback: 'document',
      );
      var path = 'assets/books/$stem.pdf';
      for (var number = 2; await opened.exists(path); number++) {
        // The same file again opens the one that is there.
        if (listEquals(await opened.storage.readBytes(path), bytes)) break;
        path = 'assets/books/$stem ($number).pdf';
      }
      if (!await opened.exists(path)) {
        await opened.storage.writeBytes(path, bytes);
        _queueCloudSync();
      }
      if (!mounted || vault != opened) return;
      await _openAttachment(path, createPaper: true);
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('book-import', error, stack));
      if (mounted) {
        showSnack(
          context,
          'Could not import ${file.name}. ${importErrorText(error)}',
        );
      }
    }
  }

  /// Turns the PDF of [paper] into pages below it. The PDF stays as it is.
  Future<bool> _convertPdf(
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
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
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
      if (!mounted || vault != opened) return false;
      final pagePath = page?.path;
      final source = pagePath == null ? null : await opened.readText(pagePath);
      if (!mounted || vault != opened) return false;
      final first = pages.chapters.first.id;
      if (source != null && source.contains(typstString(first))) {
        showSnack(context, '${pages.source.title} is in your pages already');
        beforeOpen?.call();
        await _openPath(pagePath!);
        return false;
      }
      final title = pages.source.title;
      final left = pages.left == 0
          ? ''
          : ' ${_counted(pages.left, 'picture')} of a kind the app can\'t '
                'show ${pages.left == 1 ? 'is' : 'are'} left out.';
      final confirmed = await showConfirmDialog(
        context,
        title: '$verb “$title”?',
        message:
            '${_counted(pages.chapters.length, 'page')} in Pages'
            '${pages.pictures.isEmpty ? '' : ' with ${_counted(pages.pictures.length, 'picture')}'}'
            '${page == null ? '' : ', listed on “${page.title}”'}.'
            '$left${check == null ? '' : ' $check'}',
        confirmLabel: verb,
        confirmKey: const ValueKey('book-import-confirm'),
      );
      if (!confirmed || !mounted || vault != opened) return false;

      progress.value = 'Writing pages';
      wait();
      for (final MapEntry(key: path, value: bytes) in pages.pictures.entries) {
        await opened.storage.writeBytes(path, bytes);
      }
      if (original != null) {
        await opened.storage.writeBytes(original.path, original.bytes);
      }
      final folder = await _bookFolder(opened, pages);
      final parentId = page?.id ?? pages.id;
      final parentTitle = page?.title ?? title;
      for (var i = 0; i < pages.chapters.length; i++) {
        progress.value = 'Page ${i + 1} of ${pages.chapters.length}';
        final path = '$folder/${pages.chapterFile(i)}';
        // A page from an earlier import may hold the reader's own words.
        if (!await opened.exists(path) ||
            !pages.isChapter(await opened.readText(path), i)) {
          await opened.saveNote(
            path,
            pages.chapterSource(i, parentId, parentTitle),
          );
        }
        await workspace.persistCreatedNote(path);
        workspace.recentNotePaths[pages.chapters[i].id] = path;
        if (vault != opened) return false;
      }
      // Last, so that an import that was cut off can be done again.
      final String home;
      if (pagePath == null) {
        home = await _newBookPath(
          opened,
          HighlightedBook(title, pages.source.author),
        );
        await opened.saveNote(
          home,
          pages.bookSource(null, original: original?.path),
        );
        await workspace.persistCreatedNote(home);
        workspace.recentNotePaths[pages.id] = home;
      } else {
        home = pagePath;
        final saved = await workspace.mutateNote(
          home,
          (current) => pages.bookSource(current, original: original?.path),
        );
        if (!saved) throw StateError('${page!.title} could not be saved');
      }
      if (page == null) await _logReading(title, verb: 'Added');
      await workspace.refreshIndex(updateStatus: false, always: true);
      _queueCloudSync();
      close();
      if (!mounted || vault != opened) return true;
      beforeOpen?.call();
      await _openPath(home);
      return true;
    } on BookProblem catch (problem) {
      close();
      if (mounted) showSnack(context, problem.message);
    } catch (error, stack) {
      close();
      unawaited(AppLog.instance?.record('book-import', error, stack));
      if (mounted) {
        showSnack(context, 'Could not import $name. ${importErrorText(error)}');
      }
    } finally {
      close();
      progress.dispose();
    }
    return false;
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
