import 'package:anthorum_core/anthorum_core.dart';

import 'controlled_editor.dart';

bool magicActionAllowedInProjectFile(MagicAction action) => switch (action) {
  MagicAction.citation ||
  MagicAction.heading ||
  MagicAction.list ||
  MagicAction.bold ||
  MagicAction.italic ||
  MagicAction.strike ||
  MagicAction.underline ||
  MagicAction.mono ||
  MagicAction.highlight ||
  MagicAction.draft ||
  MagicAction.time => true,
  _ => false,
};

List<PkmsProblem> withoutProjectFiles(
  List<PkmsProblem> problems,
  VaultIndex? index,
) {
  if (index == null) return problems;
  return problems.where((problem) {
    return index.notesByPath[problem.subject]?.isProjectFile != true;
  }).toList();
}

const kProjectFileLinkHint =
    'In a chapter, cite papers with @. Link from your page to the chapter instead.';
