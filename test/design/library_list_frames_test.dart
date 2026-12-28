// frame: library_screenshots
// frame: library_screenshots_table
// frame: library_audio
// frame: library_kind_menu
// frame: library_link_dialog
// frame: library_task_dialog
// frame: library_event_dialog
// frame: list_actions_sheet
//
// The one list of the app, in Library. With RENDER_DIR set it also
// saves PNGs with real fonts.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:anthorum_ui/surfaces.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/table/content_list.dart';
import 'package:anthorum/widgets/audio_shelf.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum/widgets/library_add_dialogs.dart';
import 'package:anthorum/widgets/library_things.dart';
import 'package:anthorum/widgets/work_surface.dart';
import 'package:anthorum_core/storage.dart' show LocalVaultStorage;
import 'package:anthorum_core/table.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/library_fixture.dart';
import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

const _shots = [
  ('Ticket for the night train', 'travel-place', 'Mail', 'kept', '2026-12-21'),
  ('Paper lamp', 'home-interior', 'Safari', 'inbox', '2026-12-20'),
  ('Map of the old harbour', 'map-location', 'Maps', 'inbox', '2026-12-18'),
  ('Concert in the park', 'music-concert', 'Safari', 'kept', '2026-11-30'),
  ('Soup recipe', 'food-restaurant', 'Notes', 'archived', '2026-11-12'),
  ('Bicycle light', 'shopping-product', 'Safari', 'inbox', '2026-11-02'),
];

NoteRef _page(String title, {String kind = 'note', String? of}) => NoteRef(
  id: title,
  path: 'notes/$title.typ',
  title: title,
  kind: kind,
  partOf: [?of],
  outgoingLinks: const [],
);

/// A trip with two pages, a book with two chapters and a page on its own.
final _things = [
  _page('Trip to the coast', kind: 'trip'),
  _page('Heat pump manual', kind: 'book'),
  _page('Garden'),
  _page('Packing list', of: 'Trip to the coast'),
  _page('Plan by days', of: 'Trip to the coast'),
  _page('One', kind: 'chapter', of: 'Heat pump manual'),
  _page('Two', kind: 'chapter', of: 'Heat pump manual'),
];

void main() {
  final renderDir = Platform.environment['RENDER_DIR'];
  final shot = GlobalKey();
  final notes = [
    for (final (i, s) in _shots.indexed)
      NoteRef(
        id: 'shot-${i.toRadixString(16).padLeft(16, '0')}',
        path: 'screenshots/$i.typ',
        title: s.$1,
        kind: 'screenshot',
        date: s.$5,
        outgoingLinks: const [],
        modifiedMillis: 100 - i,
        properties: {
          'category': s.$2,
          'source_app': s.$3,
          'status': s.$4,
          'captured_at': '${s.$5}T09:07:00',
        },
      ),
    for (final (id, title, ms) in const [
      ('audio-20261221-101500', 'Interview with the baker', 754000),
      ('audio-20261219-181000', 'Idea for the garden', 65000),
      ('audio-20261128-090000', 'Choir practice', 1830000),
    ])
      NoteRef(
        id: id,
        path: 'notes/$id.typ',
        title: title,
        kind: 'audio',
        outgoingLinks: const [],
        properties: {'duration_ms': ms},
      ),
  ];

  Future<Uint8List> picture(String path) async {
    final i = int.parse(
      path.split('shot-').last.replaceFirst('.webp', ''),
      radix: 16,
    );
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawPaint(
      ui.Paint()..color = Colors.primaries[i * 3 % Colors.primaries.length],
    );
    final image = await recorder.endRecording().toImage(8, 8);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  }

  Future<void> pump(WidgetTester tester, Widget home, Brightness mode) async {
    tester.view.physicalSize = const Size(360, 776);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    if (renderDir != null) {
      await tester.runAsync(() async {
        final cache =
            '${File(Platform.resolvedExecutable).parent.parent.parent.path}/material_fonts';
        Future<ByteData> bytes(String name) async =>
            ByteData.sublistView(File('$cache/$name').readAsBytesSync());
        await (FontLoader('Roboto')
              ..addFont(bytes('Roboto-Regular.ttf'))
              ..addFont(bytes('Roboto-Medium.ttf')))
            .load();
        await (FontLoader(
          'MaterialIcons',
        )..addFont(bytes('MaterialIcons-Regular.otf'))).load();
      });
    }
    await tester.pumpWidget(
      RepaintBoundary(
        key: shot,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: anthorumTheme(mode),
          home: home,
        ),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Widget library({
    Surface tab = Surface.libraryScreenshots,
    DatabaseView? view,
    bool menu = false,
    List<NoteRef>? shown,
  }) => libraryScaffold(
    LibraryView(
      initialTab: tab,
      showArticles: menu,
      boardStorage: menu ? LocalVaultStorage(Directory.systemTemp) : null,
      onRecordAudio: () {},
      onImportAudio: () {},
      onImportScreenshots: () {},
      index: VaultIndex(
        notesByPath: {for (final n in shown ?? notes) n.path: n},
        backlinksByTarget: const {},
      ),
      imageResolver: picture,
      calendar: const [],
      dayMarks: (daily: <String>{}, refs: <String>{}),
      progressByPath: const {},
      shelfPrefs: {
        if (view != null)
          listViewPref('screenshots'): jsonEncode(view.toJson()),
      },
      onAddFile: () {},
      audioShelf: (notes, _) =>
          AudioShelf(notes: notes, onOpen: (_) {}, onDelete: (_) {}),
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

  Widget dialog(void Function(BuildContext) open) => Scaffold(
    body: Builder(
      builder: (context) =>
          TextButton(onPressed: () => open(context), child: const Text('Open')),
    ),
  );

  final screens = <String, Widget Function()>{
    'library_screenshots': library,
    'library_screenshots_table': () => library(
      view: const DatabaseView(
        id: 'all',
        name: 'All',
        layout: ViewLayout.table,
        group: 'month',
      ),
    ),
    'library_audio': () => library(tab: Surface.libraryAudio),
    'library_kind_menu': () => library(tab: Surface.libraryAudio, menu: true),
    'library_link_dialog': () => dialog(askArticleLink),
    'library_new_thing_dialog': () => dialog(
      (context) => showDialog<void>(
        context: context,
        builder: (_) => const NewThingDialog(),
      ),
    ),
    'library_things': () => library(tab: Surface.libraryNotes, shown: _things),
    'library_empty': () => library(tab: Surface.libraryNotes, shown: const []),
    'library_task_dialog': () => dialog(askNewTask),
    'library_event_dialog': () =>
        dialog((context) => askNewEvent(context, day: DateTime(2020, 7, 6))),
    'list_actions_sheet': () => Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () => showListActions(
            context,
            title: 'Soup recipe',
            actions: [
              ListAction('Open', Icons.open_in_new, () {}),
              ListAction('Inbox', Icons.flag_outlined, () {}),
              ListAction('Kept', Icons.flag_outlined, () {}, selected: true),
              ListAction(
                'Delete screenshot…',
                Icons.delete_outline,
                () {},
                destructive: true,
              ),
            ],
          ),
          child: const Text('Hold'),
        ),
      ),
    ),
  };
  for (final MapEntry(key: name, value: screen) in screens.entries) {
    for (final mode in Brightness.values) {
      testWidgets('$name ${mode.name}', (tester) async {
        await pump(tester, screen(), mode);
        if (name.endsWith('_dialog')) {
          await tester.tap(find.text('Open'));
          await tester.pumpAndSettle();
        }
        if (name == 'library_kind_menu') {
          await tester.tap(find.byKey(const Key('kind-menu')));
          await tester.pumpAndSettle();
          expect(find.byType(MenuItemButton), findsNWidgets(2));
        }
        if (name == 'list_actions_sheet') {
          await tester.tap(find.text('Hold'));
          await tester.pumpAndSettle();
        }
        if (renderDir != null) {
          await tester.runAsync(() async {
            final boundary =
                shot.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final image = await boundary.toImage(pixelRatio: 2);
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            Directory(renderDir).createSync(recursive: true);
            File(
              '$renderDir/${name}_${mode.name}.png',
            ).writeAsBytesSync(data!.buffer.asUint8List());
          });
        }
        final spec =
            (jsonDecode(
                      File(
                        'design/figcraft/specs/${name}_${mode.name}.json',
                      ).readAsStringSync(),
                    )
                    as Map)
                .cast<String, Object?>();
        final result = compareScreen(
          tester,
          frameDigest(spec),
          brightness: mode,
          // Two cards share a line, so their names come before both facts.
          unordered: name == 'library_screenshots'
              ? {for (final s in _shots) s.$1}
              : const {'Cancel', 'More', 'Trip', 'Project'},
        );
        expect(result.ok, isTrue, reason: result.toString());
      });
    }
  }
}
