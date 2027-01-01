import 'package:anthorum/p2p/bluetooth_sync.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// An Android phone's side of `org.anthorum.app/bluetooth`.
class FakeBluetooth {
  bool supported = true;
  bool chosen = false;
  bool granted = true;
  bool on = true;
  bool locationOff = false;
  String? fault;
  List<Map<String, Object?>> links = const [];
  Map<String, Map<String, Object?>> speeds = const {};

  int asked = 0;
  final fasterFor = <String>[];

  /// While it runs, the own id and the paired ones: `a: b c`.
  String? running;

  static const _codec = StandardMethodCodec();
  static TestDefaultBinaryMessenger get _messenger =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  /// The app's side, talking to this phone until the test ends.
  BluetoothSync sync() {
    _messenger.setMockMethodCallHandler(BluetoothSync.channel, _answer);
    addTearDown(
      () => _messenger.setMockMethodCallHandler(BluetoothSync.channel, null),
    );
    return BluetoothSync(android: true);
  }

  Future<void> tell(String method, [String? argument]) =>
      _messenger.handlePlatformMessage(
        BluetoothSync.channel.name,
        _codec.encodeMethodCall(MethodCall(method, argument)),
        (_) {},
      );

  Future<Object?> _answer(MethodCall call) async {
    switch (call.method) {
      case 'choose':
        chosen = call.arguments as bool;
      case 'ask':
        asked++;
      case 'run':
        final data = call.arguments as Map<Object?, Object?>;
        if (granted) {
          running =
              '${data['self']}: ${(data['peers']! as List<Object?>).join(' ')}';
        }
      case 'stop':
        running = null;
      case 'faster':
        fasterFor.add(call.arguments as String);
        return true;
    }
    return !supported
        ? {'supported': false}
        : {
            'supported': true,
            'chosen': chosen,
            'granted': granted,
            'on': on,
            'locationOff': locationOff,
            'links': links,
            'speeds': speeds,
            'fault': fault,
          };
  }
}
