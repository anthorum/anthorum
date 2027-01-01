import 'dart:async';
import 'dart:math' as math;

import 'package:anthorum_core/anthorum_core.dart'
    show Annotation, annotationFromSelection, AnnotationKind, newAnnotationId;

import '../controlled_editor.dart';

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_core/models.dart';

import '../review/review_store.dart';
import '../rich_editor.dart';
import '../vault.dart';
import '../widgets/review_sheet.dart';
import 'home_flow.dart';

/// What [ReviewFlow] needs from the home screen besides [HomeHost].
abstract interface class ReviewHost implements HomeHost {
  Future<String?> askText(String title, {String? initialValue});

  Future<NoteRef?> chooseEntity({String? initialName});

  String currentTitle(String? current);
}

/// Reading-mode review tools (RT.2, RT.3): Highlight, Comment, Tag and
/// Entity on a selection, stored in review notes outside the text
/// (docs/vault-format.md, Review notes).
class ReviewFlow extends HomeFlow<ReviewHost> {
  ReviewFlow(super.home);

  /// Review annotations of the note open in reading mode (RT.2).
  List<Annotation> _readAnnotations = const [];

  DocumentReview _readReview = DocumentReview.empty;

  (Vault?, String)? _readAnnotationsOf;

  int _readAnnotationsRevision = 0;

  /// The id annotations on [path] point at: the note id, else the path.
  String _reviewTarget(String path) =>
      index?.notesByPath[path]?.id ?? path.replaceAll(RegExp(r'\.typ$'), '');

  /// Loads the annotations of [path] once per opened note, and again when
  /// the vault's files changed (a sync brought new marks).
  /// The marks of [path] that are loaded; none while another page's are.
  List<Annotation> annotationsOf(String? path) =>
      path != null && _isReading(vault, path) ? _readAnnotations : const [];

  /// Loads the marks of [path] unless they are the ones in hand.
  void ensureReadAnnotations(String? path) {
    final opened = vault;
    if (path == null) return;
    final revision = workspace.indexRevision;
    if (_isReading(opened, path) && _readAnnotationsRevision == revision) {
      return;
    }
    if (!_isReading(opened, path)) {
      _readAnnotations = const [];
      _readReview = DocumentReview.empty;
    }
    _readAnnotationsOf = (opened, path);
    _readAnnotationsRevision = revision;
    if (opened == null) return;
    unawaited(() async {
      try {
        final review = await loadDocumentReview(
          opened.storage,
          _reviewTarget(path),
        );
        if (!mounted ||
            !_isReading(opened, path) ||
            _readAnnotationsRevision != revision) {
          return;
        }
        rebuild(() {
          _readReview = review;
          _readAnnotations = review.all;
        });
      } catch (error, stack) {
        // An unreadable review note only costs the highlights, until the next
        // build reads it again.
        if (_isReading(opened, path) && _readAnnotationsRevision == revision) {
          _readAnnotationsRevision = -1;
        }
        unawaited(AppLog.instance?.record('review-notes', error, stack));
      }
    }());
  }

  bool _isReading(Vault? opened, String path) =>
      _readAnnotationsOf == (opened, path);

  List<ReadSelectionAction> readSelectionActions(String? path) {
    if (path == null || vault == null) return const [];
    return [
      ReadSelectionAction(
        'Highlight',
        (s) => unawaited(_annotate(path, s, AnnotationKind.highlight)),
      ),
      ReadSelectionAction(
        'Comment',
        (s) => unawaited(_annotate(path, s, AnnotationKind.comment)),
      ),
      ReadSelectionAction(
        'Tag',
        (s) => unawaited(_annotate(path, s, AnnotationKind.tag)),
      ),
      ReadSelectionAction(
        'Person or place',
        (s) => unawaited(_annotate(path, s, AnnotationKind.entity)),
      ),
    ];
  }

  Future<void> _annotate(
    String path,
    ReadSelection selection,
    AnnotationKind kind,
  ) async {
    final opened = vault;
    if (opened == null) return;
    String? comment, tag, entity;
    switch (kind) {
      case AnnotationKind.highlight:
        break;
      case AnnotationKind.comment:
        comment = await home.askText('Comment');
        if (comment == null || comment.isEmpty) return;
      case AnnotationKind.tag:
        tag = (await home.askText(
          'Tag',
          initialValue: selection.quote.toLowerCase(),
        ))?.replaceAll(RegExp(r'\s+'), '-');
        if (tag == null || tag.isEmpty) return;
      case AnnotationKind.entity:
        final chosen = await home.chooseEntity(initialName: selection.quote);
        if (chosen == null) return;
        entity = chosen.id;
    }
    final now = DateTime.now();
    final target = _reviewTarget(path);
    try {
      final saved = await saveAnnotation(
        opened.storage,
        target: target,
        targetTitle: index?.notesByPath[path]?.title ?? home.currentTitle(path),
        now: now,
        annotation: annotationFromSelection(
          text: selection.visibleText,
          start: selection.start,
          end: selection.end,
          id: newAnnotationId(now, math.Random()),
          target: target,
          kind: kind,
          comment: comment,
          tag: tag,
          entity: entity,
          created: now.toUtc().toIso8601String(),
        ),
      );
      if (!mounted || !_isReading(opened, path)) return;
      rebuild(() {
        _readReview = DocumentReview(
          own: saved,
          received: _readReview.received,
          ownOnly: _readReview.ownOnly,
        );
        _readAnnotations = _readReview.all;
      });
      unawaited(workspace.refreshIndex(always: true));
    } catch (error, stack) {
      failed('save that mark', error, stack);
    }
  }

  /// Reading app bar -> Review: every mark on [path], Resolve per row.
  Future<void> showReview(String path) async {
    final opened = vault;
    if (opened == null) return;
    final target = _reviewTarget(path);
    await showAppSheet<void>(
      context,
      builder: (_) => ReviewSheet(
        review: _readReview,
        // A task goes on a page, which who only comments cannot write.
        onMakeTask: _readReview.ownOnly
            ? null
            : (annotation) => unawaited(
                _reviewTask(
                  reviewTaskText(
                    annotation,
                    index?.notesByPath[path]?.title ?? home.currentTitle(path),
                  ),
                ),
              ),
        onResolve: (annotation, from, resolved) => unawaited(() async {
          try {
            await resolveAnnotation(
              opened.storage,
              target: target,
              id: annotation.id,
              resolved: resolved,
              from: from,
            );
          } catch (error, stack) {
            failed('save that mark', error, stack);
            return;
          }
          if (!mounted || !_isReading(opened, path)) return;
          List<Annotation> swap(List<Annotation> list) => [
            for (final a in list) a.id == annotation.id ? annotation : a,
          ];
          rebuild(() {
            _readReview = DocumentReview(
              ownOnly: _readReview.ownOnly,
              own: from == null ? swap(_readReview.own) : _readReview.own,
              received: {
                for (final e in _readReview.received.entries)
                  e.key: e.key == from ? swap(e.value) : e.value,
              },
            );
            _readAnnotations = _readReview.all;
          });
        }()),
      ),
    );
  }

  /// Adds [text] as a task at the end of today's page.
  Future<void> _reviewTask(String text) async {
    final opened = vault;
    if (opened == null) return;
    try {
      final today = await workspace.ensureTodayNote();
      final id = await opened.nextTaskId(
        text,
        knownIds: {...?index?.tasks.map((t) => t.id)},
      );
      final saved = await workspace.addToNote(today, id, (source) {
        final separator = source.isEmpty || source.endsWith('\n') ? '' : '\n';
        return '$source$separator${taskSnippet(id: id, text: text)}\n';
      });
      if (!saved) throw StateError('today\'s page could not be saved');
      unawaited(workspace.refreshIndex(always: true));
      if (context.mounted) showSnack(context, 'Task added to today');
    } catch (error, stack) {
      failed('add the task', error, stack);
    }
  }
}
