import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:anthorum_core/scanner.dart' show recoverStrandedWrites;
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show DropsFull, dropMaxBytes, encodeDropResults, groupSpacePath;
import 'package:anthorum_core/sync_paths.dart';

import 'package:anthorum_ui/diagnostics/app_log.dart';
import '../server_steps.dart';
import '../sync_paths.dart' show isSyncInternalPath;
import '../nfc.dart' show nfcPath;
import '../sync_versions.dart' show keepDeletedCopy;
import '../vault.dart' show Vault;
import '../write_turns.dart';
import 'partial_files.dart';
import 'sync_history.dart';

/// Serves one vault as a minimal WebDAV server on loopback, for a paired P2P
/// peer: the iroh tunnel forwards the peer's connections here, and the peer
/// runs the ordinary sync engine against it exactly as against a plain WebDAV
/// server (`NextcloudConfig(kind: 'peer')`). Reconciliation, conflicts and
/// deletion guards therefore stay in the engine, on the syncing side.
///
/// Only syncable vault paths are visible or writable; `.anthorum/`, `_index/` and
/// everything else outside `isSyncableVaultPath` returns 404/403. Every
/// request needs Basic auth with [password] (any user name): other apps on the
/// device can reach a loopback port too.
///
/// ETags are size + mtime + [generation]. mtime alone misses a same-size edit
/// in the same second on SAF (second granularity); the generation is the
/// vault's per-path count of local writes, which closes that gap for edits
/// made in this app.
class VaultDavServer {
  VaultDavServer({
    required this.storage,
    this.password,
    this.authorize,
    this.generation,
    this.mayWrite,
    this.mayPutPeople,
    this.onWritten,
    this.onServed,
    this.onExchanged,
    this.onBigFile,
    this.onConflicts,
    this.onListed,
    this.onConfirm,
    this.onNotify,
    this.onOffer,
    this.onUnpair,
    this.onHello,
    this.shareAccess,
    this.sharePackage,
    this.onDrop,
    this.dropResults,
    this.onLive,
  });

  /// Path of [onLive].
  static const livePath = '/anthorum-live';

  /// A device paired with the vault opened a live WebSocket: [from] is its
  /// node id. Share recipients are refused before this.
  void Function(String from, WebSocket socket)? onLive;

  /// Family AI (decision 0059): a recipient of share `<id>` sends a
  /// screenshot with `PUT /tylog-drop/<id>/<file>` and fetches its finished
  /// notes with `GET /tylog-drop/<id>/results` (JSON, file name -> text).
  /// Only that share's recipients, only when the owner switched it on.
  static const dropPath = '/tylog-drop/';

  /// URL path prefix of live share packages: `GET /tylog-share/<id>` returns
  /// the newest package with its version in [shareVersionHeader]; HEAD only
  /// the header, for a cheap check.
  static const sharePath = '/tylog-share/';
  static const shareVersionHeader = 'x-tylog-share-version';

  /// URL path prefix. Not `/`: the engine treats a href ending in its root
  /// path as the root collection, and every href ends in ''.
  static const rootPath = '/tylog-vault-dav/';

  /// Set by a device on a slow line: the version of the listing it still has,
  /// or nothing. The answer is packed and names its version here, or is 304
  /// when that listing still holds. Older versions leave it out.
  static const listingHeader = 'x-anthorum-listing';

  final VaultStorage storage;

  /// One password for every user (tests, single peer)...
  final String? password;

  /// ...or a check per user: the syncing peer sends its node id as the user
  /// name and the secret both sides derived at pairing as the password.
  final bool Function(String user, String password)? authorize;
  final int Function(String path)? generation;

  /// Whether the paired device [user] may change [path]; everyone may without
  /// it. In a shared vault some people only read.
  final Future<bool> Function(String user, String path)? mayWrite;

  /// Whether [user] may put [bytes] in the place of a shared vault's list of
  /// people. It goes both ways also with who only reads, so for a PUT of that
  /// one file this is asked and not [mayWrite].
  final Future<bool> Function(String user, Uint8List bytes)? mayPutPeople;

  /// What a device that may not change a file is told: this file is refused,
  /// the others of the same sync go on.
  static const refusedStatus = HttpStatus.methodNotAllowed;

  /// A peer wrote or deleted [path]: refresh the index and mark it pending for
  /// the other remotes.
  final void Function(String path)? onWritten;

  /// A paired device's PUT, DELETE or MOVE succeeded, for the sync history.
  /// [path] is the destination of a move.
  final void Function(String user, String path, SyncChangeKind kind)? onServed;

  /// A paired device now has [path] as it was changed at [modified]: it
  /// fetched it ([fetched]) or wrote it here. [modified] is null for a file it
  /// deleted.
  final void Function(
    String user,
    String path,
    DateTime? modified, {
    required bool fetched,
  })?
  onExchanged;

  /// A paired device sends or takes a big file: [moving] while bytes go over
  /// the line, then once more without it. [done] is false when the file is not
  /// whole yet: the line broke, or its last step is still to come.
  final void Function(String user, {required bool moving, bool done})?
  onBigFile;

  /// Runs [move] and tells [onBigFile] about it when the file is [big].
  Future<void> _moving(
    HttpRequest request,
    Future<bool> Function() move, {
    required bool big,
  }) async {
    final tell = big ? onBigFile : null;
    final user = _user(request) ?? '';
    tell?.call(user, moving: true);
    var done = false;
    try {
      done = await move();
    } finally {
      tell?.call(user, moving: false, done: done);
    }
  }

  /// A paired device tells how many conflicts between the two it holds
  /// (`POST /anthorum-conflicts`, JSON `count`): only the side that runs the
  /// sync records them. `review`, which older versions leave out, is how many
  /// changes wait there for a person's yes. Changes nothing here but what the
  /// screen says.
  final void Function(String from, int count, int review)? onConflicts;

  /// Path of [onConflicts].
  static const conflictsPath = '/anthorum-conflicts';

  /// A paired device asked for the list of files: it runs a sync.
  final void Function(String from)? onListed;

  /// The device that runs the sync says when a run begins and, once every file
  /// is where it belongs, when it ended (`POST /anthorum-confirm`). The answer
  /// is JSON; null when this device can't confirm that run (409). Older
  /// versions answer 404, and no screen then says "Synced".
  final Future<Map<String, Object?>?> Function(
    String from,
    Map<String, Object?> message,
  )?
  onConfirm;

  /// Path of [onConfirm].
  static const confirmPath = '/anthorum-confirm';

  /// The peer asks this device to sync with it now (`POST /tylog-notify`).
  final void Function()? onNotify;

  /// A paired device offers this one another vault (`POST /tylog-offer`, a
  /// JSON body with `vault` and `secret`): [from] is its node id.
  /// It throws when it could not keep the offer.
  final FutureOr<void> Function(String from, Map<String, Object?> offer)?
  onOffer;

  /// Path of [onOffer].
  static const offerPath = '/tylog-offer';

  /// A device that just paired asks whether it is let in. It is not a sync.
  final void Function(String from)? onHello;
  static const helloPath = '/tylog-hello';

  /// A paired device removed this one (`POST /tylog-unpair`): [from] is its
  /// node id, the user its credentials proved. It can only unpair itself.
  final void Function(String from)? onUnpair;

  /// Path of [onUnpair].
  static const unpairPath = '/tylog-unpair';

  /// A big file arrives in as many tries as the connection needs. HEAD on
  /// [uploadPath] and the file's SHA-256 says how many bytes are here already
  /// ([uploadLengthHeader]), `PUT` there adds the rest from the byte named in
  /// the same header, and the file's own PUT, with no body and its hash in
  /// [uploadHeader], puts it in place. A device without this answers 404 and
  /// gets the file in one PUT.
  static const uploadPath = '/anthorum-upload/';
  static const uploadLengthHeader = 'x-anthorum-upload-length';
  static const uploadHeader = 'x-anthorum-upload';

  /// On HEAD of a page: the hashes of two texts of it. The answer carries the header
  /// when this device had the first text after the second one, so that its copy
  /// now is the later one. Older versions answer without it.
  static const hadHeader = 'x-anthorum-had';

  /// On HEAD of a file, between devices that also use a server: the asker's
  /// server version of it as `etag hash`, or `-`. The answer, also for a
  /// missing file, is `1` (this device replaced that version on the server),
  /// `2` (it stood at that version and the file was deleted here since; older
  /// versions answer `0`) or `0`, then the version this device stands at, or `-`.
  static const serverStepHeader = 'x-anthorum-server-step';

  /// The share ids a live-share recipient may fetch, or null for a device
  /// paired with the vault. A recipient reaches nothing else: not the vault,
  /// not the notify hook (docs/sharing.md).
  final Set<String>? Function(String user)? shareAccess;

  /// The newest built package of a share and its version, or null when the
  /// share has none.
  final Future<({int version, Uint8List bytes})?> Function(String id)?
  sharePackage;

  /// Stores a screenshot [user] sent for [share]; false when the share does
  /// not take screenshots or the file is refused.
  final Future<bool> Function(
    String share,
    String user,
    String name,
    Uint8List bytes,
  )?
  onDrop;

  /// The finished notes for [user] of [share].
  final Future<Map<String, String>> Function(String share, String user)?
  dropResults;

  /// The largest file a paired device may write: it is held in memory until its
  /// checksum is known.
  @visibleForTesting
  static int maxFileBytes = 1024 * 1024 * 1024;

  /// The largest message (an offer, a count) a paired device may send.
  static const _maxMessageBytes = 64 * 1024;

  HttpServer? _server;

  int? get port => _server?.port;

  Future<int> start({int port = 0}) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    _server = server;
    server.listen((request) {
      unawaited(handle(request));
    });
    return server.port;
  }

  Future<void> close() async {
    await _server?.close(force: true);
    _server = null;
  }

  /// Answers one request. [P2pNode] calls this for the vault whose
  /// credentials the request carries, so one tunnel port serves every vault.
  Future<void> handle(HttpRequest request) async {
    final response = request.response;
    var upgraded = false;
    try {
      if (!accepts(request)) {
        response.statusCode = HttpStatus.unauthorized;
        response.headers.set('WWW-Authenticate', 'Basic realm="Anthorum"');
        return;
      }
      final shares = shareAccess?.call(_user(request) ?? '');
      if (request.uri.path.startsWith(sharePath)) {
        await _share(request, shares);
        return;
      }
      if (request.uri.path.startsWith(dropPath)) {
        await _drop(request, shares, _user(request) ?? '');
        return;
      }
      if (shares != null) {
        await request.drain<void>();
        response.statusCode = HttpStatus.forbidden;
        return;
      }
      if (request.method == 'GET' &&
          request.uri.path == livePath &&
          WebSocketTransformer.isUpgradeRequest(request)) {
        final handler = onLive;
        if (handler == null) {
          response.statusCode = HttpStatus.notFound;
          return;
        }
        // The socket owns the response from here on.
        upgraded = true;
        handler(
          _user(request) ?? '',
          await WebSocketTransformer.upgrade(request),
        );
        return;
      }
      if (request.method == 'POST' && request.uri.path == helloPath) {
        await request.drain<void>();
        onHello?.call(_user(request) ?? '');
        response.statusCode = HttpStatus.noContent;
        return;
      }
      if (request.method == 'POST' && request.uri.path == offerPath) {
        final offer = await _message(request);
        final handler = onOffer;
        if (offer is! Map || handler == null) {
          response.statusCode = HttpStatus.badRequest;
          return;
        }
        await handler(_user(request) ?? '', offer.cast<String, Object?>());
        response.statusCode = HttpStatus.noContent;
        return;
      }
      if (request.method == 'POST' && request.uri.path == unpairPath) {
        await request.drain<void>();
        final handler = onUnpair;
        final from = _user(request) ?? '';
        if (handler == null || from.isEmpty) {
          response.statusCode = HttpStatus.notFound;
          return;
        }
        handler(from);
        response.statusCode = HttpStatus.noContent;
        return;
      }
      if (request.method == 'POST' && request.uri.path == conflictsPath) {
        final body = await _message(request);
        final count = body is Map ? body['count'] : null;
        final from = _user(request) ?? '';
        if (count is! int || count < 0 || onConflicts == null || from.isEmpty) {
          response.statusCode = HttpStatus.badRequest;
          return;
        }
        final review = (body as Map)['review'];
        onConflicts!(from, count, review is int && review > 0 ? review : 0);
        response.statusCode = HttpStatus.noContent;
        return;
      }
      if (request.method == 'POST' && request.uri.path == confirmPath) {
        final body = await _message(request);
        final from = _user(request) ?? '';
        final handler = onConfirm;
        if (body is! Map || handler == null || from.isEmpty) {
          response.statusCode = HttpStatus.badRequest;
          return;
        }
        final answer = await handler(from, body.cast<String, Object?>());
        if (answer == null) {
          response.statusCode = HttpStatus.conflict;
          return;
        }
        response.headers.contentType = ContentType.json;
        response.write(jsonEncode(answer));
        return;
      }
      if (request.method == 'POST' && request.uri.path == '/tylog-notify') {
        await request.drain<void>();
        onNotify?.call();
        response.statusCode = HttpStatus.noContent;
        return;
      }
      if (request.uri.path.startsWith(uploadPath)) {
        await _moving(request, () async {
          await _upload(request);
          return false;
        }, big: request.method == 'PUT');
        return;
      }
      final path = _vaultPath(request.uri.path);
      if (path == null) {
        await request.drain<void>();
        response.statusCode = HttpStatus.notFound;
        return;
      }
      if (const {'PUT', 'DELETE', 'MOVE', 'MKCOL'}.contains(request.method) &&
          !await _mayChange(request, path)) {
        await request.drain<void>();
        response.statusCode = refusedStatus;
        return;
      }
      switch (request.method) {
        case 'PROPFIND':
          onListed?.call(_user(request) ?? '');
          await _propfind(request, path);
        case 'GET':
        case 'HEAD':
          await _get(request, path);
        case 'PUT':
          await _moving(
            request,
            () async {
              await _put(request, path);
              return response.statusCode < 300;
            },
            big:
                request.headers.value(uploadHeader) != null ||
                request.contentLength >= PartialFiles.minBytes,
          );
        case 'DELETE':
          await request.drain<void>();
          await inWriteTurn(storage, path, () => _delete(request, path));
        case 'MKCOL':
          await _mkcol(request, path);
        case 'MOVE':
          await request.drain<void>();
          await _move(request, path);
        default:
          await request.drain<void>();
          response.statusCode = HttpStatus.methodNotAllowed;
      }
    } catch (error, stack) {
      // The reason stays in this device's log: it can name folders and files.
      unawaited(AppLog.instance?.record('dav-server', error, stack));
      try {
        response.statusCode = HttpStatus.internalServerError;
        response.write('This device could not answer.');
      } catch (_) {
        // Headers already sent; closing below still ends the response.
      }
    } finally {
      if (!upgraded) {
        try {
          await response.close();
        } catch (_) {}
      }
    }
  }

  /// The JSON a device sent, or null when it is none or far too long.
  static Future<Object?> _message(HttpRequest request) async {
    final body = await _bytes(request, _maxMessageBytes);
    if (body == null) return null;
    try {
      return jsonDecode(utf8.decode(body));
    } on FormatException {
      return null;
    }
  }

  /// The request's body, or null once it is longer than [limit].
  static Future<Uint8List?> _bytes(HttpRequest request, int limit) async {
    if (request.contentLength > limit) return null;
    final builder = BytesBuilder(copy: false);
    await for (final chunk in request) {
      builder.add(chunk);
      if (builder.length > limit) return null;
    }
    return builder.takeBytes();
  }

  Future<void> _share(HttpRequest request, Set<String>? allowed) async {
    final response = request.response;
    await request.drain<void>();
    final id = request.uri.path.substring(sharePath.length);
    if (request.method != 'GET' && request.method != 'HEAD') {
      response.statusCode = HttpStatus.methodNotAllowed;
      return;
    }
    // A vault peer (allowed == null) may fetch any share: it is the owner's
    // own device. A recipient only its own.
    if (allowed != null && !allowed.contains(id)) {
      response.statusCode = HttpStatus.forbidden;
      return;
    }
    final package = await sharePackage?.call(id);
    if (package == null) {
      response.statusCode = HttpStatus.notFound;
      return;
    }
    response.headers
      ..set(shareVersionHeader, '${package.version}')
      ..contentType = ContentType.binary
      ..contentLength = package.bytes.length;
    if (request.method == 'HEAD') return;
    response.add(package.bytes);
  }

  Future<void> _drop(
    HttpRequest request,
    Set<String>? allowed,
    String user,
  ) async {
    final response = request.response;
    final parts = request.uri.pathSegments;
    // tylog-drop / <share> / <file | results>
    final share = parts.length == 3 ? parts[1] : '';
    if (allowed == null || !allowed.contains(share)) {
      await request.drain<void>();
      response.statusCode = HttpStatus.forbidden;
      return;
    }
    if (request.method == 'GET' && parts[2] == 'results') {
      await request.drain<void>();
      final results = await dropResults?.call(share, user);
      if (results == null) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      response.headers.contentType = ContentType.json;
      response.write(encodeDropResults(results));
      return;
    }
    if (request.method != 'PUT' || onDrop == null) {
      await request.drain<void>();
      response.statusCode = HttpStatus.methodNotAllowed;
      return;
    }
    final bytes = await _bytes(request, dropMaxBytes);
    if (bytes == null) {
      response.statusCode = HttpStatus.requestEntityTooLarge;
      return;
    }
    try {
      final stored = await onDrop!(share, user, parts[2], bytes);
      response.statusCode = stored ? HttpStatus.created : HttpStatus.forbidden;
    } on DropsFull {
      response.statusCode = HttpStatus.insufficientStorage;
    }
  }

  /// The Basic auth user name, already checked by [accepts].
  static String? _user(HttpRequest request) {
    final header = request.headers.value(HttpHeaders.authorizationHeader);
    if (header == null || !header.startsWith('Basic ')) return null;
    try {
      final decoded = utf8.decode(base64Decode(header.substring(6).trim()));
      final colon = decoded.indexOf(':');
      return colon < 0 ? null : decoded.substring(0, colon);
    } catch (_) {
      return null;
    }
  }

  /// Whether the request's Basic credentials open this vault.
  bool accepts(HttpRequest request) {
    final header = request.headers.value(HttpHeaders.authorizationHeader);
    if (header == null || !header.startsWith('Basic ')) return false;
    final String decoded;
    try {
      decoded = utf8.decode(base64Decode(header.substring(6).trim()));
    } catch (_) {
      return false;
    }
    final colon = decoded.indexOf(':');
    if (colon < 0) return false;
    final user = decoded.substring(0, colon);
    final secret = decoded.substring(colon + 1);
    final fixed = password;
    if (fixed != null && _constantTimeEquals(secret, fixed)) return true;
    return authorize?.call(user, secret) ?? false;
  }

  /// The vault-relative path for a request path, '' for the root, a trailing
  /// '/' kept for collections; null outside the root or with `..` segments.
  static String? _vaultPath(String requestPath) {
    if (!requestPath.startsWith(rootPath)) {
      return requestPath == rootPath.substring(0, rootPath.length - 1)
          ? ''
          : null;
    }
    final String relative;
    try {
      relative = Uri.decodeComponent(requestPath.substring(rootPath.length));
    } catch (_) {
      return null;
    }
    final segments = relative.split('/');
    if (relative.contains('\\') ||
        segments.any((part) => part == '..' || part == '.')) {
      return null;
    }
    return relative;
  }

  static bool _visibleFile(String path) =>
      isSyncableVaultPath(path) && !isSyncInternalPath(path);

  static bool _visibleFolder(String folder) {
    final clean = folder.endsWith('/')
        ? folder.substring(0, folder.length - 1)
        : folder;
    return clean.isEmpty || _visibleFile('$clean/file.typ');
  }

  String _etag(VaultStorageEntry entry) {
    final modified = entry.modified?.microsecondsSinceEpoch ?? 0;
    return '"${entry.size ?? 0}-$modified-${generation?.call(entry.path) ?? 0}"';
  }

  static String _href(String path) =>
      rootPath + path.split('/').map(Uri.encodeComponent).join('/');

  static String _xml(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');

  String _fileResponse(VaultStorageEntry entry) {
    final modified = HttpDate.format(
      (entry.modified ?? DateTime.fromMillisecondsSinceEpoch(0)).toUtc(),
    );
    return '<d:response><d:href>${_xml(_href(entry.path))}</d:href>'
        '<d:propstat><d:prop><d:resourcetype/>'
        '<d:getlastmodified>$modified</d:getlastmodified>'
        '<d:getetag>${_xml(_etag(entry))}</d:getetag>'
        '<d:getcontentlength>${entry.size ?? 0}</d:getcontentlength>'
        '</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>'
        '</d:response>';
  }

  static String _folderResponse(String folder) {
    final path = folder.isEmpty || folder.endsWith('/') ? folder : '$folder/';
    return '<d:response><d:href>${_xml(_href(path))}</d:href>'
        '<d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype>'
        '</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>'
        '</d:response>';
  }

  Future<void> _propfind(HttpRequest request, String path) async {
    await request.drain<void>();
    final depth = request.headers.value('Depth') ?? 'infinity';
    final response = request.response;
    final body = StringBuffer(
      '<?xml version="1.0" encoding="utf-8"?>'
      '<d:multistatus xmlns:d="DAV:">',
    );
    final folder = path.isEmpty || path.endsWith('/');
    if (!folder) {
      final entry = _visibleFile(path) ? await storage.stat(path) : null;
      if (entry == null || entry.isDirectory) {
        // A collection addressed without its trailing slash.
        if (entry != null && _visibleFolder(path)) {
          body.write(_folderResponse(path));
        } else {
          response.statusCode = HttpStatus.notFound;
          return;
        }
      } else {
        body.write(_fileResponse(entry));
      }
    } else {
      final base = path.isEmpty ? '' : path.substring(0, path.length - 1);
      if (!_visibleFolder(path) ||
          (base.isNotEmpty && !await storage.exists(base))) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      body.write(_folderResponse(path));
      if (depth != '0') {
        final entries = await storage.list(path: base, recursive: depth != '1');
        // The peer takes a missing file for a deleted one.
        final recovered = await recoverStrandedWrites(storage, entries);
        for (final entry in entries.followedBy(recovered)) {
          if (entry.isDirectory) {
            if (_visibleFolder(entry.path)) {
              body.write(_folderResponse(entry.path));
            }
          } else if (_visibleFile(entry.path)) {
            body.write(_fileResponse(entry));
          }
        }
      }
    }
    body.write('</d:multistatus>');
    var bytes = utf8.encode(body.toString());
    if (request.headers.value(listingHeader) case final known?) {
      final version = await sha256Of(bytes);
      if (known == version) {
        response.statusCode = HttpStatus.notModified;
        return;
      }
      bytes = await _packed(bytes);
      response.headers
        ..set(listingHeader, version)
        ..set(HttpHeaders.contentEncodingHeader, 'gzip');
    }
    response.statusCode = 207;
    response.headers.contentType = ContentType(
      'application',
      'xml',
      charset: 'utf-8',
    );
    response.contentLength = bytes.length;
    response.add(bytes);
  }

  static Future<Uint8List> _packed(Uint8List bytes) => bytes.length < 32 * 1024
      ? Future.value(Uint8List.fromList(gzip.encode(bytes)))
      : Isolate.run(() => Uint8List.fromList(gzip.encode(bytes)));

  Future<VaultStorageEntry?> _file(String path) async {
    if (!_visibleFile(path)) return null;
    final entry = await storage.stat(path);
    return entry == null || entry.isDirectory ? null : entry;
  }

  Future<void> _get(HttpRequest request, String path) async {
    await request.drain<void>();
    final response = request.response;
    final entry = await _file(path);
    if (request.method == 'HEAD' && _visibleFile(path)) {
      await _answerServerStep(request, path);
    }
    if (entry == null) {
      response.statusCode = HttpStatus.notFound;
      return;
    }
    final bytes = await storage.readBytes(path);
    response.headers.set(HttpHeaders.etagHeader, _etag(entry));
    if (request.headers.value('X-Hash')?.toLowerCase() == 'sha256') {
      response.headers.set('X-Hash-SHA256', await sha256Of(bytes));
    }
    // The rest of a file whose first part the device already has.
    final from = RegExp(r'^bytes=(\d+)-$')
        .firstMatch(request.headers.value(HttpHeaders.rangeHeader) ?? '')
        ?.group(1);
    final start = int.tryParse(from ?? '') ?? 0;
    final ifRange = request.headers.value(HttpHeaders.ifRangeHeader);
    final rest =
        start > 0 &&
        start < bytes.length &&
        ifRange != null &&
        _norm(ifRange) == _norm(_etag(entry));
    if (rest) {
      response.statusCode = HttpStatus.partialContent;
      response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-${bytes.length - 1}/${bytes.length}',
      );
    }
    final body = rest ? Uint8List.sublistView(bytes, start) : bytes;
    response.contentLength = body.length;
    if (request.method == 'HEAD') {
      final asked = request.headers.value(hadHeader)?.split(' ');
      if (asked case [final hash, final before]
          when _sha256.hasMatch(hash) &&
              _sha256.hasMatch(before) &&
              await Vault.withStorage(
                storage,
              ).hadLocalRevisionAfter(path, hash, before)) {
        response.headers.set(hadHeader, '1');
      }
      return;
    }
    await _moving(request, () async {
      response.add(body);
      if (body.length >= PartialFiles.minBytes) await response.flush();
      return true;
    }, big: body.length >= PartialFiles.minBytes);
    if (standing(await loadServerSteps(storage), path)?.to != null) {
      await leaveServerVersions(storage, {path: await sha256Of(bytes)});
    }
    onExchanged?.call(
      _user(request) ?? '',
      path,
      entry.modified,
      fetched: true,
    );
  }

  Future<void> _answerServerStep(HttpRequest request, String path) async {
    final asked = request.headers.value(serverStepHeader)?.split(' ').first;
    if (asked == null) return;
    final steps = await loadServerSteps(storage);
    final mine = standing(steps, path);
    // Another text than the server's was typed or put here since.
    final here = await storage.exists(path);
    final current =
        mine?.to != null && here && await storage.hash(path) == mine!.hash
        ? mine.to
        : '-';
    final left = asked != '-' && replaced(steps, path, asked);
    final gone = !here && asked != '-' && mine?.to == asked;
    request.response.headers.set(
      serverStepHeader,
      '${left
          ? 1
          : gone
          ? 2
          : 0} $current',
    );
  }

  /// Null when the request's If-Match / If-None-Match allow the write.
  String? _preconditionFailure(
    HttpRequest request,
    VaultStorageEntry? current,
  ) {
    final ifMatch = request.headers.value(HttpHeaders.ifMatchHeader);
    final ifNoneMatch = request.headers.value(HttpHeaders.ifNoneMatchHeader);
    if (ifNoneMatch == '*' && current != null) return 'exists';
    if (ifMatch != null) {
      if (current == null) return 'missing';
      if (ifMatch.trim() != '*' && _norm(ifMatch) != _norm(_etag(current))) {
        return 'changed';
      }
    }
    return null;
  }

  /// The version of each file that a peer wrote here last, by peer and path.
  final _written = <(String, String), String>{};

  /// Keeps a copy of [current] before [request] replaces it, unless the same
  /// peer wrote it and nothing changed it since: a peer that sends a note
  /// after every pause in typing would leave a copy each time. False when the
  /// file changed meanwhile, so the peer has to look at it again.
  Future<bool> _keepReplaced(
    HttpRequest request,
    VaultStorageEntry? current,
  ) async {
    if (current == null) return true;
    final path = current.path;
    if (_written[(_user(request) ?? '', path)] != _etag(current)) {
      await keepDeletedCopy(storage, current);
    }
    final now = await _file(path);
    return now != null && _etag(now) == _etag(current);
  }

  static String _norm(String etag) =>
      etag.trim().replaceFirst(RegExp(r'^W/'), '').replaceAll('"', '');

  Future<void> _put(HttpRequest request, String path) async {
    final response = request.response;
    if (path.isEmpty || path.endsWith('/') || !_visibleFile(path)) {
      await request.drain<void>();
      response.statusCode = HttpStatus.forbidden;
      return;
    }
    final sent = request.headers.value(uploadHeader);
    final part = sent == null ? null : await _part(request, sent);
    final Uint8List? bytes;
    if (sent == null) {
      bytes = await _bytes(request, maxFileBytes);
      if (bytes == null) {
        response.statusCode = HttpStatus.requestEntityTooLarge;
        return;
      }
    } else {
      await request.drain<void>();
      if (part == null || !await part.exists()) {
        response.statusCode = HttpStatus.conflict;
        return;
      }
      bytes = await part.readAsBytes();
    }
    final digest = await sha256Of(bytes);
    final checksum = request.headers.value('OC-Checksum');
    if (checksum != null &&
        checksum.toUpperCase().startsWith('SHA256:') &&
        checksum.substring(7).toLowerCase() != digest) {
      // Never right, however often it is sent again: start anew.
      if (part != null) await PartialFiles.remove(part);
      response.statusCode = HttpStatus.badRequest;
      return;
    }
    await inWriteTurn(
      storage,
      path,
      () => _writeBody(request, path, bytes!, digest),
    );
    if (part != null && response.statusCode < 300) {
      await PartialFiles.remove(part);
    }
  }

  static final _sha256 = RegExp(r'^[0-9a-f]{64}$');

  /// What came so far of the file with this [hash], null for no hash.
  Future<File?> _part(HttpRequest request, String hash) async =>
      _sha256.hasMatch(hash)
      ? PartialFiles.of(_user(request) ?? '', hash)
      : null;

  Future<void> _upload(HttpRequest request) async {
    final response = request.response;
    final part = await _part(
      request,
      request.uri.path.substring(uploadPath.length),
    );
    if (part == null) {
      await request.drain<void>();
      response.statusCode = HttpStatus.badRequest;
      return;
    }
    final here = await PartialFiles.lengthOf(part);
    if (request.method == 'HEAD') {
      await request.drain<void>();
      response.headers.set(uploadLengthHeader, '$here');
      return;
    }
    if (request.method != 'PUT') {
      await request.drain<void>();
      response.statusCode = HttpStatus.methodNotAllowed;
      return;
    }
    final at = int.tryParse(request.headers.value(uploadLengthHeader) ?? '');
    if (at == null || at < 0 || at > here) {
      await request.drain<void>();
      response.statusCode = HttpStatus.conflict;
      return;
    }
    if (!await PartialFiles.add(part, at, request, limit: maxFileBytes)) {
      await PartialFiles.remove(part);
      response.statusCode = HttpStatus.requestEntityTooLarge;
      return;
    }
    response.statusCode = HttpStatus.noContent;
  }

  Future<void> _writeBody(
    HttpRequest request,
    String path,
    Uint8List bytes,
    String digest,
  ) async {
    final response = request.response;
    if (path == groupSpacePath &&
        !(await mayPutPeople?.call(_user(request) ?? '', bytes) ?? true)) {
      response.statusCode = refusedStatus;
      return;
    }
    final current = await _file(path);
    if (_preconditionFailure(request, current) != null) {
      response.statusCode = HttpStatus.preconditionFailed;
      return;
    }
    if (!await _keepReplaced(request, current)) {
      response.statusCode = HttpStatus.preconditionFailed;
      return;
    }
    final slash = path.lastIndexOf('/');
    if (slash > 0) await storage.createDirectory(path.substring(0, slash));
    await storage.writeBytes(path, bytes);
    await leaveServerVersions(storage, {path: digest});
    final user = _user(request) ?? '';
    if (current != null && user.isNotEmpty && path.endsWith('.typ')) {
      await Vault.withStorage(storage).rememberReceived(path, digest, user);
    }
    onWritten?.call(path);
    onServed?.call(_user(request) ?? '', path, SyncChangeKind.changed);
    final written = await storage.stat(path);
    onExchanged?.call(
      _user(request) ?? '',
      path,
      written?.modified,
      fetched: false,
    );
    response.statusCode = current == null
        ? HttpStatus.created
        : HttpStatus.noContent;
    if (written != null) {
      _written[(_user(request) ?? '', path)] = _etag(written);
      response.headers.set(HttpHeaders.etagHeader, _etag(written));
    }
    response.headers.set('X-Hash-SHA256', digest);
  }

  Future<void> _delete(HttpRequest request, String path) async {
    final response = request.response;
    final current = await _file(path);
    if (current == null) {
      response.statusCode = HttpStatus.notFound;
      return;
    }
    if (_preconditionFailure(request, current) != null) {
      response.statusCode = HttpStatus.preconditionFailed;
      return;
    }
    await keepDeletedCopy(storage, current);
    await storage.delete(path);
    onWritten?.call(path);
    onServed?.call(_user(request) ?? '', path, SyncChangeKind.deleted);
    onExchanged?.call(_user(request) ?? '', path, null, fetched: false);
    response.statusCode = HttpStatus.noContent;
  }

  Future<void> _mkcol(HttpRequest request, String path) async {
    await request.drain<void>();
    final response = request.response;
    final folder = path.endsWith('/')
        ? path.substring(0, path.length - 1)
        : path;
    if (folder.isEmpty || await storage.exists(folder)) {
      response.statusCode = HttpStatus.methodNotAllowed;
      return;
    }
    if (!_visibleFolder(folder)) {
      response.statusCode = HttpStatus.forbidden;
      return;
    }
    await storage.createDirectory(folder);
    response.statusCode = HttpStatus.created;
  }

  /// Whether the caller may change [path], and where it moves it to.
  Future<bool> _mayChange(HttpRequest request, String path) async {
    final may = mayWrite;
    if (may == null) return true;
    if (mayPutPeople != null &&
        request.method == 'PUT' &&
        path == groupSpacePath) {
      return true; // [_writeBody] asks, once the contents are here.
    }
    final user = _user(request) ?? '';
    if (!await may(user, path)) return false;
    final to = request.headers.value('Destination');
    final moved = to == null ? null : _vaultPath(Uri.parse(to).path);
    return moved == null || await may(user, moved);
  }

  Future<void> _move(HttpRequest request, String path) async {
    final response = request.response;
    final destinationHeader = request.headers.value('Destination');
    final destination = destinationHeader == null
        ? null
        : _vaultPath(Uri.parse(destinationHeader).path);
    if (destination == null ||
        destination.isEmpty ||
        destination.endsWith('/') ||
        !_visibleFile(destination)) {
      response.statusCode = HttpStatus.forbidden;
      return;
    }
    // Always in the same order, so two moves never wait for each other. Two
    // spellings of one name are one file and one turn.
    final files = [path, destination]..sort();
    Future<void> move() => _moveTo(request, path, destination);
    await inWriteTurn(
      storage,
      files.first,
      () => nfcPath(files.first) == nfcPath(files.last)
          ? move()
          : inWriteTurn(storage, files.last, move),
    );
  }

  Future<void> _moveTo(
    HttpRequest request,
    String path,
    String destination,
  ) async {
    final response = request.response;
    final current = await _file(path);
    if (current == null) {
      response.statusCode = HttpStatus.notFound;
      return;
    }
    if (_preconditionFailure(request, current) != null) {
      response.statusCode = HttpStatus.preconditionFailed;
      return;
    }
    // Copy and delete would delete the file (RFC 4918, 9.9.4).
    if (destination == path) {
      response.statusCode = HttpStatus.forbidden;
      return;
    }
    final overwrite = request.headers.value('Overwrite')?.toUpperCase() != 'F';
    final existing = await _file(destination);
    // On a Mac or Windows disk two spellings can be one file.
    final maybeSame =
        nfcPath(destination).toLowerCase() == nfcPath(path).toLowerCase();
    final respelled =
        existing != null && maybeSame && await _oneFile(path, destination);
    if (existing != null &&
        !respelled &&
        (!overwrite || maybeSame || !await _keepReplaced(request, existing))) {
      response.statusCode = HttpStatus.preconditionFailed;
      return;
    }
    if (respelled) {
      await storage.respell(path, destination);
    } else {
      // ponytail: copy + delete; a crash in between leaves both copies, which
      // the next sync pass reconciles.
      final bytes = await storage.readBytes(path);
      final slash = destination.lastIndexOf('/');
      if (slash > 0) {
        await storage.createDirectory(destination.substring(0, slash));
      }
      await storage.writeBytes(destination, bytes);
      await storage.delete(path);
    }
    onWritten?.call(path);
    onWritten?.call(destination);
    onServed?.call(_user(request) ?? '', destination, SyncChangeKind.renamed);
    final moved = await storage.stat(destination);
    onExchanged
      ?..call(_user(request) ?? '', path, null, fetched: false)
      ..call(
        _user(request) ?? '',
        destination,
        moved?.modified,
        fetched: false,
      );
    response.statusCode = existing == null || respelled
        ? HttpStatus.created
        : HttpStatus.noContent;
    if (moved != null) {
      _written[(_user(request) ?? '', destination)] = _etag(moved);
      response.headers.set(HttpHeaders.etagHeader, _etag(moved));
    }
  }

  /// Whether two names in one folder that differ in capitals are one file on
  /// this disk: only one of them is listed then.
  Future<bool> _oneFile(String path, String other) async {
    final slash = path.lastIndexOf('/');
    if (!other.startsWith(path.substring(0, slash + 1))) return false;
    final names = {
      for (final entry in await storage.list(
        path: slash < 0 ? '' : path.substring(0, slash),
      ))
        nfcPath(entry.path),
    };
    return !(names.contains(nfcPath(path)) && names.contains(nfcPath(other)));
  }
}

/// Compares secrets without an early exit on the first differing byte.
bool constantTimeEquals(String a, String b) => _constantTimeEquals(a, b);

bool _constantTimeEquals(String a, String b) {
  final x = utf8.encode(a);
  final y = utf8.encode(b);
  var diff = x.length ^ y.length;
  for (var i = 0; i < x.length && i < y.length; i++) {
    diff |= x[i] ^ y[i];
  }
  return diff == 0;
}
