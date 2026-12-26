import 'package:anthorum_ui/surfaces.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum/widgets/work_surface.dart';
import 'package:material_ui/material_ui.dart';

Widget libraryScaffold(LibraryView page) {
  final adds = page.adds(page.initialTab);
  return Scaffold(
    appBar: AppBar(
      title: const Text('Library'),
      actions: [
        IconButton(
          tooltip: 'Search',
          onPressed: () {},
          icon: const Icon(Icons.search),
        ),
        if (!page.addsInOneMenu(page.initialTab)) ?libraryAddMenu(adds),
      ],
    ),
    floatingActionButton: libraryAddButton(
      adds,
      menu: page.addsInOneMenu(page.initialTab),
    ),
    body: page,
  );
}

Widget audioLibrary(
  Widget shelf, {
  VoidCallback? record,
  VoidCallback? importFile,
}) => libraryScaffold(
  LibraryView(
    initialTab: Surface.libraryAudio,
    audioShelf: (_, _) => shelf,
    onRecordAudio: record ?? () {},
    onImportAudio: importFile ?? () {},
    index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
    calendar: const [],
    dayMarks: (daily: <String>{}, refs: <String>{}),
    progressByPath: const {},
    onOpenPath: (_) {},
    onOpenDay: (_) {},
    onSetTaskStatus: (_, _) async {},
    onSetReadStatus: (_, _) async {},
    onSetRelevance: (_, _) async {},
    onCreateNote: (_) {},
    onCreateEntity: () {},
    onImportMarkdownArticles: () async {},
    onReadPath: (_) {},
    onDeleteArticle: (_) async {},
  ),
);
