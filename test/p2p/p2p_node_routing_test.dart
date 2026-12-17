import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:typst_flutter/typst_flutter.dart' show PairedPeer;
import 'package:anthorum/p2p/p2p_node.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum_core/storage.dart';

/// One vault behind the node, with its own pair secret.
class _Host implements P2pVaultHost {
  _Host(this.vaultId, Directory root, String secret)
    : davServer = VaultDavServer(
        storage: LocalVaultStorage(root),
        authorize: (user, password) => user == 'peer' && password == secret,
      );

  @override
  final String vaultId;
  @override
  final VaultDavServer davServer;
  @override
  Iterable<String> get allowedPeers => const ['peer'];
  @override
  Future<void> paired(PairedPeer peer) async {}
}

/// The node's one tunnel port serves every vault: each request goes to the
/// vault whose pair secret it carries (SO.3, closed vaults keep syncing).
void main() {
  late HttpServer front;
  late List<_Host> hosts;
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('p2p-route');
    hosts = [];
    for (final name in ['journal', 'family']) {
      final root = Directory('${temp.path}/$name');
      await File('${root.path}/notes/a.typ').create(recursive: true);
      await File('${root.path}/notes/a.typ').writeAsString('= $name\n');
      hosts.add(_Host(name, root, 'secret-$name'));
    }
    front = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    front.listen((request) async {
      final server = P2pNode.routeFor(request, hosts);
      if (server != null) return server.handle(request);
      request.response.statusCode = HttpStatus.unauthorized;
      await request.response.close();
    });
  });

  tearDown(() async {
    await front.close(force: true);
    await temp.delete(recursive: true);
  });

  Future<(int, String)> get(String password) async {
    final client = HttpClient();
    try {
      final request = await client.getUrl(
        Uri.parse(
          'http://127.0.0.1:${front.port}${VaultDavServer.rootPath}notes/a.typ',
        ),
      );
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Basic ${base64Encode(utf8.encode('peer:$password'))}',
      );
      final response = await request.close();
      return (response.statusCode, await utf8.decodeStream(response));
    } finally {
      client.close(force: true);
    }
  }

  test('each secret reaches its own vault', () async {
    expect(await get('secret-journal'), (200, '= journal\n'));
    expect(await get('secret-family'), (200, '= family\n'));
  });

  test('an unknown secret reaches no vault', () async {
    expect((await get('wrong')).$1, HttpStatus.unauthorized);
  });
}
