// dart run button_walk newcomer add <out-dir>; a plain `flutter test` skips it.
import 'dart:io';

import 'package:button_walk/button_walk.dart';
import 'package:button_walk/newcomer_phone.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:song_list/main.dart';

void main() {
  final folder = walkFolder();
  testWidgets(
    'newcomer',
    (tester) async {
      tester.view
        ..devicePixelRatio = 3
        ..physicalSize = const Size(1080, 2340);
      addTearDown(tester.view.reset);
      debugPrint('${await newcomerIn(folder!, tester, _Phone(folder))}');
    },
    skip: folder == null,
    timeout: Timeout.none,
  );
}
