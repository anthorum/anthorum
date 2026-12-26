/// The Flashcards extension (ID.41). What a card is and when it comes again is
/// in anthorum_core (`flashcards.dart`).
library;

import 'dart:async';

import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/extension.dart';
import 'package:anthorum_ui/surfaces.dart';
import 'package:material_ui/material_ui.dart';

import 'src/flashcards_screen.dart';

class FlashcardsExtension extends AppExtension {
  const FlashcardsExtension();

  @override
  String get id => 'flashcards';

  @override
  List<ExtensionEntry> get more => const [
    ExtensionEntry(Surface.moreFlashcards, AppIcons.flashcards, _open),
  ];
}

Future<void> _open(ExtensionHost host) => Navigator.push<void>(
  host.context,
  MaterialPageRoute(
    builder: (context) => FlashcardsScreen(
      storage: host.storage,
      notes: host.notes,
      device: host.deviceId,
      onOpenPage: (path) {
        Navigator.pop(context);
        unawaited(host.openPath(path));
      },
    ),
  ),
);
