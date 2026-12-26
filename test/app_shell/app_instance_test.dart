import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/login_start.dart';
import 'package:anthorum/open_requests.dart';
import 'package:anthorum_ui/secure_storage.dart';

/// A test copy beside the real desktop app (ANTHORUM_INSTANCE, the desktop
/// persona round) must keep its keychain entries, login start and open
/// inbox apart from the real app's.
void main() {
  const fleet = {'ANTHORUM_INSTANCE': 'fleet'};

  test('the real app keeps its keychain names, a test copy prefixes them', () {
    expect(keychainKey('p2p-node-key', {}), 'p2p-node-key');
    expect(keychainKey('p2p-node-key', fleet), 'instance-fleet/p2p-node-key');
    expect(appInstance({'ANTHORUM_INSTANCE': '  '}), isNull);
  });

  test('each copy sees only its own keychain entries', () {
    final all = {
      'nextcloud-password': 'real',
      'instance-fleet/nextcloud-password': 'test',
      'instance-other/x': 'y',
    };
    expect(keychainEntries(all, {}), {'nextcloud-password': 'real'});
    expect(keychainEntries(all, fleet), {'nextcloud-password': 'test'});
  });

  test('a test copy watches its own open inbox', () {
    expect(
      windowsOpenInbox({
        'LOCALAPPDATA': r'C:\Users\a\AppData\Local',
        'ANTHORUM_INSTANCE': 'fleet',
      }),
      r'C:\Users\a\AppData\Local\Anthorum\open-inbox-fleet',
    );
  });

  test('a test copy never sets the login start', () {
    expect(LoginStart.forPlatform(fleet), isNull);
  });

  test('a test never sets the login start of its own computer', () async {
    final home = Platform.environment['HOME'];
    final entries = [
      File('$home/Library/LaunchAgents/$macLoginAgentLabel.plist'),
      File(
        '${Platform.environment['XDG_CONFIG_HOME'] ?? '$home/.config'}'
        '/autostart/org.anthorum.app.desktop',
      ),
    ];
    final before = [for (final entry in entries) entry.existsSync()];
    final start = LoginStart.forPlatform({})!;
    await start.setEnabled(true);
    expect(await start.isEnabled(), isFalse);
    expect([for (final entry in entries) entry.existsSync()], before);
  });
}
