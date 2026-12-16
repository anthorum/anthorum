import 'package:anthorum_core/anthorum_core.dart'
    show TypstProject, VaultStorage, kTypstProjectsPath, parseTypstProjects;

/// The vault's Typst projects; empty when there is no readable manifest.
Future<List<TypstProject>> loadTypstProjects(VaultStorage storage) async {
  try {
    if (!await storage.exists(kTypstProjectsPath)) return const [];
    return parseTypstProjects(await storage.readText(kTypstProjectsPath));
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
