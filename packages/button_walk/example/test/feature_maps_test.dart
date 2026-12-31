// What a person expects to do with each feature (test/features/*.yaml) is on
// the real screens. An app with rendered designs can read their texts instead.
import 'dart:io';

import 'package:button_walk/feature_maps.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:song_list/main.dart';

void main() {
  final texts = <String, Set<String>>{};
  Set<String> shown(WidgetTester tester) => {
    for (final widget in tester.allWidgets)
      ...switch (widget) {
        Text(:final String data) => [data],
        Tooltip(:final String message) => [message],
        _ => const <String>[],
      },
  };

  testWidgets('the screens open', (tester) async {
    await tester.pumpWidget(const SongList(songs: []));
    texts['SongsScreen (no songs)'] = shown(tester);
    await tester.pumpWidget(SongList(key: UniqueKey()));
    texts['SongsScreen'] = shown(tester);
    await tester.tap(find.text('Add song'));
    await tester.pumpAndSettle();
    texts['AddSongDialog'] = shown(tester);
  });

  testFeatureMaps(
    maps: Directory('test/features'),
    screens: const {'SongsScreen', 'SongsScreen (no songs)', 'AddSongDialog'},
    textsOn: (screen) => texts[screen]!,
  );
}
