import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/nextcloud_sync/vault_hint.dart';
import 'package:anthorum/p2p/peer_entry.dart';
import 'package:anthorum/widgets/sync_dashboard.dart';
import 'package:anthorum_core/anthorum_core.dart' show LocalVaultStorage;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _cloud = NextcloudConfig(
  serverUrl: 'https://cloud.example.org',
  username: 'owner',
  password: 'app-password',
  remoteFolder: 'TyLogVault',
);

SyncDashboardData _data({NextcloudHint? hint, String? via}) =>
    SyncDashboardData(
      storageName: 'Vault',
      storageLocation: 'App storage',
      cloud: null,
      syncing: false,
      vaultOpen: true,
      desktopManaged: false,
      storageHealthy: true,
      conflicts: const [],
      events: const [],
      pairedDevices: 3,
      cloudHint: hint,
      cloudVia: via,
    );

Widget _screen(SyncDashboardData data) => MaterialApp(
  home: SyncDashboardScreen(
    load: () async => data,
    onSync: () async {},
    onConfigure: () async => true,
    onResolve: (_) async {},
    onResolveAll: (_) async {},
    onCopyDiagnostics: () async {},
    onDevices: () async {},
  ),
);

void main() {
  late Directory root;
  late LocalVaultStorage storage;

  setUp(() {
    root = Directory.systemTemp.createTempSync('nextcloud-hint');
    storage = LocalVaultStorage(root);
  });

  tearDown(() => root.deleteSync(recursive: true));

  test('the hint carries the server but never the password', () async {
    expect(
      await writeNextcloudHint(
        storage,
        _cloud,
        deviceName: 'MacBook',
        nodeId: 'node-mac',
      ),
      isTrue,
    );
    final text = File('${root.path}/$nextcloudHintPath').readAsStringSync();
    expect(text, isNot(contains('app-password')));
    expect(jsonDecode(text), {
      'schema': 1,
      'serverUrl': 'https://cloud.example.org',
      'username': 'owner',
      'remoteFolder': 'TyLogVault',
      'device': 'MacBook',
      'nodeId': 'node-mac',
    });

    final hint = (await readNextcloudHint(storage))!;
    expect(hint.host, 'cloud.example.org');
    final form = hint.toConfig();
    expect(form.serverUrl, _cloud.serverUrl);
    expect(form.username, 'owner');
    expect(form.remoteFolder, 'TyLogVault');
    expect(form.password, isEmpty);
    expect(form.isReady, isFalse, reason: 'sign-in still asks the password');
  });

  test('an unchanged hint is not written again', () async {
    await writeNextcloudHint(storage, _cloud, deviceName: 'MacBook');
    expect(
      await writeNextcloudHint(storage, _cloud, deviceName: 'MacBook'),
      isFalse,
    );
  });

  test('a second device on the same server leaves the hint alone', () async {
    await writeNextcloudHint(
      storage,
      _cloud,
      deviceName: 'MacBook',
      nodeId: 'node-mac',
    );
    expect(
      await writeNextcloudHint(
        storage,
        _cloud,
        deviceName: 'Phone',
        nodeId: 'node-phone',
      ),
      isFalse,
    );
    expect((await readNextcloudHint(storage))!.deviceName, 'MacBook');
    // The phone was given the address with a "/" at the end (26 Dec 2026): the
    // two devices rewrote the file at every sync.
    expect(
      await writeNextcloudHint(
        storage,
        NextcloudConfig(
          serverUrl: '${_cloud.serverUrl}/',
          username: _cloud.username,
          password: _cloud.password,
          remoteFolder: _cloud.remoteFolder,
          kind: _cloud.kind,
        ),
        deviceName: 'Phone',
        nodeId: 'node-phone',
      ),
      isFalse,
    );
    expect((await readNextcloudHint(storage))!.deviceName, 'MacBook');
    // The recording device's own new id is still written.
    expect(
      await writeNextcloudHint(
        storage,
        _cloud,
        deviceName: 'MacBook',
        nodeId: 'node-mac-2',
      ),
      isTrue,
    );
  });

  test('a paired device or plain WebDAV writes no hint', () async {
    const peer = NextcloudConfig(
      serverUrl: 'http://127.0.0.1:4000',
      username: 'peer',
      password: 'secret',
      remoteFolder: '',
      kind: 'peer',
      peerId: 'node-pc',
    );
    expect(await writeNextcloudHint(storage, peer), isFalse);
    expect(await readNextcloudHint(storage), isNull);
  });

  test('an unreadable hint reads as none', () async {
    Directory('${root.path}/_system/settings').createSync(recursive: true);
    File('${root.path}/$nextcloudHintPath').writeAsStringSync('{oops');
    expect(await readNextcloudHint(storage), isNull);
  });

  test('the writer is named when it is a paired device', () {
    const hint = NextcloudHint(
      serverUrl: 'https://cloud.example.org',
      username: 'owner',
      remoteFolder: 'TyLogVault',
      deviceName: 'ana-mac',
      nodeId: 'node-mac',
    );
    final paired = [
      PeerEntry(nodeId: 'node-pc', name: 'Studio PC', pairedAt: DateTime(2026)),
      PeerEntry(nodeId: 'node-mac', name: 'MacBook', pairedAt: DateTime(2026)),
    ];
    expect(cloudHintVia(hint, paired), 'MacBook');
    expect(cloudHintVia(hint, paired.take(1)), isNull);
  });

  testWidgets('a vault set up elsewhere names the server and the route', (
    tester,
  ) async {
    await tester.pumpWidget(
      _screen(
        _data(
          hint: const NextcloudHint(
            serverUrl: 'https://cloud.example.org',
            username: 'owner',
            remoteFolder: 'TyLogVault',
            nodeId: 'node-mac',
          ),
          via: 'MacBook',
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('Nextcloud on cloud.example.org'), findsOneWidget);
    expect(
      find.text(
        'Edits reach it through MacBook. Sign in to sync here directly.',
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining('Nextcloud is set up on MacBook'),
      findsOneWidget,
    );
    expect(find.text('Set up Nextcloud'), findsNothing);
  });

  testWidgets('without a hint the card still says not configured', (
    tester,
  ) async {
    await tester.pumpWidget(_screen(_data()));
    await tester.pump();
    await tester.pump();
    expect(find.text('Set up Nextcloud'), findsOneWidget);
  });

  testWidgets('the set-up window is not a running sync', (tester) async {
    final window = Completer<bool>();
    await tester.pumpWidget(
      MaterialApp(
        home: SyncDashboardScreen(
          load: () async => _data(),
          onSync: () async {},
          onConfigure: () => window.future,
          onResolve: (_) async {},
          onResolveAll: (_) async {},
          onCopyDiagnostics: () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Set up Nextcloud'));
    await tester.pump();
    expect(find.text('Syncing…'), findsNothing);
    window.complete(false);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });
}
