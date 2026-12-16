import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/topic_change_tile.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

Map<String, Object?> _spec(Brightness brightness) =>
    (jsonDecode(
              File(
                'design/figcraft/specs/incoming_topic_changes_${brightness.name}.json',
              ).readAsStringSync(),
            )
            as Map)
        .cast<String, Object?>();

const _snapshot = {
  'ai-agents': ['ai-agents', 'tool-calling'],
  'local-llm': ['local-llm', 'ollama', 'gguf', 'llama-cpp', 'lm-studio', 'mlx'],
  'ai': ['ai', 'llm', 'rag'],
  'art': ['art', 'blender', 'oil', 'sketch'],
};

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('incoming_topic_changes ${brightness.name} frame', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final decided = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: Scaffold(
            body: ListView(
              children: [
                for (final change in const [
                  {
                    'kind': 'merge',
                    'from': ['ai-agents', 'local-llm'],
                    'to': ['ai-agents'],
                  },
                  {
                    'kind': 'rename',
                    'from': ['ai'],
                    'to': ['agents'],
                  },
                  {
                    'kind': 'split',
                    'from': ['art'],
                    'to': ['3d-art', 'painting'],
                  },
                ])
                  TopicChangeTile(
                    change: change,
                    snapshot: _snapshot,
                    onAccept: () => decided.add('accept ${change['kind']}'),
                    onReject: () => decided.add('reject ${change['kind']}'),
                  ),
              ],
            ),
          ),
        ),
      );
      final result = compareScreen(
        tester,
        frameDigest(_spec(brightness)),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
      // Two short lines each (the old cards took up to 230 px).
      expect(
        tester.getSize(find.byType(TopicChangeTile).first).height,
        lessThanOrEqualTo(76),
      );
      await tester.tap(find.byTooltip('Accept topic change').first);
      await tester.tap(find.byTooltip('Reject topic change').last);
      expect(decided, ['accept merge', 'reject split']);
    });
  }
}
