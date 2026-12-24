import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum/live/live_link.dart';
import 'package:anthorum/p2p/vault_dav_server.dart';
import 'package:anthorum_core/storage.dart';
import 'package:flutter_test/flutter_test.dart';

/// A device: its vault's server and its link. `ccc` is a share recipient.
class _Device {
  _Device(this.id, Directory dir) {
    link = LiveLink(selfId: () => id);
    server = VaultDavServer(
      storage: LocalVaultStorage(dir),
      authorize: (user, password) => password == 'secret-$user',
      shareAccess: (user) => user == 'ccc' ? {'share'} : null,
      onLive: (from, socket) => link.attach(from, socket),
    );
  }

  final String id;
  late final LiveLink link;
  late final VaultDavServer server;

  Future<WebSocket> open(_Device other, {String? user, String? password}) {
    final name = user ?? id;
    final basic = base64Encode(
      utf8.encode('$name:${password ?? 'secret-$name'}'),
    );
    return WebSocket.connect(
      'ws://127.0.0.1:${other.server.port}${VaultDavServer.livePath}',
      headers: {HttpHeaders.authorizationHeader: 'Basic $basic'},
    );
  }

  Future<void> dial(_Device other) async =>
      link.attach(other.id, await open(other), dialed: true);
}

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 100));

Matcher _status(int code) => throwsA(
  isA<WebSocketException>().having((e) => e.httpStatusCode, 'status', code),
);

void main() {
  late Directory dir;
  late _Device a;
  late _Device b;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('live_link');
    a = _Device('aaa', dir);
    b = _Device('bbb', dir);
    await a.server.start();
    await b.server.start();
  });

  tearDown(() async {
    await a.link.close();
    await b.link.close();
    await a.server.close();
    await b.server.close();
    await dir.delete(recursive: true);
  });

  test('a message passes both ways', () async {
    final atA = a.link.messages.first;
    final atB = b.link.messages.first;
    await a.dial(b);
    await _settle();
    expect(a.link.connected, {'bbb'});
    expect(b.link.connected, {'aaa'});

    a.link.send(
      LiveMessage(
        kind: 'update',
        note: 'notes/a.typ',
        bytes: Uint8List.fromList([1, 2, 3]),
      ),
    );
    b.link.send(
      const LiveMessage(
        kind: 'caret',
        note: 'notes/a.typ',
        data: {'offset': 4, 'name': 'Phone'},
      ),
      to: 'aaa',
    );

    final (fromA, update) = await atB;
    expect(fromA, 'aaa');
    expect((update.kind, update.note), ('update', 'notes/a.typ'));
    expect(update.bytes, [1, 2, 3]);
    final (fromB, caret) = await atA;
    expect(fromB, 'bbb');
    expect(caret.data, {'offset': 4, 'name': 'Phone'});
    expect(caret.bytes, isNull);
  });

  test('a wrong password gets 401, a share recipient 403', () async {
    await expectLater(a.open(b, password: 'no'), _status(401));
    await expectLater(a.open(b, user: 'ccc'), _status(403));
    expect(b.link.connected, isEmpty);
  });

  test('without onLive the path is 404', () async {
    b.server.onLive = null;
    await expectLater(a.open(b), _status(404));
  });

  for (final aFirst in [true, false]) {
    test(
      'two sockets end as one (${aFirst ? 'a' : 'b'} dials first)',
      () async {
        await (aFirst ? a.dial(b) : b.dial(a));
        await _settle();
        await (aFirst ? b.dial(a) : a.dial(b));
        await _settle();
        expect(a.link.connected, {'bbb'});
        expect(b.link.connected, {'aaa'});
        final atA = a.link.messages.first;
        final atB = b.link.messages.first;
        a.link.send(const LiveMessage(kind: 'open', note: 'a', digest: 'x'));
        b.link.send(const LiveMessage(kind: 'close', note: 'b'));
        expect((await atB).$2.digest, 'x');
        expect((await atA).$2.kind, 'close');
      },
    );
  }

  test('a bad or too large frame closes the socket', () async {
    for (final frame in <Object>[
      'text',
      Uint8List.fromList([0, 0, 0, 9]),
      Uint8List(LiveLink.maxBytes + 1),
    ]) {
      final socket = await a.open(b);
      final done = socket.drain<void>();
      await _settle();
      expect(b.link.connected, {'aaa'});
      socket.add(frame);
      await done;
      await _settle();
      expect(b.link.connected, isEmpty);
    }
  });

  test('a socket that closes leaves connected', () async {
    final changes = <Set<String>>[];
    b.link.connectedChanges.listen(changes.add);
    await a.dial(b);
    await _settle();
    a.link.disconnect();
    await _settle();
    expect(b.link.connected, isEmpty);
    expect(changes, [
      {'aaa'},
      <String>{},
    ]);
  });
}
