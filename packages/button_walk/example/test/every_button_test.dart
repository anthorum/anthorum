// dart run button_walk test <out-dir>; a plain `flutter test` skips it.
import 'package:button_walk/button_walk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:song_list/main.dart';

void main() {
  final folder = walkFolder();
  testWidgets(
    'every button',
    (tester) async {
      tester.view
        ..devicePixelRatio = 3
        ..physicalSize = const Size(1080, 2340);
      addTearDown(tester.view.reset);
      final system = SystemAnswers(tester.binding.defaultBinaryMessenger);
      final report = await walkIn(folder!, tester, _Walk());
      system.release();
      expect(report['errors'], isEmpty);
    },
    skip: folder == null,
    timeout: Timeout.none,
  );
}

class _Walk extends WalkApp {
  @override
  String get package => 'song_list';

  @override
  Future<void> start(WidgetController tester) async {
    await (tester as WidgetTester).pumpWidget(SongList(key: UniqueKey()));
  }

  @override
  Future<bool> home(WidgetController tester) async {
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .popUntil((route) => route.isFirst);
    await tester.pump(const Duration(milliseconds: 300));
    return true;
  }

  @override
  bool listsContent(String kind) => kind.contains('SongsScreen');
}
