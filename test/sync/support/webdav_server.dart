import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unorm_dart/unorm_dart.dart' as unorm;
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/vault_storage.dart';

NextcloudConfig nextcloudConfig(HttpServer server) => NextcloudConfig(
  serverUrl:
      'http://${server.address.address}:${server.port}/remote.php/dav/files/alice/TyLogVault',
  username: 'alice',
  password: 'secret',
);

NextcloudConfig webdavConfig(HttpServer server) => NextcloudConfig(
  serverUrl: 'http://${server.address.address}:${server.port}/dav/vault',
  username: 'alice',
  password: 'secret',
  kind: 'webdav',
);

/// Simulates the editor's autosave racing the sync engine: the first
/// readBytes of [armPath] rewrites the file with [armContent] before
/// returning, landing "newer" bytes in the hash→upload window.
class MidSyncWriteStorage extends LocalVaultStorage {
  MidSyncWriteStorage(super.root);

  String? armPath;
  String? armContent;

  @override
  Future<Uint8List> readBytes(String path) async {
    final content = armContent;
    if (path == armPath && content != null) {
      armContent = null;
      await super.writeText(path, content);
    }
    return super.readBytes(path);
  }
}

class CheckpointCountingStorage extends LocalVaultStorage {
  CheckpointCountingStorage(super.root);

  int checkpointWrites = 0;

  @override
  Future<void> writeBytes(String path, List<int> bytes) {
    if (path == '.anthorum/sync_state.json') checkpointWrites++;
    return super.writeBytes(path, bytes);
  }
}

Future<List<Map<String, Object?>>> traceEvents(Vault vault) async =>
    (await vault.storage.readText('.anthorum/sync_trace.jsonl'))
        .split('\n')
        .where((line) => line.isNotEmpty)
        .map((line) => (jsonDecode(line) as Map).cast<String, Object?>())
        .toList();

Future<void> seedCursor(
  Vault vault,
  String notePath,
  File note,
  String remoteEtag,
) async {
  final hash = sha256.convert(await note.readAsBytes()).toString();
  await vault.storage.writeText(
    '.anthorum/sync_state.json',
    jsonEncode({
      'cursors': {
        notePath: {
          'localMillis': (await note.lastModified()).millisecondsSinceEpoch,
          'remoteMillis': DateTime.utc(2030).millisecondsSinceEpoch,
          'localSha256': hash,
          'remoteEtag': remoteEtag,
        },
      },
    }),
  );
}

Future<HttpServer> fixedWebDavServer({
  bool interrupted = false,
  bool truncatedChunked = false,
  bool propfindStalled = false,
  String remoteContent = '',
  // Binary remote payload, for asset conflicts where a String would mangle the
  // bytes. Takes precedence over `remoteContent` when set.
  List<int>? remoteBytes,
  DateTime? remoteModified,
  String? remoteModifiedValue,
  String etag = '"remote-1"',
  int putStatus = HttpStatus.created,
  List<Map<String, Object?>>? uploads,
  int propfindStatus = 207,
  String? propfindBody,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    if (request.method == 'MKCOL') {
      request.response.statusCode = HttpStatus.methodNotAllowed;
    } else if (request.method == 'PROPFIND') {
      if (propfindStalled) {
        // Accept the request and commit the headers, then never write (or
        // close) the body: simulates a provider that stalls mid-response.
        request.response.statusCode = propfindStatus;
        request.response.headers.contentLength = 1 << 20;
        await request.response.detachSocket(writeHeaders: true);
        return;
      }
      request.response.statusCode = propfindStatus;
      request.response.write(
        propfindBody ??
            '<d:multistatus xmlns:d="DAV:"><d:response>'
                '<d:href>/remote.php/dav/files/alice/TyLogVault/daily/2026/07/note.typ</d:href>'
                '<d:propstat><d:prop><d:getlastmodified>'
                '${remoteModifiedValue ?? HttpDate.format(remoteModified ?? DateTime.utc(2030))}'
                '</d:getlastmodified><d:getetag>$etag</d:getetag>'
                '<d:getcontentlength>${(remoteBytes ?? utf8.encode(remoteContent)).length}</d:getcontentlength>'
                '</d:prop></d:propstat>'
                '</d:response></d:multistatus>',
      );
    } else if (request.method == 'GET') {
      request.response.headers.set(HttpHeaders.etagHeader, etag);
      if (truncatedChunked) {
        // Chunked body that terminates cleanly but is shorter than the real
        // content; only the checksum header exposes the truncation.
        request.response.headers.set(
          'X-Hash-SHA256',
          sha256.convert(remoteBytes ?? utf8.encode(remoteContent)).toString(),
        );
        request.response.write(
          remoteContent.substring(0, remoteContent.length ~/ 2),
        );
        await request.response.close();
        return;
      }
      if (interrupted) {
        request.response.contentLength = 100;
        final socket = await request.response.detachSocket(writeHeaders: true);
        socket.add([1, 2, 3]);
        await socket.flush();
        socket.destroy();
        return;
      }
      if (remoteBytes != null) {
        request.response.add(remoteBytes);
      } else {
        request.response.write(remoteContent);
      }
    } else if (request.method == 'PUT') {
      final body = await request.fold<List<int>>(
        [],
        (all, bytes) => all..addAll(bytes),
      );
      uploads?.add({
        'body': utf8.decode(body),
        'contentLength': request.contentLength,
        'ifMatch': request.headers.value(HttpHeaders.ifMatchHeader),
        'ifNoneMatch': request.headers.value(HttpHeaders.ifNoneMatchHeader),
        'xHash': request.headers.value('x-hash'),
        'checksum': request.headers.value('oc-checksum'),
      });
      final status = request.uri.path.endsWith('/daily/2026/07/note.typ')
          ? putStatus
          : HttpStatus.created;
      request.response.statusCode = status;
      if (status < 400) {
        request.response.headers.set('OC-Etag', '"uploaded-1"');
        request.response.headers.set('X-Hash-SHA256', sha256.convert(body));
      }
    }
    await request.response.close();
  });
  return server;
}

class RemoteFile {
  const RemoteFile({
    required this.bytes,
    required this.etag,
    required this.modified,
  });

  final List<int> bytes;
  final String etag;
  final DateTime modified;
}

class WebDavMetrics {
  int propfinds = 0;
  int archiveGets = 0;
  int moves = 0;
  int puts = 0;
  int individualGets = 0;
  int activeTransfers = 0;
  int maxTransfers = 0;
  // Depth:0 probes, Depth:1 folders and Depth:infinity listings, tracked
  // separately from [propfinds] (which counts both) so the no-change
  // shortcut tests can assert exactly which kind of PROPFIND happened.
  int depthZeroPropfinds = 0;
  int depthInfinityPropfinds = 0;
  final listedFolders = <String>[];
  final mkcols = <String, int>{};

  void startTransfer() {
    activeTransfers++;
    if (activeTransfers > maxTransfers) maxTransfers = activeTransfers;
  }

  void finishTransfer() => activeTransfers--;
}

RemoteFile remoteText(String text) => remoteBytes(utf8.encode(text));

RemoteFile remoteBytes(List<int> bytes) => RemoteFile(
  bytes: bytes,
  etag: '"fixture-${sha256.convert(bytes)}"',
  modified: DateTime.utc(2030),
);

/// A stand-in for a real Nextcloud collection etag: derived purely from the
/// current file map (path + etag of every entry), so it changes whenever the
/// map changes — whether that's a PUT/MOVE/DELETE routed through the server
/// handler below, or a test directly mutating `files` to simulate a change
/// from another client.
String collectionEtag(Map<String, RemoteFile> files) {
  final buffer = StringBuffer();
  for (final key in files.keys.toList()..sort()) {
    buffer.write('$key:${files[key]!.etag}\n');
  }
  return '"col-${sha256.convert(utf8.encode(buffer.toString()))}"';
}

Future<HttpServer> webDavServer(
  Map<String, RemoteFile> files, {

  /// Fires just before a PUT is evaluated, so a test can move the remote
  /// between the client's read and its write — the ETag race itself.
  FutureOr<void> Function(String path)? onBeforePut,
  FutureOr<void> Function(String path)? onBeforeGet,
  bool unquotedPutEtag = false,
  bool omitPutEtag = false,
  FutureOr<void> Function(String path)? onAfterPut,
  bool ignoreDepthOne = false,
  bool rejectDelete = false,
  bool rejectMove = false,
  bool includeChecksums = false,
  // Simulates files this app PUT before the OC-Checksum header case fix:
  // the server still stores the lowercase `sha256:` type, which is what
  // makes Nextcloud Desktop refuse to sync the file. A path stops being
  // served lowercase once a real PUT (re-)uploads it, matching how the
  // repair actually clears the poisoned state server-side.
  bool lowercaseChecksums = false,
  bool serveArchive = false,
  Duration archiveChunkDelay = Duration.zero,
  bool changeSnapshotAfterArchive = false,
  String? interruptGetOnce,
  String? lockGetOnce,
  bool gzipGets = false,
  int lockStatus = 423,
  bool interruptMkcolOnce = false,
  Map<String, int>? getCounts,
  Duration transferDelay = Duration.zero,
  WebDavMetrics? metrics,
  Map<String, String>? folderEtags,
  List<Map<String, Object?>>? uploads,
  List<Map<String, Object?>>? chunkRequests,
  bool interruptChunk3Once = false,
  bool Function()? serverError,
  FutureOr<bool> Function(HttpRequest request, String path)? intercept,
  String root = '/remote.php/dav/files/alice/TyLogVault/',
}) async {
  var version = 0;
  var interrupted = false;
  final locked = <String>{};
  var mkcolInterrupted = false;
  var archiveChanged = false;
  final upgradedChecksums = <String>{};
  final chunks = <String, Map<String, List<int>>>{};
  var chunkInterrupted = false;
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    if (serverError?.call() == true) {
      await request.drain<void>();
      request.response.statusCode = HttpStatus.internalServerError;
      await request.response.close();
      return;
    }
    final decodedPath = Uri.decodeComponent(request.uri.path);
    final path = decodedPath.startsWith(root)
        ? decodedPath.substring(root.length)
        : '';
    if (await intercept?.call(request, path) == true) return;
    const uploadsRoot = '/remote.php/dav/uploads/alice/';
    if (decodedPath.startsWith(uploadsRoot)) {
      final parts = decodedPath.substring(uploadsRoot.length).split('/');
      final id = parts.first;
      final name = parts.last;
      chunkRequests?.add({
        'method': request.method,
        'id': id,
        'name': name,
        // Destination conditions as real Nextcloud honours them on MOVE.
        'ifMatch': RegExp(
          r'\(\[(.*)\]\)',
        ).firstMatch(request.headers.value('if') ?? '')?.group(1),
        'ifNoneMatch': request.headers.value('overwrite') == 'F' ? '*' : null,
        'checksum': request.headers.value('oc-checksum'),
      });
      if (request.method == 'MKCOL') {
        request.response.statusCode = chunks.containsKey(id) ? 405 : 201;
        chunks.putIfAbsent(id, () => {});
      } else if (request.method == 'PUT') {
        final body = await request.fold<List<int>>(
          [],
          (all, b) => all..addAll(b),
        );
        if (interruptChunk3Once && name == '00003' && !chunkInterrupted) {
          chunkInterrupted = true;
          final socket = await request.response.detachSocket(
            writeHeaders: false,
          );
          socket.destroy();
          return;
        } else {
          chunks[id]![name] = body;
          request.response.statusCode = 201;
        }
      } else if (request.method == 'MOVE') {
        final destination = Uri.decodeComponent(
          Uri.parse(request.headers.value('destination')!).path,
        );
        final target = destination.substring(root.length);
        await onBeforePut?.call(target);
        final existing = files[target];
        final ifMatch = RegExp(
          r'\(\[(.*)\]\)',
        ).firstMatch(request.headers.value('if') ?? '')?.group(1);
        // If-Match/If-None-Match test the upload source on a real server:
        // sending them is always a 412.
        if (request.headers.value('if-match') != null ||
            request.headers.value('if-none-match') != null ||
            (ifMatch != null && existing?.etag != ifMatch) ||
            (request.headers.value('overwrite') == 'F' && existing != null)) {
          request.response.statusCode = 412;
        } else {
          final parts = chunks[id]!;
          final body = [
            for (final key in parts.keys.toList()..sort()) ...parts[key]!,
          ];
          final hash = sha256.convert(body).toString();
          expect(request.headers.value('oc-checksum'), 'SHA256:$hash');
          final etag = '"upload-${version++}"';
          files[target] = RemoteFile(
            bytes: body,
            etag: etag,
            modified: DateTime.now().toUtc(),
          );
          upgradedChecksums.add(target);
          request.response.statusCode = 201;
          if (!omitPutEtag) {
            request.response.headers.set(
              'oc-etag',
              unquotedPutEtag ? etag.replaceAll('"', '') : etag,
            );
          }
          request.response.headers.set('x-hash-sha256', hash);
          await onAfterPut?.call(target);
          chunks.remove(id);
        }
      }
      await request.response.close();
      return;
    }
    if (request.method == 'MKCOL') {
      metrics?.mkcols.update(
        request.uri.path,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
      if (interruptMkcolOnce && !mkcolInterrupted) {
        mkcolInterrupted = true;
        final socket = await request.response.detachSocket(writeHeaders: false);
        socket.destroy();
        return;
      }
      request.response.statusCode = HttpStatus.methodNotAllowed;
    } else if (request.method == 'PROPFIND') {
      metrics?.propfinds++;
      final requestedDepth = request.headers.value('Depth');
      final depth = ignoreDepthOne && requestedDepth == '1'
          ? 'infinity'
          : requestedDepth;
      if (requestedDepth == '0') {
        metrics?.depthZeroPropfinds++;
      } else if (requestedDepth == 'infinity') {
        metrics?.depthInfinityPropfinds++;
      }
      if (requestedDepth == '1') metrics?.listedFolders.add(path);
      if (path.isNotEmpty && !path.endsWith('/')) {
        // Single-resource probe (resolveConflict's etag check): one
        // response for that path only, or 404 if it doesn't exist.
        final file = files[path];
        if (file == null) {
          request.response.statusCode = HttpStatus.notFound;
        } else {
          final checksum = sha256.convert(file.bytes);
          final serveLowercase =
              lowercaseChecksums && !upgradedChecksums.contains(path);
          final checksumType = serveLowercase ? 'sha256' : 'SHA256';
          request.response.statusCode = 207;
          request.response.write(
            '<d:multistatus xmlns:d="DAV:" xmlns:oc="http://owncloud.org/ns">'
            '<d:response><d:href>${Uri(path: '$root$path')}</d:href>'
            '<d:propstat><d:prop><d:getlastmodified>'
            '${HttpDate.format(file.modified)}'
            '</d:getlastmodified><d:getetag>${file.etag}</d:getetag>'
            '<d:getcontentlength>${file.bytes.length}</d:getcontentlength>'
            '${includeChecksums || lowercaseChecksums ? '<oc:checksums><oc:checksum>$checksumType:$checksum</oc:checksum></oc:checksums>' : ''}'
            '</d:prop></d:propstat></d:response>'
            '</d:multistatus>',
          );
        }
        await request.response.close();
        return;
      }
      request.response.statusCode = 207;
      request.response.write(
        '<d:multistatus xmlns:d="DAV:" xmlns:oc="http://owncloud.org/ns">',
      );
      // The root collection's own entry: a real Nextcloud server's etag here
      // changes whenever anything beneath it changes, which is what the
      // no-change shortcut probes for. Computed fresh from current file
      // state so it reacts to direct test mutations of `files`, not just
      // PUT/MOVE/DELETE routed through this handler.
      request.response.write(
        '<d:response><d:href>${Uri(path: '$root$path')}</d:href>'
        '<d:propstat><d:prop><d:getetag>${collectionEtag({for (final e in files.entries)
          if (e.key.startsWith(path)) e.key: e.value})}</d:getetag>'
        '<d:resourcetype><d:collection/></d:resourcetype>'
        '</d:prop></d:propstat></d:response>',
      );
      if (depth != '0') {
        final folders = <String>{};
        for (final key in files.keys) {
          if (!key.startsWith(path)) continue;
          final parts = key.substring(path.length).split('/')..removeLast();
          var folder = path;
          for (final part in parts) {
            folder += '$part/';
            folders.add(folder);
            if (depth == '1') break;
          }
        }
        for (final folder in folders) {
          final etag =
              folderEtags?[folder] ??
              collectionEtag({
                for (final e in files.entries)
                  if (e.key.startsWith(folder)) e.key: e.value,
              });
          request.response.write(
            '<d:response><d:href>${Uri(path: '$root$folder')}</d:href>'
            '<d:propstat><d:prop><d:getetag>$etag</d:getetag>'
            '<d:resourcetype><d:collection/></d:resourcetype>'
            '</d:prop></d:propstat></d:response>',
          );
        }
        for (final entry in files.entries) {
          if (!entry.key.startsWith(path) ||
              (depth == '1' &&
                  entry.key.substring(path.length).contains('/'))) {
            continue;
          }
          final checksum = sha256.convert(entry.value.bytes);
          final serveLowercase =
              lowercaseChecksums && !upgradedChecksums.contains(entry.key);
          final checksumType = serveLowercase ? 'sha256' : 'SHA256';
          request.response.write(
            '<d:response><d:href>${Uri(path: '$root${entry.key}')}</d:href>'
            '<d:propstat><d:prop><d:getlastmodified>'
            '${HttpDate.format(entry.value.modified)}'
            '</d:getlastmodified><d:getetag>${entry.value.etag}</d:getetag>'
            '<d:getcontentlength>${entry.value.bytes.length}</d:getcontentlength>'
            '${includeChecksums || lowercaseChecksums ? '<oc:checksums><oc:checksum>$checksumType:$checksum</oc:checksum></oc:checksums>' : ''}'
            '</d:prop></d:propstat></d:response>',
          );
        }
      }
      request.response.write('</d:multistatus>');
    } else if (request.method == 'GET') {
      await onBeforeGet?.call(path);
      if (path.isEmpty) {
        metrics?.archiveGets++;
        if (!serveArchive) {
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
          return;
        }
        final archive = Archive();
        for (final entry in files.entries) {
          archive.addFile(
            ArchiveFile.bytes('TyLogVault/${entry.key}', entry.value.bytes),
          );
        }
        final bytes = ZipEncoder().encodeBytes(archive);
        request.response.headers.contentType = ContentType(
          'application',
          'zip',
        );
        request.response.contentLength = bytes.length;
        if (archiveChunkDelay > Duration.zero) {
          final first = bytes.length ~/ 3;
          final second = bytes.length * 2 ~/ 3;
          request.response.add(bytes.sublist(0, first));
          await request.response.flush();
          await Future<void>.delayed(archiveChunkDelay);
          request.response.add(bytes.sublist(first, second));
          await request.response.flush();
          await Future<void>.delayed(archiveChunkDelay);
          request.response.add(bytes.sublist(second));
        } else {
          request.response.add(bytes);
        }
        if (changeSnapshotAfterArchive && !archiveChanged && files.isNotEmpty) {
          archiveChanged = true;
          final first = files.entries.first;
          files[first.key] = RemoteFile(
            bytes: first.value.bytes,
            etag: '"changed-after-archive"',
            modified: first.value.modified.add(const Duration(seconds: 1)),
          );
        }
        await request.response.close();
        return;
      }
      getCounts?.update(path, (count) => count + 1, ifAbsent: () => 1);
      metrics?.individualGets++;
      metrics?.startTransfer();
      try {
        if (transferDelay != Duration.zero) await Future.delayed(transferDelay);
        final file = files[path];
        if (file == null) {
          request.response.statusCode = HttpStatus.notFound;
        } else if (path == lockGetOnce && !locked.contains(path)) {
          locked.add(path);
          request.response.statusCode = lockStatus;
        } else if (!interrupted && path == interruptGetOnce) {
          interrupted = true;
          request.response.contentLength = file.bytes.length + 10;
          final socket = await request.response.detachSocket(
            writeHeaders: true,
          );
          socket.add(file.bytes.take(1).toList());
          await socket.flush();
          socket.destroy();
          return;
        } else if (gzipGets &&
            (request.headers.value(HttpHeaders.acceptEncodingHeader) ?? '')
                .contains('gzip')) {
          // Like Cloudflare: gzip body, Content-Length of the compressed bytes.
          final packed = gzip.encode(file.bytes);
          request.response.headers.set(
            HttpHeaders.etagHeader,
            '"${file.etag.replaceAll('"', '')}-gzip"',
          );
          request.response.headers.set(
            HttpHeaders.contentEncodingHeader,
            'gzip',
          );
          request.response.contentLength = packed.length;
          request.response.add(packed);
        } else {
          request.response.headers.set(HttpHeaders.etagHeader, file.etag);
          request.response.add(file.bytes);
        }
      } finally {
        metrics?.finishTransfer();
      }
    } else if (request.method == 'PUT') {
      metrics?.puts++;
      metrics?.startTransfer();
      try {
        if (transferDelay != Duration.zero) await Future.delayed(transferDelay);
        final bytes = await request.fold<List<int>>(
          [],
          (all, chunk) => all..addAll(chunk),
        );
        uploads?.add({
          'path': path,
          'body': utf8.decode(bytes),
          'checksum': request.headers.value('oc-checksum'),
          'ifMatch': request.headers.value(HttpHeaders.ifMatchHeader),
          'ifNoneMatch': request.headers.value(HttpHeaders.ifNoneMatchHeader),
        });
        await onBeforePut?.call(path);
        // Real Nextcloud honours If-Match on PUT: a stale etag means the
        // remote moved since the client last looked, and answers 412.
        final ifMatch = request.headers.value(HttpHeaders.ifMatchHeader);
        final existing = files[path];
        if ((ifMatch != null &&
                (existing == null || existing.etag != ifMatch)) ||
            (request.headers.value(HttpHeaders.ifNoneMatchHeader) == '*' &&
                existing != null)) {
          request.response.statusCode = HttpStatus.preconditionFailed;
          await request.response.close();
          return;
        }
        upgradedChecksums.add(path);
        final etag = '"upload-${version++}"';
        files[path] = RemoteFile(
          bytes: bytes,
          etag: etag,
          modified: DateTime.now().toUtc(),
        );
        request.response.statusCode = HttpStatus.created;
        // Real Nextcloud sends OC-Etag unquoted while PROPFIND getetag is quoted.
        if (!omitPutEtag) {
          request.response.headers.set(
            'OC-Etag',
            unquotedPutEtag ? etag.replaceAll('"', '') : etag,
          );
        }
        await onAfterPut?.call(path);
        request.response.headers.set('X-Hash-SHA256', sha256.convert(bytes));
      } finally {
        metrics?.finishTransfer();
      }
    } else if (request.method == 'MOVE') {
      metrics?.moves++;
      final source = files[path];
      final destinationValue = request.headers.value('destination');
      final destination = destinationValue == null
          ? null
          : Uri.decodeComponent(Uri.parse(destinationValue).path);
      final target = destination != null && destination.startsWith(root)
          ? destination.substring(root.length)
          : null;
      final ifMatch = request.headers.value(HttpHeaders.ifMatchHeader);
      if (rejectMove || source == null || ifMatch != source.etag) {
        request.response.statusCode = HttpStatus.preconditionFailed;
      } else if (target == null ||
          files.containsKey(target) ||
          request.headers.value('overwrite')?.toUpperCase() != 'F') {
        request.response.statusCode = HttpStatus.preconditionFailed;
      } else {
        files.remove(path);
        files[target] = source;
        request.response.statusCode = HttpStatus.created;
        request.response.headers.set('OC-Etag', source.etag);
      }
    } else if (request.method == 'DELETE') {
      if (rejectDelete) {
        request.response.statusCode = HttpStatus.preconditionFailed;
      } else {
        files.remove(path);
        request.response.statusCode = HttpStatus.noContent;
      }
    }
    await request.response.close();
  });
  return server;
}

/// Deterministic Unicode filesystem, independent of the host filesystem.
class UnicodeStorage extends VaultStorage {
  UnicodeStorage({required this.insensitive});
  final bool insensitive;
  final files = <String, Uint8List>{};
  final deleted = <String>[];
  final modified = <String, DateTime>{};
  String _actual(String path) => insensitive
      ? files.keys.firstWhere(
          (p) => unorm.nfc(p) == unorm.nfc(path),
          orElse: () => path,
        )
      : path;
  @override
  Future<bool> exists(String path) async => files.containsKey(_actual(path));
  @override
  Future<void> createDirectory(String path) async {}
  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async => [
    for (final p in files.keys)
      if (path.isEmpty || p.startsWith('$path/')) (await stat(p))!,
  ];
  @override
  Future<VaultStorageEntry?> stat(String path) async {
    final actual = _actual(path);
    final bytes = files[actual];
    return bytes == null
        ? null
        : VaultStorageEntry(
            path: actual,
            isDirectory: false,
            size: bytes.length,
            modified: modified[actual],
          );
  }

  @override
  Future<Uint8List> readBytes(String path) async => files[_actual(path)]!;
  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    final actual = _actual(path);
    files[actual] = Uint8List.fromList(bytes);
    modified[actual] = DateTime.now();
  }

  @override
  Future<void> delete(String path) async {
    deleted.add(path);
    files.remove(_actual(path));
  }

  @override
  Future<String> hash(String path) async =>
      sha256.convert(await readBytes(path)).toString();
}
