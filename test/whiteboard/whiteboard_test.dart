import 'dart:io';
import 'dart:convert';

import 'package:cross_file/cross_file.dart';
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_openlabtwin/anthorum_openlabtwin.dart';
import 'package:anthorum_ui/extension.dart';
import 'package:anthorum/widgets/entity_header.dart';
import 'package:anthorum/widgets/boards_tab.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum/widgets/whiteboard_names.dart';
import 'package:anthorum/widgets/whiteboard_pictures.dart';
import 'package:anthorum/widgets/whiteboard_selection.dart';
import 'package:anthorum/widgets/entity_board.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/settle.dart';
import '../support/temp_dir.dart';

final class _PickedPlatformFile extends PlatformFile {
  _PickedPlatformFile(this.name, this.path, this.size);

  @override
  final String name;
  @override
  final String path;
  final int size;

  @override
  Uri get uri => Uri.file(path);
  @override
  XFile get xFile => XFile(path);
  @override
  int lengthSync() => size;
  @override
  Future<int> length() async => size;
  @override
  Future<Uint8List> readAsBytes() => File(path).readAsBytes();
  @override
  Stream<Uint8List> readAsByteStream() =>
      File(path).openRead().map(Uint8List.fromList);
}

final class _FakeFilePickerPlatform extends FilePickerPlatform {
  _FakeFilePickerPlatform(this.file);

  final PlatformFile file;

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => [file];
}

class CountingStorage extends LocalVaultStorage {
  CountingStorage(super.root);
  int reads = 0;
  @override
  Future<Uint8List> readBytes(String path) {
    reads++;
    return super.readBytes(path);
  }
}

void main() {
  late Directory dir;
  late LocalVaultStorage storage;

  Future<void> settleIo(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump();
  }

  /// The board has read its file's hash: an edit now saves against it.
  Future<void> settleHash(WidgetTester tester) => settleUntil(
    tester,
    () => (tester.state(find.byType(Whiteboard)) as dynamic).fileExists == true,
  );

  Future<T?> pollIo<T>(WidgetTester tester, Future<T?> Function() read) async {
    // Wall-clock budget: an iteration count shrinks under machine load.
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (DateTime.now().isBefore(deadline)) {
      final value = await tester.runAsync(read);
      if (value != null && (value is! List || value.isNotEmpty)) return value;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    return null;
  }

  setUp(() async {
    // The clipboard plugin never answers in a widget test.
    BoardPictureSource.current = BoardPictureSource(
      image: () async => null,
      files: () async => const [],
    );
    dir = await Directory.systemTemp.createTemp('whiteboard-test');
    storage = LocalVaultStorage(dir);
  });
  tearDown(() => deleteTempDir(dir));

  testWidgets('adds the exported OpenLabTwin hierarchy', (tester) async {
    const room = NoteRef(
      id: 'R15',
      path: 'labs/inventory/R15.typ',
      title: 'Room',
      kind: 'place',
      outgoingLinks: [],
      properties: {'source': 'openlabtwin'},
    );
    const asset = NoteRef(
      id: 'TL-0002',
      path: 'labs/inventory/TL-0002.typ',
      title: 'Microscope',
      kind: 'equipment',
      outgoingLinks: [],
      partOf: ['R15'],
      properties: {'source': 'openlabtwin'},
    );
    const unrelated = NoteRef(
      id: 'plain',
      path: 'notes/plain.typ',
      title: 'Plain note',
      outgoingLinks: [],
    );
    final index = VaultIndex(
      notesByPath: {
        room.path: room,
        asset.path: asset,
        unrelated.path: unrelated,
      },
      backlinksByTarget: {},
    );
    await tester.runAsync(
      () => writeBoard(
        storage,
        const Board(id: 'olt', title: 'Board', layout: 'free'),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(
          board: const Board(id: 'olt', title: 'Board', layout: 'free'),
          storage: storage,
          index: index,
        ),
      ),
    );
    await tester.tap(find.byTooltip('Add'));
    await tester.pumpAndSettle();
    expect(find.text('Shape'), findsOneWidget);
    expect(find.text('Add from OpenLabTwin'), findsNothing);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    activeExtensions = const [OpenLabTwinExtension()];
    addTearDown(() => activeExtensions = const []);
    await tester.tap(find.byTooltip('Add'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add from OpenLabTwin'));
    await tester.pumpAndSettle();
    expect(find.text('Room'), findsOneWidget);
    expect(find.text('Microscope'), findsOneWidget);
    expect(find.text('Plain note'), findsNothing);
    final saved = await pollIo(tester, () async {
      final value = parseBoard(await storage.readText(boardPath('olt')));
      return value.cards.isEmpty ? null : value;
    });
    expect(saved!.cards.length, 2);
    expect(saved.edges.length, 1);
  });

  testWidgets('empty whiteboard guides the first add-card action', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(
          board: const Board(id: 'empty', title: 'Empty', layout: 'free'),
          storage: storage,
          index: null,
        ),
      ),
    );
    expect(find.text('This whiteboard is empty'), findsOneWidget);
    expect(find.text('Choose Add to place your first card.'), findsOneWidget);
    expect(find.byTooltip('Add'), findsOneWidget);
    await tester.tap(find.text('Add text card'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'First card');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('First card'), findsOneWidget);
  });

  test('Tree note preview removes the import and metadata header', () {
    expect(
      boardNotePreview('''#import "/_system/tylog.typ" as tylog
#show: tylog.note.with(id: "child", title: "Child", kind: "note")

= First body line
'''),
      'First body line\n',
    );
    // W64.38c (P30): a first heading that repeats the title is not repeated.
    expect(
      boardNotePreview(
        '''#show: tylog.note.with(id: "lab", title: "Lab", kind: "place")

= Lab
Optics room
''',
        title: 'Lab',
      ),
      'Optics room\n',
    );
    expect(
      boardNotePreview('''#import "/_system/tylog.typ" as tylog

#show: tylog.note.with(
  id: "castle",
  title: "Castle (old)",
  kind: "place",
  properties: (note: "a \\" ) b",),
)

= Castle
Body
'''),
      'Castle\nBody\n',
    );
  });

  testWidgets('Library Boards lists board titles and card counts', (
    tester,
  ) async {
    await tester.runAsync(
      () => writeBoard(
        storage,
        Board(
          id: 'listed',
          title: 'Research map',
          layout: 'free',
          cards: const [
            BoardCard(id: 'one', type: 'text', text: 'One'),
            BoardCard(id: 'two', type: 'text', text: 'Two'),
          ],
        ),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: BoardsTab(storage: storage, index: null)),
      ),
    );
    await settleUntil(
      tester,
      () => find.text('Research map').evaluate().isNotEmpty,
    );
    expect(find.text('Research map'), findsOneWidget);
    expect(find.text('2 cards'), findsOneWidget);
  });

  testWidgets('Library Boards leaves family trees out (J-007)', (tester) async {
    const person = NoteRef(
      id: 'ana',
      path: 'ana.typ',
      title: 'Ana',
      kind: 'person',
      outgoingLinks: [],
    );
    const index = VaultIndex(
      notesByPath: {'ana.typ': person},
      backlinksByTarget: {},
    );
    await tester.runAsync(
      () => writeBoard(
        storage,
        const Board(id: 'listed', title: 'Research map', layout: 'free'),
      ),
    );
    await tester.runAsync(
      () => writeBoard(
        storage,
        const Board(
          id: 'family-ana',
          title: 'Ana family tree',
          layout: 'free',
          scopeEntity: 'ana',
          cards: [BoardCard(id: 'ana', type: 'person', text: 'Ana')],
        ),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BoardsTab(storage: storage, index: index),
        ),
      ),
    );
    await settleUntil(
      tester,
      () => find.text('Research map').evaluate().isNotEmpty,
    );
    expect(find.text('Research map'), findsOneWidget);
    expect(find.text('Ana'), findsNothing);
    expect(find.textContaining('0 tasks'), findsNothing);
  });

  testWidgets('Library opens each board layout in its matching editor', (
    tester,
  ) async {
    const entity = NoteRef(
      id: 'project',
      path: 'p.typ',
      title: 'Project',
      outgoingLinks: [],
    );
    const index = VaultIndex(
      notesByPath: {'p.typ': entity},
      backlinksByTarget: {},
    );
    await tester.runAsync(() async {
      await writeBoard(
        storage,
        const Board(id: 'cols', title: 'Columns', scopeEntity: 'project'),
      );
      await writeBoard(
        storage,
        const Board(id: 'free', title: 'Canvas', layout: 'free'),
      );
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BoardsTab(
            storage: storage,
            index: index,
            onOpenColumns: (context, board) => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => EntityBoard(
                  entity: entity,
                  boardId: board.id,
                  vault: Vault.withStorage(storage),
                  index: index,
                  setStatus: (_, _) async {},
                  mutateNote: (_, _) async => false,
                  refreshIndex: () async => index,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await settleUntil(tester, () => find.text('Project').evaluate().isNotEmpty);
    await tester.tap(find.text('Project'));
    await tester.pump(const Duration(milliseconds: 400));
    await settleUntil(
      tester,
      () =>
          find.byKey(const ValueKey('board-column-todo')).evaluate().isNotEmpty,
    );
    expect(find.byType(EntityBoard), findsOneWidget);
    expect(find.byKey(const ValueKey('board-column-todo')), findsOneWidget);
    await tester.pageBack();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Canvas'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(Whiteboard), findsOneWidget);
  });

  testWidgets('Library lists an entity with children without a board file', (
    tester,
  ) async {
    const parent = NoteRef(
      id: 'parent',
      path: 'parent.typ',
      title: 'Parent',
      kind: 'person',
      outgoingLinks: [],
    );
    const child = NoteRef(
      id: 'child',
      path: 'child.typ',
      title: 'Child',
      kind: 'person',
      partOf: ['parent'],
      outgoingLinks: [],
    );
    const index = VaultIndex(
      notesByPath: {'parent.typ': parent, 'child.typ': child},
      backlinksByTarget: {},
    );
    Board? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BoardsTab(
            storage: storage,
            index: index,
            onOpenColumns: (_, board) => opened = board,
          ),
        ),
      ),
    );
    await settleUntil(tester, () => find.text('Parent').evaluate().isNotEmpty);
    expect(find.text('Parent'), findsOneWidget);
    expect(find.text('0 tasks · 0 issues · 1 child'), findsOneWidget);
    await tester.tap(find.text('Parent'));
    expect(opened?.scopeEntity, 'parent');
    expect(
      await tester.runAsync(() => storage.exists(boardPath('parent'))),
      isFalse,
    );
  });

  Future<void> dragOnBoard(WidgetTester tester, VaultStorage target) async {
    const board = Board(
      id: 'back',
      title: 'Back board',
      layout: 'free',
      cards: [BoardCard(id: 'card', type: 'text', text: 'Move', x: 30, y: 30)],
    );
    await tester.runAsync(() => writeBoard(storage, board));
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      Whiteboard(board: board, storage: target, index: null),
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await settleHash(tester);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('board-card-card'))),
    );
    await gesture.moveBy(const Offset(50, 50));
    await gesture.moveBy(const Offset(50, 50));
    await gesture.up();
    await tester.pump();
  }

  testWidgets('after a failed save Back offers to stay or leave', (
    tester,
  ) async {
    await dragOnBoard(tester, ReadOnlyVaultStorage(storage));
    await tester.tap(find.byType(BackButton));
    await settleUntil(tester, () => find.text('Stay').evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stay'));
    await tester.pumpAndSettle();
    expect(find.byType(Whiteboard), findsOneWidget);
    await tester.binding.handlePopRoute();
    // It tries to save once more before it asks.
    await settleUntil(
      tester,
      () => find.text('Leave without saving').evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Leave without saving'));
    await tester.pumpAndSettle();
    expect(find.byType(Whiteboard), findsNothing);
  });

  testWidgets('back waits for a dragged card to save', (tester) async {
    await dragOnBoard(tester, storage);
    await tester.tap(find.byType(BackButton));
    final backDeadline = DateTime.now().add(const Duration(seconds: 20));
    while (find.byType(Whiteboard).evaluate().isNotEmpty &&
        DateTime.now().isBefore(backDeadline)) {
      await settleIo(tester);
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(Whiteboard), findsNothing);
    final saved = await pollIo(tester, () async {
      final b = await readBoard(storage, 'back');
      return b != null && b.cards.single.x != 30 ? b : null;
    });
    expect(saved?.cards.single.x, greaterThan(30));
  });

  testWidgets('disk change preserves local board as a conflict copy', (
    tester,
  ) async {
    const board = Board(
      id: 'conflict',
      title: 'Local',
      layout: 'free',
      cards: [BoardCard(id: 'card', type: 'text', text: 'Move', x: 30, y: 30)],
    );
    await tester.runAsync(() => writeBoard(storage, board));
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(
          board: board,
          storage: storage,
          index: null,
          deviceId: 'phone',
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await settleHash(tester);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('board-card-card'))),
    );
    await gesture.moveBy(const Offset(50, 50));
    await gesture.moveBy(const Offset(50, 50));
    await gesture.up();
    await tester.pump();
    await tester.runAsync(
      () => writeBoard(
        storage,
        const Board(id: 'conflict', title: 'Remote', layout: 'free'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    final copy = await pollIo(
      tester,
      () => readBoard(storage, 'conflict.conflict-phone'),
    );
    await settleUntil(tester, () => find.text('Remote').evaluate().isNotEmpty);
    expect(copy?.cards.single.x, greaterThan(30));
    expect(find.text('Remote'), findsOneWidget);
    expect(
      find.text(
        'Whiteboard changed on another device - your version saved as a copy',
      ),
      findsOneWidget,
    );
    final remote = await tester.runAsync(() => readBoard(storage, 'conflict'));
    expect(remote?.title, 'Remote');
  });

  testWidgets("New whiteboard creates a board file", (tester) async {
    final controller = BoardsTabController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BoardsTab(
            storage: storage,
            index: null,
            controller: controller,
          ),
        ),
      ),
    );
    await tester.pump();
    controller.newWhiteboard!();
    await tester.pump();
    final files = await pollIo(tester, () async {
      final entries = await storage.list(path: 'boards');
      return entries
          .where((entry) => entry.path.endsWith('.board.json'))
          .toList();
    });
    expect(files, hasLength(1));
  });

  testWidgets('a second new whiteboard gets a name of its own', (tester) async {
    await tester.runAsync(
      () => writeBoard(
        storage,
        Board(id: 'first', title: 'Whiteboard', layout: 'free'),
      ),
    );
    final controller = BoardsTabController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BoardsTab(
            storage: storage,
            index: null,
            controller: controller,
          ),
        ),
      ),
    );
    await pollIo(
      tester,
      () async => find.text('Whiteboard').evaluate().toList(),
    );
    controller.newWhiteboard!();
    await tester.pump();
    final files = await pollIo(tester, () async {
      final entries = await storage.list(path: 'boards');
      final made = [
        for (final entry in entries)
          if (entry.path.contains('wb-')) entry.path,
      ];
      return [for (final path in made) await storage.readText(path)];
    });
    expect(files?.single, contains('"Whiteboard 2"'));
  });

  testWidgets('culls offscreen cards and renders missing references', (
    tester,
  ) async {
    await tester.runAsync(
      () => writeBoard(
        storage,
        Board(
          id: 'culling',
          title: 'Cull',
          layout: 'free',
          cards: const [
            BoardCard(
              id: 'missing-ref',
              type: 'note',
              ref: 'deleted',
              x: 30,
              y: 30,
            ),
            BoardCard(
              id: 'far-away',
              type: 'text',
              text: 'Far away',
              x: 5000,
              y: 5000,
            ),
          ],
        ),
      ),
    );
    final cullingBoard = await tester.runAsync<Board?>(
      () => readBoard(storage, 'culling'),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(board: cullingBoard!, storage: storage, index: null),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('missing'), findsOneWidget);
    expect(find.byKey(const ValueKey('board-card-far-away')), findsNothing);
    expect(find.text('Far away'), findsNothing);
  });

  testWidgets('dragging saves the new snapped position after debounce', (
    tester,
  ) async {
    const original = BoardCard(
      id: 'drag',
      type: 'text',
      text: 'Drag me',
      x: 30,
      y: 30,
    );
    await tester.runAsync(
      () => writeBoard(
        storage,
        const Board(
          id: 'drag-board',
          title: 'Drag',
          layout: 'free',
          cards: [original],
        ),
      ),
    );
    final board = (await tester.runAsync(
      () => readBoard(storage, 'drag-board'),
    ))!;
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(board: board, storage: storage, index: null),
      ),
    );
    // Let the board's real-disk start (hash read) finish first: under a
    // full-suite load it landed mid-drag and the card stayed at 30 (FR gates).
    await settleHash(tester);
    await tester.pump(const Duration(milliseconds: 400));
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('board-card-drag'))),
    );
    await gesture.moveBy(const Offset(20, 20));
    await gesture.moveBy(const Offset(40, 40));
    await gesture.moveBy(const Offset(40, 40));
    await gesture.up();
    await tester.pump();
    final uiPosition = tester.getTopLeft(
      find.byKey(const ValueKey('board-card-drag')),
    );
    expect(uiPosition.dx, greaterThan(30));
    await tester.pump(const Duration(milliseconds: 600));
    Board? saved;
    // The debounced write can land late on a busy machine (W63.14).
    await settleUntilAsync(tester, () async {
      saved = await readBoard(storage, 'drag-board');
      return saved?.cards.single.x != 30;
    });
    expect(saved, isNotNull);
    expect(saved!.cards.single.x, greaterThan(30));
    expect(saved!.cards.single.x % 8, 0);
    expect(saved!.cards.single.y % 8, 0);
  });

  testWidgets('entity header Whiteboard action creates and opens its board', (
    tester,
  ) async {
    const entity = NoteRef(
      id: 'person-42',
      path: 'people/person-42.typ',
      title: 'Ada',
      outgoingLinks: [],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: EntityHeader(
              note: entity,
              onOpenUrl: (_) {},
              onOpenBoard: () => _openEntityWhiteboard(
                context,
                storage: storage,
                index: null,
                entityId: entity.id,
                title: entity.title,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('entity-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entity-board-button')));
    await tester.pump();
    await settleUntil(
      tester,
      () => find.byType(Whiteboard).evaluate().isNotEmpty,
    );
    // Opening creates the board in memory only; the first edit writes the file.
    final state = tester.state(find.byType(Whiteboard)) as dynamic;
    expect((state.board as Board).title, 'Ada');
    expect((state.board as Board).scopeEntity, 'person-42');
    expect(
      await tester.runAsync(() => readBoard(storage, 'person-42-wb')),
      isNull,
    );
  });
  testWidgets(
    'entity Tree opens and pins nodes and edges without duplicate cards',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const root = NoteRef(
        id: 'root',
        path: 'root.typ',
        title: 'Root',
        kind: 'person',
        outgoingLinks: [],
      );
      const child = NoteRef(
        id: 'child',
        path: 'child.typ',
        title: 'Child',
        kind: 'person',
        outgoingLinks: [],
        partOf: ['root'],
      );
      const index = VaultIndex(
        notesByPath: {'root.typ': root, 'child.typ': child},
        backlinksByTarget: {},
      );
      await tester.runAsync(() async {
        await storage.writeText('root.typ', 'root');
        await storage.writeText('child.typ', 'child');
        await writeBoard(
          storage,
          const Board(
            id: 'root-wb',
            title: 'Root',
            layout: 'free',
            scopeEntity: 'root',
            cards: [BoardCard(id: 'existing', type: 'entity', ref: 'child')],
          ),
        );
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: EntityHeader(
                note: root,
                onOpenUrl: (_) {},
                onOpenBoard: () => _openEntityWhiteboard(
                  context,
                  storage: storage,
                  index: index,
                  entityId: root.id,
                  title: root.title,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('entity-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('entity-board-button')));
      await tester.pump();
      for (
        var i = 0;
        i < 250 &&
            find.byKey(const Key('board-add-contents')).evaluate().isEmpty;
        i++
      ) {
        await settleIo(tester);
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const Key('board-add-contents')));
      await tester.pump();
      Board? saved;
      for (var i = 0; i < 250; i++) {
        saved = await tester.runAsync<Board?>(() async {
          try {
            return await readBoard(storage, 'root-wb');
          } on FormatException {
            return null; // A concurrent save may still be writing the file.
          }
        });
        if (saved?.edges.isNotEmpty == true) break;
        await settleIo(tester);
      }
      expect(saved!.cards, hasLength(2));
      expect(saved.cards.where((c) => c.ref == 'child'), hasLength(1));
      expect(saved.edges.single.to, 'existing');
      expect(
        saved.edges.single.from,
        saved.cards.singleWhere((c) => c.ref == 'root').id,
      );
    },
  );
  testWidgets('adds note, task, text and link cards', (tester) async {
    const note = NoteRef(
      id: 'n',
      path: 'n.typ',
      title: 'Chosen note',
      outgoingLinks: [],
    );
    const index = VaultIndex(
      notesByPath: {'n.typ': note},
      backlinksByTarget: {},
      tasks: [TaskRef(id: 't', notePath: 'n.typ', text: 'Chosen task')],
    );
    await tester.runAsync(() => storage.writeText('n.typ', 'content'));
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(
          board: const Board(id: 'adds', title: 'Adds', layout: 'free'),
          storage: storage,
          index: index,
        ),
      ),
    );
    Future<void> menu(String item) async {
      await tester.tap(find.byTooltip('Add'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text(item));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    await menu('Page, person or place');
    // The row says what the page is, never its id.
    expect(
      find.descendant(of: find.byType(ListTile), matching: find.text('page')),
      findsOneWidget,
    );
    expect(find.text('n'), findsNothing);
    await tester.tap(find.text('Chosen note'));
    await tester.pump(const Duration(milliseconds: 400));
    await menu('Task');
    await tester.tap(find.text('Chosen task'));
    await tester.pump(const Duration(milliseconds: 400));
    await menu('Text');
    await tester.enterText(find.byType(TextField).last, 'Hello card');
    await tester.tap(find.text('Save'));
    await tester.pump(const Duration(milliseconds: 400));
    await menu('Link');
    await tester.enterText(find.byType(TextField).last, 'not a link');
    await tester.tap(find.text('Save'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.textContaining('not a web address'), findsOneWidget);
    await menu('Link');
    await tester.enterText(find.byType(TextField).last, 'example.com');
    await tester.tap(find.text('Save'));
    await tester.pump(const Duration(milliseconds: 600));
    Board? saved;
    await settleUntilAsync(tester, () async {
      saved = await readBoard(storage, 'adds');
      return saved?.cards.length == 4;
    });
    expect(saved?.cards.map((c) => c.type), ['note', 'task', 'text', 'url']);
    expect(saved?.cards[2].text, 'Hello card');
    expect(saved?.cards[3].ref, 'https://example.com');
  });

  testWidgets('connects and deletes edges and moves a frame with its card', (
    tester,
  ) async {
    const board = Board(
      id: 'edges',
      title: 'Edges',
      layout: 'free',
      cards: [
        BoardCard(
          id: 'a',
          type: 'text',
          text: 'A',
          x: 40,
          y: 80,
          w: 100,
          h: 70,
        ),
        BoardCard(
          id: 'b',
          type: 'text',
          text: 'B',
          x: 340,
          y: 80,
          w: 100,
          h: 70,
        ),
      ],
      frames: [
        BoardFrame(id: 'f', title: 'Group', x: 20, y: 20, w: 200, h: 180),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(board: board, storage: storage, index: null),
      ),
    );
    await tester.tap(find.byTooltip('Draw a line between cards'));
    await tester.pump();
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('connect-a'))),
    );
    await gesture.moveBy(const Offset(40, 0));
    await gesture.moveTo(
      tester.getCenter(find.byKey(const ValueKey('board-card-b'))),
    );
    await gesture.up();
    await tester.pump();
    expect(find.byKey(const ValueKey('edge-')), findsNothing);
    expect(find.byIcon(Icons.delete_outline), findsOneWidget);
    final frameDrag = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('frame-f'))),
    );
    await frameDrag.moveBy(const Offset(30, 30));
    await frameDrag.moveBy(const Offset(40, 40));
    await frameDrag.up();
    await tester.pump(const Duration(milliseconds: 600));
    Board? saved;
    await settleUntilAsync(tester, () async {
      saved = await readBoard(storage, 'edges');
      return saved != null &&
          saved!.edges.isNotEmpty &&
          saved!.frames.single.x > 20;
    });
    expect(saved?.edges, hasLength(1));
    expect(saved!.cards.first.x, greaterThan(40));
    // screen readers hear the cards' names, not their ids (persona night N-010)
    expect(find.bySemanticsLabel('Link from A to B'), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('edge-${saved!.edges.single.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete line'));
    await tester.pump(const Duration(milliseconds: 600));
    await settleUntilAsync(tester, () async {
      saved = await readBoard(storage, 'edges');
      return saved != null && saved!.edges.isEmpty;
    });
    expect(saved?.edges, isEmpty);
  });
  testWidgets('tap selects a card and Open edits it', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(
          board: const Board(
            id: 'select',
            title: 'Select',
            layout: 'free',
            cards: [
              BoardCard(id: 'a', type: 'text', text: 'Hello', x: 30, y: 30),
            ],
          ),
          storage: storage,
          index: null,
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('board-card-a')));
    await tester.pump();
    expect(find.byType(AlertDialog), findsNothing);
    await tester.tap(find.byTooltip('Open selected card'));
    await tester.pump();
    expect(find.byType(AlertDialog), findsOneWidget);
  });

  testWidgets('frame drag does not pick up cards it sweeps over', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(
          board: const Board(
            id: 'sweep',
            title: 'Sweep',
            layout: 'free',
            frames: [
              BoardFrame(id: 'f', title: 'Frame', x: 10, y: 10, w: 100, h: 100),
            ],
            cards: [
              BoardCard(
                id: 'outside',
                type: 'text',
                text: 'Outside',
                x: 130,
                y: 30,
                w: 80,
                h: 50,
              ),
            ],
          ),
          storage: storage,
          index: null,
        ),
      ),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('frame-f'))),
    );
    await gesture.moveBy(const Offset(80, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(40, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(40, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(40, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(40, 0));
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 600));
    Board? saved;
    await settleUntilAsync(tester, () async {
      saved = await readBoard(storage, 'sweep');
      return saved != null;
    });
    expect(saved!.cards.single.x, 130);
  });

  testWidgets('copies a picked image into the board assets', (tester) async {
    final input = File('${dir.path}/picture.png');
    await tester.runAsync(() => input.writeAsBytes([1, 2, 3, 4]));
    final originalPlatform = FilePickerPlatform.instance;
    FilePickerPlatform.instance = _FakeFilePickerPlatform(
      _PickedPlatformFile('picture.png', input.path, 4),
    );
    addTearDown(() => FilePickerPlatform.instance = originalPlatform);
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(
          board: const Board(id: 'images', title: 'Images', layout: 'free'),
          storage: storage,
          index: null,
        ),
      ),
    );
    await tester.tap(find.byTooltip('Add'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Image from file'));
    await tester.pump(const Duration(milliseconds: 600));
    Board? saved;
    await settleUntilAsync(tester, () async {
      saved = await readBoard(storage, 'images');
      return saved?.cards.isNotEmpty == true;
    }, pump: const Duration(milliseconds: 100));
    expect(saved?.cards.single.type, 'asset');
    expect(saved?.cards.single.ref, 'assets/boards/images/9f64a747.png');
    expect(
      await tester.runAsync(() => storage.readBytes(saved!.cards.single.ref!)),
      [1, 2, 3, 4],
    );
  });
  testWidgets('creates a frame and pastes text and URLs', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(
          board: const Board(id: 'paste', title: 'Paste', layout: 'free'),
          storage: storage,
          index: null,
        ),
      ),
    );
    await tester.tap(find.byTooltip('Add a frame'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextField), 'Ideas');
    await tester.tap(find.text('Save'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    var clipboard = 'Pasted text';
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.getData') return {'text': clipboard};
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.tap(find.byTooltip('Paste'));
    await tester.pump();
    clipboard = 'https://example.org';
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump(const Duration(milliseconds: 600));
    Board? saved;
    await settleUntilAsync(tester, () async {
      saved = await readBoard(storage, 'paste');
      return saved?.cards.length == 2 && saved?.frames.length == 1;
    }, pump: const Duration(milliseconds: 100));
    expect(saved?.frames.single.title, 'Ideas');
    expect(saved?.cards.map((c) => c.type), ['text', 'url']);
    expect(saved?.cards.first.text, 'Pasted text');
  });
  testWidgets('drag reuses reads and decodes a sized thumbnail', (
    tester,
  ) async {
    final counted = CountingStorage(dir);
    await tester.runAsync(() async {
      await counted.writeBytes(
        'image.png',
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/aXkAAAAASUVORK5CYII=',
        ),
      );
      await counted.writeText('note.typ', 'Note excerpt');
    });
    const note = NoteRef(
      id: 'n',
      path: 'note.typ',
      title: 'Note',
      outgoingLinks: [],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(
          board: const Board(
            id: 'cache',
            title: 'Cache',
            layout: 'free',
            cards: [
              BoardCard(
                id: 'image',
                type: 'asset',
                ref: 'image.png',
                x: 20,
                y: 20,
              ),
              BoardCard(id: 'note', type: 'note', ref: 'n', x: 300, y: 20),
            ],
          ),
          storage: counted,
          index: const VaultIndex(
            notesByPath: {'note.typ': note},
            backlinksByTarget: {},
          ),
        ),
      ),
    );
    // The picture's read ends too, so it cannot be counted during the drag.
    await settleUntil(
      tester,
      () =>
          find.text('Note excerpt').evaluate().isNotEmpty &&
          find.byType(Image).evaluate().isNotEmpty,
    );
    expect(find.text('Note excerpt'), findsOneWidget);
    final image = tester.widget<Image>(find.byType(Image).first);
    expect(image.image, isA<ResizeImage>());
    expect((image.image as ResizeImage).width, greaterThan(0));
    final reads = counted.reads;
    await tester.drag(
      find.byKey(const ValueKey('board-card-note')),
      const Offset(30, 30),
    );
    await tester.pump();
    expect(counted.reads, reads);
  });

  testWidgets('keyboard moves and deletes selected card', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(
          board: const Board(
            id: 'keys',
            title: 'Keys',
            layout: 'free',
            cards: [
              BoardCard(
                id: 'key-card',
                type: 'text',
                text: 'Keyboard',
                x: 32,
                y: 32,
              ),
            ],
          ),
          storage: storage,
          index: null,
        ),
      ),
    );
    final card = find.byKey(const ValueKey('board-card-key-card'));
    await tester.tap(card);
    await tester.pump();
    final before = tester.getTopLeft(card);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(tester.getTopLeft(card).dx, before.dx + 8);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pump();
    expect(card, findsNothing);
  });

  const pair = Board(
    id: 'pair',
    title: 'Pair',
    layout: 'free',
    cards: [
      BoardCard(id: 'a', type: 'text', text: 'A', x: 40, y: 80, w: 100, h: 70),
      BoardCard(id: 'b', type: 'text', text: 'B', x: 240, y: 80, w: 100, h: 70),
    ],
    edges: [BoardEdge(id: 'ab', from: 'a', to: 'b')],
  );
  final a = find.byKey(const ValueKey('board-card-a'));
  final b = find.byKey(const ValueKey('board-card-b'));

  Future<dynamic> pumpPair(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(board: pair, storage: storage, index: null),
      ),
    );
    await tester.pump();
    return tester.state(find.byType(Whiteboard)) as dynamic;
  }

  List<num> xs(dynamic state) => [
    for (final card in (state.board as Board).cards) card.x,
  ];

  Future<void> chord(
    WidgetTester tester,
    LogicalKeyboardKey key, {
    bool shift = false,
  }) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(key);
    if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
  }

  testWidgets('moves two cards together and undoes and redoes it', (
    tester,
  ) async {
    final state = await pumpPair(tester);
    expect(find.byTooltip('Undo'), findsNothing);
    await tester.tap(a);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tap(b);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    final gesture = await tester.startGesture(tester.getCenter(a));
    await gesture.moveBy(const Offset(40, 0));
    await gesture.moveBy(const Offset(40, 0));
    await gesture.moveBy(const Offset(40, 0));
    await gesture.up();
    await tester.pump();
    final moved = xs(state);
    expect(moved[0], greaterThan(40));
    expect(moved[1] - moved[0], 200);
    await tester.tap(find.byTooltip('Undo'));
    await tester.pump();
    expect(xs(state), [40, 240]);
    await tester.tap(find.byTooltip('Redo'));
    await tester.pump();
    expect(xs(state), moved);
    await chord(tester, LogicalKeyboardKey.keyZ);
    expect(xs(state), [40, 240]);
    await chord(tester, LogicalKeyboardKey.keyZ, shift: true);
    expect(xs(state), moved);
    await tester.pump(const Duration(milliseconds: 600));
  });

  testWidgets('a Shift drag on empty board selects; delete and undo', (
    tester,
  ) async {
    final state = await pumpPair(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    final gesture = await tester.startGesture(
      tester.getTopLeft(a) - const Offset(20, 20),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveBy(const Offset(40, 40));
    await gesture.moveTo(tester.getCenter(b));
    await gesture.up();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(state.selection.cards, {'a', 'b'});
    await tester.tap(find.byTooltip('Delete selection'));
    await tester.pump();
    expect((state.board as Board).cards, isEmpty);
    expect(find.text('Removed 2 cards'), findsOneWidget);
    await chord(tester, LogicalKeyboardKey.keyZ);
    expect((state.board as Board).cards, hasLength(2));
    expect((state.board as Board).edges, hasLength(1));
    await tester.pump(const Duration(milliseconds: 600));
  });

  testWidgets('long press, Select more, duplicate, copy and paste', (
    tester,
  ) async {
    String? clipboard;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String;
        }
        if (call.method == 'Clipboard.getData') return {'text': clipboard};
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final state = await pumpPair(tester);
    await tester.longPress(a);
    await tester.pump();
    await tester.tap(find.text('Select more'));
    await tester.pump();
    await tester.tap(b);
    await tester.pump();
    expect(state.selection.cards, {'a', 'b'});
    await tester.tap(find.byTooltip('Duplicate selection'));
    await tester.pump();
    var board = state.board as Board;
    expect(board.cards, hasLength(4));
    expect(board.edges, hasLength(2));
    expect(board.cards[2].x, 64);
    await tester.tap(find.byTooltip('Copy selection'));
    await tester.pump();
    await chord(tester, LogicalKeyboardKey.keyV);
    board = state.board as Board;
    expect(board.cards, hasLength(6));
    expect(board.edges, hasLength(3));
    await chord(tester, LogicalKeyboardKey.keyA);
    expect(state.selection.cards, hasLength(6));
    await tester.pump(const Duration(milliseconds: 600));
  });

  testWidgets('a copied drawing or frame alone pastes as a copy; Ctrl+Y '
      'redoes', (tester) async {
    // A clipboard that keeps no text at all: the clip is the board's own.
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(
          board: const Board(
            id: 'sketch',
            title: 'Sketch',
            layout: 'free',
            strokes: [
              BoardStroke(
                id: 's',
                points: [InkPoint(40, 40), InkPoint(120, 80)],
              ),
            ],
          ),
          storage: storage,
          index: null,
        ),
      ),
    );
    await tester.pump();
    final state = tester.state(find.byType(Whiteboard)) as dynamic;
    Board board() => state.board as Board;

    await chord(tester, LogicalKeyboardKey.keyA);
    await chord(tester, LogicalKeyboardKey.keyC);
    await chord(tester, LogicalKeyboardKey.keyV);
    await tester.pump();
    expect(board().strokes, hasLength(2));
    final copy = board().strokes.last;
    expect(copy.points.first.x, isNot(40));
    expect(copy.points.last.x - copy.points.first.x, 80);
    expect(state.selection.strokes, {copy.id});
    // One step back, and Ctrl+Y forward again.
    await chord(tester, LogicalKeyboardKey.keyZ);
    expect(board().strokes, hasLength(1));
    expect(state.canUndo, isFalse);
    await chord(tester, LogicalKeyboardKey.keyY);
    expect(board().strokes, hasLength(2));

    // A frame alone.
    state.change(
      Board.fromJson({
        ...const Board(id: 'sketch', title: 'Sketch', layout: 'free').toJson(),
        'frames': [
          const BoardFrame(
            id: 'f',
            title: 'Room',
            x: 0,
            y: 0,
            w: 320,
            h: 240,
          ).toJson(),
        ],
      }),
    );
    await tester.pump();
    await chord(tester, LogicalKeyboardKey.keyA);
    await chord(tester, LogicalKeyboardKey.keyC);
    await chord(tester, LogicalKeyboardKey.keyV);
    await tester.pump();
    expect(board().frames.map((f) => f.title), ['Room', 'Room']);
    expect(state.selection.frames, {board().frames.last.id});
    BoardClip.copied = null;
    await tester.pump(const Duration(seconds: 2));
  });

  // Role tests 2026-12-24: what a screen reader and a finger meet.
  const told = Board(
    id: 'told',
    title: 'Told',
    layout: 'free',
    cards: [
      BoardCard(
        id: '1700000000000001',
        type: 'text',
        x: 0,
        y: 0,
        w: 120,
        h: 80,
      ),
      BoardCard(
        id: '1700000000000002',
        type: 'text',
        text: 'Near',
        x: 138,
        y: 0,
        w: 120,
        h: 80,
      ),
      BoardCard(
        id: '1700000000000003',
        type: 'url',
        ref: 'https://example.org/a/rather/long/address/of/a/page',
        x: 0,
        y: 100,
        w: 200,
        h: 56,
      ),
    ],
    edges: [
      BoardEdge(id: 'e', from: '1700000000000001', to: '1700000000000002'),
    ],
  );

  testWidgets('no card id is read out, and a short link is 48 dp to tap', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(board: told, storage: storage, index: null),
      ),
    );
    await tester.pump();
    // The low link card does not overflow.
    expect(tester.takeException(), isNull);
    expect(find.bySemanticsLabel(RegExp(r'\d{6,}')), findsNothing);
    expect(find.bySemanticsLabel('text card Untitled'), findsOneWidget);
    expect(find.bySemanticsLabel('Link from Untitled to Near'), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const ValueKey('edge-e'))),
      const Size(48, 48),
    );
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    handle.dispose();
  });

  testWidgets('the text fields of a board have a name', (tester) async {
    final handle = tester.ensureSemantics();
    tester.view.physicalSize = const Size(1100, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(board: told, storage: storage, index: null),
      ),
    );
    await tester.pump();
    final state = tester.state(find.byType(Whiteboard)) as dynamic;
    for (final title in ['Text', 'Link', 'Frame title']) {
      state.prompt(title);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        tester.getSemantics(find.byType(TextFormField)),
        isSemantics(isTextField: true, label: title),
        reason: title,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }
    await tester.tap(find.byTooltip('Find and share'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Find on whiteboard'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      tester.getSemantics(find.byKey(const Key('board-find-field'))),
      isSemantics(isTextField: true, label: 'Find on whiteboard'),
    );
    handle.dispose();
  });

  // Faults a tester reproduced, 2026-12-24.
  const fixes = Board(
    id: 'fixes',
    title: 'Fixes',
    layout: 'free',
    cards: [BoardCard(id: 'a', type: 'text', text: 'A', x: 80, y: 160)],
  );

  Board fixed() =>
      parseBoard(File('${dir.path}/${boardPath('fixes')}').readAsStringSync());

  Future<dynamic> openPushed(WidgetTester tester, Board board) async {
    await tester.runAsync(() => writeBoard(storage, board));
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      Whiteboard(board: board, storage: storage, index: null),
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final state = tester.state(find.byType(Whiteboard)) as dynamic;
    await settleUntil(tester, () => state.fileExists == true);
    return state;
  }

  Future<void> gone(WidgetTester tester) async {
    await settleUntil(
      tester,
      () => find.byType(Whiteboard).evaluate().isEmpty,
      pump: const Duration(milliseconds: 50),
    );
    expect(find.byType(Whiteboard), findsNothing);
  }

  testWidgets('Back in the middle of a pen stroke saves the stroke', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await openPushed(tester, fixes);
    await tester.tap(find.byTooltip('Draw'));
    await tester.pump();
    final pen = await tester.startGesture(
      const Offset(300, 300),
      kind: PointerDeviceKind.mouse,
    );
    await pen.moveBy(const Offset(40, 30));
    await pen.moveBy(const Offset(40, -30));
    await tester.binding.handlePopRoute();
    await gone(tester);
    await pen.up();
    await settleUntil(tester, () => fixed().strokes.isNotEmpty);
    expect(fixed().strokes.single.points, hasLength(3));
  });

  testWidgets('Undo of a removed frame after Back puts it in the saved board', (
    tester,
  ) async {
    final board = Board.fromJson({
      ...fixes.toJson(),
      'viewport': const BoardViewport(x: 1).toJson(),
      'frames': [
        const BoardFrame(
          id: 'f',
          title: 'Room',
          x: 400,
          y: 100,
          w: 300,
          h: 200,
        ).toJson(),
      ],
    });
    await openPushed(tester, board);
    await tester.tap(find.byKey(const ValueKey('frame-f')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete frame'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await gone(tester);
    await tester.pumpAndSettle();
    expect(fixed().frames, isEmpty);
    await tester.tap(find.text('Undo'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await settleUntil(tester, () => fixed().frames.isNotEmpty);
    expect(fixed().frames.single.title, 'Room');
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('Undo of a card deleted while dragged puts it where it was', (
    tester,
  ) async {
    final state = await openPushed(tester, fixes);
    Board board() => state.board as Board;
    final drag = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('board-card-a'))),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(80, 40));
    await drag.moveBy(const Offset(80, 40));
    await tester.pump();
    final start = (80, 160);
    expect(board().cards.single.x, greaterThan(80));
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pump();
    expect(board().cards, isEmpty);
    await drag.up();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo'));
    await tester.pump();
    expect((board().cards.single.x, board().cards.single.y), start);
    // Back over the delete and its undo: the card never was elsewhere.
    state.undo();
    state.undo();
    await tester.pump();
    expect((board().cards.single.x, board().cards.single.y), start);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('the first view fits frames and pen strokes, as Fit to screen', (
    tester,
  ) async {
    final board = Board.fromJson({
      ...fixes.toJson(),
      'frames': [
        const BoardFrame(
          id: 'f',
          title: 'Room',
          x: 40,
          y: -200,
          w: 300,
          h: 200,
        ).toJson(),
      ],
      'strokes': [
        const BoardStroke(
          id: 's',
          points: [InkPoint(100, 100), InkPoint(1200, 100)],
        ).toJson(),
      ],
    });
    await openPushed(tester, board);
    final view = tester.getRect(find.byType(InteractiveViewer));
    final title = tester.getRect(find.byKey(const ValueKey('frame-f')));
    expect(view.contains(title.topLeft), isTrue, reason: '$title in $view');
    final transform =
        (tester.state(find.byType(Whiteboard)) as dynamic).transform
            as TransformationController;
    final end = MatrixUtils.transformPoint(
      transform.value,
      const Offset(51200, 50100),
    );
    expect(end.dx, lessThanOrEqualTo(view.width));
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('a locked text card does not open to edit', (tester) async {
    final state = await openPushed(tester, fixes.setLocked({'a'}, true));
    await tester.tap(find.byKey(const ValueKey('board-card-a')));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(TextFormField), findsNothing);
    expect(find.text('1 locked item stays'), findsOneWidget);
    expect((state.board as Board).cards.single.text, 'A');
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a tap on a pen stroke over a card selects the stroke', (
    tester,
  ) async {
    final state = await openPushed(
      tester,
      fixes.copyWith(
        strokes: const [
          BoardStroke(id: 's', points: [InkPoint(60, 200), InkPoint(400, 200)]),
        ],
      ),
    );
    final at =
        tester.getTopLeft(find.byType(InteractiveViewer)) +
        MatrixUtils.transformPoint(
          (state.transform as TransformationController).value,
          const Offset(50200, 50203),
        );
    await tester.tapAt(at);
    await tester.pump();
    expect(state.selection.strokes, {'s'});
    expect(state.selection.cards, isEmpty);
    // Away from the line the card is what was tapped.
    await tester.tapAt(at + const Offset(0, 30));
    await tester.pump();
    expect(state.selection.cards, {'a'});
    expect(state.selection.strokes, isEmpty);
    await tester.pump(const Duration(seconds: 2));
  });
}

/// Opens the board of an entity as the app does: made in memory, written on
/// the first edit.
Future<void> _openEntityWhiteboard(
  BuildContext context, {
  required VaultStorage storage,
  required VaultIndex? index,
  required String entityId,
  required String title,
  Future<Uint8List?> Function(String)? imageResolver,
  ValueChanged<String>? onOpenPath,
  String deviceId = 'unknown',
}) async {
  final id = '$entityId-wb';
  final path = boardPath(id);
  late Board board;
  String? hash;
  if (await storage.exists(path)) {
    final text = await storage.readText(path);
    board = parseBoard(text);
    hash = sha256.convert(utf8.encode(text)).toString();
  } else {
    // Created in memory; the first real edit writes the file.
    board = Board(id: id, title: title, layout: 'free', scopeEntity: entityId);
    hash = null;
  }
  if (!context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => Whiteboard(
        board: board,
        initialHash: hash,
        deviceId: deviceId,
        storage: storage,
        index: index,
        imageResolver: imageResolver,
        onOpenPath: onOpenPath,
      ),
    ),
  );
}
