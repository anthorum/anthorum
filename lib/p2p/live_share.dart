import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:tylog_core/tylog_core.dart';

import 'vault_dav_server.dart';

/// Live shares over P2P (docs/sharing.md → Deliveries): the owner's device
/// keeps the newest built package of each share and serves it read-only at
/// `GET /tylog-share/<id>`; a recipient's device asks for the version (HEAD)
/// and fetches and installs the package only when it is newer. The shared
/// space then updates exactly as when a file is opened: edited files and the
/// recipient's own notes under `mine/` stay.

/// Device-local folder of built packages, outside sync (`.tylog/`).
const liveShareOutDir = '.tylog/shares-out';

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
  await storage.writeBytes('$liveShareOutDir/$id.tylogshare', zip);
  await storage.writeText(
    '$liveShareOutDir/$id.json',
    jsonEncode({'version': version, 'digest': digest}),
  );
}

/// The newest package of share [id], or null when none was built here.
Future<LivePackage?> readLivePackage(VaultStorage storage, String id) async {
  if (!RegExp(r'^[a-z0-9][a-z0-9-]{0,63}$').hasMatch(id)) return null;
  final meta = '$liveShareOutDir/$id.json';
  final file = '$liveShareOutDir/$id.tylogshare';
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

  /// Why the owner's device could not be asked (offline, refused).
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
  final auth = 'Basic ${base64Encode(utf8.encode('$user:$password'))}';
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    Future<HttpClientResponse> send(String method) async {
      final request = await client.openUrl(method, uri).timeout(timeout);
      request.headers.set(HttpHeaders.authorizationHeader, auth);
      return request.close().timeout(timeout);
    }

    final head = await send('HEAD');
    await head.drain<void>();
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
  } on IOException catch (error) {
    return LiveShareFetch(LiveShareStatus.unavailable, error: '$error');
  } on TimeoutException {
    return const LiveShareFetch(
      LiveShareStatus.unavailable,
      error: 'The owner\'s device did not answer',
    );
  } finally {
    client.close(force: true);
  }
}
