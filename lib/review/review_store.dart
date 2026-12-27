import 'package:anthorum_core/anthorum_core.dart';
import '../write_turns.dart';

/// Review annotations of one document, read from the vault: the reader's own
/// review note and every installed review (docs/sharing.md, Review back).
class DocumentReview {
  const DocumentReview({required this.own, required this.received});

  final List<Annotation> own;

  /// Reviewer folder name (`from-<id>-<share>`) -> their annotations.
  final Map<String, List<Annotation>> received;

  List<Annotation> get all => [
    ...own,
    for (final list in received.values) ...list,
  ];

  static const empty = DocumentReview(own: [], received: {});
}

/// True when [storage] is a shared space: own review notes go to `mine/`.
Future<bool> isSharedSpace(VaultStorage storage) async =>
    await readShareSpace(storage) != null;

/// Loads the annotations on [target] from [storage].
Future<DocumentReview> loadDocumentReview(
  VaultStorage storage,
  String target,
) async {
  final inShare = await isSharedSpace(storage);
  final own = _of(
    target,
    await _marksIn(storage, reviewNotePaths(target, inShare: inShare)),
  );
  final received = <String, List<Annotation>>{};
  if (!inShare && await storage.exists(reviewsDir)) {
    final paths = reviewNotePaths(target);
    for (final entry in await storage.list(path: reviewsDir)) {
      if (!entry.isDirectory) continue;
      final folder = entry.path.split('/').last;
      if (!folder.startsWith('from-')) continue;
      final list = _of(
        target,
        await _marksIn(storage, [
          for (final path in paths) _inFolder(path, folder),
        ]),
      );
      if (list.isNotEmpty) received[folder] = list;
    }
  }
  return DocumentReview(own: own, received: received);
}

/// The marks in the notes at [paths]; a later note wins for the same mark.
Future<List<Annotation>> _marksIn(
  VaultStorage storage,
  List<String> paths,
) async {
  final marks = <String, Annotation>{};
  for (final path in paths) {
    if (!await storage.exists(path)) continue;
    for (final mark in parseAnnotations(await storage.readText(path))) {
      marks[mark.id] = mark;
    }
  }
  return marks.values.toList();
}

/// A note can hold marks on another document whose name was cut the same way.
List<Annotation> _of(String target, List<Annotation> marks) => [
  for (final mark in marks)
    if (mark.target == target) mark,
];

String _inFolder(String path, String folder) =>
    '$reviewsDir/$folder/${path.split('/').last}';

/// Adds or replaces [annotation] in the reader's own review note of
/// [target] (created when missing) and returns the new list.
Future<List<Annotation>> saveAnnotation(
  VaultStorage storage, {
  required String target,
  required String targetTitle,
  required Annotation annotation,
  required DateTime now,
}) async {
  final inShare = await isSharedSpace(storage);
  final path = reviewNotePath(target, inShare: inShare);
  return inWriteTurn(storage, path, () async {
    final here = await _marksIn(storage, [path]);
    final marks = await _marksIn(
      storage,
      reviewNotePaths(target, inShare: inShare),
    );
    final next = upsertAnnotation([
      // Marks on another document in this same note stay where they are.
      for (final mark in here)
        if (mark.target != target) mark,
      ..._of(target, marks),
    ], annotation);
    final date =
        '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
    await storage.createDirectory(path.substring(0, path.lastIndexOf('/')));
    await storage.writeText(
      path,
      renderReviewNote(
        target: target,
        targetTitle: targetTitle,
        annotations: next,
        date: date,
      ),
    );
    return _of(target, next);
  });
}

/// Marks [id] resolved (or open again) in every note that holds it: a
/// reviewer's folder [from], or the reader's own.
Future<void> resolveAnnotation(
  VaultStorage storage, {
  required String target,
  required String id,
  required bool resolved,
  String? from,
}) async {
  final paths = from == null
      ? reviewNotePaths(target, inShare: await isSharedSpace(storage))
      : [for (final path in reviewNotePaths(target)) _inFolder(path, from)];
  for (final path in paths) {
    if (!await storage.exists(path)) continue;
    await inWriteTurn(storage, path, () async {
      final source = await storage.readText(path);
      final next = setAnnotationResolved(source, id, resolved);
      if (next != source) await storage.writeText(path, next);
    });
  }
}

/// Number of review notes a shared space would send back.
Future<int> countSpaceReviewNotes(VaultStorage space) async {
  if (!await space.exists(shareReviewsDir)) return 0;
  return (await space.list(
    path: shareReviewsDir,
  )).where((e) => !e.isDirectory && isReviewNotePath(e.path)).length;
}
