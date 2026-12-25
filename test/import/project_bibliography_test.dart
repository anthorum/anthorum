import 'package:anthorum/thesis/project_bibliography.dart';
import 'package:anthorum_core/anthorum_core.dart' show kTypstProjectsPath;
import 'package:flutter_test/flutter_test.dart';

import '../support/journal_vault.dart';

void main() {
  test('a missing or damaged list of projects gives no entries', () async {
    final storage = MemoryVaultStorage();
    expect(await loadProjectBibliographies(storage), isEmpty);
    await storage.writeText(kTypstProjectsPath, '{ not json');
    expect(await loadTypstProjects(storage), isEmpty);
    expect(await loadProjectBibliographies(storage), isEmpty);
  });
}
