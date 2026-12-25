// Persona files for the persona test fleet (docs/plans/2026-12-15-persona-test-fleet-plan.md).
// The schema lives in tool/persona_audit/README.md; this loader is the Dart side.
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart'
    show optionalBuiltInExtensions;
import 'package:yaml/yaml.dart';

const personaPurposes = {'journal', 'family', 'research', 'lab', 'everything'};
const personaFindingKinds = {
  'tap-target',
  'label',
  'contrast',
  'word',
  'budget',
  'overflow',
};

class PersonaDevice {
  const PersonaDevice({
    required this.platform,
    required this.widthDp,
    required this.heightDp,
    required this.textScale,
    required this.theme,
  });
  final String platform;
  final double widthDp;
  final double heightDp;
  final double textScale;
  final String theme;
}

class PersonaJourney {
  const PersonaJourney({
    required this.id,
    required this.goal,
    required this.steps,
    required this.pass,
  });
  final String id;
  final String goal;
  final List<String> steps;
  final List<String> pass;
}

class Persona {
  const Persona({
    required this.id,
    required this.who,
    required this.purpose,
    required this.extensions,
    required this.device,
    required this.surfaceBudget,
    required this.journeys,
    required this.mistakes,
    required this.wordsToAvoid,
    required this.lens,
    required this.knownFindings,
    required this.file,
  });

  final String id;
  final String who;
  final String purpose;
  final List<String> extensions;
  final PersonaDevice device;
  final Map<String, int> surfaceBudget;
  final List<PersonaJourney> journeys;
  final List<String> mistakes;
  final List<String> wordsToAvoid;
  final String lens;

  /// Findings the persona checks already know about (a ratchet, like the
  /// design ratchet): `<kind> <screen>: <detail>`. A new finding fails the
  /// test; a fixed one must be removed from the file.
  final Set<String> knownFindings;
  final String file;

  static Persona parse(String yamlText, {String file = '<memory>'}) {
    final doc = loadYaml(yamlText);
    if (doc is! YamlMap) throw FormatException('$file: not a map');
    T need<T>(YamlMap map, String key, [String where = '']) {
      final value = map[key];
      if (value is! T) {
        throw FormatException('$file: $where$key must be a $T, got $value');
      }
      return value;
    }

    List<String> strings(YamlMap map, String key, {bool required = true}) {
      final value = map[key];
      if (value == null && !required) return const [];
      if (value is! YamlList || value.any((e) => e is! String)) {
        throw FormatException('$file: $key must be a list of strings');
      }
      return value.cast<String>().toList();
    }

    final id = need<String>(doc, 'id');
    if (!RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(id)) {
      throw FormatException('$file: id "$id" must be snake_case');
    }
    final purpose = need<String>(doc, 'purpose');
    if (!personaPurposes.contains(purpose)) {
      throw FormatException(
        '$file: purpose "$purpose" not in $personaPurposes',
      );
    }
    final d = need<YamlMap>(doc, 'device');
    final device = PersonaDevice(
      platform: need<String>(d, 'platform', 'device.'),
      widthDp: need<num>(d, 'width_dp', 'device.').toDouble(),
      heightDp: need<num>(d, 'height_dp', 'device.').toDouble(),
      textScale: need<num>(d, 'text_scale', 'device.').toDouble(),
      theme: need<String>(d, 'theme', 'device.'),
    );
    if (!{
      'android',
      'ios',
      'macos',
      'windows',
      'linux',
    }.contains(device.platform)) {
      throw FormatException('$file: unknown platform ${device.platform}');
    }
    if (!{'light', 'dark'}.contains(device.theme)) {
      throw FormatException('$file: theme must be light or dark');
    }
    final extensions = strings(doc, 'extensions', required: false);
    for (final e in extensions) {
      if (!optionalBuiltInExtensions.containsKey(e)) {
        throw FormatException(
          '$file: extension "$e" not in ${optionalBuiltInExtensions.keys}',
        );
      }
    }
    final budget = need<YamlMap>(doc, 'surface_budget');
    final journeys = need<YamlList>(doc, 'journeys');
    if (journeys.isEmpty) throw FormatException('$file: no journeys');
    final known = strings(doc, 'known_findings', required: false);
    for (final line in known) {
      final kind = line.split(' ').first;
      if (!personaFindingKinds.contains(kind)) {
        throw FormatException('$file: known finding "$line" has kind "$kind"');
      }
    }
    return Persona(
      id: id,
      who: need<String>(doc, 'who'),
      purpose: purpose,
      extensions: extensions,
      device: device,
      surfaceBudget: {
        for (final e in budget.entries)
          e.key as String: (e.value as num).toInt(),
      },
      journeys: [
        for (final j in journeys.cast<YamlMap>())
          PersonaJourney(
            id: need<String>(j, 'id', 'journey.'),
            goal: need<String>(j, 'goal', 'journey.'),
            steps: strings(j, 'steps'),
            pass: strings(j, 'pass'),
          ),
      ],
      mistakes: strings(doc, 'mistakes'),
      wordsToAvoid: strings(doc, 'words_to_avoid', required: false),
      lens: need<String>(doc, 'lens'),
      knownFindings: known.toSet(),
      file: file,
    );
  }

  static List<Persona> loadAll([String dir = 'test/personas']) {
    final files =
        Directory(dir)
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.yaml'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    return [for (final f in files) parse(f.readAsStringSync(), file: f.path)];
  }
}
