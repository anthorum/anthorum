// Feature: p2p
import 'dart:async';
import 'dart:io';

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A Bluetooth link to one paired phone.
class BluetoothLink {
  const BluetoothLink({required this.classic, required this.speed, this.at});

  /// Classic Bluetooth, the faster kind; else Low Energy.
  final bool classic;

  /// Measured bytes per second; 0 before anything went over it.
  final int speed;

  /// When [speed] was measured; null for a link that is open now.
  final DateTime? at;

  /// The largest file that goes over it, some ten seconds or a minute long.
  /// Larger ones wait for a network.
  int get largestFile => classic ? 20 * 1024 * 1024 : 512 * 1024;

  static BluetoothLink _from(Map<Object?, Object?> data) => BluetoothLink(
    classic: data['kind'] == 'classic',
    speed: (data['speed'] as num?)?.toInt() ?? 0,
    at: switch (data['at']) {
      final int millis => DateTime.fromMillisecondsSinceEpoch(millis),
      _ => null,
    },
  );
}

/// Sync with paired phones nearby over Bluetooth, without any network
/// (Android; the work is in BluetoothSync.kt). The device tunnel takes the link
/// for one more way to the phone, so the sync itself, its conflict rules and
/// its encryption are those of every other connection. Only paired devices get
/// a link.
class BluetoothSync extends ChangeNotifier {
  BluetoothSync({bool? android}) : _android = android ?? Platform.isAndroid;

  static BluetoothSync instance = BluetoothSync();

  static const channel = MethodChannel('org.anthorum.app/bluetooth');

  final bool _android;
  Future<void>? _begun;
  Map<Object?, Object?> _state = const {};
  String? _self;
  bool _running = false;
  List<String> _peers = const [];
  final _linked = StreamController<String>.broadcast();

  /// Ids of paired phones a link has just opened to.
  Stream<String> get linked => _linked.stream;

  /// This phone can do it: Android 10 or later with Bluetooth.
  bool get supported => _state['supported'] == true;

  /// The person's switch.
  bool get chosen => _state['chosen'] == true;

  /// Android lets the app use Bluetooth.
  bool get granted => _state['granted'] == true;

  /// Bluetooth of the phone itself is on.
  bool get radioOn => _state['on'] == true;

  /// Android 10 and 11 find no phones while location is off.
  bool get locationOff => _state['locationOff'] == true;

  /// Something went wrong since the last link, such as calling out to phones.
  bool get faulty => _state['fault'] != null;

  /// The open links by node id.
  Map<String, BluetoothLink> get links => {
    for (final link in _state['links'] as List<Object?>? ?? const [])
      if (link case {'peer': final String peer})
        peer: BluetoothLink._from(link as Map<Object?, Object?>),
  };

  /// The last measured speed by node id, also of earlier runs.
  Map<String, BluetoothLink> get speeds => {
    for (final MapEntry(:key, :value)
        in (_state['speeds'] as Map<Object?, Object?>? ?? const {}).entries)
      if (key is String && value is Map<Object?, Object?>)
        key: BluetoothLink._from(value),
  };

  /// Reads what the phone says, and starts when nothing is missing any more:
  /// the permission can be given in Android's settings too.
  Future<void> refresh() async {
    await _begin();
    await _apply();
  }

  Future<void> _begin() => _begun ??= () {
    if (!_android) return Future<void>.value();
    channel.setMethodCallHandler(_told);
    return _call('state');
  }();

  Future<void> _told(MethodCall call) async {
    await _call('state');
    if (call.method == 'linked') _linked.add(call.arguments as String);
  }

  /// The switch. Turned on, Android asks for the permission and to turn
  /// Bluetooth on; what is still missing is said by the state.
  Future<void> choose(bool on) async {
    await _begin();
    await _call('choose', on, true);
    if (on) await _call('ask', null, true);
    await _apply(told: true);
  }

  /// The device tunnel runs as [self] and lets in [peers].
  Future<void> follow(String self, List<String> peers) async {
    _self = self;
    _peers = peers;
    await _begin();
    await _apply();
  }

  /// The device tunnel stopped.
  Future<void> leave() async {
    if (_self == null) return;
    _self = null;
    await _apply();
  }

  /// With [told] the person waits for it and hears of a fault.
  Future<void> _apply({bool told = false}) async {
    final self = _self;
    if (self != null && chosen && _peers.isNotEmpty) {
      _running = true;
      await _call('run', {'self': self, 'peers': _peers}, told);
    } else if (_running) {
      _running = false;
      await _call('stop', null, told);
    } else {
      await _call('state');
    }
  }

  /// Makes this phone visible for two minutes, so that [peerId] finds it with
  /// the faster kind of Bluetooth. Needed once for two phones. False when the
  /// person said no or the link is gone.
  Future<bool> faster(String peerId) async =>
      await channel.invokeMethod<bool>('faster', peerId) ?? false;

  Future<void> _call(
    String method, [
    Object? arguments,
    bool told = false,
  ]) async {
    if (!_android) return;
    try {
      final state = await channel.invokeMapMethod<Object?, Object?>(
        method,
        arguments,
      );
      if (state == null) return;
      _state = state;
      notifyListeners();
    } on MissingPluginException {
      // The background worker has no such channel, nor has a test.
    } on PlatformException catch (error, stack) {
      if (told) rethrow;
      unawaited(AppLog.instance?.record('bluetooth $method', error, stack));
    }
  }
}
