import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:anthorum_core/anthorum_core.dart' show AppPaths;
import 'package:anthorum_ui/secure_storage.dart' show keychainKey;
import 'package:path_provider/path_provider.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:typst_flutter/typst_flutter.dart' as native;

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/error_text.dart';
import 'bluetooth_sync.dart';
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

  /// A test puts its stand-in here.
  static P2pNode instance = P2pNode._();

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

  static const noAnswer =
      'Connecting devices did not start in time. Try again. If it stays like '
      'this, close Anthorum completely and open it.';

  static const noStart =
      'Connecting devices did not start. Close Anthorum completely and open '
      'it, then try again.';

  static const noKey =
      "This device's password store did not open, so devices cannot connect. "
      'Unlock it, then try again.';

  /// How long one step of the native node gets.
  @visibleForTesting
  static Duration patience = const Duration(seconds: 20);

  /// A step that was given up and still runs: nothing else starts beside it.
  Future<void>? _unfinished;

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
    final allowed = {
      for (final host in _hosts.values) ...host.allowedPeers,
    }.toList();
    native.p2pSetPairedPeers(allowed);
    unawaited(BluetoothSync.instance.follow(_nodeId!, allowed));
  }

  /// A one-time pairing code; the device that uses it is paired with [owner].
  /// Uses the [code] another device shows.
  Future<native.PairedPeer> pair(String code) => native.p2pPair(code);

  Future<String> pairingCode(P2pVaultHost owner) async {
    final code = await native.p2pPairingCode();
    _codeOwners[code] = owner;
    return code;
  }

  /// The page that showed [code] closed: whoever uses it now is not let in.
  /// The device finds that out from the refusal; the tunnel closes to it a
  /// little later.
  void retireCode(String code) {
    if (_codeOwners.remove(code) == null) return;
    Timer(const Duration(minutes: 1), refreshAllowed);
  }

  /// This device's name, as other devices see it after pairing.
  String get deviceName => _deviceName();

  /// How [peerId] is reachable right now: `lan`, `direct`, `relay`,
  /// `bluetooth`, or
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

  /// [work], but not for ever: every later start and stop waits for this one,
  /// so a step that never comes back would leave P2P dead without a word.
  /// [undo] takes back what comes after the limit all the same.
  Future<T> _limited<T>(Future<T> work, {Future<void> Function()? undo}) =>
      work.timeout(
        patience,
        onTimeout: () {
          late final Future<void> rest;
          Future<void> finish() async {
            try {
              await work;
              await undo?.call();
            } on Object catch (error, stack) {
              unawaited(AppLog.instance?.record('p2p-late', error, stack));
            }
            if (identical(_unfinished, rest)) _unfinished = null;
          }

          _unfinished = rest = finish();
          throw TimeoutException('The device connection gave no answer');
        },
      );

  Future<void> _start() async {
    if (running) return;
    try {
      if (_unfinished case final before?) await before.timeout(patience);
      if (Platform.isAndroid) {
        final ready = await _limited(
          const MethodChannel(
            'org.anthorum.app/share',
          ).invokeMethod<bool>('initP2p'),
        );
        if (ready != true) {
          unavailable = notInBuild;
          return;
        }
        try {
          _phoneName = await const MethodChannel('org.anthorum.app/share')
              .invokeMethod<String>('deviceName')
              .timeout(const Duration(seconds: 2));
        } catch (_) {}
      }
      if (Platform.isIOS) {
        try {
          _phoneName = await const MethodChannel('org.anthorum.app/device')
              .invokeMethod<String>('deviceName')
              .timeout(const Duration(seconds: 2));
        } catch (_) {}
      }
      final front = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _front = front;
      front.listen((request) => unawaited(_route(request)));
      final key = await _nodeKey();
      _nodeId = await _limited(
        native.p2pStart(key, front.port, _deviceName()),
        undo: native.p2pStop,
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
        unavailable = switch (error) {
          TimeoutException() => noAnswer,
          _KeyUnreadable() => noKey,
          _ => switch (errorCause(error)) {
            final cause? => 'Connecting devices did not start. $cause',
            null => noStart,
          },
        };
      }
    }
  }

  Future<void> _stop() async {
    // Not awaited: the native stream ends only when the node does, below, so
    // waiting for it here never came back and P2P stayed stuck.
    unawaited(_pairedEvents?.cancel());
    _pairedEvents = null;
    final wasRunning = running;
    final ports = _openPorts.keys.toList();
    _openPorts.clear();
    _nodeId = null;
    await BluetoothSync.instance.leave();
    try {
      for (final peer in ports) {
        await _limited(native.p2pClosePeerPort(peer));
      }
    } on Object catch (error, stack) {
      // Stopping the node closes them too.
      unawaited(AppLog.instance?.record('p2p-stop', error, stack));
    }
    if (wasRunning) {
      try {
        await _limited(native.p2pStop());
      } on Object catch (error, stack) {
        unawaited(AppLog.instance?.record('p2p-stop', error, stack));
      }
    }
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

  Future<Uint8List> _nodeKey() async {
    final (value: stored, :failed) = await PairSecrets.readOrSay(_nodeKeyName);
    // A new key here would replace the one that all paired devices know.
    // Where no device was ever paired, nobody knows one.
    final made = await _keyMade();
    if (failed &&
        (await made?.exists() == true ||
            _hosts.values.any((host) => host.allowedPeers.isNotEmpty))) {
      throw const _KeyUnreadable();
    }
    if (stored != null) {
      final bytes = base64Decode(stored);
      if (bytes.length == 32) {
        if (PairSecrets.kept(_nodeKeyName)) await _noteKeyMade(made);
        return bytes;
      }
    }
    final random = Random.secure();
    final key = Uint8List.fromList(
      List.generate(32, (_) => random.nextInt(256)),
    );
    if (failed) {
      // No sign of a paired device, but the devices of a paused or closed vault
      // may know a key made before that sign existed: it is not replaced.
      PairSecrets.writeForThisRun(_nodeKeyName, base64Encode(key));
      return key;
    }
    // Not kept: this run works; after a restart the others don't know this one.
    await _limited(PairSecrets.write(_nodeKeyName, base64Encode(key)));
    if (PairSecrets.kept(_nodeKeyName)) await _noteKeyMade(made);
    return key;
  }

  /// Says that this device has a key, without the key: devices of paused or
  /// closed vaults know it too, and only the open vaults can be asked. Null
  /// where the app has no folder of its own.
  static Future<File?> _keyMade() async {
    try {
      final tested = Platform.environment.containsKey('FLUTTER_TEST');
      if (keyMadeFolder == null && tested) return null;
      final folder =
          keyMadeFolder ??
          AppPaths.resolve()?.machine ??
          (await getApplicationSupportDirectory()).path;
      return File(
        '$folder/${keychainKey('p2p-node-key-made').replaceAll('/', '-')}',
      );
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('p2p-key-made', error, stack));
      return null;
    }
  }

  /// Tests never touch the real folder.
  @visibleForTesting
  static String? keyMadeFolder;

  static Future<void> _noteKeyMade(File? made) async {
    try {
      if (made == null || await made.exists()) return;
      await made.create(recursive: true);
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('p2p-key-made', error, stack));
    }
  }
}

/// The device's password store did not say which key the node has.
class _KeyUnreadable implements Exception {
  const _KeyUnreadable();
}
