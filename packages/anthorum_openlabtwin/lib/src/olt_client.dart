import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:anthorum_ui/error_text.dart' show errorCause;
import 'package:anthorum_ui/http_limits.dart';
import 'package:anthorum_ui/secure_storage.dart';

const _url = 'https://ukelqvkanfimiafnomex.supabase.co';
const _anonKey =
    'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InVrZWxxdmthbmZpbWlhZm5vbWV4Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTI1ODU4NzEsImV4cCI6MjEwODE2MTg3MX0.uTR4Eu4tIujRoTKgfSCzHllOKa0pQSyxSNnz92DbUZs';

class OltSession {
  const OltSession({
    required this.email,
    required this.access,
    required this.refresh,
    required this.expiresAt,
  });

  final String email;
  final String access;
  final String refresh;
  final DateTime expiresAt;

  Map<String, dynamic> toJson() => {
    'email': email,
    'access': access,
    'refresh': refresh,
    'expiresAt': expiresAt.toIso8601String(),
  };

  factory OltSession.fromJson(Map<String, dynamic> json) => OltSession(
    email: json['email'] as String,
    access: json['access'] as String,
    refresh: json['refresh'] as String,
    expiresAt: DateTime.parse(json['expiresAt'] as String),
  );
}

typedef OltRequest =
    Future<OltResponse> Function(
      String method,
      Uri uri,
      Map<String, String> headers,
      String? body,
    );

class OltResponse {
  const OltResponse(this.statusCode, this.body);
  final int statusCode;
  final String body;
}

class OltSignInNeeded implements Exception {
  @override
  String toString() => 'OpenLabTwin sign-in needed';
}

/// The server refused or did not make sense; [message] is what it said.
class OltServerError implements Exception {
  const OltServerError([this.message]);
  final String? message;

  @override
  String toString() =>
      message ?? 'OpenLabTwin did not answer as expected. Try again later.';
}

/// Why OpenLabTwin failed, in plain words.
String oltErrorText(Object error) => switch (error) {
  OltSignInNeeded() => 'Sign in to OpenLabTwin again.',
  OltServerError() => '$error',
  _ => errorCause(error) ?? 'Try again.',
};

/// The one client of the app, so that signing out ends the session for every
/// screen that uses it.
final oltClient = OltClient();

class OltClient {
  OltClient({OltRequest? request, OltSessionStore? store})
    : _request = request ?? _httpRequest,
      _store = store ?? SecureOltSessionStore();

  final OltRequest _request;
  final OltSessionStore _store;
  OltSession? _session;

  Future<OltSession?> get session async => _session ??= await _readSession();

  Future<void> requestCode(String email) async {
    await _send('POST', Uri.parse('$_url/auth/v1/otp'), {
      'email': email,
      'create_user': false,
    });
  }

  Future<void> verify(String email, String code) async {
    final result = await _send('POST', Uri.parse('$_url/auth/v1/verify'), {
      'type': 'email',
      'email': email,
      'token': code,
    });
    final user = result['user'] as Map<String, dynamic>;
    await _saveSession(_sessionFrom(result, user['email'] as String));
  }

  Future<void>? _refreshing;

  /// Two readers who find the keys too old ask for new ones once.
  Future<void> refresh() => _refreshing ??= _refresh().whenComplete(() {
    _refreshing = null;
  });

  Future<void> _refresh() async {
    final current = await session;
    if (current == null) throw StateError('Not signed in');
    final before = signOuts.value;
    final response = await _request(
      'POST',
      Uri.parse('$_url/auth/v1/token?grant_type=refresh_token'),
      {'apikey': _anonKey, 'Content-Type': 'application/json'},
      jsonEncode({'refresh_token': current.refresh}),
    );
    // Signed out while the server answered: the new token must not sign back in.
    if (!identical(_session, current)) throw OltSignInNeeded();
    if (response.statusCode == 400 ||
        response.statusCode == 401 ||
        response.statusCode == 403) {
      // The server ended the session: nothing is left there to end.
      await _forget();
      throw OltSignInNeeded();
    }
    final result = (await _decode(response) as Map).cast<String, dynamic>();
    final user = result['user'] as Map<String, dynamic>?;
    // Signed out meanwhile: the new keys must not sign in again.
    if (signOuts.value != before) throw OltSignInNeeded();
    try {
      await _saveSession(
        _sessionFrom(result, user?['email'] as String? ?? current.email),
      );
    } on SecretNotKept catch (error) {
      // The new keys work until the app closes; then a sign-in is needed.
      debugPrint('OpenLabTwin: $error');
    }
  }

  Future<dynamic> get(String table, String query) async {
    var current = await session;
    if (current == null) throw StateError('Not signed in');
    var response = await _get(current, table, query);
    if (response.statusCode == 401) {
      // Another reader may have the new keys already.
      if (_session?.access == current.access) await refresh();
      current = await session;
      if (current == null) throw OltSignInNeeded();
      response = await _get(current, table, query);
    }
    return _decode(response);
  }

  Future<OltResponse> _get(OltSession session, String table, String query) =>
      _request('GET', Uri.parse('$_url/rest/v1/$table?$query'), {
        'apikey': _anonKey,
        'Authorization': 'Bearer ${session.access}',
      }, null);

  Future<Map<String, dynamic>> _send(
    String method,
    Uri uri,
    Map<String, dynamic> body,
  ) async =>
      (await _decode(
                await _request(method, uri, {
                  'apikey': _anonKey,
                  'Content-Type': 'application/json',
                }, jsonEncode(body)),
              )
              as Map?)
          ?.cast<String, dynamic>() ??
      {};

  /// Rows come back as a JSON array, auth replies as an object.
  Future<dynamic> _decode(OltResponse response) async {
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw OltSignInNeeded();
    }
    Object? decoded;
    try {
      decoded = response.body.isEmpty ? null : jsonDecode(response.body);
    } on FormatException {
      // A page of a proxy or a sign-in portal, not the server's answer.
      throw const OltServerError();
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final error = decoded is Map ? decoded : const {};
      final said =
          error['msg'] ??
          error['error_description'] ??
          error['message'] ??
          error['error'];
      throw OltServerError(said is String ? said : null);
    }
    return decoded;
  }

  OltSession _sessionFrom(Map<String, dynamic> result, String email) =>
      OltSession(
        email: email,
        access: result['access_token'] as String,
        refresh: result['refresh_token'] as String,
        expiresAt: DateTime.now().add(
          Duration(seconds: result['expires_in'] as int),
        ),
      );

  Future<OltSession?> _readSession() async {
    final value = await _store.read();
    if (value == null || value.isEmpty) return null;
    try {
      return OltSession.fromJson(jsonDecode(value) as Map<String, dynamic>);
    } catch (_) {
      await _store.delete();
      return null;
    }
  }

  Future<void> _storeTurn = Future.value();

  /// One at a time: a slow write must not end after the sign-out's delete.
  Future<void> _inStore(Future<void> Function() change) {
    final done = _storeTurn.then((_) => change());
    _storeTurn = done.onError((_, _) {});
    return done;
  }

  Future<void> _saveSession(OltSession value) {
    _session = value;
    return _inStore(() async {
      if (!identical(_session, value)) return;
      await _store.write(jsonEncode(value.toJson()));
    });
  }

  Future<void> _forget() {
    _session = null;
    return _inStore(() async {
      await _store.delete();
      if ((await _store.read() ?? '').isEmpty) return;
      // The device did not let it go; an empty one signs nobody in.
      await _store.write('');
      if ((await _store.read() ?? '').isNotEmpty) {
        throw StateError('The saved sign-in could not be removed');
      }
    });
  }

  /// Counts the sign-outs the person asked for, for whoever holds rows in
  /// memory; use `signOutOfOlt` (olt_cache.dart), which drops the kept rows
  /// too.
  final signOuts = ValueNotifier<int>(0);

  /// Forgets the session here, then ends it on the server, so that a copy of
  /// its keys opens nothing. Without a network the server part is skipped.
  Future<void> signOut() async {
    final ended = await session;
    await _forget();
    signOuts.value++;
    if (ended != null) unawaited(_endOnServer(ended));
  }

  Future<void> _endOnServer(OltSession ended) async {
    try {
      var access = ended.access;
      if (!ended.expiresAt.isAfter(DateTime.now())) {
        // The server takes a sign-out only with a key that still works.
        final result = await _send(
          'POST',
          Uri.parse('$_url/auth/v1/token?grant_type=refresh_token'),
          {'refresh_token': ended.refresh},
        );
        access = result['access_token'] as String;
      }
      // This session only: the person's other devices stay signed in.
      await _request('POST', Uri.parse('$_url/auth/v1/logout?scope=local'), {
        'apikey': _anonKey,
        'Authorization': 'Bearer $access',
      }, null);
    } catch (error) {
      debugPrint('OpenLabTwin: the server was not told of the sign-out');
    }
  }
}

abstract interface class OltSessionStore {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> delete();
}

class SecureOltSessionStore implements OltSessionStore {
  SecureOltSessionStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const SafeSecureStorage();
  final FlutterSecureStorage _storage;
  static const _key = 'olt-session';

  /// Kept where a sign-in may still be: it signs nobody in. Not empty, as an
  /// empty value is not kept beside the password store.
  static const _signedOut = '{}';

  @override
  Future<String?> read() async {
    final value = await _storage.read(key: _key);
    return value == _signedOut ? null : value;
  }

  @override
  Future<void> write(String value) => _storage.write(key: _key, value: value);
  @override
  Future<void> delete() async {
    await _storage.delete(key: _key);
    final storage = _storage;
    if (storage is! SafeSecureStorage) return;
    Future<bool> silent() async => (await storage.readOrSay(key: _key)).failed;
    if (!await silent()) return;
    // The password store does not answer and may still hold it.
    try {
      await write(_signedOut);
    } on SecretNotKept {
      throw StateError('The saved sign-in could not be removed');
    }
  }
}

Future<OltResponse> _httpRequest(
  String method,
  Uri uri,
  Map<String, String> headers,
  String? body,
) async {
  final client = limitedClient();
  try {
    final response = await sendWithin(
      client,
      method,
      uri,
      headers: headers,
      body: body,
    );
    return OltResponse(response.statusCode, await textOf(response, uri));
  } finally {
    client.close(force: true);
  }
}
