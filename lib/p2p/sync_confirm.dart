// Feature: p2p
/// The two messages around a sync between paired devices, after which both may
/// say "Synced" (`POST /anthorum-confirm`, docs/dev/p2p.md).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_ui/http_limits.dart';

import '../nextcloud_sync.dart' show NextcloudConfig;
import 'vault_dav_server.dart';

/// What the other device said: [answer] when it took the message in, [older]
/// when its app has no such message. Neither when it could not say yes.
typedef ConfirmReply = ({Map<String, Object?>? answer, bool older});

const _none = (answer: null, older: false);

Future<ConfirmReply> sendConfirm(
  NextcloudConfig config,
  Map<String, Object?> message, {
  Duration patience = const Duration(seconds: 20),
}) async {
  final client = limitedClient()..connectionTimeout = patience;
  try {
    final request = await client
        .postUrl(
          Uri.parse(config.serverUrl).replace(path: VaultDavServer.confirmPath),
        )
        .timeout(patience);
    request.headers
      ..set(
        HttpHeaders.authorizationHeader,
        basicAuth(config.username, config.password),
      )
      ..contentType = ContentType.json;
    request.write(jsonEncode(message));
    final response = await request.close().timeout(patience);
    final text = await utf8.decodeStream(response).timeout(patience);
    if (response.statusCode == HttpStatus.notFound) {
      return (answer: null, older: true);
    }
    if (response.statusCode != HttpStatus.ok) return _none;
    final json = jsonDecode(text);
    return json is Map
        ? (answer: json.cast<String, Object?>(), older: false)
        : _none;
  } on IOException {
    return _none;
  } on TimeoutException {
    return _none;
  } on FormatException {
    return _none;
  } finally {
    client.close(force: true);
  }
}
