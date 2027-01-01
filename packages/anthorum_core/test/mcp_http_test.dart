// ID.1: the way in to the online door: the key, the sign-in, the limits. The
// vault and the clients are made up.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import '../bin/mcp.dart' show mcpTools;
import '../bin/mcp_http.dart';

typedef _Answer = ({int status, HttpHeaders headers, String body});

void main() {
  const publicUrl = 'https://door.example.org';
  const redirect = 'https://chat.example.org/back?from=door';
  final verifier = 'v' * 50;
  final challenge = base64Url
      .encode(sha256.convert(ascii.encode(verifier)).bytes)
      .replaceAll('=', '');

  late Directory temp, vault, folder;
  late DoorKeys keys;
  late McpHttp server;
  late String key;
  late DateTime now;
  late HttpClient http;

  Future<_Answer> send(
    String method,
    String path, {
    Object? body,
    String? bearer,
  }) async {
    final request = await http.open(method, '127.0.0.1', server.port, path);
    request.followRedirects = false;
    if (bearer != null) {
      request.headers.set('Authorization', 'Bearer $bearer');
    }
    if (body != null) {
      final bytes = utf8.encode(body is String ? body : jsonEncode(body));
      request.contentLength = bytes.length;
      request.add(bytes);
    }
    final response = await request.close();
    final text = await utf8.decodeStream(response);
    expect(response.headers.value('cache-control'), 'no-store');
    expect(response.headers.value('access-control-allow-origin'), isNull);
    return (status: response.statusCode, headers: response.headers, body: text);
  }

  Future<_Answer> form(String path, Map<String, String> fields) =>
      send('POST', path, body: Uri(queryParameters: fields).query);

  const list = {'jsonrpc': '2.0', 'id': 1, 'method': 'tools/list'};

  Future<int> tryBearer(String? secret) async =>
      (await send('POST', '/mcp', body: list, bearer: secret)).status;

  Future<String> register([List<Object?> redirects = const [redirect]]) async {
    final answer = await send(
      'POST',
      '/register',
      body: {'redirect_uris': redirects},
    );
    expect(answer.status, 201, reason: answer.body);
    return (jsonDecode(answer.body) as Map)['client_id'] as String;
  }

  Map<String, String> asked(String client) => {
    'response_type': 'code',
    'client_id': client,
    'redirect_uri': redirect,
    'code_challenge': challenge,
    'code_challenge_method': 'S256',
    'state': 'a&b="c"',
  };

  Future<String> code(String client) async {
    final answer = await form('/authorize', {...asked(client), 'key': key});
    expect(answer.status, 302, reason: answer.body);
    final back = Uri.parse(answer.headers.value('location')!);
    expect(back.host, 'chat.example.org');
    expect(back.queryParameters['from'], 'door');
    expect(back.queryParameters['state'], 'a&b="c"');
    return back.queryParameters['code']!;
  }

  Map<String, String> exchange(String client, String code) => {
    'grant_type': 'authorization_code',
    'client_id': client,
    'code': code,
    'redirect_uri': redirect,
    'code_verifier': verifier,
  };

  Future<Map<String, Object?>> signIn(String client) async {
    final answer = await form('/token', exchange(client, await code(client)));
    expect(answer.status, 200, reason: answer.body);
    return jsonDecode(answer.body) as Map<String, Object?>;
  }

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('anthorum_door_');
    addTearDown(() => temp.delete(recursive: true));
    vault = Directory('${temp.path}/box');
    folder = Directory('${temp.path}/machine');
    final note = File('${vault.path}/notes/garden.typ');
    await note.create(recursive: true);
    await note.writeAsString(
      '#import "/_system/tylog.typ" as tylog\n'
      '#show: tylog.note.with(id: "garden", title: "Garden")\nTulips.\n',
    );
    final settings = File('${vault.path}/.anthorum/settings.json');
    await settings.create(recursive: true);
    await settings.writeAsString('{"version":5}');
    keys = DoorKeys(folder, vault);
    key = await keys.newKey();
    now = DateTime.utc(2027, 1, 2, 12);
    server = await McpHttp.start(
      vault,
      keys: keys,
      publicUrl: publicUrl,
      port: 0,
      now: () => now,
    );
    addTearDown(server.close);
    http = HttpClient();
    addTearDown(() => http.close(force: true));
  });

  test('the door listens on this computer only, and wants a key', () async {
    expect(server.address, InternetAddress.loopbackIPv4);
    expect(server.address.isLoopback, isTrue);
    for (final secret in [null, 'wrong', '${key}x', keys.keyHash]) {
      final answer = await send('POST', '/mcp', body: list, bearer: secret);
      expect(answer.status, 401);
      expect(
        answer.headers.value('www-authenticate'),
        'Bearer resource_metadata='
        '"$publicUrl/.well-known/oauth-protected-resource"',
      );
      expect(answer.body, isNot(contains('search')));
    }
    final answer = await send('POST', '/mcp', body: list, bearer: key);
    expect(answer.status, 200);
    expect(answer.headers.contentType?.mimeType, 'application/json');
    final tools = ((jsonDecode(answer.body) as Map)['result'] as Map)['tools'];
    expect(tools, hasLength(mcpTools.length));
    expect(answer.body, contains('"readOnlyHint":true'));
  });

  test('without a key the door does not open', () async {
    await expectLater(
      McpHttp.start(
        vault,
        keys: DoorKeys(Directory('${temp.path}/other'), vault),
        publicUrl: publicUrl,
        port: 0,
      ),
      throwsA(
        isA<StateError>().having((e) => '$e', 'text', contains('--new-key')),
      ),
    );
    for (final url in ['http://door.example.org', 'https://a.example.org/x']) {
      expect(() => checkPublicUrl(url), throwsFormatException);
    }
  });

  test('only the hash of the key is kept, outside the vault', () async {
    final tokens = await signIn(await register());
    final files = folder.listSync().cast<File>();
    expect(files, hasLength(2));
    for (final file in files) {
      final text = file.readAsStringSync();
      for (final secret in [
        key,
        tokens['access_token']! as String,
        tokens['refresh_token']! as String,
      ]) {
        expect(text, isNot(contains(secret)));
      }
      if (!Platform.isWindows) expect(file.statSync().mode & 0x1ff, 0x180);
    }
    await send(
      'POST',
      '/mcp',
      bearer: tokens['access_token']! as String,
      body: {
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'tools/call',
        'params': {
          'name': 'get_note',
          'arguments': {'id': 'garden'},
        },
      },
    );
    final log = File('${vault.path}/_system/online/calls.jsonl');
    final row = jsonDecode(log.readAsStringSync()) as Map;
    expect(row['client'], 'chat.example.org');
    expect(row['notes'], ['garden']);
    for (final file in vault.listSync(recursive: true).whereType<File>()) {
      final text = file.readAsStringSync();
      expect(text, isNot(contains(key)));
      expect(text, isNot(contains(keys.keyHash!)));
      expect(text, isNot(contains(tokens['access_token']! as String)));
    }
  });

  test('messages: one at a time, in the limits', () async {
    Future<int> post(Object body) async =>
        (await send('POST', '/mcp', body: body, bearer: key)).status;
    expect(
      await post({'jsonrpc': '2.0', 'method': 'notifications/initialized'}),
      202,
    );
    expect(await post([list]), 400);
    expect(await post('{'), 400);
    expect(await post('"${'x' * (1024 * 1024)}"'), 413);
    expect((await send('GET', '/mcp', bearer: key)).status, 405);
    expect((await send('GET', '/')).status, 404);
  });

  test('more than ten wrong tries close the door for a minute', () async {
    final client = await register();
    for (var i = 0; i < 5; i++) {
      expect(await tryBearer('wrong$i'), 401);
      final answer = await form('/authorize', {...asked(client), 'key': 'no'});
      expect(answer.status, 401);
      expect(answer.headers.value('location'), isNull);
    }
    expect(await tryBearer(null), 401, reason: 'no try at all');
    expect(await tryBearer('wrong'), 429);
    // The right key still gets in: wrong tries can't lock the owner out.
    expect(await tryBearer(key), 200);
    expect(
      (await form('/authorize', {...asked(client), 'key': key})).status,
      302,
    );
    now = now.add(const Duration(seconds: 61));
    expect(await tryBearer('wrong'), 401);
  });

  test('the sign-in, from the first address to the token', () async {
    final resource =
        jsonDecode(
              (await send('GET', '/.well-known/oauth-protected-resource')).body,
            )
            as Map;
    expect(resource['resource'], '$publicUrl/mcp');
    expect(resource['authorization_servers'], [publicUrl]);
    final authority =
        jsonDecode(
              (await send(
                'GET',
                '/.well-known/oauth-authorization-server',
              )).body,
            )
            as Map;
    expect(authority['issuer'], publicUrl);
    expect(authority['code_challenge_methods_supported'], ['S256']);
    expect(authority['registration_endpoint'], '$publicUrl/register');

    final client = await register();
    final page = await send(
      'GET',
      Uri(path: '/authorize', queryParameters: asked(client)).toString(),
    );
    expect(page.status, 200);
    expect(page.body, contains('chat.example.org'));
    expect(page.body, isNot(contains('a&b="c"')), reason: 'not escaped');

    final tokens = await signIn(client);
    expect(tokens['expires_in'], 24 * 60 * 60);
    expect(await tryBearer(tokens['access_token']! as String), 200);
    expect(
      await tryBearer(tokens['refresh_token']! as String),
      401,
      reason: 'a refresh token opens nothing',
    );
    now = now.add(const Duration(hours: 24));
    expect(await tryBearer(tokens['access_token']! as String), 401);
  });

  test('a code works once, soon, and for the one who asked', () async {
    final client = await register(), other = await register();
    Future<void> fails(
      Map<String, String> change, {
      Duration wait = Duration.zero,
    }) async {
      final given = exchange(client, await code(client));
      now = now.add(wait);
      final answer = await form('/token', {...given, ...change});
      expect(answer.status, 400, reason: '$change $wait');
      expect(jsonDecode(answer.body), {'error': 'invalid_grant'});
    }

    await fails({'code_verifier': 'w' * 50});
    await fails({'redirect_uri': 'https://chat.example.org/other'});
    await fails({'client_id': other});
    await fails({}, wait: const Duration(seconds: 60));
    final given = exchange(client, await code(client));
    expect((await form('/token', given)).status, 200);
    expect((await form('/token', given)).status, 400, reason: 'used');
  });

  test('only a registered address gets an answer', () async {
    final client = await register();
    for (final change in [
      {'redirect_uri': 'https://chat.example.org/back'},
      {'redirect_uri': 'https://other.example.org/'},
      {'client_id': 'nobody'},
      {'code_challenge_method': 'plain'},
      {'code_challenge': ''},
    ]) {
      final fields = {...asked(client), ...change};
      for (final answer in [
        await send(
          'GET',
          Uri(path: '/authorize', queryParameters: fields).toString(),
        ),
        await form('/authorize', {...fields, 'key': key}),
      ]) {
        expect(answer.status, 400, reason: '$change');
        expect(answer.headers.value('location'), isNull);
      }
    }
    for (final bad in [
      'http://chat.example.org/',
      'javascript:alert(1)',
      'https://chat.example.org/#part',
      7,
    ]) {
      final answer = await send(
        'POST',
        '/register',
        body: {
          'redirect_uris': [redirect, bad],
        },
      );
      expect(answer.status, 400, reason: '$bad');
    }
  });

  test('a refresh token is replaced at each use', () async {
    final client = await register();
    final first = await signIn(client);
    Map<String, String> refresh(Object? token) => {
      'grant_type': 'refresh_token',
      'client_id': client,
      'refresh_token': token! as String,
    };
    now = now.add(const Duration(days: 29));
    final answer = await form('/token', refresh(first['refresh_token']));
    expect(answer.status, 200);
    final second = jsonDecode(answer.body) as Map;
    expect(await tryBearer(second['access_token'] as String), 200);
    expect((await form('/token', refresh(first['refresh_token']))).status, 400);
    expect((await form('/token', refresh(first['access_token']))).status, 400);
    now = now.add(const Duration(days: 30));
    expect(
      (await form('/token', refresh(second['refresh_token']))).status,
      400,
    );
  });

  test('a new key ends the old key and every token', () async {
    final client = await register();
    final tokens = await signIn(client);
    final waiting = await code(client);
    final old = key;
    // Another program makes it, while this server runs.
    key = await DoorKeys(folder, vault).newKey();
    expect(await tryBearer(old), 401);
    expect(await tryBearer(tokens['access_token']! as String), 401);
    expect((await form('/token', exchange(client, waiting))).status, 400);
    final answer = await form('/token', {
      'grant_type': 'refresh_token',
      'client_id': client,
      'refresh_token': tokens['refresh_token']! as String,
    });
    expect(answer.status, 400);
    expect(await tryBearer(key), 200);
    expect(
      await tryBearer((await signIn(client))['access_token']! as String),
      200,
    );
  });

  test('at most 50 clients are kept, and a signed-in one stays', () async {
    final client = await register();
    final tokens = await signIn(client);
    for (var i = 0; i < 52; i++) {
      await register();
    }
    final state = folder.listSync().cast<File>().singleWhere(
      (f) => f.path.endsWith('.json'),
    );
    final clients =
        (jsonDecode(state.readAsStringSync()) as Map)['clients'] as Map;
    expect(clients, hasLength(50));
    expect(clients, contains(client));
    expect(await tryBearer(tokens['access_token']! as String), 200);
  });
}
