part of '../app_mobile.dart';

/// Reading-mode review tools (RT.2, RT.3): Highlight, Comment, Tag and
/// Entity on a selection, stored in review notes outside the text
/// (docs/vault-format.md, Review notes).
extension _ReviewFlow on _HomeScreenState {
  /// The id annotations on [path] point at: the note id, else the path.
  String _reviewTarget(String path) =>
      index?.notesByPath[path]?.id ?? path.replaceAll(RegExp(r'\.typ$'), '');

  /// Loads the annotations of [path] once per opened note, and again when
  /// the vault's files changed (a sync brought new marks).
  void _ensureReadAnnotations(String? path) {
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
        _rebuild(() {
          _readReview = review;
          _readAnnotations = review.all;
        });
      } catch (error, stack) {
        // An unreadable review note only costs the highlights.
        unawaited(AppLog.instance?.record('review-notes', error, stack));
      }
    }());
  }

  bool _isReading(Vault? opened, String path) =>
      _readAnnotationsOf == (opened, path);

  List<ReadSelectionAction> _readSelectionActions(String? path) {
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
        'Entity',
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
    final messenger = ScaffoldMessenger.of(context);
    String? comment, tag, entity;
    switch (kind) {
      case AnnotationKind.highlight:
        break;
      case AnnotationKind.comment:
        comment = await _askText('Comment');
        if (comment == null || comment.isEmpty) return;
      case AnnotationKind.tag:
        tag = (await _askText(
          'Tag',
          initialValue: selection.quote.toLowerCase(),
        ))?.replaceAll(RegExp(r'\s+'), '-');
        if (tag == null || tag.isEmpty) return;
      case AnnotationKind.entity:
        final chosen = await _chooseEntity(initialName: selection.quote);
        if (chosen == null) return;
        entity = chosen.id;
    }
    final now = DateTime.now();
    final target = _reviewTarget(path);
    try {
      final saved = await saveAnnotation(
        opened.storage,
        target: target,
        targetTitle: index?.notesByPath[path]?.title ?? _currentTitle(path),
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
      _rebuild(() {
        _readReview = DocumentReview(
          own: saved,
          received: _readReview.received,
        );
        _readAnnotations = _readReview.all;
      });
      unawaited(workspace.refreshIndex(always: true));
    } catch (error, stack) {
      _failed('save that mark', error, stack);
    }
  }

  /// Reading app bar -> Review: every mark on [path], Resolve per row.
  Future<void> _showReview(String path) async {
    final opened = vault;
    if (opened == null) return;
    final target = _reviewTarget(path);
    final messenger = ScaffoldMessenger.of(context);
    await showAppSheet<void>(
      context,
      builder: (_) => ReviewSheet(
        review: _readReview,
        onMakeTask: (annotation) => unawaited(
          _reviewTask(
            reviewTaskText(
              annotation,
              index?.notesByPath[path]?.title ?? _currentTitle(path),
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
            _failed('save that mark', error, stack);
            return;
          }
          if (!mounted || !_isReading(opened, path)) return;
          List<Annotation> swap(List<Annotation> list) => [
            for (final a in list) a.id == annotation.id ? annotation : a,
          ];
          _rebuild(() {
            _readReview = DocumentReview(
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
    final messenger = ScaffoldMessenger.of(context);
    try {
      final today = await workspace.ensureTodayNote();
      final id = await opened.nextTaskId(
        text,
        knownIds: {...?index?.tasks.map((t) => t.id)},
      );
      final saved = await workspace.mutateNote(today, (source) {
        final separator = source.isEmpty || source.endsWith('\n') ? '' : '\n';
        return '$source$separator${taskSnippet(id: id, text: text)}\n';
      });
      if (!saved) throw StateError('today\'s page could not be saved');
      unawaited(workspace.refreshIndex(always: true));
      if (mounted) showSnack(context, 'Task added to today');
    } catch (error, stack) {
      _failed('add the task', error, stack);
    }
  }
}
