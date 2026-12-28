// The newcomer role on the real app, without a phone: started by
// `dart run button_walk newcomer <job> <out-dir>`; a plain `flutter test` skips it.
// ignore_for_file: depend_on_referenced_packages
import 'dart:io';

import 'package:button_walk/button_walk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/newcomer_app.dart';

void main() {
  final folder = walkFolder();
  if (folder == null) {
    test('newcomer', () {}, skip: 'dart run button_walk newcomer <job> <out>');
    return;
  }
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  testWidgets('newcomer', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    HttpOverrides.global = OfflineHttp();
    final app = PhoneApp(folder);
    final outcome = await newcomerIn(folder, tester, app);
    app.system.release();
    await tester.pumpWidget(const SizedBox());
    // The outcome is a finding about the app, not a failed test.
    debugPrint('$outcome');
  }, timeout: Timeout.none);
}
