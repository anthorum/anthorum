import 'package:anthorum_digitisation/anthorum_digitisation.dart';
import 'package:anthorum_family_tree/anthorum_family_tree.dart';
import 'package:anthorum_flashcards/anthorum_flashcards.dart';
import 'package:anthorum_news/anthorum_news.dart';
import 'package:anthorum_openlabtwin/anthorum_openlabtwin.dart';
import 'package:anthorum_repo_map/anthorum_repo_map.dart';
import 'package:anthorum_ui/extension.dart';
import 'package:anthorum_ui/repo_maps.dart';

/// The extensions of this build that are packages of their own. This list is
/// the only place in lib/ that names them; `tool/leave_out.py` makes a build
/// without some of them.
const appExtensions = <AppExtension>[
  DigitisationExtension(),
  NewsExtension(),
  FlashcardsExtension(),
  OpenLabTwinExtension(),
  FamilyTreeExtension(),
];

/// The ids that need a package. One that is not in [appExtensions] is not in
/// this build, so the app does not offer it.
const packagedExtensions = {'scan', 'news', 'flashcards', 'olt', 'family'};

/// The repo map, or nothing in a build without it. It is one part of Developer
/// (`dev`), which stays in the app, so it is not in [packagedExtensions].
const repoMapParts = <RepoMapPart>[RepoMapExtension()];
