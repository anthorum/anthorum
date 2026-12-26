import 'dart:async';

import 'package:anthorum/p2p/p2p_node.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:typst_flutter/src/rust/frb_generated.dart';
import 'package:typst_flutter/typst_flutter.dart' show PairedPeer;

class _Host implements P2pVaultHost {
  @override
  String get vaultId => 'journal';
  @override
  VaultDavServer? get davServer => null;
  @override
  Iterable<String> get allowedPeers => const [];
  @override
  Future<void> paired(PairedPeer peer) async {}
}

/// A native node whose stream of paired devices behaves like the real one:
/// it waits for the next message and ends only when the node stops.
class _Native implements RustLibApi {
  var starts = 0;
  var stops = 0;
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
      _messages = StreamController<PairedPeer>();
      return Future.value('node');
    }
    if (name.contains('StopNode')) {
      stops++;
      unawaited(_messages!.close());
      return Future<void>.value();
    }
    if (name.contains('PairedEvents')) return _events();
    if (name.contains('SetPairedPeers')) return null;
    return super.noSuchMethod(call);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'the node stops while it waits for devices to pair, and starts again',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final native = _Native();
      RustLib.initMock(api: native);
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
}
