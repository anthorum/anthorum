import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_core/anthorum_core.dart';

import 'package:anthorum/controlled_editor.dart';
import 'package:anthorum/project_file_guard.dart';

void main() {
  test(
    'only formatting, citation and draft note actions are allowed in project files',
    () {
      expect(
        MagicAction.values.where(magicActionAllowedInProjectFile).toSet(),
        {
          MagicAction.citation,
          MagicAction.heading,
          MagicAction.list,
          MagicAction.bold,
          MagicAction.italic,
          MagicAction.strike,
          MagicAction.underline,
          MagicAction.mono,
          MagicAction.highlight,
          MagicAction.time,
          MagicAction.draft,
        },
      );
    },
  );

  test('withoutProjectFiles drops problems on project files', () {
    const projectProblem = PkmsProblem(
      code: 'bad',
      severity: PkmsSeverity.warning,
      subject: 'projects/thesis/chapter.typ',
      message: 'problem',
    );
    const normalProblem = PkmsProblem(
      code: 'bad',
      severity: PkmsSeverity.warning,
      subject: 'notes/normal.typ',
      message: 'problem',
    );
    final index = VaultIndex(
      notesByPath: {
        'projects/thesis/chapter.typ': const NoteRef(
          id: 'chapter',
          path: 'projects/thesis/chapter.typ',
          title: 'Chapter',
          outgoingLinks: [],
          metadataSource: 'project-file',
        ),
        'notes/normal.typ': const NoteRef(
          id: 'normal',
          path: 'notes/normal.typ',
          title: 'Normal',
          outgoingLinks: [],
        ),
      },
      backlinksByTarget: const {},
    );

    expect(withoutProjectFiles([projectProblem, normalProblem], index), [
      normalProblem,
    ]);
  });

  test('withoutProjectFiles leaves problems unchanged without an index', () {
    const problems = [
      PkmsProblem(
        code: 'bad',
        severity: PkmsSeverity.warning,
        subject: 'projects/thesis/chapter.typ',
        message: 'problem',
      ),
    ];

    expect(withoutProjectFiles(problems, null), problems);
  });
}
