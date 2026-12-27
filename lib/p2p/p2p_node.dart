import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:typst_flutter/typst_flutter.dart' as native;

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/error_text.dart';
import 'pair_secrets.dart';
import 'vault_dav_server.dart';
import 'package:anthorum/stay_awake.dart';

/// One vault served through the node: its DAV server and the devices it lets
/// in. [P2pService] is the one implementation.
abstract interface class P2pVaultHost {
  String get vaultId;

  /// Null until the vault's service has built its server.
  VaultDavServer? get davServer;

  /// Node ids this vault lets through the tunnel.
  Iterable<String> get allowedPeers;

  /// A device paired with the code this vault showed.
  Future<void> paired(native.PairedPeer peer);
}

/// The app's one iroh node. The node key is app-wide, so a device has one
/// node id for every vault; the tunnel forwards to a single local port, and
/// this front server hands each request to the vault whose pairing secret it
/// carries. That lets closed vaults keep serving (and syncing) while another
/// vault is open.
class P2pNode {
  P2pNode._();

  static final instance = P2pNode._();

  static const _nodeKeyName = 'p2p-node-key';

  final _hosts = <String, P2pVaultHost>{};
  final _openPorts = <String, int>{};
  HttpServer? _front;
  String? _nodeId;
  StreamSubscription<native.PairedPeer>? _pairedEvents;
  Future<void>? _starting;

  /// The vault each open pairing code is for.
  final _codeOwners = <String, P2pVaultHost>{};

  static const notInBuild = 'This version cannot connect devices directly.';

  /// Why P2P is off on this device, or null while it runs.
  String? unavailable;

  String? get nodeId => _nodeId;
  bool get running => _nodeId != null;

  /// Adds [host] and starts the node if it is the first. Returns the node id,
  /// or null when P2P cannot run ([unavailable] says why).
  Future<String?> attach(P2pVaultHost host) async {
    _hosts[host.vaultId] = host;
    await (_starting ??= _start().whenComplete(() => _starting = null));
    if (running) refreshAllowed();
    return _nodeId;
  }

  /// Removes [host]; the node stops with the last one.
  Future<void> detach(P2pVaultHost host) async {
    if (!identical(_hosts[host.vaultId], host)) return;
    _hosts.remove(host.vaultId);
    _codeOwners.removeWhere((_, owner) => identical(owner, host));
    if (_hosts.isEmpty) {
      await _stop();
    } else if (running) {
      refreshAllowed();
    }
  }

  /// Lets in every device any attached vault allows.
  void refreshAllowed() {
    if (!running) return;
    native.p2pSetPairedPeers(
      {for (final host in _hosts.values) ...host.allowedPeers}.toList(),
    );
  }

  /// A one-time pairing code; the device that uses it is paired with [owner].
  Future<String> pairingCode(P2pVaultHost owner) async {
    final code = await native.p2pPairingCode();
    _codeOwners[code] = owner;
    return code;
  }

  /// This device's name, as other devices see it after pairing.
  String get deviceName => _deviceName();

  /// How [peerId] is reachable right now: `lan`, `direct`, `relay`, or
  /// `offline` (also while the node is off). Connects if needed, briefly.
  Future<String> peerRoute(String peerId) async {
    if (!running) return 'offline';
    try {
      return await native.p2pPeerRoute(peerId);
    } catch (_) {
      return 'offline';
    }
  }

  /// A loopback port that reaches [peerId]'s node.
  Future<int> openPort(String peerId) async =>
      _openPorts[peerId] ??= await native.p2pOpenPeerPort(peerId);

  /// Closes the port to [peerId] once no attached vault lets it in.
  Future<void> releasePort(String peerId) async {
    if (_hosts.values.any((host) => host.allowedPeers.contains(peerId))) {
      return;
    }
    if (_openPorts.remove(peerId) != null) {
      await native.p2pClosePeerPort(peerId);
    }
  }

  Future<void> _start() async {
    if (running) return;
    try {
      if (Platform.isAndroid) {
        final ready = await const MethodChannel(
          'org.anthorum.app/share',
        ).invokeMethod<bool>('initP2p');
        if (ready != true) {
          unavailable = notInBuild;
          return;
        }
        try {
          _phoneName = await const MethodChannel(
            'org.anthorum.app/share',
          ).invokeMethod<String>('deviceName');
        } catch (_) {}
      }
      if (Platform.isIOS) {
        try {
          _phoneName = await const MethodChannel(
            'org.anthorum.app/device',
          ).invokeMethod<String>('deviceName');
        } catch (_) {}
      }
      final front = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _front = front;
      front.listen((request) => unawaited(_route(request)));
      _nodeId = await native.p2pStart(
        await _nodeKey(),
        front.port,
        _deviceName(),
      );
      _pairedEvents = native.p2pPairedEvents().listen((peer) {
        final owner = _codeOwners.remove(peer.code);
        if (owner == null) return;
        unawaited(
          owner
              .paired(peer)
              .catchError(
                (Object error, StackTrace stack) => PairSecrets.fault(
                  'connect with ${peer.name}',
                  error,
                  stack,
                ),
              ),
        );
      });
      unavailable = null;
    } on Object catch (error, stack) {
      // Any fault, not only the node's own (the keystore, no free port): half
      // started, it would count as running and answer nobody.
      await _front?.close(force: true);
      _front = null;
      _nodeId = null;
      if (error is native.PeerError) {
        unavailable = error.kind == native.PeerErrorKind.notEnabled
            ? notInBuild
            : error.message;
      } else {
        unawaited(AppLog.instance?.record('p2p-start', error, stack));
        unavailable = errorText(error, doing: 'start direct device sync');
      }
    }
  }

  Future<void> _stop() async {
    // Not awaited: the native stream ends only when the node does, below, so
    // waiting for it here never came back and P2P stayed stuck.
    unawaited(_pairedEvents?.cancel());
    _pairedEvents = null;
    for (final peer in _openPorts.keys.toList()) {
      await native.p2pClosePeerPort(peer);
    }
    _openPorts.clear();
    if (running) await native.p2pStop();
    _nodeId = null;
    await _front?.close(force: true);
    _front = null;
  }

  /// Hands [request] to the vault whose credentials it carries.
  Future<void> _route(HttpRequest request) async {
    final server = routeFor(request, _hosts.values);
    if (server != null) {
      return StayAwake.during(
        'Transferring to a paired device',
        () => server.handle(request),
      );
    }
    final response = request.response;
    try {
      await request.drain<void>();
      response.statusCode = HttpStatus.unauthorized;
      response.headers.set('WWW-Authenticate', 'Basic realm="Anthorum"');
      await response.close();
    } on IOException {
      // The caller hung up before its answer.
    }
  }

  /// The server of the first vault that accepts [request]'s credentials.
  static VaultDavServer? routeFor(
    HttpRequest request,
    Iterable<P2pVaultHost> hosts,
  ) {
    for (final host in hosts) {
      final server = host.davServer;
      if (server != null && server.accepts(request)) return server;
    }
    return null;
  }

  /// The phone's own name (Android: Settings > About phone, else its model;
  /// iOS: the device name, or "iPhone"/"iPad" from iOS 16), read at start;
  /// both report "localhost" as their host name.
  static String? _phoneName;

  static String _deviceName() {
    final phone = _phoneName;
    if (phone != null && phone.isNotEmpty) return phone;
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
    final stored = await PairSecrets.read(_nodeKeyName);
    if (stored != null) {
      final bytes = base64Decode(stored);
      if (bytes.length == 32) return bytes;
    }
    final random = Random.secure();
    final key = Uint8List.fromList(
      List.generate(32, (_) => random.nextInt(256)),
    );
    // Not kept: this run works; after a restart the others don't know this one.
    await PairSecrets.write(_nodeKeyName, base64Encode(key));
    return key;
  }
}
