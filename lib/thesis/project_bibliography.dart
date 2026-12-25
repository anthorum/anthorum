import 'dart:convert';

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
  void Function(UnreadableSettings damaged)? onDamaged,
}) async {
  try {
    final json = await readSettingsJson(storage, kTypstProjectsPath);
    if (json == null) return const [];
    final projects = parseTypstProjects(jsonEncode(json));
    if (projects.isEmpty && (json is! List || json.isNotEmpty)) {
      throw UnreadableSettings(storage, kTypstProjectsPath);
    }
    return projects;
  } on UnreadableSettings catch (error) {
    onDamaged?.call(error);
    return const [];
  } catch (_) {
    return const [];
  }
}

/// Each Typst project's `references.bib` beside its main file, by vault path.
Future<Map<String, String>> loadProjectBibliographies(
  VaultStorage storage,
) async {
  try {
    final result = <String, String>{};
    for (final project in await loadTypstProjects(storage)) {
      final main = '${project.root}/${project.main}';
      final path = '${main.substring(0, main.lastIndexOf('/'))}/references.bib';
      if (await storage.exists(path)) {
        result[path] = await storage.readText(path);
      }
    }
    return result;
  } catch (_) {
    // A malformed manifest or unreadable bib only costs the extra entries.
    return const {};
  }
}
