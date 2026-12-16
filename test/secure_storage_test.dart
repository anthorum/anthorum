import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/secure_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );

  test('a locked or missing keyring does not throw', () async {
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
    await storage.write(key: 'p2p-node-key', value: 'x');
    await storage.delete(key: 'p2p-node-key');
    expect(calls, ['read', 'write', 'delete']);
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
}
