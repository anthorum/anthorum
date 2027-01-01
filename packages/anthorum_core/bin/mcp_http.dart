// Feature: mcp

// `anthorum mcp <vault> --http`: the MCP server over the web, for chats that
// can't start a program on this computer. It listens on this computer only;
// what brings requests here from outside (a tunnel) is not part of it. Each
// call needs the door key or a token that a sign-in with the key gave.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:crypto/crypto.dart';

import 'mcp.dart';
import 'mcp_online.dart';

/// The port of `--http` without `--port`.
const mcpHttpPort = 8765;

const _maxBody = 1024 * 1024;
const _maxClients = 50;
const _codeLife = Duration(seconds: 60);
const _accessLife = Duration(hours: 24);
const _refreshLife = Duration(days: 30);

String _newSecret() {
  final random = Random.secure();
  return base64Url
      .encode(List.generate(32, (_) => random.nextInt(256)))
      .replaceAll('=', '');
}

String _hash(String secret) => sha256.convert(utf8.encode(secret)).toString();

/// Compares two hashes in the same time, wherever they differ.
bool _same(String a, String b) {
  var different = a.length ^ b.length;
  for (var i = 0; i < a.length && i < b.length; i++) {
    different |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return different == 0;
}

/// [text] as the address of the door from outside, or a [FormatException].
String checkPublicUrl(String text) {
  final url = Uri.tryParse(text);
  if (url == null ||
      url.scheme != 'https' ||
      url.host.isEmpty ||
      url.userInfo.isNotEmpty ||
      url.hasQuery ||
      url.hasFragment ||
      !const {'', '/'}.contains(url.path)) {
    throw const FormatException(
      'the public address has to look like https://name.example.org',
    );
  }
  return url.origin;
}

typedef _Token = ({String kind, String client, int until});

class _State {
  _State(this.clients, this.tokens);

  /// The redirect addresses of each client, oldest client first.
  final Map<String, List<String>> clients;

  /// By the hash of the token.
  final Map<String, _Token> tokens;
}

/// The key of the door to one vault, its clients and tokens, in this
/// computer's own folder. Secrets are there as hashes only.
class DoorKeys {
  DoorKeys(Directory folder, Directory vault)
    : this._(
        '${folder.path}${Platform.pathSeparator}'
        '${_hash(vault.resolveSymbolicLinksSync()).substring(0, 24)}',
      );

  DoorKeys._(String path)
    : _keyFile = File('$path.key'),
      _stateFile = File('$path.json');

  /// Only [newKey] writes it, so a running server can't bring an old key back.
  final File _keyFile;
  final File _stateFile;
  Future<void> _turn = Future.value();

  /// The hash of the key, or null when none was made.
  String? get keyHash {
    try {
      final hash = _keyFile.readAsStringSync().trim();
      return hash.length == 64 ? hash : null;
    } on FileSystemException {
      return null;
    }
  }

  /// Makes a key and returns it: nobody can read it again. Tokens belong to
  /// the key they were given for, so all of them end.
  Future<String> newKey() async {
    final key = _newSecret();
    await _keyFile.parent.create(recursive: true);
    await writeFileAtomic(_keyFile, utf8.encode(_hash(key)), ownerOnly: true);
    await _change((state) {});
    return key;
  }

  _State _read() {
    try {
      final json = jsonDecode(_stateFile.readAsStringSync()) as Map;
      return _State(
        {
          for (final MapEntry(:key, :value) in (json['clients'] as Map).entries)
            key as String: (value as List).cast<String>().toList(),
        },
        {
          if (json['key'] == keyHash)
            for (final MapEntry(:key, :value)
                in (json['tokens'] as Map).entries)
              key as String: (
                kind: value['kind'] as String,
                client: value['client'] as String,
                until: value['until'] as int,
              ),
        },
      );
    } on FileSystemException {
      return _State({}, {});
    } on FormatException {
      return _State({}, {}); // Damaged: everybody signs in again.
    } on TypeError {
      return _State({}, {});
    }
  }

  /// Changes the clients and tokens; one change waits for the other.
  Future<T> _change<T>(T Function(_State state) change) {
    final done = _turn.then((_) async {
      final key = keyHash;
      final state = _read();
      final result = change(state);
      await writeFileAtomic(
        _stateFile,
        utf8.encode(
          jsonEncode({
            'key': key,
            'clients': state.clients,
            'tokens': {
              for (final MapEntry(key: hash, value: token)
                  in state.tokens.entries)
                hash: {
                  'kind': token.kind,
                  'client': token.client,
                  'until': token.until,
                },
            },
          }),
        ),
        ownerOnly: true,
      );
      return result;
    });
    _turn = done.then((_) {}, onError: (_) {});
    return done;
  }
}

typedef _Code = ({
  String client,
  String redirect,
  String challenge,
  String key,
  DateTime until,
});

/// An answer that ends the request.
class _Stop implements Exception {
  const _Stop(this.status, this.error);

  final int status;
  final String error;
}

/// The running server. [now] is for tests.
class McpHttp {
  McpHttp._(this._server, this._requests, this._keys, this.publicUrl, this._now)
    : _done = Completer<void>() {
    _server.serverHeader = null;
    _server.listen(
      (request) => unawaited(_handle(request)),
      onDone: _done.complete,
    );
  }

  /// Opens the door to the vault at [root] on this computer's own address.
  static Future<McpHttp> start(
    Directory root, {
    required DoorKeys keys,
    required String publicUrl,
    int port = mcpHttpPort,
    DateTime Function() now = DateTime.now,
  }) async {
    await checkMcpVault(root);
    if (keys.keyHash == null) {
      throw StateError(
        'there is no door key yet; make one with: anthorum mcp <vault> '
        '--new-key',
      );
    }
    final url = checkPublicUrl(publicUrl);
    final door = OnlineDoor(
      root,
      tools: {for (final tool in mcpTools) tool['name'] as String},
    );
    return McpHttp._(
      await HttpServer.bind(InternetAddress.loopbackIPv4, port),
      McpRequests(root, online: door),
      keys,
      url,
      now,
    );
  }

  final HttpServer _server;
  final McpRequests _requests;
  final DoorKeys _keys;
  final String publicUrl;
  final DateTime Function() _now;
  final Completer<void> _done;

  InternetAddress get address => _server.address;
  int get port => _server.port;

  /// Ends when the server is closed.
  Future<void> get done => _done.future;

  Future<void> close() => _server.close(force: true);

  final _codes = <String, _Code>{};
  final _wrong = <DateTime>[];
  DateTime? _shutUntil;

  void _checkOpen() {
    final until = _shutUntil;
    if (until != null && _now().isBefore(until)) {
      throw const _Stop(HttpStatus.tooManyRequests, 'too_many_tries');
    }
  }

  /// Counts one wrong key or token, of whoever: the address of a caller is
  /// that of the tunnel.
  void _countWrong() {
    final now = _now();
    _wrong
      ..removeWhere((t) => now.difference(t) >= const Duration(minutes: 1))
      ..add(now);
    if (_wrong.length > 10) {
      _wrong.clear();
      _shutUntil = now.add(const Duration(minutes: 1));
      _checkOpen();
    }
  }

  bool _isKey(String secret) {
    final key = _keys.keyHash;
    return key != null && _same(_hash(secret), key);
  }

  /// Who calls, from the secret in the header; null when it is not right.
  String? _caller(HttpRequest request) {
    final header = request.headers[HttpHeaders.authorizationHeader];
    final secret = header?.length == 1
        ? RegExp(
            r'^Bearer +([\w\-.~+/]+=*) *$',
            caseSensitive: false,
          ).firstMatch(header!.single)?.group(1)
        : null;
    if (secret == null) return null;
    if (_isKey(secret)) return 'door key';
    final hash = _hash(secret), now = _now().millisecondsSinceEpoch;
    final state = _keys._read();
    String? client;
    for (final MapEntry(:key, value: token) in state.tokens.entries) {
      if (_same(hash, key) && token.kind == 'access' && token.until > now) {
        client = token.client;
      }
    }
    if (client == null) {
      // Only wrong tries are shut out: the right key always gets in, so
      // nobody who knows the address can lock the owner out.
      _checkOpen();
      _countWrong();
      return null;
    }
    final redirect = state.clients[client]?.firstOrNull;
    return redirect == null ? 'unknown' : Uri.parse(redirect).host;
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    try {
      response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      await _route(request);
    } on _Stop catch (stop) {
      if (stop.status == HttpStatus.tooManyRequests) {
        response.headers.set(HttpHeaders.retryAfterHeader, '60');
      }
      _json(response, {'error': stop.error}, stop.status);
    } catch (error) {
      // Not the error itself: it can hold what the caller sent.
      stderr.writeln(
        'anthorum mcp: ${request.method} ${request.uri.path}: '
        '${error.runtimeType}',
      );
      try {
        _json(response, {
          'error': 'server_error',
        }, HttpStatus.internalServerError);
      } on StateError {
        // The answer had begun.
      }
    }
    try {
      await response.close();
    } on Exception {
      // The caller is gone.
    }
  }

  void _json(HttpResponse response, Object? json, [int status = 200]) {
    response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(json));
  }

  Future<void> _route(HttpRequest request) async {
    final routes = switch (request.uri.path) {
      '/mcp' => {'POST': _mcp},
      '/.well-known/oauth-protected-resource' => {'GET': _resource},
      '/.well-known/oauth-authorization-server' => {'GET': _authority},
      '/register' => {'POST': _register},
      '/authorize' => {'GET': _askKey, 'POST': _giveCode},
      '/token' => {'POST': _token},
      _ => throw const _Stop(HttpStatus.notFound, 'not_found'),
    };
    final run = routes[request.method];
    if (run == null) {
      request.response.headers.set(
        HttpHeaders.allowHeader,
        routes.keys.join(', '),
      );
      throw const _Stop(HttpStatus.methodNotAllowed, 'method_not_allowed');
    }
    await run(request);
  }

  Future<String> _body(HttpRequest request) async {
    const tooLarge = _Stop(HttpStatus.requestEntityTooLarge, 'too_large');
    if (request.contentLength > 8 * _maxBody) throw tooLarge;
    final bytes = BytesBuilder(copy: false);
    var length = 0;
    await for (final part in request.timeout(const Duration(seconds: 30))) {
      // A little too much is read to its end, so the caller gets the answer.
      if ((length += part.length) > 8 * _maxBody) throw tooLarge;
      if (length <= _maxBody) bytes.add(part);
    }
    if (length > _maxBody) throw tooLarge;
    try {
      return utf8.decode(bytes.takeBytes());
    } on FormatException {
      throw const _Stop(HttpStatus.badRequest, 'invalid_request');
    }
  }

  Future<void> _mcp(HttpRequest request) async {
    final caller = _caller(request);
    final response = request.response;
    if (caller == null) {
      response.headers.set(
        HttpHeaders.wwwAuthenticateHeader,
        'Bearer resource_metadata='
        '"$publicUrl/.well-known/oauth-protected-resource"',
      );
      throw const _Stop(HttpStatus.unauthorized, 'invalid_token');
    }
    final Object? message;
    try {
      message = jsonDecode(await _body(request));
    } on FormatException {
      return _json(
        response,
        mcpError(null, -32700, 'Parse error'),
        HttpStatus.badRequest,
      );
    }
    final answer = await _requests.answer(message, client: caller);
    if (answer == null) {
      response.statusCode = HttpStatus.accepted;
      return;
    }
    final error = answer['error'];
    _json(
      response,
      answer,
      // No request (also a batch), or a version that is not served.
      error is Map && const {-32600, -32022}.contains(error['code'])
          ? HttpStatus.badRequest
          : HttpStatus.ok,
    );
  }

  Future<void> _resource(HttpRequest request) async => _json(request.response, {
    'resource': '$publicUrl/mcp',
    'authorization_servers': [publicUrl],
    'bearer_methods_supported': ['header'],
    'resource_name': 'Anthorum',
  });

  Future<void> _authority(HttpRequest request) async =>
      _json(request.response, {
        'issuer': publicUrl,
        'authorization_endpoint': '$publicUrl/authorize',
        'token_endpoint': '$publicUrl/token',
        'registration_endpoint': '$publicUrl/register',
        'response_types_supported': ['code'],
        'grant_types_supported': ['authorization_code', 'refresh_token'],
        'code_challenge_methods_supported': ['S256'],
        'token_endpoint_auth_methods_supported': ['none'],
      });

  static bool _goodRedirect(Object? text) {
    if (text is! String || text.length > 2000) return false;
    final url = Uri.tryParse(text);
    return url != null &&
        url.scheme == 'https' &&
        url.host.isNotEmpty &&
        url.userInfo.isEmpty &&
        !url.hasFragment &&
        !text.contains(RegExp(r'[\s\x00-\x1f\x7f]'));
  }

  Future<void> _register(HttpRequest request) async {
    Object? json;
    try {
      json = jsonDecode(await _body(request));
    } on FormatException {
      json = null;
    }
    if (json is! Map) {
      throw const _Stop(HttpStatus.badRequest, 'invalid_client_metadata');
    }
    final redirects = json['redirect_uris'];
    if (redirects is! List ||
        redirects.isEmpty ||
        redirects.length > 10 ||
        !redirects.every(_goodRedirect)) {
      throw const _Stop(HttpStatus.badRequest, 'invalid_redirect_uri');
    }
    final id = _newSecret(), now = _now();
    await _keys._change((state) {
      _forgetOld(state, now);
      // Anybody can register, so a client nobody signed in with makes room.
      final signedIn = {for (final t in state.tokens.values) t.client};
      while (state.clients.length >= _maxClients) {
        final idle = state.clients.keys
            .where((c) => !signedIn.contains(c))
            .firstOrNull;
        if (idle == null) {
          throw const _Stop(HttpStatus.serviceUnavailable, 'too_many_clients');
        }
        state.clients.remove(idle);
      }
      state.clients[id] = redirects.cast<String>();
    });
    _json(request.response, {
      'client_id': id,
      'client_id_issued_at': now.millisecondsSinceEpoch ~/ 1000,
      'redirect_uris': redirects,
      'token_endpoint_auth_method': 'none',
      'grant_types': ['authorization_code', 'refresh_token'],
      'response_types': ['code'],
    }, HttpStatus.created);
  }

  void _forgetOld(_State state, DateTime now) => state.tokens.removeWhere(
    (_, token) => token.until <= now.millisecondsSinceEpoch,
  );

  /// The sign-in that [asked] describes, checked against the registration.
  /// Nothing is sent to an address that is not registered.
  ({String client, String redirect, String challenge, String? state}) _signIn(
    Map<String, String> asked,
  ) {
    final client = asked['client_id'], redirect = asked['redirect_uri'];
    if (!(_keys._read().clients[client]?.contains(redirect) ?? false)) {
      throw const _Stop(HttpStatus.badRequest, 'invalid_client');
    }
    final challenge = asked['code_challenge'];
    if (asked['response_type'] != 'code' ||
        asked['code_challenge_method'] != 'S256' ||
        challenge == null ||
        !RegExp(r'^[\w-]{43}$').hasMatch(challenge)) {
      throw const _Stop(HttpStatus.badRequest, 'invalid_request');
    }
    return (
      client: client!,
      redirect: redirect!,
      challenge: challenge,
      state: asked['state'],
    );
  }

  Map<String, String> _fields(String query) {
    try {
      return Uri.splitQueryString(query);
    } on ArgumentError {
      throw const _Stop(HttpStatus.badRequest, 'invalid_request'); // bad %
    } on FormatException {
      throw const _Stop(HttpStatus.badRequest, 'invalid_request'); // bad UTF-8
    }
  }

  Future<void> _askKey(HttpRequest request) async {
    final asked = _fields(request.uri.query);
    _signIn(asked);
    _page(request.response, asked);
  }

  void _page(HttpResponse response, Map<String, String> asked, {String? said}) {
    final host = Uri.parse(asked['redirect_uri']!).host;
    String safe(String text) => const HtmlEscape().convert(text);
    response
      ..statusCode = said == null ? HttpStatus.ok : HttpStatus.unauthorized
      ..headers.contentType = ContentType.html
      ..headers.set('X-Frame-Options', 'DENY')
      ..headers.set('Referrer-Policy', 'no-referrer')
      ..headers.set(
        'Content-Security-Policy',
        "default-src 'none'; frame-ancestors 'none'; base-uri 'none'",
      )
      ..write('''
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width">
<title>Anthorum: sign in</title>
</head>
<body>
<h1>Let ${safe(host)} read your Anthorum notes?</h1>
<p>It can read every note that is not closed, and suggest changes. Go on only
if you started this yourself at ${safe(host)}.</p>
${said == null ? '' : '<p><strong>${safe(said)}</strong></p>\n'}<form method="post" action="/authorize">
${[
        for (final name in const ['response_type', 'client_id', 'redirect_uri', 'code_challenge', 'code_challenge_method', 'state'])
          if (asked[name] case final value?) '<input type="hidden" name="$name" value="${safe(value)}">',
      ].join('\n')}
<label>Door key <input type="password" name="key" autocomplete="off" required autofocus></label>
<button>Allow</button>
</form>
</body>
</html>
''');
  }

  Future<void> _giveCode(HttpRequest request) async {
    final asked = _fields(await _body(request));
    final signIn = _signIn(asked);
    if (!_isKey((asked['key'] ?? '').trim())) {
      _checkOpen();
      _countWrong();
      return _page(request.response, asked, said: 'This is not the door key.');
    }
    final code = _newSecret(), now = _now();
    _codes
      ..removeWhere((_, code) => !now.isBefore(code.until))
      ..[_hash(code)] = (
        client: signIn.client,
        redirect: signIn.redirect,
        challenge: signIn.challenge,
        key: _keys.keyHash!,
        until: now.add(_codeLife),
      );
    final back = Uri.parse(signIn.redirect);
    request.response
      ..statusCode = HttpStatus.found
      ..headers.set(
        HttpHeaders.locationHeader,
        back
            .replace(
              queryParameters: {
                ...back.queryParametersAll,
                'code': code,
                'state': ?signIn.state,
              },
            )
            .toString(),
      );
  }

  Future<void> _token(HttpRequest request) async {
    const wrong = _Stop(HttpStatus.badRequest, 'invalid_grant');
    final asked = _fields(await _body(request));
    final now = _now();
    final client = asked['client_id'];
    switch (asked['grant_type']) {
      case 'authorization_code':
        // Gone at the first try, right or not.
        final code = _codes.remove(_hash(asked['code'] ?? ''));
        final verifier = asked['code_verifier'] ?? '';
        if (code == null ||
            !now.isBefore(code.until) ||
            code.key != _keys.keyHash ||
            code.client != client ||
            code.redirect != asked['redirect_uri'] ||
            !RegExp(r'^[\w\-.~]{43,128}$').hasMatch(verifier) ||
            !_same(
              base64Url
                  .encode(sha256.convert(ascii.encode(verifier)).bytes)
                  .replaceAll('=', ''),
              code.challenge,
            )) {
          throw wrong;
        }
      case 'refresh_token':
        break;
      default:
        throw const _Stop(HttpStatus.badRequest, 'unsupported_grant_type');
    }
    final access = _newSecret(), refresh = _newSecret();
    await _keys._change((state) {
      _forgetOld(state, now);
      if (!state.clients.containsKey(client)) throw wrong;
      if (asked['grant_type'] == 'refresh_token') {
        final old = _hash(asked['refresh_token'] ?? '');
        final token = state.tokens[old];
        if (token == null ||
            token.kind != 'refresh' ||
            token.client != client) {
          throw wrong;
        }
        state.tokens.remove(old);
      }
      int until(Duration life) => now.add(life).millisecondsSinceEpoch;
      state.tokens[_hash(access)] = (
        kind: 'access',
        client: client!,
        until: until(_accessLife),
      );
      state.tokens[_hash(refresh)] = (
        kind: 'refresh',
        client: client,
        until: until(_refreshLife),
      );
    });
    _json(request.response, {
      'access_token': access,
      'token_type': 'Bearer',
      'expires_in': _accessLife.inSeconds,
      'refresh_token': refresh,
    });
  }
}
