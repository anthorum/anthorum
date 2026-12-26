import 'dart:io';

import 'package:anthorum/live/live_setting.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('typing together is off until this device turns it on', () async {
    final dir = await Directory.systemTemp.createTemp('live-setting');
    addTearDown(() => dir.delete(recursive: true));
    final vault = LocalVaultStorage(dir);

    expect(await readLiveOn(vault), isFalse);
    await writeLiveOn(vault, true);
    expect(await readLiveOn(vault), isTrue);
    await writeLiveOn(vault, false);
    expect(await readLiveOn(vault), isFalse);
  });

  test('a damaged setting counts as off', () async {
    final dir = await Directory.systemTemp.createTemp('live-setting');
    addTearDown(() => dir.delete(recursive: true));
    await Directory('${dir.path}/.anthorum').create();
    await File('${dir.path}/$liveSettingPath').writeAsString('{on');

    expect(await readLiveOn(LocalVaultStorage(dir)), isFalse);
  });
}
