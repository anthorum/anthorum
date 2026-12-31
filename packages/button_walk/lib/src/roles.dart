// The role and persona files. No Flutter here.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:yaml/yaml.dart';

class Check {
  Check(this.id, this.text, {this.only, this.measured, this.still = true});
  final String id;
  final String text;
  final String? only; // phone or desktop
  final String? measured; // code answers it, the model is not asked
  final bool still; // false: one picture can't answer it, never asked
}

class Role {
  Role(
    this.id, {
    this.title = '',
    this.who = '',
    this.runsOn = const ['phone', 'desktop'],
    this.personas = const [],
    this.checks = const [],
  });
  final String id;
  final String title;
  final String who;
  final List<String> runsOn;
  final List<String> personas;
  final List<Check> checks;
}

class Persona {
  Persona(this.id, this.who, [this.wordsToAvoid = const []]);
  final String id;
  final String who;
  final List<String> wordsToAvoid;
}

class RoleBook {
  RoleBook({
    this.roles = const [],
    this.personas = const {},
    this.known = const {},
    this.about = 'an app',
  });
  final List<Role> roles;
  final Map<String, Persona> personas;

  /// Verdicts by finding id: {"verdict": "real" | "false", "why", "date"}.
  final Map<String, Object?> known;
  final String about;

  /// Whom [role] asks for. A shared role names people that another app may not
  /// have: then it asks for all of this app's own.
  List<String> personasOf(Role role) => role.personas.any(personas.containsKey)
      ? role.personas
      : personas.keys.toList();
}

/// The package's own roles/, found through the package config.
Future<Directory?> packageRoles() async {
  final library = await Isolate.resolvePackageUri(
    Uri.parse('package:button_walk/button_walk.dart'),
  );
  if (library == null) return null;
  return Directory.fromUri(library.resolve('../roles/'));
}

/// The shared roles of the package and those of the app's folders, named in
/// "roles" of button_walk.json. An app's role replaces a shared one of the
/// same id. Only roles with `run: lens`.
RoleBook readRoles(
  Map<String, Object?> settings, {
  required Directory app,
  Directory? shared,
}) {
  final named = settings['roles'] as Map<String, Object?>? ?? const {};
  Directory inApp(String path) => Directory.fromUri(app.uri.resolve('$path/'));
  final roles = <String, Role>{};
  final folders = [
    ?shared,
    for (final path in named['team'] as List<Object?>? ?? const [])
      inApp(path! as String),
  ];
  for (final folder in folders) {
    for (final (file, yaml) in _yamlFiles(folder)) {
      if (yaml['run'] != 'lens') continue;
      final role = _role(file, yaml);
      roles[role.id] = role;
    }
  }
  final personas = <String, Persona>{
    if (named['personas'] case final String path)
      for (final (_, yaml) in _yamlFiles(inApp(path)))
        if (yaml case {'id': final String id, 'who': final String who})
          id: Persona(id, who.trim(), _strings(yaml['words_to_avoid'])),
  };
  var known = const <String, Object?>{};
  if (named['known'] case final String path) {
    final file = File.fromUri(app.uri.resolve(path));
    if (file.existsSync()) {
      known = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    }
  }
  return RoleBook(
    roles: roles.values.toList(),
    personas: personas,
    known: known,
    about: named['about'] as String? ?? 'an app',
  );
}

Iterable<(File, YamlMap)> _yamlFiles(Directory folder) sync* {
  if (!folder.existsSync()) return;
  final files =
      folder
          .listSync()
          .whereType<File>()
          .where((file) => file.path.endsWith('.yaml'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  for (final file in files) {
    if (loadYaml(file.readAsStringSync()) case final YamlMap yaml) {
      yield (file, yaml);
    }
  }
}

List<String> _strings(Object? list) => [
  if (list is List)
    for (final one in list) '$one',
];

Role _role(File file, YamlMap yaml) {
  if (yaml case {'id': final String id, 'checks': final YamlList checks}) {
    return Role(
      id,
      title: yaml['title'] as String? ?? id,
      who: (yaml['who'] as String? ?? '').trim(),
      runsOn: _strings(yaml['runs_on']),
      personas: _strings(yaml['personas']),
      checks: [
        for (final check in checks.cast<YamlMap>())
          Check(
            check['id'] as String,
            check['check'] as String,
            only: check['only'] as String?,
            measured: check['measured'] as String?,
            still: check['still'] as bool? ?? true,
          ),
      ],
    );
  }
  throw FormatException('a role needs "id" and "checks"', file.path);
}
