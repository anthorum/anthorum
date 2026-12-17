// Feature tester (test/personas/team/feature_tester.yaml): every feature map
// in test/features/ lists what a person expects to do, written from human
// logic first. Each expected action must show in the FigCraft frames of the
// screens it belongs on; the frame tests keep those frames equal to the real
// UI, so a button the app lacks fails here even when the code is consistent.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

/// The human checklist every map answers: each verb has a flow or a reason
/// in `not_needed`.
const verbs = {'add', 'view', 'edit', 'remove', 'undo', 'empty', 'error'};

/// Extra verbs a flow may use beyond the checklist.
const extraVerbs = {'scope', 'act'};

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
  final maps = [
    for (final f
        in Directory('test/features').listSync().whereType<File>().where(
          (f) =>
              f.path.endsWith('.yaml') &&
              f.uri.pathSegments.last != 'index.yaml',
        ))
      (f.path, loadYaml(f.readAsStringSync()) as YamlMap),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  final index =
      (loadYaml(File('test/features/index.yaml').readAsStringSync())['features']
              as YamlList)
          .cast<YamlMap>();

  Set<String> frameTexts(String frame) => _texts(
    jsonDecode(
      File('design/figcraft/specs/${frame}_light.json').readAsStringSync(),
    ),
  ).toSet();

  test(
    'the index lists every feature once, and maps exist for mapped ones',
    () {
      final ids = [for (final f in index) f['id'] as String];
      expect(ids.toSet().length, ids.length);
      final mapped = {
        for (final f in index)
          if (f['mapped'] == true) f['id'] as String,
      };
      expect(maps.map((m) => m.$2['id'] as String).toSet(), mapped);
      for (final f in index) {
        for (final frame
            in (f['frames'] as YamlList? ?? YamlList()).cast<String>()) {
          expect(frames, contains(frame), reason: '${f['id']} names $frame');
        }
      }
    },
  );

  for (final (file, map) in maps) {
    group(map['id'] as String, () {
      final flows = (map['flows'] as YamlList).cast<YamlMap>();
      final gaps = (map['known_gaps'] as YamlMap? ?? YamlMap())
          .cast<String, String>();
      final notNeeded = (map['not_needed'] as YamlMap? ?? YamlMap())
          .cast<String, String>();

      test('answers the whole human checklist', () {
        expect(File(file).uri.pathSegments.last, '${map['id']}.yaml');
        final used = {for (final f in flows) f['verb'] as String};
        for (final f in flows) {
          expect(
            {...verbs, ...extraVerbs},
            contains(f['verb']),
            reason: '${f['id']}',
          );
        }
        for (final verb in verbs) {
          expect(
            used.contains(verb) || notNeeded.containsKey(verb),
            isTrue,
            reason: '$file: no flow for "$verb" and no reason in not_needed',
          );
        }
        for (final gap in gaps.entries) {
          expect(flows.map((f) => f['id']), contains(gap.key));
          expect(['missing', 'unframed'], contains(gap.value), reason: gap.key);
        }
      });

      for (final flow in flows) {
        final id = flow['id'] as String;
        test('$id: "${flow['expect']}" ${flow['verb']}', () {
          final on = (flow['on'] as YamlList).cast<String>();
          expect(on, isNotEmpty, reason: id);
          final absent = [
            for (final frame in on)
              if (!frames.contains(frame) ||
                  !frameTexts(
                    frame,
                  ).any((t) => t.contains(flow['expect'] as String)))
                frame,
          ];
          if (gaps.containsKey(id)) {
            expect(
              absent,
              isNotEmpty,
              reason:
                  '$id now shows on every screen: remove it from '
                  'known_gaps in $file',
            );
          } else {
            expect(
              absent,
              isEmpty,
              reason:
                  '$id: a person expects "${flow['expect']}" '
                  '(${flow['why'] ?? flow['verb']}) but it is not on $absent',
            );
          }
        });
      }
    });
  }
}
