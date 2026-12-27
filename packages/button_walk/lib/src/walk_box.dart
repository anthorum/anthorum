import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'results.dart';
import 'shots.dart';
import 'walk.dart';

/// The folder of a run without a phone, from `dart run button_walk test`; null
/// in a plain `flutter test`, where the walk is left out.
Directory? walkFolder() {
  final path = Platform.environment['BUTTON_WALK'];
  return path == null ? null : Directory(path);
}

/// True when the walk is to use the window of a computer (`--desktop`). For the
/// connector, which sets the size and the platform.
bool walkOnDesktop() {
  final file = File('${walkFolder()?.path}/config.json');
  if (walkFolder() == null || !file.existsSync()) return false;
  final config = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
  return config['desktop'] == true;
}

/// Walks as config.json in [box] says and writes results.jsonl beside it. A
/// run that is started again goes on after the press that ended the last one.
Future<Map<String, Object?>> walkIn(
  Directory box,
  WidgetTester tester,
  WalkApp app,
) async {
  final config =
      jsonDecode(File('${box.path}/config.json').readAsStringSync()) as Map;
  final results = File('${box.path}/results.jsonl');
  final resume = config['resume'] == true && results.existsSync();
  final earlier = resume ? readEvents(results) : const <Event>[];
  final sink = results.openSync(
    mode: resume ? FileMode.append : FileMode.write,
  );
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  final semantics = tester.ensureSemantics();
  final minutes = config['minutes'] as num?;
  app.pageClasses = {...?(config['pageClasses'] as List?)?.cast<String>()};
  app.words = {...?(config['words'] as List?)?.cast<String>()};
  // Written through at once: the last line survives a crash of the app.
  void write(String line) => sink
    ..writeStringSync('$line\n')
    ..flushSync();
  final banner = WidgetsApp.debugAllowBannerOverride;
  try {
    Shots? shots;
    if (config['shots'] == true) {
      shots = Shots(
        tester,
        Directory('${box.path}/shots'),
        pageClasses: app.pageClasses,
        log: write,
      );
      WidgetsApp.debugAllowBannerOverride = false;
      // Before the app is laid out, so that no button moves later.
      await shots.loadFonts();
    }
    return await ButtonWalk(
      tester,
      app,
      limit: minutes == null ? null : Duration(seconds: (minutes * 60).round()),
      checkFirst: !resume,
      repeats: config['repeats'] == true,
      finished: {
        ...?(config['finished'] as List?)?.cast<String>(),
        ...pressedIds(earlier),
      },
      starts: [
        for (final path
            in resume
                ? openPages(earlier)
                : config['starts'] as List? ?? const [])
          [
            for (final step in path as List)
              (step[0] as String, Press.values.byName(step[1] as String)),
          ],
      ],
      log: write,
      onPage: shots?.take,
    ).run();
  } finally {
    sink.closeSync();
    WidgetsApp.debugAllowBannerOverride = banner;
    semantics.dispose();
    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
  }
}
