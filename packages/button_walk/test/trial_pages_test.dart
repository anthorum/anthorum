// Photographs the trial's pages into TRIAL_OUT:
// TRIAL_OUT=trial flutter test test/trial_pages_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:button_walk/button_walk.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../trial/pages.dart';

void main() {
  const defined = String.fromEnvironment('TRIAL_OUT');
  final out =
      Platform.environment['TRIAL_OUT'] ?? (defined.isEmpty ? null : defined);

  testWidgets('photographs the trial pages', (tester) async {
    final folder = Directory(out!)..createSync(recursive: true);
    for (final file in folder.listSync().whereType<File>()) {
      if (file.path.endsWith('.png')) file.deleteSync();
    }
    final work = Directory.systemTemp.createTempSync('trial');
    final semantics = tester.ensureSemantics();
    final log = <String>[];
    final shots = Shots(tester, work, pixels: 1, log: log.add);
    await shots.loadFonts();
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final lines = <String>[], faulty = <String>[];
    final count = <String, int>{};
    for (final pair in trialPairs) {
      final number = count[pair.check] = (count[pair.check] ?? 0) + 1;
      final name = '${pair.check.toLowerCase()}-$number';
      tester.view.physicalSize = pair.desktop
          ? const Size(1280, 800)
          : const Size(360, 780);
      debugDefaultTargetPlatformOverride = pair.desktop
          ? TargetPlatform.linux
          : TargetPlatform.android;
      for (final bad in [true, false]) {
        final id = '$name-${bad ? 'bad' : 'good'}';
        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            debugShowCheckedModeBanner: false,
            home: pair.build(bad),
          ),
        );
        await tester.pumpAndSettle();
        await shots.take(
          page: pair.page,
          kind: pair.page,
          overlay: pair.overlay,
        );
        final shot =
            jsonDecode(
                  File('${work.path}/shots.jsonl').readAsLinesSync().last,
                )
                as Map<String, Object?>;
        File(
          '${work.path}/${shot['picture']}',
        ).copySync('${folder.path}/$id.png');
        // The faults are for the model: code should find none of its own.
        for (final fault in (shot['measured']! as List).cast<Map>()) {
          if (fault['variant'] == 'base') {
            faulty.add('$id: ${fault['check']} ${fault['label']}');
          }
        }
        shot.remove('pictures');
        lines.add(
          jsonEncode({
            ...shot,
            'id': id,
            'pair': name,
            'fault': bad ? pair.check : null,
            'picture': '$id.png',
          }),
        );
      }
    }
    debugDefaultTargetPlatformOverride = null;
    File(
      '${folder.path}/trial.jsonl',
    ).writeAsStringSync('${lines.join('\n')}\n');
    work.deleteSync(recursive: true);
    semantics.dispose();
    expect(log.where((line) => line.contains('shot-error')), isEmpty);
    expect(faulty, isEmpty);
  }, skip: out == null);
}
