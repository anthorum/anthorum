// Phone bug 2026-12-15: tapping a web source in a note said "Couldn't open
// https://…" on Android 11+. `canLaunchUrl` answers false for https unless
// the manifest declares a matching <queries> intent, and the app asked it
// before launching. Now the link opens through `launchExternalUri`, which
// never asks, and the manifest declares the intents anyway.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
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

  test('an address typed without its scheme opens', () {
    expect('${externalUri(' example.org/a ')}', 'https://example.org/a');
    expect('${externalUri('ana@example.org')}', 'mailto:ana@example.org');
    expect('${externalUri('https://a.example')}', 'https://a.example');
    expect('${externalUri('tel:+351000')}', 'tel:+351000');
    expect('${externalUri('localhost:8080')}', 'https://localhost:8080');
    expect('${externalUri('tel:912000000')}', 'tel:912000000');
    expect('${externalUri('tel:112')}', 'tel:112');
    expect('${externalUri('geo:38.7,-9.1')}', 'geo:38.7,-9.1');
    expect('${externalUri('nas:80/a')}', 'https://nas:80/a');
    expect(externalUri(' '), isNull);
  });

  testWidgets('a link that opens nothing says so', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (inner) {
              context = inner;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/url_launcher'),
      (_) async => false,
    );
    await openExternalUrl(context, 'example.org');
    await tester.pump();
    expect(find.text('Could not open example.org'), findsOneWidget);
  });
}
