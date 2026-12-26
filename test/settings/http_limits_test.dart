import 'dart:async';
import 'dart:io';

import 'package:anthorum/desktop_updater.dart';
import 'package:anthorum_ui/http_limits.dart';
import 'package:anthorum_openlabtwin/src/olt_client.dart';
import 'package:flutter_test/flutter_test.dart';

/// A server that takes the connection and then says nothing must not hold the
/// app for ever (AUD.23).
void main() {
  late ServerSocket server;
  late Directory dir;
  final open = <Socket>[];
  var answer = '';

  setUp(() async {
    HttpLimits.answer = HttpLimits.idle = const Duration(milliseconds: 300);
    dir = await Directory.systemTemp.createTemp('http_limits');
    server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((socket) {
      open.add(socket);
      socket.listen((_) => socket.write(answer), onError: (_) {});
    });
  });
  tearDown(() async {
    HttpLimits.answer = HttpLimits.idle = const Duration(seconds: 30);
    for (final socket in open) {
      socket.destroy();
    }
    open.clear();
    await server.close();
    await dir.delete(recursive: true);
  });

  /// Every request of [body] lands on the silent server, whatever its address.
  Future<T> onServer<T>(Future<T> Function() body) =>
      HttpOverrides.runZoned(body, createHttpClient: (_) => _toServer(server));

  final update = UpdateInfo(
    version: '9.9.9',
    notes: '',
    zipUrl: 'https://example.com/app.zip',
    digestUrl: 'https://example.com/app.zip.sha256',
    htmlUrl: '',
  );
  const half = 'HTTP/1.1 200 OK\r\ncontent-length: 100\r\n\r\nhalf';

  for (final (what, text) in [('says nothing', ''), ('stops halfway', half)]) {
    test('a server that $what ends a download', () async {
      answer = text;
      final target = File('${dir.path}/app.zip');
      await expectLater(
        onServer(
          () => downloadWithin(HttpClient(), Uri.parse(update.zipUrl), target),
        ).timeout(const Duration(seconds: 10)),
        throwsA(isA<HttpException>()),
      );
    });

    test('a server that $what ends the check of a download', () async {
      answer = text;
      final zip = File('${dir.path}/app.zip')..writeAsStringSync('zip');
      await expectLater(
        onServer(
          () => verifyDownloadedZip(zip, update, HttpClient()),
        ).timeout(const Duration(seconds: 10)),
        throwsA(isA<UpdateNotVerified>()),
      );
    });

    test('a server that $what ends an OpenLabTwin call', () async {
      answer = text;
      await expectLater(
        onServer(
          () => OltClient(store: _NoSession()).requestCode('a@example.com'),
        ).timeout(const Duration(seconds: 10)),
        throwsA(isA<HttpException>()),
      );
    });
  }

  test('a slow download that keeps coming is not cut off', () async {
    answer = '';
    unawaited(() async {
      while (open.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      open.first.write('HTTP/1.1 200 OK\r\ncontent-length: 5\r\n\r\n');
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 150));
        open.first.write('$i');
      }
    }());
    final target = File('${dir.path}/app.zip');
    await onServer(
      () => downloadWithin(HttpClient(), Uri.parse(update.zipUrl), target),
    );
    expect(await target.readAsString(), '01234');
  });
}

HttpClient _toServer(ServerSocket server) {
  final client = _Plain().createHttpClient(null);
  client.connectionFactory = (uri, proxyHost, proxyPort) =>
      Socket.startConnect(InternetAddress.loopbackIPv4, server.port);
  client.findProxy = (_) => 'DIRECT';
  return client;
}

class _Plain extends HttpOverrides {}

class _NoSession implements OltSessionStore {
  @override
  Future<String?> read() async => null;
  @override
  Future<void> write(String value) async {}
  @override
  Future<void> delete() async {}
}
