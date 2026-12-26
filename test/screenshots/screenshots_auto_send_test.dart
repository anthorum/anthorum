import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/screenshots_auto_send.dart';
import 'package:anthorum_core/storage.dart';

class _Phone extends ScreenshotsSource {
  _Phone(this.shots, {this.wifi = true, this.fits = 20});
  final List<PhoneScreenshot> shots;
  final bool wifi;

  /// How many go in one answer: fewer than asked for when they are big.
  final int fits;

  @override
  bool get available => true;

  @override
  Future<bool> onWifi() async => wifi;

  @override
  Future<List<PhoneScreenshot>> newerThan(
    int since, {
    int after = 0,
    int limit = 20,
  }) async => shots
      .where(
        (s) => s.added > since || after > 0 && s.added == since && s.id > after,
      )
      .take(fits < limit ? fits : limit)
      .toList();
}

PhoneScreenshot _shot(int added, {int? id}) => (
  id: id ?? added,
  name: 'Screenshot_${id ?? added}.png',
  added: added,
  bytes: Uint8List(1),
);

void main() {
  late VaultStorage space;
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('auto_send_');
    addTearDown(() => dir.delete(recursive: true));
    space = LocalVaultStorage(dir);
  });

  test('off sends nothing', () async {
    var asked = 0;
    final sent = await sendNewScreenshots(
      space: space,
      send: (files) async => asked += files.length,
      source: _Phone([_shot(5)]),
    );
    expect(sent, 0);
    expect(asked, 0);
  });

  test('on: only screenshots after the mark, then the mark moves', () async {
    await writeScreenshotsSend(
      space,
      const ScreenshotsSend(on: true, since: 10),
    );
    final names = <String>[];
    Future<int> send(List<(String, Uint8List)> files) async {
      names.addAll(files.map((f) => f.$1));
      return files.length;
    }

    final phone = _Phone([_shot(5), _shot(20), _shot(30)]);
    expect(
      await sendNewScreenshots(space: space, send: send, source: phone),
      2,
    );
    expect(names, ['Screenshot_20.png', 'Screenshot_30.png']);
    expect((await readScreenshotsSend(space)).since, 30);
    expect(
      await sendNewScreenshots(space: space, send: send, source: phone),
      0,
    );
  });

  test('not on Wi-Fi, or the owner offline: the mark stays', () async {
    await writeScreenshotsSend(
      space,
      const ScreenshotsSend(on: true, since: 10),
    );
    expect(
      await sendNewScreenshots(
        space: space,
        send: (files) async => files.length,
        source: _Phone([_shot(20)], wifi: false),
      ),
      0,
    );
    await expectLater(
      sendNewScreenshots(
        space: space,
        send: (_) async => throw const SocketException('offline'),
        source: _Phone([_shot(20)]),
      ),
      throwsA(isA<SocketException>()),
    );
    expect((await readScreenshotsSend(space)).since, 10);
  });

  test('big screenshots of one second all go, in parts', () async {
    await writeScreenshotsSend(
      space,
      const ScreenshotsSend(on: true, since: 10),
    );
    final names = <String>[];
    Future<int> check(int fits) => sendNewScreenshots(
      space: space,
      send: (files) async {
        names.addAll(files.map((f) => f.$1));
        return files.length;
      },
      source: _Phone([
        for (var id = 1; id <= 12; id++) _shot(20, id: id),
      ], fits: fits),
    );
    expect(await check(2), 10); // five rounds, then the next check goes on
    expect(await check(2), 2);
    expect(names, [for (var id = 1; id <= 12; id++) 'Screenshot_$id.png']);
    expect(await check(2), 0);
  });

  test('a backlog goes in rounds of 20', () async {
    await writeScreenshotsSend(space, const ScreenshotsSend(on: true));
    final phone = _Phone([for (var i = 1; i <= 45; i++) _shot(i)]);
    expect(
      await sendNewScreenshots(
        space: space,
        send: (files) async => files.length,
        source: phone,
      ),
      45,
    );
    expect((await readScreenshotsSend(space)).since, 45);
  });
}
