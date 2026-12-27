import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_openlabtwin/src/olt_client.dart';
import 'package:anthorum_ui/secure_storage.dart';

void main() {
  test(
    'a sign-out that the password store does not take is an error',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel(
        'plugins.it_nomads.com/flutter_secure_storage',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: 'locked'),
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await expectLater(SecureOltSessionStore().delete(), throwsStateError);

      // A computer without a password store keeps it in a file: it goes there.
      final folder = Directory.systemTemp.createTempSync('olt');
      KeychainFallback.directory = folder.path;
      KeychainFallback.reset();
      addTearDown(() {
        KeychainFallback.directory = null;
        KeychainFallback.reset();
        folder.deleteSync(recursive: true);
      });
      final store = SecureOltSessionStore();
      await store.write('signed in');
      expect(await store.read(), 'signed in');
      await store.delete();
      expect(await store.read(), isNull);

      messenger.setMockMethodCallHandler(channel, (_) async => null);
      await SecureOltSessionStore().delete();
    },
  );

  test('OTP request disables account creation', () async {
    late String body;
    final client = OltClient(
      store: _Store(),
      request: (method, uri, headers, value) async {
        body = value!;
        return const OltResponse(200, '{}');
      },
    );
    await client.requestCode('a@example.com');
    expect(jsonDecode(body), {'email': 'a@example.com', 'create_user': false});
  });

  test('verify saves session', () async {
    final store = _Store();
    final client = OltClient(
      store: store,
      request: (_, _, _, _) async => const OltResponse(
        200,
        '{"access_token":"a","refresh_token":"r","expires_in":3600,"user":{"email":"a@example.com"}}',
      ),
    );
    await client.verify('a@example.com', '123456');
    expect(jsonDecode(store.value!), containsPair('refresh', 'r'));
    expect((await client.session)?.email, 'a@example.com');
  });

  test('get sends bearer token', () async {
    final client = _signedIn((_, _, headers, _) async {
      expect(headers['Authorization'], 'Bearer access');
      return const OltResponse(200, '[]');
    });
    expect(await client.get('places', 'select=*'), isEmpty);
  });

  test('a sign-in the device does not delete signs nobody in', () async {
    final store = _StuckStore()..value = _sessionJson;
    final client = OltClient(
      store: store,
      request: (_, _, _, _) async => const OltResponse(200, '[]'),
    );
    await client.signOut();
    expect(store.value, isEmpty);
    expect(
      await OltClient(
        store: store,
        request: (_, _, _, _) async => const OltResponse(200, '[]'),
      ).get('places', 'select=*').then((_) => 'signed in', onError: (_) => ''),
      isEmpty,
    );
  });

  test('two readers with an old token both get their answer', () async {
    var refreshed = 0;
    final client = _signedIn((_, uri, headers, _) async {
      if (uri.path.endsWith('/token')) {
        refreshed++;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        return const OltResponse(
          200,
          '{"access_token":"new","refresh_token":"new-r","expires_in":3600}',
        );
      }
      return headers['Authorization'] == 'Bearer new'
          ? const OltResponse(200, '[]')
          : const OltResponse(401, '{}');
    });
    await Future.wait([
      client.get('places', 'select=*'),
      client.get('loans', 'select=*'),
    ]);
    expect(refreshed, 1);
  });

  test('two readers whose sign-in ended are both asked to sign in', () async {
    final client = _signedIn((_, uri, headers, _) async {
      if (uri.path.endsWith('/token')) return const OltResponse(400, '{}');
      // The second answer comes when the first reader is done with it.
      if (uri.path.endsWith('/loans')) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      return const OltResponse(401, '{}');
    });
    await Future.wait([
      for (final table in ['places', 'loans'])
        expectLater(
          client.get(table, 'select=*'),
          throwsA(isA<OltSignInNeeded>()),
        ),
    ]);
  });

  test('signing out during a token refresh stays signed out', () async {
    final store = _Store()..value = _sessionJson;
    late final OltClient client;
    client = OltClient(
      store: store,
      request: (_, _, _, _) async {
        await client.signOut();
        return const OltResponse(
          200,
          '{"access_token":"new","refresh_token":"new-r","expires_in":3600}',
        );
      },
    );
    await expectLater(client.refresh(), throwsA(isA<OltSignInNeeded>()));
    expect(store.value, isNull);
    expect(await client.session, isNull);
  });

  test('a slow save of a new token does not outlive the sign-out', () async {
    final store = _SlowStore()..value = _sessionJson;
    final client = OltClient(
      store: store,
      request: (_, _, _, _) async => const OltResponse(
        200,
        '{"access_token":"new","refresh_token":"new-r","expires_in":3600}',
      ),
    );
    final refreshed = client.refresh();
    await store.writing.future;
    final out = client.signOut();
    store.go.complete();
    await Future.wait([refreshed, out]);
    expect(store.value, isNull);
  });

  test('signing out ends the session on the server too', () async {
    final sent = <String>[];
    final store = _Store()..value = _sessionJson;
    final client = OltClient(
      store: store,
      request: (method, uri, headers, _) async {
        sent.add(
          '$method ${uri.path}?${uri.query} ${headers['Authorization']}',
        );
        return const OltResponse(204, '');
      },
    );
    await client.signOut();
    await pumpEventQueue();
    expect(store.value, isNull);
    expect(sent, ['POST /auth/v1/logout?scope=local Bearer access']);
  });

  test('without a network signing out still works', () async {
    final store = _Store()..value = _sessionJson;
    final client = OltClient(
      store: store,
      request: (_, _, _, _) async => throw const SocketException('off'),
    );
    await client.signOut();
    await pumpEventQueue();
    expect(store.value, isNull);
    expect(await client.session, isNull);
  });

  test('401 refreshes once then retries', () async {
    var gets = 0;
    final store = _Store()..value = _sessionJson;
    final client = OltClient(
      store: store,
      request: (method, uri, headers, body) async {
        if (uri.path.endsWith('/token')) {
          return const OltResponse(
            200,
            '{"access_token":"new","refresh_token":"new-r","expires_in":3600,"user":{"email":"a@example.com"}}',
          );
        }
        gets++;
        return gets == 1
            ? const OltResponse(401, '{"message":"expired"}')
            : const OltResponse(200, '[]');
      },
    );
    await client.get('places', 'select=*');
    expect(gets, 2);
    expect((await client.session)?.access, 'new');
  });

  test('expired refresh token requires sign-in and clears session', () async {
    final store = _Store()..value = _sessionJson;
    final client = OltClient(
      store: store,
      request: (_, uri, _, _) async => uri.path.endsWith('/token')
          ? const OltResponse(400, '{"error":"invalid_grant"}')
          : const OltResponse(401, '{}'),
    );
    await expectLater(
      client.get('places', 'select=*'),
      throwsA(isA<OltSignInNeeded>()),
    );
    expect(await client.session, isNull);
  });

  test('surfaces server error message', () async {
    final client = OltClient(
      store: _Store(),
      request: (_, _, _, _) async =>
          const OltResponse(400, '{"msg":"Invalid code"}'),
    );
    await expectLater(
      client.requestCode('a@example.com'),
      throwsA(
        isA<Exception>().having(
          (e) => e.toString(),
          'message',
          contains('Invalid code'),
        ),
      ),
    );
  });

  test('a page of a sign-in portal is not shown as an error', () async {
    final client = OltClient(
      store: _Store(),
      request: (_, _, _, _) async =>
          const OltResponse(502, '<html><b>Bad gateway</b></html>'),
    );
    try {
      await client.requestCode('ana@example.org');
      fail('no error');
    } on OltServerError catch (error) {
      expect(oltErrorText(error), isNot(contains('<')));
      expect(oltErrorText(error), contains('Try again later'));
    }
  });
}

const _sessionJson =
    '{"email":"a@example.com","access":"access","refresh":"refresh","expiresAt":"2030-01-01T00:00:00.000"}';

OltClient _signedIn(OltRequest request) =>
    OltClient(store: _Store()..value = _sessionJson, request: request);

class _StuckStore extends _Store {
  @override
  Future<void> delete() async {}
}

class _SlowStore extends _Store {
  final writing = Completer<void>(), go = Completer<void>();

  @override
  Future<void> write(String value) async {
    writing.complete();
    await go.future;
    await super.write(value);
  }
}

class _Store implements OltSessionStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String value) async => this.value = value;
  @override
  Future<void> delete() async => value = null;
}
