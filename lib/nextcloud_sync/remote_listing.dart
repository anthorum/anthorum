part of '../nextcloud_sync.dart';

bool _validSyncCursor(Map<String, Object?> json) =>
    (json['remoteConfirmed'] == null || json['remoteConfirmed'] is bool) &&
    (json['recordedAt'] == null || json['recordedAt'] is num) &&
    (json['localMillis'] == null || json['localMillis'] is num) &&
    (json['localSize'] == null || json['localSize'] is num) &&
    (json['remoteMillis'] == null || json['remoteMillis'] is num) &&
    (json['localSha256'] == null || json['localSha256'] is String) &&
    (json['uploadedSha256'] == null || json['uploadedSha256'] is String) &&
    (json['remoteEtag'] == null || json['remoteEtag'] is String);

/// Whether a rebuilt cursor differs from the previous one in a way that
/// actually matters for a future sync decision — i.e. worth a checkpoint
/// write. Deliberately excludes `remoteMillis`: it's derived from the
/// server's `getlastmodified` header, which round-trips through the
/// second-precision HTTP-date format and so drifts by sub-second amounts on
/// every real listing even when nothing changed. `remoteEtag` is the
/// authoritative "did the remote change" signal whenever the server
/// provides one (the common case); comparing raw millis here would mark
/// nearly every steady-state file dirty on every run, defeating the point.
bool _cursorNeedsPersist(SyncCursor? previous, SyncCursor next) =>
    previous == null ||
    previous.recordedAt != next.recordedAt ||
    previous.localMillis != next.localMillis ||
    previous.localSize != next.localSize ||
    previous.localSha256 != next.localSha256 ||
    previous.uploadedSha256 != next.uploadedSha256 ||
    previous.remoteEtag != next.remoteEtag ||
    previous.remoteConfirmed != next.remoteConfirmed;

/// A benign abort: the user started editing the file mid-sync, so the sync
/// backs off instead of replacing local content. Callers should re-queue,
/// not surface an error.
class SyncDeferred implements Exception {
  const SyncDeferred();

  @override
  String toString() => 'Local edit started during sync; retry after autosave';
}

String _safeErrorMessage(Object error) => switch (error) {
  SyncDeferred() => error.toString(),
  HttpException() => error.message,
  FileSystemException() => error.message,
  FormatException() => error.message,
  SocketException() => error.message,
  StateError() => error.message.toString(),
  _ => error.runtimeType.toString(),
};

bool _protectFromEmpty(String path) =>
    path.endsWith('.typ') || path == '_system/bibliography.yml';

Future<String> _sha256(File file) async =>
    (await sha256.bind(file.openRead()).first).toString();

/// Parses a PROPFIND body into remote-file entries. Top-level
/// and dependent only on plain data so it can run inside compute().
({
  Map<String, _RemoteFile> files,
  String? rootEtag,
  Map<String, String?> folders,
  int entries,
})
_parsePropfindBody(
  ({String body, String rootPath, bool includeNonSyncable}) args,
) {
  final files = <String, _RemoteFile>{};
  final folders = <String, String?>{};
  // The root collection's own entry (href ends with '/') is included in a
  // Depth:infinity response alongside every file; its etag changes
  // whenever anything beneath it changes, which is what makes the
  // no-change shortcut in sync() safe to rely on.
  String? rootEtag;
  // The entry being read: where each wanted tag's content starts, and the
  // values closed so far (the first of each name wins).
  final starts = <String, int>{};
  final values = <String, String>{};
  var collection = false;
  ({String hash, bool lowercase})? checksum;

  void addEntry() {
    try {
      final hrefValue = values['href'];
      if (hrefValue == null) {
        throw const FormatException('missing href');
      }
      final href = Uri.decodeComponent(hrefValue);
      if (href.endsWith('/') || collection) {
        final folder = _isRootHrefFor(href, args.rootPath)
            ? ''
            : _relativeRemotePathFor(href, args.rootPath);
        if (folder != null && !folder.contains(_listingSep)) {
          folders[folder.endsWith('/') || folder.isEmpty
              ? folder
              : '$folder/'] = NextcloudSync._normEtag(
            values['getetag'],
          );
        }
        if (rootEtag == null && _isRootHrefFor(href, args.rootPath)) {
          rootEtag = values['getetag'];
        }
        return;
      }
      final modifiedValue = values['getlastmodified'];
      if (modifiedValue == null) {
        throw const FormatException('missing getlastmodified');
      }
      final path = _relativeRemotePathFor(href, args.rootPath);
      if (path == null) {
        throw const FormatException('path is outside configured folder');
      }
      if (path.contains(_listingSep)) {
        throw const FormatException('path contains NUL');
      }
      final lengthValue = values['getcontentlength'];
      final length = lengthValue == null ? null : int.tryParse(lengthValue);
      if (lengthValue != null && length == null) {
        throw const FormatException('invalid getcontentlength');
      }
      final syncInternal =
          isSyncInternalPath(path) || !isSyncableVaultPath(path);
      if (args.includeNonSyncable || !syncInternal) {
        if (files.containsKey(path)) {
          throw const FormatException('remote paths have the same NFC name');
        }
        files[path] = _RemoteFile(
          modified: HttpDate.parse(modifiedValue),
          etag: values['getetag'],
          length: length,
          sha256: checksum?.hash,
          sha256Lowercase: checksum?.lowercase ?? false,
        );
      }
    } catch (error) {
      if (error is! FormatException && error is! HttpException) rethrow;
      final message = error is FormatException
          ? error.message
          : (error as HttpException).message;
      throw HttpException('PROPFIND invalid file metadata: $message');
    }
  }

  // One walk over the tags, by local name: a regular expression per entry
  // made large listings slow.
  final body = args.body;
  var opened = 0;
  var closed = 0;
  var inEntry = false;
  int? checksumStart;
  for (var lt = body.indexOf('<'); lt >= 0; lt = body.indexOf('<', lt + 1)) {
    final gt = body.indexOf('>', lt + 1);
    final end = gt < 0 ? body.length : gt;
    final closing = body.startsWith('/', lt + 1);
    var nameStart = lt + (closing ? 2 : 1);
    var nameEnd = nameStart;
    var prefixed = false;
    while (nameEnd < end) {
      final char = body.codeUnitAt(nameEnd);
      // Space, line ends, '/' and '<' end a tag name.
      if (char <= 0x20 || char == 0x2f || char == 0x3c) break;
      nameEnd++;
      if (char == 0x3a && !prefixed) {
        prefixed = true;
        nameStart = nameEnd;
      }
    }
    final name = body.substring(nameStart, nameEnd);
    if (gt < 0) {
      // A cut-off body: an unfinished opening tag still counts.
      if (!closing && name == 'response') opened++;
      continue;
    }
    final textStart = checksumStart;
    checksumStart = null;
    if (!closing) {
      if (name == 'response') {
        opened++;
        if (!inEntry) {
          inEntry = true;
          starts.clear();
          values.clear();
          collection = false;
          checksum = null;
        }
      } else if (name == 'collection') {
        collection = true;
      } else if (name.toLowerCase() == 'checksum') {
        checksumStart = gt + 1;
      } else if (name == 'href' ||
          name == 'getetag' ||
          name == 'getlastmodified' ||
          name == 'getcontentlength') {
        starts.putIfAbsent(name, () => gt + 1);
      }
    } else if (name == 'response') {
      if (body.substring(nameEnd, gt).trim().isEmpty) closed++;
      if (nameEnd == gt && inEntry) {
        inEntry = false;
        addEntry();
      }
    } else if (nameEnd == gt) {
      final start = starts[name];
      if (start != null) {
        values[name] ??= _xmlText(body.substring(start, lt));
      } else if (textStart != null && name.toLowerCase() == 'checksum') {
        checksum ??= _sha256Checksum(body.substring(textStart, lt));
      }
    }
  }
  if (opened != closed) {
    throw const HttpException('PROPFIND incomplete response entries');
  }
  return (files: files, rootEtag: rootEtag, folders: folders, entries: opened);
}

const _listingSep = '\u0000';

@visibleForTesting
({String files, String folders, String? rootEtag, int entries})
parsePropfindTextForTesting(
  ({String body, String rootPath, bool includeNonSyncable}) args,
) => _parsePropfindText(args);

/// [_parsePropfindBody] for compute(): the result crosses the isolate boundary
/// as text, like the local listing. Handing over one object per vault file is a
/// suspect in the Mac crashes (SR.3), not a proven cause.
({String files, String folders, String? rootEtag, int entries})
_parsePropfindText(
  ({String body, String rootPath, bool includeNonSyncable}) args,
) {
  final parsed = _parsePropfindBody(args);
  final files = StringBuffer();
  void write(StringBuffer out, Object? value) => out
    ..write(value ?? '')
    ..write(_listingSep);
  parsed.files.forEach((path, file) {
    write(files, path);
    write(files, file.modified.millisecondsSinceEpoch);
    // An empty etag and no etag are different things.
    write(files, file.etag == null ? null : '=${file.etag}');
    write(files, file.length);
    write(files, file.sha256);
    write(files, file.sha256Lowercase ? '1' : '0');
  });
  final folders = StringBuffer();
  parsed.folders.forEach((path, etag) {
    write(folders, path);
    write(folders, etag == null ? null : '=$etag');
  });
  return (
    files: files.toString(),
    folders: folders.toString(),
    rootEtag: parsed.rootEtag,
    entries: parsed.entries,
  );
}

/// Rebuilds the maps of [_parsePropfindText], giving the caller's isolate a
/// turn every 1,000 files.
Future<
  ({
    Map<String, _RemoteFile> files,
    String? rootEtag,
    Map<String, String?> folders,
  })
>
_readPropfindText(
  ({String files, String folders, String? rootEtag, int entries}) text,
) async {
  String? etag(String value) => value.isEmpty ? null : value.substring(1);
  var source = text.files;
  var at = 0;
  String next() {
    final end = source.indexOf(_listingSep, at);
    final part = source.substring(at, end);
    at = end + 1;
    return part;
  }

  final files = <String, _RemoteFile>{};
  while (at < source.length) {
    if (files.isNotEmpty && files.length % 1000 == 0) {
      await Future<void>.delayed(Duration.zero);
    }
    final path = next();
    final modified = int.parse(next());
    final tag = etag(next());
    final length = int.tryParse(next());
    final hash = next();
    files[path] = _RemoteFile(
      modified: DateTime.fromMillisecondsSinceEpoch(modified, isUtc: true),
      etag: tag,
      length: length,
      sha256: hash.isEmpty ? null : hash,
      sha256Lowercase: next() == '1',
    );
  }
  source = text.folders;
  at = 0;
  final folders = <String, String?>{};
  while (at < source.length) {
    final path = next();
    folders[path] = etag(next());
  }
  return (files: files, rootEtag: text.rootEtag, folders: folders);
}

bool _isRootHrefFor(String href, String root) {
  final normalizedRoot = root.endsWith('/')
      ? root.substring(0, root.length - 1)
      : root;
  final normalizedHref = href.endsWith('/')
      ? href.substring(0, href.length - 1)
      : href;
  return normalizedHref.endsWith(normalizedRoot);
}

String? _relativeRemotePathFor(String href, String root) {
  final start = href.indexOf(root);
  if (start < 0) return null;
  final path = href.substring(start + root.length);
  return path.isEmpty ? null : nfcPath(path);
}

String? _xmlValue(String xml, String name) {
  final match = RegExp(
    '<[^:>]*:?$name[^>]*>(.*?)</[^:>]*:?$name>',
    dotAll: true,
  ).firstMatch(xml);
  return match == null ? null : _xmlText(match.group(1)!);
}

String _xmlText(String raw) =>
    raw.replaceAll('&quot;', '"').replaceAll('&amp;', '&').trim();

/// Parses one `oc:checksum` value, returning both the hash and whether its
/// `sha256:` type prefix was stored in lowercase — Nextcloud Desktop only
/// recognizes the uppercase `SHA256:` type and otherwise refuses to sync the
/// file, which is what files this app PUT before the header case fix look like
/// server-side.
({String hash, bool lowercase})? _sha256Checksum(String text) {
  final value = text.trim();
  if (!value.toLowerCase().startsWith('sha256:')) return null;
  final colon = value.indexOf(':');
  return (
    hash: value.substring(colon + 1).toLowerCase(),
    lowercase: value.substring(0, colon) == 'sha256',
  );
}

class _RemoteFile {
  const _RemoteFile({
    required this.modified,
    this.etag,
    this.length,
    this.sha256,
    this.sha256Lowercase = false,
  });

  final DateTime modified;
  final String? etag;
  final int? length;
  final String? sha256;
  final bool sha256Lowercase;
}

@visibleForTesting
class RemoteArchiveSnapshot {
  const RemoteArchiveSnapshot({
    required this.source,
    required this.input,
    required this.files,
  });

  final File source;
  final InputFileStream input;
  final Map<String, ArchiveFile> files;

  bool contains(String path) => files.containsKey(nfcPath(path));

  Uint8List read(String path) {
    final file = files[nfcPath(path)];
    if (file == null) {
      throw FormatException('Archive file is unreadable: $path');
    }
    // Stream-decompress into a transient buffer and free the entry's cache
    // right away. readBytes() left every transferred file decompressed in
    // the heap until close() at the end of the run — 1.6–2.3 GB resident on
    // a large sync (docs/sync-memory-findings.md, suspect 1). Entries share
    // one FileBuffer, so free only the content cache, never closeSync().
    final out = OutputMemoryStream();
    file.writeContent(out, freeMemory: true);
    return out.getBytes();
  }

  Future<void> close() async {
    for (final file in files.values) {
      await file.close();
    }
    await input.close();
    if (await source.exists()) await source.delete();
  }
}

class _RenameDetection {
  const _RenameDetection({
    required this.decisions,
    required this.protectedLocalDeletions,
  });

  final List<SyncDecision> decisions;
  final Set<String> protectedLocalDeletions;
}

class _PathResult {
  const _PathResult({
    required this.decision,
    required this.updateCursor,
    required this.cursor,
    this.uploaded = 0,
    this.downloaded = 0,
    this.skipped = 0,
    this.conflicts = 0,
    this.repaired = 0,
    this.deletedRemote = 0,
    this.deletedLocal = 0,
    this.sameContent = false,
  });

  /// The download brought the bytes that were here already: a device that
  /// restarted lists new etags for files nobody changed.
  final bool sameContent;
  final SyncDecision decision;
  final bool updateCursor;
  final SyncCursor? cursor;
  final int uploaded;
  final int downloaded;
  final int skipped;
  final int conflicts;
  final int repaired;
  final int deletedRemote;
  final int deletedLocal;
}

class _DownloadResult {
  const _DownloadResult({required this.protected, this.etag, this.localSha256});

  /// sha256 of the bytes just written, computed while they were already in
  /// hand — saves re-reading the whole file back to build the sync cursor.
  final String? localSha256;

  final bool protected;
  final String? etag;
}

class _RemoteChanged implements Exception {
  const _RemoteChanged();
}
