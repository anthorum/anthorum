import 'dart:async';
import 'dart:io';

import 'package:anthorum_ui/http_limits.dart';

import '../nextcloud_sync.dart' show NextcloudConfig;
import 'vault_dav_server.dart';

/// One signed question to a paired device: does it let this one in? True on any
/// answer but a refusal (an older version answers that it has no such address),
/// false on 401, null when nothing answered.
Future<bool?> sayHello(NextcloudConfig config, Duration patience) async {
  final client = limitedClient()..connectionTimeout = patience;
  try {
    final request = await client
        .postUrl(
          Uri.parse(config.serverUrl).replace(path: VaultDavServer.helloPath),
        )
        .timeout(patience);
    request.headers.set(
      HttpHeaders.authorizationHeader,
      basicAuth(config.username, config.password),
    );
    final response = await request.close().timeout(patience);
    await response.drain<void>().timeout(patience);
    return response.statusCode != HttpStatus.unauthorized;
  } on IOException {
    return null;
  } on TimeoutException {
    return null;
  } finally {
    client.close(force: true);
  }
}
