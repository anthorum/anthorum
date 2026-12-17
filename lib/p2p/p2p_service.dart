import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import '../secure_storage.dart';
import 'package:material_ui/material_ui.dart' show ChangeNotifier;
import 'package:anthorum_core/anthorum_core.dart'
    show listShareRecords, readDropResults, saveDrop, shareReadsScreenshots;
import 'package:typst_flutter/typst_flutter.dart' as native;

import '../nextcloud_sync.dart';
import '../vault.dart';
import 'live_share.dart';
import 'pairing_code.dart';
import 'peer_entry.dart';
import 'serial_runner.dart';
import 'vault_dav_server.dart';

/// P2P sync for the open vault: serves it to paired devices through the iroh
/// tunnel and syncs with each of them through the ordinary engine.
///
/// For each pair one side syncs and the other only serves, so a pair keeps a
/// single set of cursors: the device with the smaller node id syncs. The other
/// pokes it (`POST /tylog-notify`) after a local write, so its edits still
/// travel within seconds.
///
/// Both sides derive the pair's DAV password from the pairing code they both
/// saw; it is kept in the OS keystore, per vault and peer.
class P2pService extends ChangeNotifier {
  P2pService({
    required this.vaultId,
    required this.vault,
    required this.peers,
    required this.savePeers,
    required this.syncPeer,
    this.onPeerWrote,
    this.onPeerAsked,
    this.recipients,
    this.saveRecipients,
    this.sharePackage,
  });

  final String vaultId;
  final Vault vault;

  /// The vault's paired peers, read fresh each time (the registry owns them).
  final List<PeerEntry> Function() peers;
  final Future<void> Function(List<PeerEntry> peers) savePeers;

  /// Runs one sync of [vault] against a peer's config, through the workspace
  /// (`syncNow(configOverride: ...)`), so progress, conflicts and the index
  /// update exactly as for Nextcloud. True when it succeeded.
  final Future<bool> Function(NextcloudConfig config) syncPeer;

  /// A peer wrote [path] into this vault: rescan it.
  final void Function(String path)? onPeerWrote;

  /// A peer asked this device to sync with it now.
  final void Function(String peerId)? onPeerAsked;

  /// Devices that fetch this vault's live shares (docs/sharing.md); they get
  /// their share packages and nothing else.
  final List<PeerEntry> Function()? recipients;
  final Future<void> Function(List<PeerEntry> recipients)? saveRecipients;

  /// The package of a live share to serve, rebuilt when its notes changed.
  final Future<LivePackage?> Function(String shareId)? sharePackage;

  List<PeerEntry> _recipients() => recipients?.call() ?? const [];

  static const _secure = SafeSecureStorage();
  static const _nodeKeyName = 'p2p-node-key';

  VaultDavServer? _server;
  String? _nodeId;
  String? _code;
  StreamSubscription<native.PairedPeer>? _pairedEvents;
  final _secrets = <String, String>{};
  final _shareSecrets = <String, String>{};
  String? _codeShare;
  final _openPorts = <String, int>{};
  final _servedTimers = <String, Timer>{};

  /// Why P2P is off on this device (a build without the native feature), or
  /// null while it runs.
  String? unavailable;

  String? get nodeId => _nodeId;
  bool get running => _nodeId != null;

  /// Start and stop of the one native node, across every service.
  static final _lifecycle = SerialRunner();

  Future<void> start() => _lifecycle.run(_start);

  Future<void> _start() async {
    if (running) return;
    try {
      if (Platform.isAndroid) {
        final ready = await const MethodChannel(
          'org.anthorum.app/share',
        ).invokeMethod<bool>('initP2p');
        if (ready != true) {
          unavailable = 'P2P is not included in this build';
          notifyListeners();
          return;
        }
      }
      for (final peer in peers()) {
        _secrets[peer.nodeId] =
            await _secure.read(key: _secretKey(peer.nodeId)) ?? '';
      }
      for (final recipient in _recipients()) {
        _shareSecrets[recipient.nodeId] =
            await _secure.read(key: _shareSecretKey(recipient.nodeId)) ?? '';
      }
      final server = VaultDavServer(
        storage: vault.storage,
        generation: vault.writeGeneration,
        shareAccess: _shareAccess,
        sharePackage: (id) async {
          final package =
              await (sharePackage?.call(id) ??
                  readLivePackage(vault.storage, id));
          return package == null
              ? null
              : (version: package.version, bytes: package.bytes);
        },
        // Family AI (decision 0059): screenshots of a share's recipients
        // wait in the synced vault for the machine with the AI server.
        onDrop: (share, user, name, bytes) async {
          final records = await listShareRecords(vault.storage);
          final record = records.where((r) => r.id == share).firstOrNull;
          if (record == null || !shareReadsScreenshots(record.extra)) {
            return false;
          }
          final path = await saveDrop(
            vault.storage,
            share: share,
            recipient: user,
            name: name,
            bytes: bytes,
          );
          if (path != null) {
            // Marked like a peer's write, so it syncs on to the AI machine.
            vault.restoreWriteMarkers(path, stale: true, pendingSync: true);
            onPeerWrote?.call(path);
          }
          return path != null;
        },
        dropResults: (share, user) =>
            readDropResults(vault.storage, share: share, recipient: user),
        authorize: (user, password) {
          final expected = _secrets[user];
          final shareExpected = _shareSecrets[user];
          final ok =
              (expected != null &&
                  expected.isNotEmpty &&
                  constantTimeEquals(password, expected)) ||
              (shareExpected != null &&
                  shareExpected.isNotEmpty &&
                  constantTimeEquals(password, shareExpected));
          // The serving side has no sync of its own to finish: a peer's
          // requests are its sign of life, recorded once they settle.
          if (ok) _servedSoon(user);
          return ok;
        },
        onWritten: (path) {
          vault.restoreWriteMarkers(path, stale: true, pendingSync: true);
          onPeerWrote?.call(path);
        },
        onNotify: () {
          // The tunnel hides which peer asked; sync every peer we lead.
          for (final peer in peers()) {
            if (_leads(peer.nodeId)) onPeerAsked?.call(peer.nodeId);
          }
        },
      );
      final port = await server.start();
      _server = server;
      _nodeId = await native.p2pStart(await _nodeKey(), port, _deviceName());
      native.p2pSetPairedPeers(_allowed());
      _pairedEvents = native.p2pPairedEvents().listen(_paired);
      unavailable = null;
    } on native.PeerError catch (error) {
      await _server?.close();
      _server = null;
      _nodeId = null;
      unavailable = error.kind == native.PeerErrorKind.notEnabled
          ? 'P2P is not included in this build'
          : error.message;
    }
    notifyListeners();
  }

  Future<void> stop() => _lifecycle.run(_stop);

  Future<void> _stop() async {
    for (final timer in _servedTimers.values) {
      timer.cancel();
    }
    _servedTimers.clear();
    await _pairedEvents?.cancel();
    _pairedEvents = null;
    for (final peer in _openPorts.keys.toList()) {
      await native.p2pClosePeerPort(peer);
    }
    _openPorts.clear();
    if (running) await native.p2pStop();
    _nodeId = null;
    await _server?.close();
    _server = null;
    notifyListeners();
  }

  /// A one-time code for another device to enter (10 minutes, single use).
  Future<String> pairingCode() async {
    final code = await native.p2pPairingCode();
    _code = code;
    return code;
  }

  /// Pairs with the device that showed [code] (a node code, or one that
  /// also names the vault: [PairingCode]).
  Future<PeerEntry> pair(String code) async {
    final node = PairingCode.parse(code).node;
    final peer = await native.p2pPair(node);
    return _addPeer(peer.nodeId, peer.name, _secretFor(node));
  }

  Future<void> _paired(native.PairedPeer peer) async {
    final code = _code;
    if (code == null) return;
    _code = null;
    final share = _codeShare;
    _codeShare = null;
    if (share != null) {
      await _addRecipient(peer.nodeId, peer.name, share, _secretFor(code));
    } else {
      await _addPeer(peer.nodeId, peer.name, _secretFor(code));
    }
  }

  /// Node ids allowed to connect: paired devices and share recipients.
  List<String> _allowed() => {
    for (final peer in peers()) peer.nodeId,
    for (final recipient in _recipients()) recipient.nodeId,
  }.toList();

  /// Null for a device paired with the vault (it may sync everything), the
  /// fetchable share ids for a recipient, and an empty set for anyone else.
  Set<String>? _shareAccess(String user) {
    if (peers().any((peer) => peer.nodeId == user)) return null;
    for (final recipient in _recipients()) {
      if (recipient.nodeId == user) return recipient.shares.toSet();
    }
    return const {};
  }

  /// A one-time code that invites a device to live updates of [shareId]:
  /// it fetches that share's packages and reaches nothing else.
  Future<String> shareInviteCode(String shareId) async {
    final code = await pairingCode();
    _codeShare = shareId;
    return code;
  }

  Future<void> _addRecipient(
    String id,
    String name,
    String shareId,
    String secret,
  ) async {
    final save = saveRecipients;
    if (save == null) return;
    await _secure.write(key: _shareSecretKey(id), value: secret);
    _shareSecrets[id] = secret;
    final existing = _recipients().where((r) => r.nodeId == id).firstOrNull;
    final entry = existing == null
        ? PeerEntry(
            nodeId: id,
            name: name,
            pairedAt: DateTime.now().toUtc(),
            shares: [shareId],
          )
        : existing.copyWith(
            name: name,
            shares: {...existing.shares, shareId}.toList(),
          );
    await save([
      for (final recipient in _recipients())
        if (recipient.nodeId != id) recipient,
      entry,
    ]);
    if (running) native.p2pSetPairedPeers(_allowed());
    notifyListeners();
  }

  /// Stops sending [shareId] to [id]; a recipient left with no share is
  /// removed and its secret forgotten.
  Future<void> removeRecipient(String id, {String? shareId}) async {
    final save = saveRecipients;
    if (save == null) return;
    final kept = <PeerEntry>[];
    for (final recipient in _recipients()) {
      if (recipient.nodeId != id) {
        kept.add(recipient);
        continue;
      }
      final shares = shareId == null
          ? const <String>[]
          : [
              for (final share in recipient.shares)
                if (share != shareId) share,
            ];
      if (shares.isNotEmpty) kept.add(recipient.copyWith(shares: shares));
    }
    await save(kept);
    if (!kept.any((recipient) => recipient.nodeId == id)) {
      await _secure.delete(key: _shareSecretKey(id));
      _shareSecrets.remove(id);
    }
    if (running) native.p2pSetPairedPeers(_allowed());
    notifyListeners();
  }

  /// On a shared space: joins the owner's live updates with the code the
  /// owner's device showed. The owner is not a sync peer of this space.
  Future<PeerEntry> joinShare(String code) async {
    final node = PairingCode.parse(code).node;
    final peer = await native.p2pPair(node);
    await _secure.write(
      key: _shareSecretKey(peer.nodeId),
      value: _secretFor(node),
    );
    return PeerEntry(
      nodeId: peer.nodeId,
      name: peer.name,
      pairedAt: DateTime.now().toUtc(),
    );
  }

  /// On a shared space: fetches and installs a newer version from [source],
  /// the owner's device.
  Future<LiveShareFetch> fetchShare(PeerEntry source) async {
    final id = _nodeId;
    if (id == null) {
      return const LiveShareFetch(
        LiveShareStatus.unavailable,
        error: 'P2P is off',
      );
    }
    final secret = await _secure.read(key: _shareSecretKey(source.nodeId));
    if (secret == null || secret.isEmpty) {
      return const LiveShareFetch(
        LiveShareStatus.unavailable,
        error: 'Not joined to live updates',
      );
    }
    try {
      final port = _openPorts[source.nodeId] ??= await native.p2pOpenPeerPort(
        source.nodeId,
      );
      return await fetchLiveShare(
        space: vault.storage,
        baseUrl: 'http://127.0.0.1:$port',
        user: id,
        password: secret,
      );
    } on native.PeerError catch (error) {
      return LiveShareFetch(LiveShareStatus.unavailable, error: error.message);
    }
  }

  /// On a shared space: the port and credentials for the owner's device,
  /// or an error message.
  Future<(String baseUrl, String user, String password)?> _shareLink(
    PeerEntry source,
  ) async {
    final id = _nodeId;
    if (id == null) return null;
    final secret = await _secure.read(key: _shareSecretKey(source.nodeId));
    if (secret == null || secret.isEmpty) return null;
    final port = _openPorts[source.nodeId] ??= await native.p2pOpenPeerPort(
      source.nodeId,
    );
    return ('http://127.0.0.1:$port', id, secret);
  }

  /// On a shared space: sends screenshots to the owner's device for its AI
  /// (decision 0059). Throws a message when it cannot.
  Future<int> sendShareDrops(
    PeerEntry source,
    List<(String, Uint8List)> files,
  ) async {
    final link = await _shareLink(source);
    if (link == null) throw const HttpException('Not joined to live updates');
    return sendLiveShareDrops(
      space: vault.storage,
      baseUrl: link.$1,
      user: link.$2,
      password: link.$3,
      files: files,
    );
  }

  /// On a shared space: brings in notes the owner's AI finished.
  Future<List<String>> fetchShareDropResults(PeerEntry source) async {
    try {
      final link = await _shareLink(source);
      if (link == null) return const [];
      return await fetchLiveShareDropResults(
        space: vault.storage,
        baseUrl: link.$1,
        user: link.$2,
        password: link.$3,
      );
    } on native.PeerError {
      return const [];
    }
  }

  Future<PeerEntry> _addPeer(String id, String name, String secret) async {
    await _secure.write(key: _secretKey(id), value: secret);
    _secrets[id] = secret;
    final entry = PeerEntry(
      nodeId: id,
      name: name,
      pairedAt: DateTime.now().toUtc(),
    );
    await savePeers([
      for (final peer in peers())
        if (peer.nodeId != id) peer,
      entry,
    ]);
    native.p2pSetPairedPeers(_allowed());
    notifyListeners();
    return entry;
  }

  Future<void> removePeer(String id) async {
    await savePeers([
      for (final peer in peers())
        if (peer.nodeId != id) peer,
    ]);
    await _secure.delete(key: _secretKey(id));
    _secrets.remove(id);
    if (_openPorts.remove(id) != null) await native.p2pClosePeerPort(id);
    if (running) {
      native.p2pSetPairedPeers(_allowed());
    }
    notifyListeners();
  }

  /// One pass over every paired peer: sync those this device leads, poke the
  /// others when this device has writes they have not seen.
  Future<void> syncAll() async {
    if (!running) return;
    for (final peer in peers()) {
      try {
        if (_leads(peer.nodeId)) {
          await syncWith(peer.nodeId);
        } else if (vault.pendingSyncWritesFor(peer.nodeId).isNotEmpty) {
          final pending = vault.pendingSyncWritesFor(peer.nodeId);
          if (await _notify(peer.nodeId)) {
            vault.clearPendingSyncWrites(pending, remote: peer.nodeId);
          }
        }
      } on native.PeerError {
        // Offline or unreachable: the next pass tries again.
      }
    }
  }

  Future<bool> syncWith(String peerId) async {
    final config = await peerConfig(peerId);
    // A sync against a peer that dropped off the network used to sit for
    // ~49 s on its first request (the loopback port accepts; the tunnel
    // behind it waits). One short probe first keeps the poll loop quick.
    if (!await _reachable(config)) return false;
    final ok = await syncPeer(config);
    if (ok) await _markSynced(peerId);
    return ok;
  }

  /// Records a finished exchange with [peerId] and refreshes an open Devices
  /// page, which otherwise kept showing "Not synced yet".
  Future<void> _markSynced(String peerId) async {
    String? route;
    try {
      route = await native.p2pPeerRoute(peerId);
    } catch (_) {
      // The route is a detail; the time is what the page needs.
    }
    await savePeers([
      for (final peer in peers())
        peer.nodeId == peerId
            ? peer.copyWith(
                lastSyncAt: DateTime.now().toUtc(),
                lastRoute: route,
              )
            : peer,
    ]);
    notifyListeners();
  }

  void _servedSoon(String peerId) {
    _servedTimers[peerId]?.cancel();
    _servedTimers[peerId] = Timer(const Duration(seconds: 3), () {
      _servedTimers.remove(peerId);
      if (running) unawaited(_markSynced(peerId));
    });
  }

  /// The sync config of the device a conflict came from, for resolving it,
  /// or null when P2P is off or the device is not reachable. A null
  /// [peerId] means an untagged record: the only paired device, if there is
  /// exactly one.
  Future<NextcloudConfig?> configForConflict(String? peerId) async {
    if (!running) return null;
    final paired = peers();
    final id = peerId ?? (paired.length == 1 ? paired.single.nodeId : null);
    if (id == null || !paired.any((peer) => peer.nodeId == id)) return null;
    try {
      final config = await peerConfig(id);
      return await _reachable(config) ? config : null;
    } on Object {
      return null;
    }
  }

  Future<NextcloudConfig> peerConfig(String peerId) async {
    final port = _openPorts[peerId] ??= await native.p2pOpenPeerPort(peerId);
    return NextcloudConfig(
      serverUrl: 'http://127.0.0.1:$port${VaultDavServer.rootPath}',
      username: _nodeId!,
      password: _secrets[peerId] ?? '',
      kind: 'peer',
      peerId: peerId,
    );
  }

  /// Any HTTP answer from the peer's DAV root within [probeTimeout], even a
  /// 401 or 405, means the tunnel reaches it.
  Future<bool> _reachable(NextcloudConfig config) async {
    final client = HttpClient()..connectionTimeout = probeTimeout;
    try {
      final request = await client
          .openUrl('OPTIONS', Uri.parse(config.serverUrl))
          .timeout(probeTimeout);
      final response = await request.close().timeout(probeTimeout);
      await response.drain<void>().timeout(probeTimeout);
      return true;
    } on IOException {
      return false;
    } on TimeoutException {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// How long a peer may take to answer before this pass skips it.
  static const probeTimeout = Duration(seconds: 6);

  Future<bool> _notify(String peerId) async {
    final config = await peerConfig(peerId);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.postUrl(
        Uri.parse(config.serverUrl).replace(path: '/tylog-notify'),
      );
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Basic ${base64Encode(utf8.encode('${config.username}:${config.password}'))}',
      );
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      await response.drain<void>();
      return response.statusCode == HttpStatus.noContent;
    } on IOException {
      return false;
    } on TimeoutException {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// Whether this device runs the sync with [peerId] (and so records the
  /// pair's conflicts); the other side only serves its vault.
  bool leads(String peerId) => _leads(peerId);

  bool _leads(String peerId) => (_nodeId ?? '').compareTo(peerId) < 0;

  String _secretKey(String peerId) => 'p2p-dav-$vaultId-$peerId';

  String _shareSecretKey(String peerId) => 'p2p-share-$vaultId-$peerId';

  static String _secretFor(String code) =>
      sha256.convert(utf8.encode('tylog-dav:$code')).toString();

  static String _deviceName() {
    String? host;
    try {
      host = Platform.localHostname;
    } catch (_) {}
    // Android and iOS report "localhost", which names no device in a list.
    if (host != null && host.isNotEmpty && host != 'localhost') return host;
    if (Platform.isAndroid) return 'Android device';
    if (Platform.isIOS) return 'iPhone or iPad';
    return Platform.operatingSystem;
  }

  static Future<Uint8List> _nodeKey() async {
    final stored = await _secure.read(key: _nodeKeyName);
    if (stored != null) {
      final bytes = base64Decode(stored);
      if (bytes.length == 32) return bytes;
    }
    final random = Random.secure();
    final key = Uint8List.fromList(
      List.generate(32, (_) => random.nextInt(256)),
    );
    await _secure.write(key: _nodeKeyName, value: base64Encode(key));
    return key;
  }

  @override
  void dispose() {
    unawaited(stop());
    super.dispose();
  }
}
