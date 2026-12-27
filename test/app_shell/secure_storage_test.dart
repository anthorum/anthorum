import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_ui/secure_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );

  test('a locked or missing keyring says only what is lost', () async {
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          throw PlatformException(
            code: 'KeyringLocked',
            message: 'no default keyring',
          );
        });
    const storage = SafeSecureStorage();
    expect(await storage.read(key: 'p2p-node-key'), isNull);
    // No keychain and no file for it here, as on a phone.
    await expectLater(
      storage.write(key: 'p2p-node-key', value: 'x'),
      throwsA(isA<SecretNotKept>()),
    );
    await storage.delete(key: 'p2p-node-key');
    // The second read: whether another place kept it.
    expect(calls, ['read', 'write', 'read', 'delete']);
  });

  test('a working keyring is passed through', () async {
    final store = <String, String>{};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          final args = (call.arguments as Map).cast<String, Object?>();
          final key = args['key'] as String;
          switch (call.method) {
            case 'write':
              store[key] = args['value'] as String;
            case 'read':
              return store[key];
            case 'delete':
              store.remove(key);
          }
          return null;
        });
    const storage = SafeSecureStorage();
    await storage.write(key: 'k', value: 'v');
    expect(await storage.read(key: 'k'), 'v');
    await storage.delete(key: 'k');
    expect(await storage.read(key: 'k'), isNull);
  });

  group('keychain fallback file', () {
    late Directory dir;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('keychain-fallback');
      KeychainFallback.directory = dir.path;
      KeychainFallback.reset();
    });

    tearDown(() {
      KeychainFallback.directory = null;
      KeychainFallback.reset();
      dir.deleteSync(recursive: true);
    });

    void refuseKeychain(List<String> calls) => TestDefaultBinaryMessengerBinding
        .instance
        .defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          // What the ad-hoc signed Mac build gets from the data
          // protection keychain.
          throw PlatformException(
            code: 'Unexpected security result code',
            message: 'A required entitlement isn\'t present.',
            details: -34018,
          );
        });

    test('a refused write is kept for the next launch', () async {
      refuseKeychain([]);
      const storage = SafeSecureStorage();
      await storage.write(key: 'nextcloud-password-v1', value: 'app-pass');
      await storage.write(key: 'p2p-node-key', value: 'node');

      // A new launch: nothing cached in memory.
      KeychainFallback.reset();
      expect(await storage.read(key: 'nextcloud-password-v1'), 'app-pass');
      expect(await storage.read(key: 'p2p-node-key'), 'node');

      final file = File('${dir.path}/secrets.json');
      expect(file.existsSync(), isTrue);
      if (!Platform.isWindows) {
        expect(file.statSync().mode & 0x3f, 0, reason: 'owner-only');
      }

      await storage.delete(key: 'nextcloud-password-v1');
      KeychainFallback.reset();
      expect(await storage.read(key: 'nextcloud-password-v1'), isNull);
      expect(await storage.read(key: 'p2p-node-key'), 'node');
    });

    test('a password that nothing took is told', () async {
      refuseKeychain([]);
      // A folder where the file should be: every write to it fails.
      Directory('${dir.path}/secrets.json').createSync();
      const storage = SafeSecureStorage();
      await expectLater(
        storage.write(key: 'nextcloud-password-v1', value: 'app-pass'),
        throwsA(isA<SecretNotKept>()),
      );
      expect(await storage.read(key: 'nextcloud-password-v1'), isNull);
    });

    test('an older password that can not be removed is told', () async {
      refuseKeychain([]);
      const storage = SafeSecureStorage();
      await storage.write(key: 'nextcloud-password-v1', value: 'old');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => null);
      // The keychain works again, the file with the older value is stuck: a
      // folder stands where it should go.
      File('${dir.path}/secrets.json').deleteSync();
      Directory('${dir.path}/secrets.json/x').createSync(recursive: true);
      await expectLater(
        storage.write(key: 'nextcloud-password-v1', value: 'new'),
        throwsA(isA<SecretNotKept>()),
      );
    });

    test('an older password in a file that can not be read is told', () async {
      refuseKeychain([]);
      const storage = SafeSecureStorage();
      await storage.write(key: 'nextcloud-password-v1', value: 'old');
      final saved = <String, String>{};
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            final args = (call.arguments as Map).cast<String, Object?>();
            if (call.method == 'write') {
              saved[args['key'] as String] = args['value'] as String;
            }
            return saved[args['key']];
          });
      // The next launch finds a folder in the file's place.
      KeychainFallback.reset();
      File('${dir.path}/secrets.json').deleteSync();
      Directory('${dir.path}/secrets.json').createSync();
      await expectLater(
        storage.write(key: 'nextcloud-password-v1', value: 'new'),
        throwsA(isA<SecretNotKept>()),
      );
    });

    test('a keychain that works again takes the entry over', () async {
      refuseKeychain([]);
      const storage = SafeSecureStorage();
      await storage.write(key: 'nextcloud-password-v1', value: 'old');

      final store = <String, String>{};
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            final args = (call.arguments as Map).cast<String, Object?>();
            final key = args['key'] as String;
            switch (call.method) {
              case 'write':
                store[key] = args['value'] as String;
              case 'read':
                return store[key];
              case 'delete':
                store.remove(key);
            }
            return null;
          });
      await storage.write(key: 'nextcloud-password-v1', value: 'new');
      KeychainFallback.reset();
      expect(await KeychainFallback.read('nextcloud-password-v1'), isNull);
      expect(await storage.read(key: 'nextcloud-password-v1'), 'new');
    });

    test('saves in a row all land', () async {
      refuseKeychain([]);
      const storage = SafeSecureStorage();
      await Future.wait([
        for (var i = 0; i < 10; i++)
          storage.write(key: 'peer-$i', value: 'secret-$i'),
      ]);
      KeychainFallback.reset();
      for (var i = 0; i < 10; i++) {
        expect(await storage.read(key: 'peer-$i'), 'secret-$i');
      }
    });
  });
}
