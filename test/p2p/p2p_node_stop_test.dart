import 'dart:async';
import 'dart:io';

import 'package:anthorum/p2p/pair_secrets.dart';
import 'package:anthorum/p2p/p2p_node.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:typst_flutter/src/rust/frb_generated.dart';
import 'package:typst_flutter/typst_flutter.dart' show PairedPeer;

class _Host implements P2pVaultHost {
  _Host([this.allowedPeers = const []]);

  @override
  String get vaultId => 'journal';
  @override
  VaultDavServer? get davServer => null;
  @override
  final Iterable<String> allowedPeers;
  @override
  Future<void> paired(PairedPeer peer) async {}
}

/// A native node whose stream of paired devices behaves like the real one:
/// it waits for the next message and ends only when the node stops.
class _Native implements RustLibApi {
  var starts = 0;
  var stops = 0;

  /// While set, the node does not come up until it completes.
  Completer<void>? slow;

  /// While set, the node does not start and says this.
  Object? fault;

  /// While set, the node does not go down until it completes.
  Completer<void>? slowStop;
  StreamController<PairedPeer>? _messages;

  Stream<PairedPeer> _events() async* {
    await for (final peer in _messages!.stream) {
      yield peer;
    }
  }

  @override
  dynamic noSuchMethod(Invocation call) {
    final name = '${call.memberName}';
    if (name.contains('StartNode')) {
      starts++;
      if (fault case final fault?) return Future<String>.error(fault);
      _messages = StreamController<PairedPeer>();
      return slow == null
          ? Future.value('node')
          : slow!.future.then((_) => 'node');
    }
    if (name.contains('StopNode')) {
      stops++;
      unawaited(_messages!.close());
      return slowStop?.future ?? Future<void>.value();
    }
    if (name.contains('PairedEvents')) return _events();
    if (name.contains('SetPairedPeers')) return null;
    return super.noSuchMethod(call);
  }
}

final written = <String>[];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final native = _Native();
  setUpAll(() => RustLib.initMock(api: native));
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    native
      ..starts = 0
      ..stops = 0
      ..slow = null
      ..slowStop = null;
    P2pNode.patience = const Duration(milliseconds: 100);
    addTearDown(() => P2pNode.patience = const Duration(seconds: 20));
  });

  test(
    'the node stops while it waits for devices to pair, and starts again',
    () async {
      final node = P2pNode.instance;
      final host = _Host();
      for (var round = 1; round <= 2; round++) {
        expect(await node.attach(host), 'node');
        await node.detach(host).timeout(const Duration(seconds: 5));
        expect(node.running, isFalse);
        expect((native.starts, native.stops), (round, round));
      }
    },
  );

  test(
    'a node that does not come up says so, and can be tried again',
    () async {
      final node = P2pNode.instance;
      final host = _Host();
      final slow = native.slow = Completer<void>();
      expect(
        await node.attach(host).timeout(const Duration(seconds: 5)),
        isNull,
      );
      expect(node.unavailable, P2pNode.noAnswer);
      await node.detach(host).timeout(const Duration(seconds: 5));

      // Still stuck: no second node beside the first.
      expect(
        await node.attach(host).timeout(const Duration(seconds: 5)),
        isNull,
      );
      expect(native.starts, 1);

      // It came up after all: taken down, then started for this vault.
      slow.complete();
      native.slow = null;
      expect(await node.attach(host), 'node');
      expect((native.starts, native.stops), (2, 1));
      expect(node.unavailable, isNull);
      await node.detach(host);
    },
  );

  test('a node that does not start says in plain words what to do', () async {
    final node = P2pNode.instance;
    final host = _Host();
    native.fault = ArgumentError('no library');
    addTearDown(() => native.fault = null);
    expect(await node.attach(host), isNull);
    expect(
      node.unavailable,
      'Connecting devices did not start. Close Anthorum completely and open '
      'it, then try again.',
    );
    await node.detach(host);
  });

  test('a node that does not go down keeps nobody waiting', () async {
    final node = P2pNode.instance;
    final host = _Host();
    await node.attach(host);
    final slow = native.slowStop = Completer<void>();
    await node.detach(host).timeout(const Duration(seconds: 5));
    expect(node.running, isFalse);
    slow.complete();
    native.slowStop = null;
    expect(await node.attach(host), 'node');
    await node.detach(host);
  });

  test('a password store that fails does not give a new identity', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (call) async {
            if (call.method == 'write') written.add('${call.arguments['key']}');
            throw PlatformException(code: 'locked');
          },
        );
    final before = FlutterSecureStoragePlatform.instance;
    FlutterSecureStoragePlatform.instance = MethodChannelFlutterSecureStorage();
    addTearDown(() => FlutterSecureStoragePlatform.instance = before);
    final node = P2pNode.instance;
    final host = _Host(['peer']);
    expect(await node.attach(host), isNull);
    expect(node.unavailable, P2pNode.noKey);
    expect(native.starts, 0);
    expect(written, isEmpty);
    await node.detach(host);

    // Only a paused or closed vault has devices: they know this one too.
    final folder = Directory.systemTemp.createTempSync('p2p');
    addTearDown(() => folder.deleteSync(recursive: true));
    P2pNode.keyMadeFolder = folder.path;
    addTearDown(() => P2pNode.keyMadeFolder = null);
    File('${folder.path}/p2p-node-key-made').createSync();
    final closed = _Host();
    expect(await node.attach(closed), isNull);
    expect(node.unavailable, P2pNode.noKey);
    await node.detach(closed);
    P2pNode.keyMadeFolder = null;

    // Never paired: nobody knows this device, so pairing can start.
    final told = <String>[];
    PairSecrets.onFault = (doing, _) => told.add(doing);
    addTearDown(() => PairSecrets.onFault = null);
    final first = _Host();
    expect(await node.attach(first), isNotNull);
    expect(native.starts, 1);
    // After a restart the others would not know it.
    expect(told, ['keep the key of a connection']);
    // A key that is there and could not be read is not written over.
    expect(written, isEmpty);
    await node.detach(first);
  });
}
