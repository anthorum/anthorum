import 'package:anthorum_core/anthorum_core.dart';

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
  final ownPath = reviewNotePath(target, inShare: inShare);
  final own = await storage.exists(ownPath)
      ? parseAnnotations(await storage.readText(ownPath))
      : const <Annotation>[];
  final received = <String, List<Annotation>>{};
  if (!inShare && await storage.exists(reviewsDir)) {
    final name = ownPath.substring(reviewsDir.length + 1);
    for (final entry in await storage.list(path: reviewsDir)) {
      if (!entry.isDirectory) continue;
      final folder = entry.path.split('/').last;
      if (!folder.startsWith('from-')) continue;
      final path = '${entry.path}/$name';
      if (!await storage.exists(path)) continue;
      final list = parseAnnotations(await storage.readText(path));
      if (list.isNotEmpty) received[folder] = list;
    }
  }
  return DocumentReview(own: own, received: received);
}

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
  final current = await storage.exists(path)
      ? parseAnnotations(await storage.readText(path))
      : const <Annotation>[];
  final next = upsertAnnotation(current, annotation);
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
  return next;
}

/// Vault path of the review note that holds [target]'s annotations from
/// [from] (a `from-…` folder), or the reader's own note when [from] is null.
Future<String> reviewNoteFor(
  VaultStorage storage,
  String target, {
  String? from,
}) async {
  if (from == null) {
    return reviewNotePath(target, inShare: await isSharedSpace(storage));
  }
  final name = reviewNotePath(target).substring(reviewsDir.length + 1);
  return '$reviewsDir/$from/$name';
}

/// Marks [id] resolved (or open again) in the note that holds it.
Future<void> resolveAnnotation(
  VaultStorage storage, {
  required String target,
  required String id,
  required bool resolved,
  String? from,
}) async {
  final path = await reviewNoteFor(storage, target, from: from);
  if (!await storage.exists(path)) return;
  final source = await storage.readText(path);
  final next = setAnnotationResolved(source, id, resolved);
  if (next != source) await storage.writeText(path, next);
}

/// Number of review notes a shared space would send back.
Future<int> countSpaceReviewNotes(VaultStorage space) async {
  if (!await space.exists(shareReviewsDir)) return 0;
  return (await space.list(
    path: shareReviewsDir,
  )).where((e) => !e.isDirectory && isReviewNotePath(e.path)).length;
}
