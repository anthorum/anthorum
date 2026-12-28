import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import '../../tool/design_ratchet.dart';

void main() {
  test('screens.json passes the ratchet for every real frame', () {
    final screensFile = File('design/screens.json');
    expect(screensFile.existsSync(), isTrue);

    final screens = (jsonDecode(screensFile.readAsStringSync()) as Map)
        .cast<String, Object?>();
    final specHashes = readSpecHashes();
    final violations = checkRatchet(
      screens: screens,
      specHashes: specHashes,
      readTest: (path) =>
          File(path).existsSync() ? File(path).readAsStringSync() : null,
    );
    expect(violations, isEmpty, reason: violations.join('\n'));

    final frames = ((screens['frames'] as Map?) ?? const {})
        .cast<String, Object?>();
    final planned = <String>{
      'graph_structure',
      'graph_timeline_window',
      'graph_local_depth',
      'review_slm_card',
    };
    expect(frames.keys.toSet(), equals({...specHashes.keys, ...planned}));
    for (final name in planned) {
      expect(
        (frames[name] as Map)['status'],
        anyOf('pending', 'covered'),
        reason: '$name is planned by W60.F1 to W60.F4',
      );
    }
  });
}
