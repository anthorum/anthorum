import 'dart:convert';
import 'dart:io';

import 'package:anthorum/ai/api_keys.dart';
import 'package:anthorum_ui/folder_secrets.dart';
import 'package:anthorum_ui/secure_storage.dart';
import 'package:anthorum/widgets/settings/folder_lock_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Saved passwords when the computer's password store fails half way.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late Directory dir;
  late Map<String, String> store;
  late Set<String> refused;
  Object? details;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('passwords');
    FolderSecrets.system = '${dir.path}/System';
    KeychainFallback.directory = '${dir.path}/machine';
    KeychainFallback.reset();
    store = {};
    refused = {};
    details = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (refused.contains(call.method)) {
            throw PlatformException(code: 'refused', details: details);
          }
          final args = (call.arguments as Map).cast<String, Object?>();
          final key = args['key'] as String?;
          switch (call.method) {
            case 'write':
              store[key!] = args['value'] as String;
            case 'read':
              return store[key];
            case 'readAll':
              return store;
            case 'delete':
              store.remove(key);
          }
          return null;
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    FolderSecrets.system = null;
    FolderSecrets.reset();
    KeychainFallback.directory = null;
    KeychainFallback.reset();
    dir.deleteSync(recursive: true);
  });

  const storage = SafeSecureStorage();

  test('a new password the keychain refused wins over the old one', () async {
    await storage.write(key: 'k', value: 'old');
    refused = {'write'};
    await storage.write(key: 'k', value: 'new');
    expect(await storage.read(key: 'k'), 'new');
    refused = {};
    await storage.write(key: 'k', value: 'newer');
    expect(await storage.read(key: 'k'), 'newer');
  });

  test('turning the lock on says when the keychain did not answer', () async {
    refused = {'readAll'};
    expect(await FolderSecrets.turnOn('one'), isFalse);
    // The Mac build has no keychain of its own: nothing is missing.
    details = -34018;
    expect(await FolderSecrets.turnOn('one'), isTrue);
    refused = {};
    expect(await FolderSecrets.turnOn('one'), isTrue);
  });

  test('worker keys saved at once all land', () async {
    await Future.wait([
      for (var i = 0; i < 8; i++)
        mirrorWorkerKey('c$i', 'sk-$i', supportDir: dir.path),
    ]);
    expect(jsonDecode(File('${dir.path}/keys.json').readAsStringSync()), {
      for (var i = 0; i < 8; i++) 'c$i': 'sk-$i',
    });
  });

  testWidgets('a password change that fails says so', (tester) async {
    await tester.runAsync(() => FolderSecrets.turnOn('one'));
    await tester.pumpWidget(const MaterialApp(home: FolderLockPage()));
    // The locked key is gone from the folder.
    final key = File('${dir.path}/System/lock.key.age');
    await tester.tap(find.text('Anthorum password'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'one');
    await tester.enterText(fields.at(1), 'two');
    await tester.enterText(fields.at(2), 'two');
    key.writeAsStringSync('damaged');
    await tester.tap(find.text('Change').last);
    await tester.pump();
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    for (var i = 0; i < 20 && find.byType(SnackBar).evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    expect(
      find.textContaining('Could not change the password'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });
}
