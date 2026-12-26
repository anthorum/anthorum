import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Runs the rest of the test as on macOS and returns what the app asks the
/// system to keep awake for.
List<String> recordAwakeCalls({bool fail = false}) {
  const channel = MethodChannel('org.anthorum.app/awake');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <String>[];
  debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
  messenger.setMockMethodCallHandler(channel, (call) async {
    calls.add([call.method, ?call.arguments].join(' '));
    if (fail) throw PlatformException(code: 'no');
    return null;
  });
  addTearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });
  return calls;
}
