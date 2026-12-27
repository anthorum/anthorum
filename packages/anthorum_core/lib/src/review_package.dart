/// Review packages (`.anthorumreview`): a shared space's reviewer sends their
/// review notes back to the owner (docs/sharing.md, "Review back").
///
/// [buildReviewPackage] reads only `mine/reviews/*.typ` of a shared space;
/// [parseReviewPackage] validates one on the owner's side and
/// [installReview] writes it under `notes/reviews/from-<reviewer>-<share>/`, never
/// touching anything else. A newer package replaces the older one.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

import 'annotations.dart';
import 'share.dart' show readShareSpace;
import 'storage.dart';
import 'write_turns.dart';

/// Owner-side records of installed review packages, one per folder.
const reviewRecordsDir = '_system/reviews';

/// A built `.anthorumreview`.
class ReviewPackage {
  const ReviewPackage({
    required this.zip,
    required this.manifest,
    required this.paths,
  });

  final Uint8List zip;
  final Map<String, Object?> manifest;

  /// `mine/reviews/...` paths it carries.
  final List<String> paths;
}

/// Builds the review package of the shared space [space]. Throws
/// [StateError] when [space] is not a shared space or holds no review notes.
Future<ReviewPackage> buildReviewPackage(
  VaultStorage space, {
  required String reviewer,
  required String reviewerId,
  required DateTime builtAt,
}) async {
  final record = await readShareSpace(space);
  if (record == null) throw StateError('Not a shared space');
  const dir = shareReviewsDir;
  final files = <String, List<int>>{};
  if (await space.exists(dir)) {
    for (final entry in await space.list(path: dir)) {
      if (entry.isDirectory || !isReviewNotePath(entry.path)) continue;
      files[entry.path] = await space.readBytes(entry.path);
    }
  }
  if (files.isEmpty) throw StateError('No review notes to send');
  final paths = files.keys.toList()..sort();
  final when = builtAt.toUtc().toIso8601String();
  final manifest = <String, Object?>{
    'schema': 1,
    'kind': 'review',
    'share': record.id,
    'shareName': record.name,
    'ownerId': record.ownerId,
    'shareVersion': record.version,
    'reviewer': reviewer,
    'reviewerId': reviewerId,
    'builtAt': when,
    'files': [
      for (final path in paths)
        {'path': path, 'sha256': sha256.convert(files[path]!).toString()},
    ],
  };
  final manifestBytes = utf8.encode(
    const JsonEncoder.withIndent('  ').convert(manifest),
  );
  final archive = Archive()
    ..addFile(
      ArchiveFile('manifest.json', manifestBytes.length, manifestBytes),
    );
  for (final path in paths) {
    archive.addFile(ArchiveFile(path, files[path]!.length, files[path]!));
  }
  return ReviewPackage(
    zip: Uint8List.fromList(
      ZipEncoder().encodeBytes(archive, modified: builtAt.toUtc()),
    ),
    manifest: manifest,
    paths: paths,
  );
}

/// A validated `.anthorumreview`.
class ReviewPackageContents {
  const ReviewPackageContents({
    required this.share,
    required this.ownerId,
    required this.reviewer,
    required this.reviewerId,
    required this.builtAt,
    required this.files,
  });

  final String share, ownerId, reviewer, reviewerId, builtAt;

  /// `mine/reviews/<name>.typ` -> bytes, hash-verified UTF-8.
  final Map<String, Uint8List> files;

  /// Owner-side folder: `notes/reviews/from-<reviewerId>-<share>`.
  String get folder => '$reviewsDir/from-$reviewerId-$share';
}

final _idPattern = RegExp(r'^[a-z0-9][a-z0-9-]{0,63}$');

final _reviewIdLine = RegExp(r'^(  id: "review-[^"\\]*)(",)$', multiLine: true);

/// Reads a `.anthorumreview` ZIP. Throws [FormatException].
ReviewPackageContents parseReviewPackage(Uint8List zip) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(zip);
  } catch (_) {
    throw const FormatException('Not a review package');
  }
  final entries = <String, Uint8List>{
    for (final f in archive.files)
      if (f.isFile) f.name: f.content,
  };
  final rawManifest = entries['manifest.json'];
  if (rawManifest == null) throw const FormatException('No manifest');
  final Object? manifest;
  try {
    manifest = jsonDecode(utf8.decode(rawManifest));
  } catch (_) {
    throw const FormatException('Unreadable manifest');
  }
  if (manifest is! Map ||
      manifest['schema'] != 1 ||
      manifest['kind'] != 'review') {
    throw const FormatException('Not a review package');
  }
  final Map<Object?, Object?> m = manifest;
  String field(String key) {
    final value = m[key];
    if (value is! String || value.isEmpty) {
      throw FormatException('Manifest lacks $key');
    }
    return value;
  }

  final share = field('share'), reviewerId = field('reviewerId');
  if (!_idPattern.hasMatch(share) || !_idPattern.hasMatch(reviewerId)) {
    throw const FormatException('Bad share or reviewer id');
  }
  final listed = m['files'];
  if (listed is! List || listed.isEmpty) {
    throw const FormatException('Manifest lists no files');
  }
  final files = <String, Uint8List>{};
  for (final item in listed) {
    if (item is! Map || item['path'] is! String || item['sha256'] is! String) {
      throw const FormatException('Bad file entry');
    }
    final path = item['path'] as String;
    if (!isReviewNotePath(path)) {
      throw FormatException('Not a review note path: $path');
    }
    final bytes = entries[path];
    if (bytes == null || sha256.convert(bytes).toString() != item['sha256']) {
      throw FormatException('Missing or changed file: $path');
    }
    try {
      utf8.decode(bytes);
    } on FormatException {
      throw FormatException('Not a text file: $path');
    }
    files[path] = bytes;
  }
  final builtAt = field('builtAt');
  if (DateTime.tryParse(builtAt) == null) {
    throw const FormatException('Bad build time');
  }
  return ReviewPackageContents(
    share: share,
    ownerId: field('ownerId'),
    reviewer: field('reviewer'),
    reviewerId: reviewerId,
    builtAt: builtAt,
    files: files,
  );
}

/// What [installReview] did.
class ReviewInstallResult {
  const ReviewInstallResult({
    required this.folder,
    required this.written,
    required this.removed,
    required this.annotations,
  });

  final String folder;
  final List<String> written, removed;

  /// Annotations in the installed notes.
  final int annotations;
}

/// Installs [contents] into the owner's [vault]. Throws [StateError] when
/// the package was made for another owner, or is not newer than the one
/// already installed from the same reviewer and share. When a file can't be
/// written, the notes installed before are put back.
Future<ReviewInstallResult> installReview(
  VaultStorage vault,
  ReviewPackageContents contents, {
  required String ownerId,
}) async {
  if (contents.ownerId != ownerId) {
    throw StateError('This review is for another owner');
  }
  final folder = contents.folder;
  final recordPath =
      '$reviewRecordsDir/${folder.substring(reviewsDir.length + 1)}.json';
  Map<String, Object?>? previous;
  if (await vault.exists(recordPath)) {
    try {
      final json = jsonDecode(utf8.decode(await vault.readBytes(recordPath)));
      if (json is Map<String, Object?>) previous = json;
    } on FormatException {
      throw StateError(
        'The record of the installed review is damaged: $recordPath. '
        'Delete it to install this review over the one that is there.',
      );
    }
  }
  final previousBuilt = previous?['builtAt'];
  // A time that can't be read, from before it was checked, blocks nothing.
  final installedAt = previousBuilt is String
      ? DateTime.tryParse(previousBuilt)
      : null;
  if (installedAt != null &&
      !DateTime.parse(contents.builtAt).isAfter(installedAt)) {
    throw StateError('A newer or equal review is already installed');
  }
  // Each note is read once: what was settled in it since is found by the
  // comparison before the write.
  final before = <String, List<int>?>{};
  Future<List<int>?> bytesOf(String path) async => before.containsKey(path)
      ? before[path]
      : before[path] = await vault.exists(path)
            ? await vault.readBytes(path)
            : null;
  Future<Map<String, Annotation>> marksOf(String path) async => {
    for (final mark in parseAnnotations(
      utf8.decode(await bytesOf(path) ?? const [], allowMalformed: true),
    ))
      mark.id: mark,
  };
  final old = previous?['files'];
  final oldPaths = [
    if (old is List)
      for (final path in old.whereType<String>())
        if (path.startsWith('$folder/')) path,
  ];
  // A mark's note can have another name now (see [reviewNotePaths]).
  final installed = {for (final path in oldPaths) ...await marksOf(path)};
  final notes = <String, List<int>>{};
  var count = 0;
  for (final entry in contents.files.entries) {
    final name = entry.key.substring('$shareReviewsDir/'.length);
    final target = '$folder/$name';
    if (!isSafeVaultPath(target)) continue;
    // The owner's own review note of the same target has the same id: the
    // installed copy gets the reviewer's id and the share's appended, as the
    // folder does (one reviewer can read the same note in two shares).
    var text = utf8.decode(entry.value);
    // What the owner has settled stays so, unless the reviewer changed the
    // mark since.
    final had = {...installed, ...await marksOf(target)};
    for (final mark in parseAnnotations(text)) {
      final settled = had[mark.id];
      if (settled != null &&
          settled.resolved &&
          !mark.resolved &&
          jsonEncode(mark) == jsonEncode(settled.copyWith(resolved: false))) {
        text = setAnnotationResolved(text, mark.id, true);
      }
    }
    notes[target] = utf8.encode(
      text.replaceFirstMapped(
        _reviewIdLine,
        (m) => '${m[1]}-${folder.substring(reviewsDir.length + 1)}${m[2]}',
      ),
    );
    count += parseAnnotations(text).length;
  }
  final written = notes.keys.toList()..sort();
  final removed = <String>[
    for (final path in oldPaths)
      if (!notes.containsKey(path) && await bytesOf(path) != null) path,
  ];
  final touched = <String>[];
  try {
    for (final MapEntry(key: path, value: bytes) in notes.entries) {
      await inWriteTurn(vault, path, () async {
        final now = await vault.exists(path)
            ? await vault.readBytes(path)
            : null;
        if (base64.encode(now ?? const []) !=
            base64.encode(before[path] ?? const [])) {
          throw StateError(
            'A note of this review changed meanwhile. Open the review again.',
          );
        }
        touched.add(path);
        await vault.writeBytes(path, bytes);
      });
    }
    for (final path in removed) {
      await inWriteTurn(vault, path, () async {
        if (!await vault.exists(path) ||
            base64.encode(await vault.readBytes(path)) !=
                base64.encode(before[path]!)) {
          throw StateError(
            'A note of this review changed meanwhile. Open the review again.',
          );
        }
        touched.add(path);
        await vault.delete(path);
      });
    }
    // Last: a stop before this leaves a package that can be opened again.
    await vault.writeBytes(
      recordPath,
      utf8.encode(
        const JsonEncoder.withIndent('  ').convert({
          'schema': 1,
          'share': contents.share,
          'reviewer': contents.reviewer,
          'reviewerId': contents.reviewerId,
          'builtAt': contents.builtAt,
          'files': written,
        }),
      ),
    );
  } catch (error) {
    for (final path in touched) {
      try {
        await inWriteTurn(vault, path, () async {
          final there = await vault.exists(path);
          // An answer given since then stays.
          final ours = notes[path];
          if (ours == null
              ? there
              : !there ||
                    base64.encode(await vault.readBytes(path)) !=
                        base64.encode(ours)) {
            return;
          }
          final bytes = before[path];
          if (bytes != null) {
            await vault.writeBytes(path, bytes);
          } else {
            await vault.delete(path);
          }
        });
      } on Exception catch (_) {
        // The others can still go back; the first error is the one to tell.
      }
    }
    rethrow;
  }
  return ReviewInstallResult(
    folder: folder,
    written: written,
    removed: removed,
    annotations: count,
  );
}
