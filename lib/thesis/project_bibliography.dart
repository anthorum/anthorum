import 'dart:convert';

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        TypstProject,
        UnreadableSettings,
        VaultStorage,
        kTypstProjectsPath,
        parseTypstProjects,
        readSettingsJson;

/// The vault's Typst projects; empty when there is no readable manifest.
/// [onDamaged] hears about a manifest that is there but cannot be read, so
/// that the Document page does not just vanish.
Future<List<TypstProject>> loadTypstProjects(
  VaultStorage storage, {
  void Function(Object error)? onDamaged,
}) async {
  try {
    final json = await readSettingsJson(storage, kTypstProjectsPath);
    if (json == null) return const [];
    final projects = parseTypstProjects(jsonEncode(json));
    if (projects.isEmpty && (json is! List || json.isNotEmpty)) {
      throw UnreadableSettings(storage, kTypstProjectsPath);
    }
    return projects;
  } catch (error, stack) {
    if (error is! UnreadableSettings) {
      AppLog.instance?.record('read $kTypstProjectsPath', error, stack);
    }
    onDamaged?.call(error);
    return const [];
  }
}

/// Each Typst project's `references.bib` beside its main file, by vault path.
Future<Map<String, String>> loadProjectBibliographies(
  VaultStorage storage, {
  void Function()? onUnread,
}) async {
  final result = <String, String>{};
  try {
    for (final project in await loadTypstProjects(
      storage,
      onDamaged: (_) => onUnread?.call(),
    )) {
      final main = '${project.root}/${project.main}';
      final path = '${main.substring(0, main.lastIndexOf('/'))}/references.bib';
      try {
        if (await storage.exists(path)) {
          result[path] = await storage.readText(path);
        }
      } on Object catch (error, stack) {
        // The other projects' entries are still offered.
        AppLog.instance?.record('read $path', error, stack);
        onUnread?.call();
      }
    }
  } on Object {
    onUnread?.call();
  }
  return result;
}
