import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:anthorum_core/scanner.dart';

import '../database/anthorum_database.dart';
import 'annotation_reattach.dart';
import 'annotation_migration.dart';
import 'pdf_extraction.dart';
import 'pdf_reader_store.dart';
import 'pdf_text_view.dart';
import '../widgets/banner.dart';
import '../widgets/snack.dart';
import '../widgets/constants.dart';
import '../widgets/ds/app_empty_state.dart';
import '../widgets/ds/page_header.dart' show BarTitle;

/// The vault owns the database; leaving the reader never closes it.
class PdfReaderScreen extends StatefulWidget {
  const PdfReaderScreen({
    super.key,
    required this.bytes,
    required this.path,
    required this.database,
    this.initialSourceVersionId,
    this.initialStartOffset,
    this.initialEndOffset,
    this.passages = const [],
    this.passageIdStem,
    this.onSavePassage,
    this.onCommentPassage,
    this.onNewNoteFromPassage,
    this.initialPassage,
    this.onConvert,
    this.onDeclineConvert,
    this.convertDeclined = false,
  });
  final Uint8List bytes;
  final String path;
  final AnthorumDatabase? database;
  final String? initialSourceVersionId;
  final int? initialStartOffset;
  final int? initialEndOffset;
  final List<Passage> passages;
  final String? passageIdStem;
  final Future<bool> Function(Passage)? onSavePassage;
  final Future<bool> Function(String id, String? comment)? onCommentPassage;
  final void Function(Passage)? onNewNoteFromPassage;
  final Passage? initialPassage;

  /// Turns the PDF into pages that reflow; null offers nothing.
  final Future<void> Function(PdfDocument)? onConvert;
  final VoidCallback? onDeclineConvert;

  /// The offer was turned down: it stays in the text view only.
  final bool convertDeclined;

  @override
  State<PdfReaderScreen> createState() => _PdfReaderScreenState();
}

class _PdfReaderScreenState extends State<PdfReaderScreen> {
  final _controller = PdfViewerController();
  PdfExtraction? _extraction;
  PdfDocument? _document;
  List<AnnotationData> _annotations = [];
  late List<Passage> _passages;
  bool _preparing = false;
  bool _saving = false;
  bool _hasSelection = false;
  bool _showTextView = false;
  int _textPage = 0;
  AnnotationData? _reassigningAnnotation;
  String? _status;
  var _viewerGeneration = 0;
  var _passwordAttempts = 0;
  var _passwordRequired = false;
  late var _convertDeclined = widget.convertDeclined;
  var _converting = false;

  bool get _offersConvert =>
      widget.onConvert != null &&
      _extraction != null &&
      _extraction!.status != PdfExtractionStatus.unsupported &&
      (_document?.permissions?.allowsCopying ?? true) &&
      (!_convertDeclined || _showTextView);

  Future<void> _convert() async {
    setState(() => _converting = true);
    try {
      await widget.onConvert!(_document!);
    } finally {
      if (mounted) setState(() => _converting = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _passages = List.of(widget.passages);
    if (widget.database == null && widget.onSavePassage == null) {
      _status = 'Read only: highlights save on a paper page.';
    }
  }

  Future<void> _prepare(PdfDocument document) async {
    if (_preparing ||
        _extraction != null ||
        (widget.database == null && widget.onSavePassage == null)) {
      return;
    }
    _document = document;
    _preparing = true;
    try {
      final pages = <String?>[];
      for (final page in document.pages) {
        if (!mounted) return;
        // Use the viewer's structured text, so selected UTF-16 ranges agree.
        pages.add((await page.loadStructuredText()).fullText);
      }
      if (!mounted) return;
      final extraction = widget.database == null
          ? await readPdfText(bytes: widget.bytes, pageTexts: pages)
          : await persistPdfReaderExtraction(
              database: widget.database!,
              path: widget.path,
              bytes: widget.bytes,
              pageTexts: pages,
            );
      if (!mounted) return;
      _extraction = extraction;
      if (widget.database != null) {
        final annotations = await _refreshAnnotations();
        await _migrateAnnotations(annotations);
      }
      if (mounted) {
        setState(() {
          _status = extraction.status == PdfExtractionStatus.extracted
              ? null
              : 'No selectable text. You can still read this PDF.';
        });
      }
      await _openInitialCitation(extraction);
      final initialPassage = widget.initialPassage;
      if (initialPassage != null) {
        final target = anchorPassage(
          passage: initialPassage,
          pages: extraction.pages,
        );
        if (target.status == ReattachmentStatus.exact) {
          await _navigate(target);
        } else if (mounted) {
          setState(
            () => _status = target.status == ReattachmentStatus.ambiguous
                ? 'This passage appears more than once in the current PDF.'
                : 'This passage is not present in the current PDF.',
          );
        }
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _status =
              'Could not prepare highlights. Reopen this PDF to retry.',
        );
      }
    } finally {
      _preparing = false;
    }
  }

  Future<String?> _passwordProvider() async {
    _passwordAttempts++;
    final password = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _PdfPasswordDialog(attempts: _passwordAttempts),
    );
    if (password == null && mounted) {
      setState(() => _passwordRequired = true);
    }
    return password;
  }

  void _handleDocumentLoadFinished(PdfDocumentRef ref, bool succeeded) {
    if (mounted &&
        !succeeded &&
        ref.resolveListenable().error is PdfPasswordException) {
      setState(() => _passwordRequired = true);
    }
  }

  void _tryPasswordAgain() {
    setState(() {
      _passwordAttempts = 0;
      _passwordRequired = false;
      _viewerGeneration++;
    });
  }

  Future<void> _openInitialCitation(PdfExtraction extraction) async {
    final versionId = widget.initialSourceVersionId;
    final start = widget.initialStartOffset;
    final end = widget.initialEndOffset;
    if (versionId == null || start == null || end == null) return;
    if (versionId != extraction.sourceVersionId) {
      if (mounted) setState(() => _status = 'This citation is out of date.');
      return;
    }
    final range = pdfPageRangeForOffset(extraction, start, end);
    if (range == null || range.end <= range.start) {
      if (mounted) setState(() => _status = 'This citation cannot be opened.');
      return;
    }
    final document = _document;
    if (document == null ||
        range.page < 0 ||
        range.page >= document.pages.length) {
      return;
    }
    try {
      final pageText = await document.pages[range.page].loadStructuredText();
      if (!mounted || range.end > pageText.fullText.length) return;
      await _controller.goToPage(pageNumber: range.page + 1);
      if (!mounted) return;
      await _controller.textSelectionDelegate.setTextSelectionPointRange(
        PdfTextSelectionRange.fromPoints(
          PdfTextSelectionPoint(pageText, range.start),
          PdfTextSelectionPoint(pageText, range.end - 1),
        ),
      );
    } catch (_) {
      if (mounted) setState(() => _status = 'This citation cannot be opened.');
    }
  }

  Future<List<AnnotationData>> _refreshAnnotations() async {
    final db = widget.database!;
    final version = await (db.select(
      db.sourceVersions,
    )..where((row) => row.id.equals(_extraction!.sourceVersionId))).getSingle();
    final versions = await db.sourceVersionsFor(version.sourceId);
    final annotations = <AnnotationData>[];
    for (final item in versions) {
      annotations.addAll(await db.annotationsFor(item.id));
    }
    if (mounted) setState(() => _annotations = annotations);
    return annotations;
  }

  Future<void> _migrateAnnotations(List<AnnotationData> annotations) async {
    if (widget.onSavePassage == null || annotations.isEmpty) return;
    final stem =
        widget.passageIdStem ??
        widget.path.split('/').last.replaceFirst(RegExp(r'\.[^.]*$'), '');
    final known = <String>{
      for (final passage in widget.passages)
        '${passage.page}\u0000${passage.quote}',
    };
    var moved = 0;
    for (final annotation in annotations) {
      final passage = passageFromAnnotation(annotation, stem, Random());
      final key = '${passage.page}\u0000${passage.quote}';
      try {
        // Once the passage is on the page, the page owns it: drop the device
        // copy so a passage the user deletes later does not come back.
        final onPage = known.contains(key);
        if (onPage || await _savePassage(passage) != null) {
          if (!onPage) {
            known.add(key);
            moved++;
          }
          await widget.database!.deleteAnnotation(annotation.id);
        }
      } catch (_) {
        if (mounted) showSnack(context, 'Could not move a device highlight.');
      }
      if (!mounted) return;
    }
    if (mounted) await _refreshAnnotations();
    if (moved > 0 && mounted) {
      showSnack(context, 'Moved $moved highlights to the paper page');
    }
  }

  /// The passage the page holds after saving: the existing one when these
  /// words on this page are already marked (the page dedupes by page+quote),
  /// otherwise [passage]; null when the save failed.
  Future<Passage?> _savePassage(Passage passage) async {
    final savePassage = widget.onSavePassage;
    if (savePassage == null) return null;
    for (final existing in _passages) {
      if (existing.page == passage.page && existing.quote == passage.quote) {
        return existing;
      }
    }
    if (!await savePassage(passage)) return null;
    if (mounted) setState(() => _passages = [..._passages, passage]);
    return passage;
  }

  Widget? _buildContextMenu(
    BuildContext context,
    PdfViewerContextMenuBuilderParams params,
  ) {
    final selection = params.textSelectionDelegate;
    final items = [
      if (params.isTextSelectionEnabled &&
          selection.isCopyAllowed &&
          selection.hasSelectedText)
        ContextMenuButtonItem(
          onPressed: selection.copyTextSelection,
          type: ContextMenuButtonType.copy,
        ),
      if (params.isTextSelectionEnabled && !selection.isSelectingAllText)
        ContextMenuButtonItem(
          onPressed: selection.selectAllText,
          type: ContextMenuButtonType.selectAll,
        ),
    ];
    if (items.isEmpty) return null;
    return Align(
      alignment: Alignment.topLeft,
      child: AdaptiveTextSelectionToolbar.buttonItems(
        anchors: TextSelectionToolbarAnchors(
          primaryAnchor: params.anchorA,
          secondaryAnchor: params.anchorB,
        ),
        buttonItems: items,
      ),
    );
  }

  void _toggleTextView() {
    final pages = _extraction?.pages.length ?? 0;
    if (pages == 0) return;
    setState(() {
      if (!_showTextView) {
        final current = _controller.isReady ? _controller.pageNumber ?? 1 : 1;
        _textPage = (current - 1).clamp(0, pages - 1).toInt();
      }
      _showTextView = !_showTextView;
    });
  }

  void _turnTextPage(int delta) {
    final pages = _extraction?.pages.length ?? 0;
    final next = _textPage + delta;
    if (next < 0 || next >= pages) return;
    setState(() => _textPage = next);
    // Keep the PDF on the same page for when the reader switches back.
    if (_controller.isReady) {
      unawaited(_controller.goToPage(pageNumber: next + 1));
    }
  }

  Future<void> _saveTextSelection(({int start, int end}) range) async {
    final extraction = _extraction;
    final savePassage = widget.onSavePassage;
    if (extraction == null || savePassage == null) return;
    // The PDF viewer may be offstage; the text view's own page is the truth.
    final pageIndex = _textPage;
    if (pageIndex < 0 || pageIndex >= extraction.pages.length) return;
    final stem =
        widget.passageIdStem ??
        widget.path.split('/').last.replaceFirst(RegExp(r'\.[^.]*$'), '');
    final page = extraction.pages[pageIndex];
    final passage = passageFromSelection(
      pageText: page.text,
      start: range.start,
      end: range.end,
      page: pageIndex + 1,
      id: newPassageId(stem, pageIndex + 1, Random()),
    );
    try {
      final stored = await _savePassage(passage);
      if (!mounted) return;
      if (stored != null) {
        _showPassageSaved(stored);
      } else {
        showSnack(context, 'Could not save highlight. Please try again.');
      }
    } catch (_) {
      if (mounted) {
        showSnack(context, 'Could not save highlight. Please try again.');
      }
    }
  }

  Future<void> _saveSelection() async {
    final extraction = _extraction;
    if (extraction == null || _saving) return;
    setState(() => _saving = true);
    try {
      final selection = _controller.textSelectionDelegate;
      if (!selection.isCopyAllowed) return;
      final ranges = await selection.getSelectedTextRanges();
      if (ranges.isEmpty) return;
      final reassigning = _reassigningAnnotation;
      if (reassigning != null) {
        if (ranges.length != 1) {
          throw StateError('Select one replacement range');
        }
        final range = ranges.single;
        await reassignPdfReaderSelection(
          database: widget.database!,
          annotationId: reassigning.id,
          extraction: extraction,
          page: range.pageNumber - 1,
          localStart: range.start,
          localEnd: range.end,
        );
        await _refreshAnnotations();
        if (mounted) {
          setState(() => _reassigningAnnotation = null);
          showSnack(context, 'Highlight reassigned');
        }
      } else {
        final savePassage = widget.onSavePassage;
        if (savePassage != null) {
          final document = _document!;
          final stem =
              widget.passageIdStem ??
              widget.path.split('/').last.replaceFirst(RegExp(r'\.[^.]*$'), '');
          for (final range in ranges) {
            final page = range.pageNumber - 1;
            final pageText =
                (await document.pages[page].loadStructuredText()).fullText;
            final passage = passageFromSelection(
              pageText: pageText,
              start: range.start,
              end: range.end,
              page: page + 1,
              id: newPassageId(stem, page + 1, Random()),
            );
            final stored = await _savePassage(passage);
            if (stored == null) throw StateError('Could not save passage');
            _showPassageSaved(stored);
          }
        } else {
          await widget.database!.transaction(() async {
            for (final range in ranges) {
              await savePdfReaderSelection(
                database: widget.database!,
                extraction: extraction,
                page: range.pageNumber - 1,
                localStart: range.start,
                localEnd: range.end,
              );
            }
          });
          await _refreshAnnotations();
          if (mounted) showSnack(context, 'Highlight saved');
        }
      }
    } catch (_) {
      if (mounted) {
        showSnack(context, 'Could not save highlight. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _showPassageSaved(Passage passage) {
    if (!mounted) return;
    showSnack(
      context,
      'Passage saved',
      persist: false,
      action: SnackBarAction(
        label: 'Actions',
        onPressed: () => _passageActions(passage),
      ),
    );
  }

  Future<void> _passageActions(Passage passage) async {
    final action = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Passage saved'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.comment_outlined),
              title: const Text('Comment'),
              onTap: () => Navigator.pop(context, 'comment'),
            ),
            ListTile(
              leading: const Icon(Icons.note_add_outlined),
              title: const Text('New note from passage'),
              onTap: () => Navigator.pop(context, 'note'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'note') {
      widget.onNewNoteFromPassage?.call(passage);
    } else if (action == 'comment') {
      await _editPassageComment(passage);
    }
  }

  Future<void> _editPassageComment(Passage passage) async {
    final saveComment = widget.onCommentPassage;
    if (saveComment == null) return;
    // The field keeps its own controller: one disposed here was still in use
    // while the dialog faded out.
    var text = passage.comment ?? '';
    final comment = await showDialog<String?>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Comment on passage'),
        content: TextFormField(
          initialValue: text,
          onChanged: (value) => text = value,
          autofocus: true,
          minLines: 1,
          maxLines: 4,
          decoration: const InputDecoration(
            border: kFieldBorder,
            helperText: 'Leave empty to remove the comment.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (!mounted || comment == null) return;
    final saved = await saveComment(
      passage.id,
      comment.isEmpty ? null : comment,
    );
    if (!mounted) return;
    if (saved) {
      setState(() {
        _passages = [
          for (final item in _passages)
            if (item.id == passage.id)
              Passage(
                id: item.id,
                page: item.page,
                quote: item.quote,
                prefix: item.prefix,
                suffix: item.suffix,
                comment: comment.isEmpty ? null : comment,
              )
            else
              item,
        ];
      });
      showSnack(context, 'Comment saved');
    } else {
      showSnack(context, 'Could not save comment.');
    }
  }

  ReattachedAnnotation _target(AnnotationData annotation) {
    final extraction = _extraction!;
    if (annotation.sourceVersionId == extraction.sourceVersionId) {
      return ReattachedAnnotation(
        status: ReattachmentStatus.exact,
        page: annotation.page,
        startOffset: annotation.startOffset,
        endOffset: annotation.endOffset,
      );
    }
    return reattachAnnotation(quote: annotation.quote, pages: extraction.pages);
  }

  Future<void> _navigate(ReattachedAnnotation target) async {
    final document = _document;
    final extraction = _extraction;
    if (document == null || extraction == null || target.page == null) return;
    try {
      final page = target.page!;
      if (page < 0 || page >= extraction.pages.length) return;
      final text = await document.pages[page].loadStructuredText();
      if (!mounted) return;
      final start = target.startOffset! - extraction.pages[page].start;
      final end = target.endOffset! - extraction.pages[page].start;
      if (start < 0 || end > text.fullText.length || end <= start) return;
      await _controller.goToPage(pageNumber: page + 1);
      if (!mounted) return;
      await _controller.textSelectionDelegate.setTextSelectionPointRange(
        PdfTextSelectionRange.fromPoints(
          PdfTextSelectionPoint(text, start),
          PdfTextSelectionPoint(text, end - 1),
        ),
      );
    } catch (_) {
      if (mounted) {
        showSnack(context, 'Could not open this highlight.');
      }
    }
  }

  Future<void> _review(AnnotationData annotation, ReattachedAnnotation target) {
    final message = target.status == ReattachmentStatus.ambiguous
        ? 'This quote appears more than once in the current PDF.'
        : 'This quote is not present in the current PDF.';
    return showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Highlight needs review'),
        content: Text(
          '$message\n\n“${annotation.quote}”\n\n${annotation.context}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(context);
              if (mounted) {
                setState(() => _reassigningAnnotation = annotation);
              }
            },
            child: const Text('Select replacement'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: BarTitle(widget.path.split('/').last),
      actions: [
        if (_extraction?.pages.isNotEmpty ?? false)
          TextButton(
            onPressed: _toggleTextView,
            child: Text(_showTextView ? 'PDF' : 'Text'),
          ),
        IconButton(
          tooltip: 'Save highlight',
          icon: const Icon(Icons.bookmark_add_outlined),
          onPressed:
              _hasSelection &&
                  _extraction?.status == PdfExtractionStatus.extracted &&
                  !_saving
              ? _saveSelection
              : null,
        ),
        Builder(
          builder: (context) => IconButton(
            tooltip: 'Highlights',
            icon: const Icon(Icons.bookmarks_outlined),
            onPressed: () => Scaffold.of(context).openEndDrawer(),
          ),
        ),
      ],
    ),
    endDrawer: Drawer(
      child: SafeArea(
        child: Column(
          children: [
            const ListTile(title: Text('Highlights')),
            if (_annotations.isEmpty && _passages.isEmpty)
              Padding(
                padding: const EdgeInsets.all(kSpace16),
                child: Text(
                  widget.database == null && widget.onSavePassage == null
                      ? 'No highlights'
                      : 'Select text, then choose Save highlight.',
                ),
              ),
            Expanded(
              child: ListView(
                children: [
                  if (_passages.isNotEmpty)
                    const ListTile(title: Text('Paper passages')),
                  for (final passage in _passages)
                    Builder(
                      builder: (context) {
                        // Until the text is read, the page it was marked on.
                        final target = switch (_extraction?.pages) {
                          final pages? => anchorPassage(
                            passage: passage,
                            pages: pages,
                          ),
                          null => ReattachedAnnotation(
                            status: ReattachmentStatus.exact,
                            page: passage.page - 1,
                          ),
                        };
                        return ListTile(
                          title: Text(
                            passage.quote,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            target.status == ReattachmentStatus.exact
                                ? 'Page ${target.page! + 1}${passage.comment == null ? '' : ' · ${passage.comment}'}'
                                : target.status == ReattachmentStatus.ambiguous
                                ? 'Needs review: quote appears more than once'
                                : 'Needs review: quote not found',
                          ),
                          onTap: () {
                            Navigator.pop(context);
                            if (target.status == ReattachmentStatus.exact) {
                              _navigate(target);
                            } else {
                              showSnack(
                                context,
                                target.status == ReattachmentStatus.ambiguous
                                    ? 'This passage appears more than once in the PDF.'
                                    : 'This passage is not present in the PDF.',
                              );
                            }
                          },
                          trailing: PopupMenuButton<String>(
                            tooltip: 'Passage actions',
                            onSelected: (value) {
                              if (value == 'comment') {
                                _editPassageComment(passage);
                              }
                              if (value == 'note') {
                                widget.onNewNoteFromPassage?.call(passage);
                              }
                            },
                            itemBuilder: (context) => [
                              if (widget.onCommentPassage != null)
                                const PopupMenuItem(
                                  value: 'comment',
                                  child: Text('Comment'),
                                ),
                              if (widget.onNewNoteFromPassage != null)
                                const PopupMenuItem(
                                  value: 'note',
                                  child: Text('New note from passage'),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                  if (_annotations.isNotEmpty)
                    const ListTile(title: Text('Device highlights')),
                  for (final annotation in _annotations)
                    Builder(
                      builder: (context) {
                        final target = _target(annotation);
                        final exact = target.status == ReattachmentStatus.exact;
                        return ListTile(
                          title: Text(
                            annotation.quote,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            exact
                                ? 'Page ${target.page! + 1}'
                                : target.status == ReattachmentStatus.ambiguous
                                ? 'Needs review: quote appears more than once'
                                : 'Needs review: quote not found',
                          ),
                          onTap: () {
                            Navigator.pop(context);
                            if (exact) {
                              _navigate(target);
                            } else {
                              _review(annotation, target);
                            }
                          },
                        );
                      },
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
    body: Column(
      children: [
        if (_status != null)
          Padding(
            padding: const EdgeInsets.all(kSpace8),
            child: Text(_status!),
          ),
        if (_offersConvert)
          appBanner(
            key: const ValueKey('pdf-convert-offer'),
            backgroundColor: null,
            content: const Text(
              'Read it as pages that fit your screen? The PDF stays as it is.',
            ),
            actions: [
              if (!_convertDeclined)
                TextButton(
                  onPressed: () {
                    setState(() => _convertDeclined = true);
                    widget.onDeclineConvert?.call();
                  },
                  child: const Text('Not now'),
                ),
              TextButton(
                key: const ValueKey('pdf-convert'),
                onPressed: _converting ? null : () => unawaited(_convert()),
                child: const Text('Convert'),
              ),
            ],
          ),
        if (_reassigningAnnotation != null)
          appBanner(
            backgroundColor: null,
            content: const Text(
              'Select replacement text, then save highlight.',
            ),
            actions: [
              TextButton(
                onPressed: () => setState(() => _reassigningAnnotation = null),
                child: const Text('Cancel'),
              ),
            ],
          ),
        Expanded(
          // The viewer stays mounted under the text view so its controller,
          // extraction and reading position survive the toggle.
          child: IndexedStack(
            index: _showTextView && _extraction != null ? 1 : 0,
            children: [
              _passwordRequired
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            'This PDF is password-protected.',
                            key: Key('pdf-password-required'),
                          ),
                          TextButton(
                            onPressed: _tryPasswordAgain,
                            child: const Text('Try again'),
                          ),
                        ],
                      ),
                    )
                  : PdfViewer.data(
                      widget.bytes,
                      key: ValueKey(_viewerGeneration),
                      sourceName: '${widget.path}#$_viewerGeneration',
                      passwordProvider: _passwordProvider,
                      useProgressiveLoading: false,
                      controller: _controller,
                      params: PdfViewerParams(
                        onViewerReady: (doc, _) => _prepare(doc),
                        onDocumentLoadFinished: _handleDocumentLoadFinished,
                        // pdfrx's own menu is flutter/material's toolbar; under
                        // material_ui's MaterialApp it finds no localizations
                        // and paints a grey error box over the whole viewer.
                        buildContextMenu: _buildContextMenu,
                        // Its own error page is a developer's stack trace.
                        errorBannerBuilder: (context, error, _, _) => ColoredBox(
                          color: Theme.of(context).colorScheme.surface,
                          child: AppEmptyState.error(
                            title: 'This PDF can\'t be opened',
                            hint:
                                'The file may be damaged or not complete. Get '
                                'it again where it came from.',
                            details: '$error',
                          ),
                        ),
                        textSelectionParams: PdfTextSelectionParams(
                          onTextSelectionChange: (selection) {
                            if (mounted) {
                              setState(
                                () => _hasSelection =
                                    selection.hasSelectedText &&
                                    selection.isCopyAllowed,
                              );
                            }
                          },
                        ),
                      ),
                    ),
              if (_extraction case final extraction?
                  when extraction.pages.isNotEmpty)
                PdfTextView(
                  key: ValueKey(_textPage),
                  page: extraction
                      .pages[_textPage.clamp(0, extraction.pages.length - 1)],
                  pageLabel:
                      'p. ${_textPage + 1} of ${extraction.pages.length}',
                  onPrevious: _textPage > 0 ? () => _turnTextPage(-1) : null,
                  onNext: _textPage < extraction.pages.length - 1
                      ? () => _turnTextPage(1)
                      : null,
                  onSaveSelection: _saveTextSelection,
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _PdfPasswordDialog extends StatefulWidget {
  const _PdfPasswordDialog({required this.attempts});

  final int attempts;

  @override
  State<_PdfPasswordDialog> createState() => _PdfPasswordDialogState();
}

class _PdfPasswordDialogState extends State<_PdfPasswordDialog> {
  final controller = TextEditingController();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.attempts > 1 ? 'Wrong password, try again' : 'Password required',
    ),
    content: TextField(
      key: const Key('pdf-password-field'),
      controller: controller,
      obscureText: true,
      autofocus: true,
      decoration: const InputDecoration(
        border: kFieldBorder,
        labelText: 'Password',
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, controller.text),
        child: const Text('Open'),
      ),
    ],
  );
}
