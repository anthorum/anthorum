import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the share referrer reaches the audio note properties (W67.F-16)', () {
    final home = File('lib/app_mobile.dart').readAsStringSync();
    final audio = File('lib/app_mobile/audio_flow.dart').readAsStringSync();
    expect(home, contains("shareSourceApp(data['referrer'])"));
    expect(audio, contains('String? sourceApp'));
    expect(audio, contains("'source_app'"));
  });
}
