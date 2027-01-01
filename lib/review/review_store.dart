import 'package:anthorum_core/anthorum_core.dart';
import '../write_turns.dart';

/// Review annotations of one document, read from the vault: the reader's own
/// review note and every installed review (docs/sharing.md, Review back).
class DocumentReview {
  const DocumentReview({
    required this.own,
    required this.received,
    this.ownOnly = false,
  });

  final List<Annotation> own;

  /// Reviewer folder name (`from-<id>-<share>`, or the comment folder of a
  /// person of a shared box) -> their annotations.
  final Map<String, List<Annotation>> received;

  /// Only [own] can be resolved: this person comments on the box, so nothing
  /// they change in another's note would be taken.
  final bool ownOnly;

  List<Annotation> get all => [
    ...own,
    for (final list in received.values) ...list,
  ];

  static const empty = DocumentReview(own: [], received: {});
}

/// True when [storage] is a shared space: own review notes go to `mine/`.
Future<bool> isSharedSpace(VaultStorage storage) async =>
    await readShareSpace(storage) != null;

/// This person's id and name when they only comment on the shared box
/// [storage]: their marks go to their own comment folder. Null otherwise.
Future<({String id, String name})?> _commenter(VaultStorage storage) async {
  final space = await lastGroupSpace(storage);
  if (space == null) return null;
  final me = await readGroupMe(storage);
  return space.commentsOnly(me)
      ? (id: me!, name: space.member(me)!.name)
      : null;
}

/// The folder under [reviewsDir] of the comments of member [id].
String _commentFolderName(String id) => commentFolder(id).split('/').last;

/// Loads the annotations on [target] from [storage].
Future<DocumentReview> loadDocumentReview(
  VaultStorage storage,
  String target,
) async {
  final inShare = await isSharedSpace(storage);
  final commenter = inShare ? null : await _commenter(storage);
  final mine = commenter == null ? null : _commentFolderName(commenter.id);
  final paths = reviewNotePaths(target, inShare: inShare);
  final own = _of(
    target,
    await _marksIn(storage, [
      for (final path in paths) mine == null ? path : _inFolder(path, mine),
    ]),
  );
  final received = <String, List<Annotation>>{};
  if (mine != null) {
    // What those who edit marked is the box's own note.
    final box = _of(target, await _marksIn(storage, paths));
    if (box.isNotEmpty) received['from-this box'] = box;
  }
  if (!inShare && await storage.exists(reviewsDir)) {
    for (final entry in await storage.list(path: reviewsDir)) {
      if (!entry.isDirectory) continue;
      final folder = entry.path.split('/').last;
      if (!folder.startsWith('from-') || folder == mine) continue;
      final list = _of(
        target,
        await _marksIn(storage, [
          for (final path in paths) _inFolder(path, folder),
        ]),
      );
      if (list.isNotEmpty) received[folder] = list;
    }
  }
  return DocumentReview(own: own, received: received, ownOnly: mine != null);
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
/// [target] (created when missing) and returns the new list. Who only comments
/// on a shared box writes in their comment folder, under their name.
Future<List<Annotation>> saveAnnotation(
  VaultStorage storage, {
  required String target,
  required String targetTitle,
  required Annotation annotation,
  required DateTime now,
}) async {
  final inShare = await isSharedSpace(storage);
  final commenter = inShare ? null : await _commenter(storage);
  String place(String path) => commenter == null
      ? path
      : _inFolder(path, _commentFolderName(commenter.id));
  final path = place(reviewNotePath(target, inShare: inShare));
  final paths = [
    for (final p in reviewNotePaths(target, inShare: inShare)) place(p),
  ];
  final added = commenter == null
      ? annotation
      : Annotation.fromJson({
          ...annotation.toJson(),
          'author': commenter.name,
        })!;
  return inWriteTurn(storage, path, () async {
    final here = await _marksIn(storage, [path]);
    final marks = await _marksIn(storage, paths);
    final next = upsertAnnotation([
      // Marks on another document in this same note stay where they are.
      for (final mark in here)
        if (mark.target != target) mark,
      ..._of(target, marks),
    ], added);
    final date =
        '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
    await storage.createDirectory(path.substring(0, path.lastIndexOf('/')));
    var note = renderReviewNote(
      target: target,
      targetTitle: targetTitle,
      annotations: next,
      date: date,
    );
    if (commenter != null) {
      // An id of its own: the box and others have a note on the same page.
      final id = reviewNoteId(target);
      note = note.replaceFirst('id: "$id",', 'id: "$id-from-${commenter.id}",');
    }
    await storage.writeText(path, note);
    return _of(target, next);
  });
}

/// Marks [id] resolved (or open again) in every note that holds it: a
/// reviewer's folder [from], or the reader's own. Who only comments changes
/// their own only.
Future<void> resolveAnnotation(
  VaultStorage storage, {
  required String target,
  required String id,
  required bool resolved,
  String? from,
}) async {
  final inShare = await isSharedSpace(storage);
  final commenter = inShare ? null : await _commenter(storage);
  if (commenter != null && from != null) return;
  final folder = commenter == null ? from : _commentFolderName(commenter.id);
  final paths = folder == null
      ? reviewNotePaths(target, inShare: inShare)
      : [
          for (final path in reviewNotePaths(target)) _inFolder(path, folder),
        ];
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
