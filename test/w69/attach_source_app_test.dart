import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Attach to today also records the share source app (12-07 P30)', () {
    final home = File('lib/app_mobile.dart').readAsStringSync();
    final audio = File('lib/app_mobile/audio_flow.dart').readAsStringSync();
    final attach = home.substring(home.indexOf("choice == 'attach'"));
    final call = attach.substring(0, attach.indexOf('} else if'));
    expect(call, contains("sourceApp: shareSourceApp(data['referrer'])"));
    final open = audio.substring(
      audio.indexOf('Future<void> _openAudioAsset('),
    );
    expect(open, contains("properties: {'source_app': ?sourceApp}"));
    expect(open, contains('_askShareSender(n.path, v, app: sourceApp)'));
  });
}
