import 'package:button_walk/button_walk.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../integration_test/every_button_test.dart' as walk;

/// The every-button walk without a phone, started by `dart run button_walk
/// test OUT_DIR`; a plain `flutter test` skips it.
void main() {
  if (walkFolder() == null) {
    test('every button', () {}, skip: 'dart run button_walk test <out-dir>');
  } else {
    walk.main();
  }
}
