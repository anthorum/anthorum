import 'dart:convert';
import 'dart:io';

import 'package:anthorum_ui/folder_secrets.dart';
import 'package:anthorum_ui/secure_storage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Removing the Anthorum password never loses a saved password (AUD.9).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('folder-secrets');
    FolderSecrets.system = '${dir.path}/System';
    KeychainFallback.directory = '${dir.path}/machine';
    KeychainFallback.reset();
    // The Mac build: the keychain refuses everything.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          channel,
          (call) async => throw PlatformException(code: 'refused'),
        );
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

  test('with a keychain that refuses, every password moves home', () async {
    await storage.write(key: 'before', value: 'sk-1');
    await FolderSecrets.turnOn('horse battery');
    expect(FolderSecrets.saved('before'), 'sk-1');

    // A copied folder on a new computer: only the folder has the passwords.
    File('${dir.path}/machine/secrets.json').deleteSync();
    KeychainFallback.reset();
    FolderSecrets.reset();
    expect(await FolderSecrets.unlock('horse battery'), isTrue);

    expect(await FolderSecrets.turnOff('wrong'), isFalse);
    expect(await FolderSecrets.turnOff('horse battery'), isTrue);
    expect(FolderSecrets.isOn, isFalse);
    expect(await storage.read(key: 'before'), 'sk-1');
    KeychainFallback.reset();
    expect(await storage.read(key: 'before'), 'sk-1');
  });

  test('a password saved while the folder was locked stays', () async {
    await storage.write(key: 'server', value: 'sk-1');
    await FolderSecrets.turnOn('horse battery');
    FolderSecrets.reset();
    await storage.write(key: 'server', value: 'sk-2');

    expect(await FolderSecrets.turnOff('horse battery'), isTrue);
    expect(await storage.read(key: 'server'), 'sk-2');
    KeychainFallback.reset();
    expect(await storage.read(key: 'server'), 'sk-2');
  });

  test('what this computer cannot keep stays locked in the folder', () async {
    await storage.write(key: 'only', value: 'sk-1');
    await FolderSecrets.turnOn('horse battery');
    // Nothing can be written here any more: a file where the folder was.
    Directory('${dir.path}/machine').deleteSync(recursive: true);
    File('${dir.path}/machine').writeAsStringSync('');
    KeychainFallback.reset();

    await expectLater(FolderSecrets.turnOff('horse battery'), throwsStateError);
    expect(FolderSecrets.isOn, isTrue);
    expect(FolderSecrets.saved('only'), 'sk-1');
  });

  test('an unreadable secrets.json is kept beside the new one', () async {
    final file = File('${dir.path}/machine/secrets.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{"old":"sk-1"');
    await storage.write(key: 'new', value: 'sk-2');
    expect(jsonDecode(file.readAsStringSync()), {'new': 'sk-2'});
    final kept = file.parent.listSync().whereType<File>().where(
      (f) => f.path.contains('.corrupt'),
    );
    expect(kept.single.readAsStringSync(), '{"old":"sk-1"');
  });
}
