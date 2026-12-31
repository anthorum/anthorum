// Feature tester (test/personas/team/feature_tester.yaml): every feature map
// in test/features/ lists what a person expects to do, written from human
// logic first. Each expected action must show in the FigCraft frames of the
// screens it belongs on; the frame tests keep those frames equal to the real
// UI, so a button the app lacks fails here even when the code is consistent.
// The checks themselves are in packages/button_walk (feature_maps.dart).
import 'dart:convert';
import 'dart:io';

import 'package:button_walk/feature_maps.dart';

/// Every text in a frame spec, light mode (dark holds the same words).
Iterable<String> _texts(Object? node) sync* {
  if (node is String) {
    yield node;
  } else if (node is Map) {
    for (final value in node.values) {
      yield* _texts(value);
    }
  } else if (node is List) {
    for (final value in node) {
      yield* _texts(value);
    }
  }
}

void main() {
  final frames =
      ((jsonDecode(File('design/screens.json').readAsStringSync())
                  as Map)['frames']
              as Map)
          .keys
          .cast<String>()
          .toSet();

  testFeatureMaps(
    maps: Directory('test/features'),
    screens: frames,
    textsOn: (frame) => _texts(
      jsonDecode(
        File('design/figcraft/specs/${frame}_light.json').readAsStringSync(),
      ),
    ).toSet(),
  );
}
