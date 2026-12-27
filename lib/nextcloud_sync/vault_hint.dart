import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart'
    show VaultStorage, readSettingsMap;

import 'package:anthorum_ui/diagnostics/app_log.dart';
import '../nextcloud_sync.dart';
import '../p2p/peer_entry.dart';

/// Where a vault records the Nextcloud server it syncs with.
///
/// The file syncs with the vault, so a device that got the vault from a paired
/// device (and so never set Nextcloud up) still knows the vault is on
/// Nextcloud: its Sync page names the server and offers to sign in. The
/// password never goes in it; it stays in the keychain of each device.
const nextcloudHintPath = '_system/settings/nextcloud.json';

/// The Nextcloud server another device set up for this vault.
class NextcloudHint {
  const NextcloudHint({
    required this.serverUrl,
    required this.username,
    required this.remoteFolder,
    this.deviceName,
    this.nodeId,
  });

  final String serverUrl;
  final String username;
  final String remoteFolder;

  /// The device that recorded this server.
  final String? deviceName;

  /// That device's P2P node id, to match it against paired devices.
  final String? nodeId;

  /// The server's host, for labels ("cloud.example.org").
  String get host {
    final uri = Uri.tryParse(serverUrl.trim());
    return uri == null || uri.host.isEmpty ? serverUrl.trim() : uri.host;
  }

  /// A login form start: everything but the password.
  NextcloudConfig toConfig() => NextcloudConfig(
    serverUrl: serverUrl,
    username: username,
    password: '',
    remoteFolder: remoteFolder,
  );

  Map<String, Object?> toJson() => {
    'schema': 1,
    'serverUrl': serverUrl,
    'username': username,
    'remoteFolder': remoteFolder,
    if (deviceName != null) 'device': deviceName,
    if (nodeId != null) 'nodeId': nodeId,
  };

  static NextcloudHint? fromJson(Object? json) {
    if (json is! Map) return null;
    final server = json['serverUrl'];
    if (server is! String || server.trim().isEmpty) return null;
    final user = json['username'];
    final folder = json['remoteFolder'];
    final device = json['device'];
    final node = json['nodeId'];
    return NextcloudHint(
      serverUrl: server,
      username: user is String ? user : '',
      remoteFolder: folder is String && folder.isNotEmpty
          ? folder
          : NextcloudConfig.earlierRemoteFolder,
      deviceName: device is String && device.isNotEmpty ? device : null,
      nodeId: node is String && node.isNotEmpty ? node : null,
    );
  }

  /// The hint for [config], or null when [config] is not a Nextcloud server
  /// (a paired device or plain WebDAV says nothing about Nextcloud).
  static NextcloudHint? of(
    NextcloudConfig config, {
    String? deviceName,
    String? nodeId,
  }) {
    if (config.kind != 'nextcloud' || !config.isReady) return null;
    return NextcloudHint(
      serverUrl: config.serverUrl.trim(),
      username: config.username.trim(),
      remoteFolder: config.remoteFolder.trim(),
      deviceName: deviceName,
      nodeId: nodeId,
    );
  }
}

/// The vault's Nextcloud hint, or null when it has none or it is unreadable.
Future<NextcloudHint?> readNextcloudHint(VaultStorage storage) async {
  try {
    return NextcloudHint.fromJson(
      await readSettingsMap(storage, nextcloudHintPath),
    );
  } catch (_) {
    return null;
  }
}

/// Whether two addresses name one server: people type it with or without the
/// last "/", and each spelling used to look like another server.
bool _sameServer(String a, String b) {
  String plain(String url) {
    final uri = Uri.tryParse(url.trim());
    final text = uri == null ? url.trim() : uri.toString();
    return text.replaceFirst(RegExp(r'/+$'), '');
  }

  return plain(a) == plain(b);
}

/// Records [config] as the vault's Nextcloud server. Writes only when the
/// server, user or folder differs, or when the recording device's own details
/// changed. Another device on the same server leaves the file alone: it is
/// shared, and two signed-in devices each writing their own name into it made
/// a new "both copies changed" on every sync. Returns whether it wrote.
Future<bool> writeNextcloudHint(
  VaultStorage storage,
  NextcloudConfig config, {
  String? deviceName,
  String? nodeId,
}) async {
  final hint = NextcloudHint.of(config, deviceName: deviceName, nodeId: nodeId);
  if (hint == null) return false;
  final text = '${const JsonEncoder.withIndent('  ').convert(hint.toJson())}\n';
  try {
    if (await storage.exists(nextcloudHintPath)) {
      final there = utf8.decode(await storage.readBytes(nextcloudHintPath));
      if (there == text) return false;
      final json = jsonDecode(there);
      final stored = NextcloudHint.fromJson(
        json is Map ? Map<String, Object?>.from(json) : null,
      );
      if (stored != null &&
          _sameServer(stored.serverUrl, hint.serverUrl) &&
          stored.username == hint.username &&
          stored.remoteFolder == hint.remoteFolder &&
          stored.deviceName != null &&
          stored.deviceName != hint.deviceName) {
        return false;
      }
    }
  } on FormatException {
    // A damaged hint is replaced.
  } on Object catch (error, stack) {
    // Perhaps another device's: the next sync looks again.
    AppLog.instance?.record('read the Nextcloud hint', error, stack);
    return false;
  }
  await storage.createDirectory('_system/settings');
  await storage.writeText(nextcloudHintPath, text);
  return true;
}

/// The name of the paired device in [peers] that wrote [hint], or null when
/// the writer is not paired with this vault here.
String? cloudHintVia(NextcloudHint hint, Iterable<PeerEntry> peers) {
  final node = hint.nodeId;
  if (node == null) return null;
  for (final peer in peers) {
    if (peer.nodeId == node) return peer.name;
  }
  return null;
}
