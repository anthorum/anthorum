import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/vault.dart';

import '../support/temp_dir.dart';

void main() {
  test('unrelated new files do not protect a deleted synced article', () async {
    final s = await _scenario('articles/a.typ', 'article');
    await s.vault.storage.delete('articles/a.typ');
    await s.vault.storage.writeText('daily/2026/12/d.typ', 'daily');
    await s.vault.storage.writeText('_system/revisions/note-x.json', '{}');
    await s.vault.storage.writeText('screenshots/s.typ', 'screenshot');
    final result = await NextcloudSync(_config(s.server)).sync(s.vault);
    expect(result.conflicts, 0);
    expect(s.remote, isNot(contains('articles/a.typ')));
  });

  test(
    'unrelated new files do not protect a locally edited then deleted article',
    () async {
      final s = await _scenario('articles/a.typ', 'article');
      await s.vault.storage.writeText('articles/a.typ', 'edited locally');
      await s.vault.storage.delete('articles/a.typ');
      await s.vault.storage.writeText('daily/2026/12/d.typ', 'daily');
      await s.vault.storage.writeText('_system/revisions/note-x.json', '{}');
      await s.vault.storage.writeText('screenshots/s.typ', 'screenshot');
      final result = await NextcloudSync(_config(s.server)).sync(s.vault);
      expect(result.conflicts, 0);
      expect(s.remote, isNot(contains('articles/a.typ')));
    },
  );

  test('same-folder new file keeps possible rename conflict', () async {
    final s = await _scenario('notes/old.typ', 'old body');
    await s.vault.storage.delete('notes/old.typ');
    await s.vault.storage.writeText('notes/new.typ', 'edited body');
    final result = await NextcloudSync(_config(s.server)).sync(s.vault);
    expect(result.conflicts, 1);
    expect(s.remote, contains('notes/old.typ'));
    expect(utf8.decode(s.remote['notes/old.typ']!.bytes), 'old body');
    expect(utf8.decode(s.remote['notes/new.typ']!.bytes), 'edited body');
  });

  test('changed server copy conflicts with local deletion', () async {
    final s = await _scenario('articles/a.typ', 'original');
    s.remote['articles/a.typ'] = _remoteText('changed on server');
    await s.vault.storage.delete('articles/a.typ');
    final result = await NextcloudSync(_config(s.server)).sync(s.vault);
    expect(result.conflicts, 1);
    expect(s.remote, contains('articles/a.typ'));
    expect(utf8.decode(s.remote['articles/a.typ']!.bytes), 'changed on server');
  });
}

class _Scenario {
  _Scenario(this.remote, this.server, this.dir) : vault = Vault(dir);
  final Map<String, _MutableRemoteFile> remote;
  final HttpServer server;
  final Directory dir;
  final Vault vault;
  Future<void> close() async {
    await server.close(force: true);
    await deleteTempDir(dir);
  }
}

Future<_Scenario> _scenario(String path, String body) async {
  final remote = <String, _MutableRemoteFile>{};
  final server = await _mutableWebDavServer(remote);
  final dir = await Directory.systemTemp.createTemp('w62_delete_rename_');
  final scenario = _Scenario(remote, server, dir);
  addTearDown(scenario.close);
  await scenario.vault.ensureCreated();
  await scenario.vault.storage.writeText(path, body);
  await NextcloudSync(_config(server)).sync(scenario.vault);
  return scenario;
}

NextcloudConfig _config(HttpServer server) => NextcloudConfig(
  serverUrl:
      'http://${server.address.address}:${server.port}/remote.php/dav/files/alice/TyLogVault',
  username: 'alice',
  password: 'secret',
);

_MutableRemoteFile _remoteText(String text) => _remoteBytes(utf8.encode(text));
_MutableRemoteFile _remoteBytes(List<int> bytes) => _MutableRemoteFile(
  bytes: bytes,
  etag: '"fixture-${sha256.convert(bytes)}"',
  modified: DateTime.utc(2030),
);

String _collectionEtag(Map<String, _MutableRemoteFile> files) {
  final buffer = StringBuffer();
  for (final key in files.keys.toList()..sort()) {
    buffer.write('$key:${files[key]!.etag}\n');
  }
  return '"col-${sha256.convert(utf8.encode(buffer.toString()))}"';
}

class _MutableRemoteFile {
  const _MutableRemoteFile({
    required this.bytes,
    required this.etag,
    required this.modified,
  });

  final List<int> bytes;
  final String etag;
  final DateTime modified;
}

class _WebDavMetrics {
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

Future<HttpServer> _mutableWebDavServer(
  Map<String, _MutableRemoteFile> files, {

  /// Fires just before a PUT is evaluated, so a test can move the remote
  /// between the client's read and its write — the ETag race itself.
  FutureOr<void> Function(String path)? onBeforePut,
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
  _WebDavMetrics? metrics,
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
          files[target] = _MutableRemoteFile(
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
        '<d:propstat><d:prop><d:getetag>${_collectionEtag({for (final e in files.entries)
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
              _collectionEtag({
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
          files[first.key] = _MutableRemoteFile(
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
        files[path] = _MutableRemoteFile(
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
