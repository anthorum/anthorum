import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:anthorum/thesis/project_build.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum_core/anthorum_core.dart' show TypstProject;

import '../../test/fixtures/typst_project.dart';

/// Builds a Typst project with the app's native Typst: the main file's
/// directory is the compiler root, and `final=true` drops `#draft[...]`.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a project builds draft and final PDFs into outputs/', (_) async {
    final root = await Directory.systemTemp.createTemp('tylog-project');
    addTearDown(() => root.delete(recursive: true));
    for (final entry in typstProjectFixture.entries) {
      final file = File('${root.path}/projects/fx/thesis/${entry.key}');
      await file.parent.create(recursive: true);
      await file.writeAsString(entry.value);
    }
    final storage = LocalVaultStorage(root);
    const project = TypstProject(root: 'projects/fx', main: 'thesis/main.typ');

    final draft = await buildTypstProject(storage, project, finalBuild: false);
    final last = await buildTypstProject(storage, project, finalBuild: true);

    expect(draft.path, 'outputs/fx/fx-draft.pdf');
    expect(last.path, 'outputs/fx/fx-final.pdf');
    expect(last.pages, lessThan(draft.pages), reason: '900-word draft note');
    for (final path in [draft.path, last.path]) {
      final bytes = await File('${root.path}/$path').readAsBytes();
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    }
  });
}
