// Phone bug 2026-12-15: tapping a web source in a note said "Couldn't open
// https://…" on Android 11+. `canLaunchUrl` answers false for https unless
// the manifest declares a matching <queries> intent, and the app asked it
// before launching. Now the link opens through `launchExternalUri`, which
// never asks, and the manifest declares the intents anyway.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/platform_file_actions.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a web link launches without asking canLaunch first', () async {
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.url_launcher_android.UrlLauncherApi.canLaunchUrl',
          (_) async {
            calls.add('canLaunch');
            return const StandardMessageCodec().encodeMessage(<Object?>[false]);
          },
        );
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          return call.method == 'launch';
        });
    final ok = await launchExternalUri(
      Uri.parse('https://blog.modelcontextprotocol.io/posts/2026-07-28/'),
    );
    expect(calls, isNot(contains('canLaunch')));
    expect(ok, isTrue);
  });

  test('the Android manifest can see browsers and mail apps', () {
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    final queries = RegExp(
      r'<queries>([\s\S]*?)</queries>',
    ).firstMatch(manifest)!.group(1)!;
    expect(queries, contains('android:scheme="https"'));
    expect(queries, contains('android:scheme="http"'));
    expect(queries, contains('android:scheme="mailto"'));
  });
}
