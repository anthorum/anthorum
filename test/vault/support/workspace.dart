import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum_ui/vault_storage.dart';
import '../../support/memory_vault.dart';

Future<void> waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException('condition was not met in time');
    }
    await Future.delayed(const Duration(milliseconds: 5));
  }
}

/// Stalls every armed `list()` call *after* it has captured its snapshot, so
/// a test can land a write that the in-flight scan's listing predates —
/// exactly the "file saved while a scan runs" race the coalesced-rescan
/// logic exists for.
class GatedScanStorage extends MemoryVault {
  Completer<void>? _armed;
  Object? scanError;
  Completer<void> gateReached = Completer<void>();

  void armGate() {
    gateReached = Completer<void>();
    _armed = Completer<void>();
  }

  void release() {
    final gate = _armed;
    _armed = null;
    gate?.complete();
  }

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async {
    final result = await super.list(path: path, recursive: recursive);
    final gate = _armed;
    if (gate != null) {
      if (!gateReached.isCompleted) gateReached.complete();
      await gate.future;
    }
    final error = scanError;
    scanError = null;
    if (error != null) throw error;
    return result;
  }
}

/// A minimal WebDAV double whose remote listing (PROPFIND) can be paused
/// mid-request via [armGate], then resumed via [releaseGate]. This gives a
/// deterministic window to observe/mutate state while a real `syncNow()` is
/// in flight, without relying on wall-clock timing races.
class GatedWebDavServer {
  GatedWebDavServer._(this.server);

  static const _root = '/remote.php/dav/files/alice/TyLogVault/';

  final HttpServer server;
  final Map<String, List<int>> files = {};

  /// Paths the client PUT, so a test can assert what actually synced.
  final uploaded = <String>[];

  /// Fail every PUT past this many, so a batch can half-succeed.
  int? failUploadsAfter;
  int propfindStatus = 207;
  int propfinds = 0;
  bool includeRoot = false;
  String rootEtag = '"root-first"';
  int rootProbes = 0;
  final failGets = <String>{};
  void Function(String path)? onGet;
  final Map<String, String> etags = {};
  var _gateArmed = false;
  var gateReached = Completer<void>();
  var releaseGate = Completer<void>();

  static Future<GatedWebDavServer> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final instance = GatedWebDavServer._(server);
    instance._listen();
    return instance;
  }

  NextcloudConfig get config => NextcloudConfig(
    serverUrl:
        'http://${server.address.address}:${server.port}'
        '/remote.php/dav/files/alice/TyLogVault',
    username: 'alice',
    password: 'secret',
  );

  /// Arms the gate for the next PROPFIND only.
  void armGate() {
    _gateArmed = true;
    gateReached = Completer<void>();
    releaseGate = Completer<void>();
  }

  void _listen() {
    server.listen((request) async {
      final path = request.uri.path.startsWith(_root)
          ? request.uri.path.substring(_root.length)
          : '';
      switch (request.method) {
        case 'MKCOL':
          request.response.statusCode = HttpStatus.methodNotAllowed;
        case 'PROPFIND':
          propfinds++;
          if (_gateArmed) {
            _gateArmed = false;
            gateReached.complete();
            await releaseGate.future;
          }
          request.response.statusCode = propfindStatus;
          request.response.write('<d:multistatus xmlns:d="DAV:">');
          if (includeRoot) {
            final depth = request.headers.value('Depth');
            if (depth == '0') rootProbes++;
            request.response.write(
              '<d:response><d:href>$_root</d:href><d:propstat><d:prop>'
              '<d:resourcetype><d:collection/></d:resourcetype>'
              '<d:getetag>$rootEtag</d:getetag>'
              '</d:prop></d:propstat></d:response>',
            );
          }
          for (final entry in files.entries) {
            if (includeRoot && request.headers.value('Depth') == '0') continue;
            request.response.write(
              '<d:response><d:href>$_root${entry.key}</d:href>'
              '<d:propstat><d:prop>'
              '<d:getlastmodified>'
              '${HttpDate.format(DateTime.now().toUtc())}'
              '</d:getlastmodified>'
              '<d:getetag>${etags[entry.key]}</d:getetag>'
              '<d:getcontentlength>${entry.value.length}</d:getcontentlength>'
              '</d:prop></d:propstat></d:response>',
            );
          }
          request.response.write('</d:multistatus>');
        case 'GET':
          final bytes = files[path];
          if (failGets.contains(path)) {
            request.response.statusCode = HttpStatus.internalServerError;
          } else if (bytes == null) {
            request.response.statusCode = HttpStatus.notFound;
          } else {
            request.response.headers.set(HttpHeaders.etagHeader, etags[path]!);
            request.response.add(bytes);
            onGet?.call(path);
          }
        case 'PUT':
          final bytes = await request.fold<List<int>>(
            [],
            (all, chunk) => all..addAll(chunk),
          );
          if (failUploadsAfter != null &&
              uploaded.length >= failUploadsAfter!) {
            request.response.statusCode = HttpStatus.internalServerError;
            break;
          }
          final match = request.headers.value(HttpHeaders.ifMatchHeader);
          if (match != null && match != etags[path]) {
            request.response.statusCode = HttpStatus.preconditionFailed;
            break;
          }
          files[path] = bytes;
          uploaded.add(path);
          etags[path] = '"etag-${DateTime.now().microsecondsSinceEpoch}"';
          request.response.statusCode = HttpStatus.created;
          request.response.headers.set('OC-Etag', etags[path]!);
        default:
          request.response.statusCode = HttpStatus.methodNotAllowed;
      }
      await request.response.close();
    });
  }
}

// In-memory DAV probe: no sockets or external account.
class ResolveHttpClient implements HttpClient {
  ResolveHttpClient({this.remoteBody});
  final String? remoteBody;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      ResolveRequest(url, method, remoteBody);
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class ResolveHeaders implements HttpHeaders {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class ResolveRequest implements HttpClientRequest {
  @override
  Future<void> addStream(Stream<List<int>> stream) => stream.drain<void>();
  ResolveRequest(this.url, this.method, this.remoteBody);
  final String? remoteBody;
  @override
  final String method;
  final Uri url;
  @override
  final headers = ResolveHeaders();
  @override
  Future<HttpClientResponse> close() async =>
      ResolveResponse(url, method, remoteBody);
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class ResolveResponse extends Stream<List<int>> implements HttpClientResponse {
  ResolveResponse(this.url, this.method, this.remoteBody);
  final String? remoteBody;
  final String method;
  final Uri url;
  @override
  final headers = ResolveHeaders();
  @override
  int get statusCode => method == 'MKCOL'
      ? 405
      : method == 'PUT'
      ? 201
      : method == 'GET'
      ? 200
      : 207;
  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;
  @override
  int get contentLength =>
      remoteBody == null ? 0 : utf8.encode(remoteBody!).length;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(
    utf8.encode(
      method == 'GET' && remoteBody != null
          ? remoteBody!
          : remoteBody != null
          ? '<d:multistatus xmlns:d="DAV:"><d:response><d:href>/remote.php/dav/files/alice/Vault/notes/restored.typ</d:href><d:propstat><d:prop><d:getlastmodified>Thu, 08 Oct 2026 12:00:00 GMT</d:getlastmodified><d:getcontentlength>${utf8.encode(remoteBody!).length}</d:getcontentlength></d:prop></d:propstat></d:response></d:multistatus>'
          : '<d:multistatus xmlns:d="DAV:"><d:response><d:href>${url.path}</d:href><d:propstat><d:prop><d:getlastmodified>Thu, 08 Oct 2026 12:00:00 GMT</d:getlastmodified></d:prop></d:propstat></d:response></d:multistatus>',
    ),
  ).listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
