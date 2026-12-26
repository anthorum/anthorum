@Tags(['extension'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/play_build.dart';

void main() {
  test('the Google Play build leaves out the lab sign-in', () {
    const choices = {'olt': true, 'family': true, 'books': false};
    expect(extensionOffered('olt', play: true), isFalse);
    expect(extensionsOn(choices, play: true), {'family'});
    expect(extensionsOn(choices, play: false), {'olt', 'family'});
  });
}
