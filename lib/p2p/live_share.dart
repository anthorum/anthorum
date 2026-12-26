import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import 'package:anthorum_ui/error_text.dart' show errorCause;
import 'package:anthorum_ui/http_limits.dart' show basicAuth, sendBody;
import 'vault_dav_server.dart';

/// Live shares over P2P (docs/sharing.md → Deliveries): the owner's device
/// keeps the newest built package of each share and serves it read-only at
/// `GET /tylog-share/<id>`; a recipient's device asks for the version (HEAD)
/// and fetches and installs the package only when it is newer. The shared
/// space then updates exactly as when a file is opened: edited files and the
/// recipient's own notes under `mine/` stay.

/// Device-local folder of built packages, outside sync (`.anthorum/`).
const liveShareOutDir = '.anthorum/shares-out';

/// What a package carries apart from its version and build time: two builds
/// with the same digest need no new version.
String liveDigest(Map<String, Object?> manifest) => sha256
    .convert(
      utf8.encode(
        jsonEncode([
          manifest['name'],
          manifest['owner'],
          manifest['open'],
          manifest['files'],
        ]),
      ),
    )
    .toString();

class LivePackage {
  const LivePackage(this.version, this.bytes, this.digest);
  final int version;
  final Uint8List bytes;
  final String digest;
}

/// Keeps [zip] as the newest package of share [id] for live recipients.
Future<void> storeLivePackage(
  VaultStorage storage,
  String id,
  int version,
  Uint8List zip, {
  required String digest,
}) async {
  await storage.createDirectory(liveShareOutDir);
  await storage.writeBytes('$liveShareOutDir/$id.anthorumshare', zip);
  await storage.writeText(
    '$liveShareOutDir/$id.json',
    jsonEncode({'version': version, 'digest': digest}),
  );
}

/// The newest package of share [id], or null when none was built here.
Future<LivePackage?> readLivePackage(VaultStorage storage, String id) async {
  if (!RegExp(r'^[a-z0-9][a-z0-9-]{0,63}$').hasMatch(id)) return null;
  final meta = '$liveShareOutDir/$id.json';
  var file = '$liveShareOutDir/$id.anthorumshare';
  // Built before 0.49.1.
  if (!await storage.exists(file)) file = '$liveShareOutDir/$id.tylogshare';
  if (!await storage.exists(meta) || !await storage.exists(file)) return null;
  try {
    final json = jsonDecode(await storage.readText(meta)) as Map;
    final version = json['version'];
    if (version is! int) return null;
    return LivePackage(
      version,
      await storage.readBytes(file),
      json['digest'] as String? ?? '',
    );
  } on FormatException {
    return null;
  }
}

enum LiveShareStatus { upToDate, updated, unavailable }

class LiveShareFetch {
  const LiveShareFetch(this.status, {this.version, this.result, this.error});
  final LiveShareStatus status;
  final int? version;
  final ShareInstallResult? result;

  /// Why there is no answer to install, in words for the reader.
  final String? error;
}

/// Asks the owner's device at [baseUrl] (a P2P peer port) for the shared
/// space's share and installs it when newer than the installed version.
Future<LiveShareFetch> fetchLiveShare({
  required VaultStorage space,
  required String baseUrl,
  required String user,
  required String password,
  Duration timeout = const Duration(seconds: 20),
  Duration knock = const Duration(seconds: 1),
}) async {
  final installed = await readShareSpace(space);
  if (installed == null) {
    return const LiveShareFetch(
      LiveShareStatus.unavailable,
      error: 'Not a shared space',
    );
  }
  final uri = Uri.parse(
    '$baseUrl${VaultDavServer.sharePath}${Uri.encodeComponent(installed.id)}',
  );
  final auth = basicAuth(user, password);
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    Future<HttpClientResponse> send(String method) async {
      final request = await client.openUrl(method, uri).timeout(timeout);
      request.headers.set(HttpHeaders.authorizationHeader, auth);
      return request.close().timeout(timeout);
    }

    var head = await send('HEAD');
    await head.drain<void>();
    // Right after joining, the owner's device may not have saved this one yet.
    for (
      var tries = 0;
      tries < 5 && head.statusCode == HttpStatus.unauthorized;
      tries++
    ) {
      await Future<void>.delayed(knock);
      head = await send('HEAD');
      await head.drain<void>();
    }
    if (head.statusCode == HttpStatus.unauthorized) {
      return const LiveShareFetch(
        LiveShareStatus.unavailable,
        error: 'It no longer shares with this device. Ask for a new code',
      );
    }
    if (head.statusCode != HttpStatus.ok) {
      return LiveShareFetch(
        LiveShareStatus.unavailable,
        error: 'The owner\'s device answered ${head.statusCode}',
      );
    }
    final offered = int.tryParse(
      head.headers.value(VaultDavServer.shareVersionHeader) ?? '',
    );
    if (offered == null || offered <= installed.version) {
      return LiveShareFetch(
        LiveShareStatus.upToDate,
        version: installed.version,
      );
    }
    final get = await send('GET');
    if (get.statusCode != HttpStatus.ok) {
      await get.drain<void>();
      return LiveShareFetch(
        LiveShareStatus.unavailable,
        error: 'The owner\'s device answered ${get.statusCode}',
      );
    }
    final builder = BytesBuilder(copy: false);
    await get.forEach(builder.add).timeout(const Duration(minutes: 5));
    final contents = parseSharePackage(builder.takeBytes());
    if (contents.id != installed.id || contents.ownerId != installed.ownerId) {
      return const LiveShareFetch(
        LiveShareStatus.unavailable,
        error: 'The owner\'s device sent a different share',
      );
    }
    final result = await installShare(space, contents);
    return LiveShareFetch(
      LiveShareStatus.updated,
      version: contents.version,
      result: result,
    );
  } on HttpException {
    // Its direct link closes at once on a device that was taken off.
    return const LiveShareFetch(
      LiveShareStatus.unavailable,
      error: 'It is off, or no longer shares with this device',
    );
  } on IOException catch (error) {
    return LiveShareFetch(
      LiveShareStatus.unavailable,
      error: errorCause(error),
    );
  } on TimeoutException {
    return const LiveShareFetch(
      LiveShareStatus.unavailable,
      error: 'The owner\'s device did not answer',
    );
  } on FormatException catch (error) {
    debugPrint('Live share ${installed.id}: $error');
    return const LiveShareFetch(
      LiveShareStatus.unavailable,
      error: 'The owner\'s device sent a damaged file',
    );
  } on StateError catch (error) {
    // The space refused the package; the reason is written for the reader.
    return LiveShareFetch(LiveShareStatus.unavailable, error: error.message);
  } finally {
    client.close(force: true);
  }
}

/// The owner's device answered that it does not take the files.
class DropRefused extends HttpException {
  const DropRefused(super.message);
}

/// The sending stopped after [sent] files had arrived.
class DropsCut implements Exception {
  const DropsCut(this.sent, this.cause);

  final int sent;
  final Exception cause;

  @override
  String toString() => 'Stopped after $sent: $cause';
}

/// What the file picker offers for [sendLiveShareDrops].
final dropPickExtensions = [
  for (final extension in [...dropImageExtensions, ...dropAudioExtensions])
    extension.substring(1),
];

/// Family AI (decision 0059): sends pictures and recordings from a shared space to the
/// owner's device at [baseUrl] for its AI to read. Returns how many it took;
/// throws [DropRefused] with the answer when the owner refuses (the share
/// does not take screenshots) or another error when its device fails, so that
/// the caller tries again; [DropsCut] when some had arrived by then. A file it will never take (too big, another type)
/// is left out.
Future<int> sendLiveShareDrops({
  required VaultStorage space,
  required String baseUrl,
  required String user,
  required String password,
  required List<(String name, Uint8List bytes)> files,
  Duration timeout = const Duration(seconds: 60),
}) async {
  final installed = await readShareSpace(space);
  if (installed == null) throw const DropRefused('Not a shared space');
  final auth = basicAuth(user, password);
  final client = HttpClient()..connectionTimeout = timeout;
  var sent = 0;
  try {
    for (final (picked, bytes) in files) {
      final name = dropSendName(picked, bytes);
      final uri = Uri.parse(
        '$baseUrl${VaultDavServer.dropPath}'
        '${Uri.encodeComponent(installed.id)}/${Uri.encodeComponent(name)}',
      );
      final request = await client.putUrl(uri).timeout(timeout);
      request.headers
        ..set(HttpHeaders.authorizationHeader, auth)
        ..contentLength = bytes.length;
      await sendBody(request, Stream.value(bytes));
      // The direct link may still carry what it took: at 30 KB a second, a
      // slow line gets the time a big file needs.
      final response = await request.close().timeout(
        timeout + Duration(seconds: bytes.length ~/ (30 * 1024)),
      );
      await response.drain<void>();
      if (response.statusCode == HttpStatus.forbidden && sent == 0) {
        throw const DropRefused('The owner has not switched this on');
      }
      if (response.statusCode == HttpStatus.created) {
        await keepSentDrop(space, name, bytes);
        sent++;
      } else if (response.statusCode == HttpStatus.insufficientStorage) {
        throw const DropRefused('Too many files wait there. Try again later');
      } else if (response.statusCode != HttpStatus.requestEntityTooLarge &&
          response.statusCode != HttpStatus.forbidden) {
        throw HttpException(
          'The owner\'s device answered ${response.statusCode}',
        );
      }
    }
  } on Exception catch (error) {
    if (sent == 0) rethrow;
    throw DropsCut(sent, error);
  } finally {
    client.close(force: true);
  }
  return sent;
}

/// Fetches notes the owner's AI finished for this device and writes the new
/// ones into the space's `mine/screenshots/`. Returns the paths written;
/// an empty list when there are none, null when the owner's device did not
/// give them.
Future<List<String>?> fetchLiveShareDropResults({
  required VaultStorage space,
  required String baseUrl,
  required String user,
  required String password,
  Duration timeout = const Duration(seconds: 20),
}) async {
  final installed = await readShareSpace(space);
  if (installed == null) return const [];
  final uri = Uri.parse(
    '$baseUrl${VaultDavServer.dropPath}'
    '${Uri.encodeComponent(installed.id)}/results',
  );
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final request = await client.getUrl(uri).timeout(timeout);
    request.headers.set(
      HttpHeaders.authorizationHeader,
      basicAuth(user, password),
    );
    final response = await request.close().timeout(timeout);
    final body = await utf8.decodeStream(response).timeout(timeout);
    if (response.statusCode != HttpStatus.ok) return null;
    return await importDropResults(space, decodeDropResults(body));
  } on IOException {
    return null;
  } on TimeoutException {
    return null;
  } on FormatException {
    return null;
  } finally {
    client.close(force: true);
  }
}
