import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cross_file/cross_file.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/task_pictures.dart';
import 'package:anthorum/widgets/unified_board.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

final class _Picked extends PlatformFile {
  _Picked(this.name, this.bytes);
  @override
  final String name;
  final Uint8List bytes;
  @override
  String get path => name;
  @override
  Uri get uri => Uri.file(name);
  @override
  XFile get xFile => XFile.fromData(bytes, name: name);
  @override
  int lengthSync() => bytes.length;
  @override
  Future<int> length() async => bytes.length;
  @override
  Future<Uint8List> readAsBytes() async => bytes;
  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(bytes);
}

final class _Picker extends FilePickerPlatform {
  List<PlatformFile> files = const [];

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
  }) async => files;
}

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

const _entity = NoteRef(id: 'p', path: 'p.typ', title: 'P', outgoingLinks: []);

/// A board over one note, whose index follows what is written to the note.
class _Note {
  _Note(this.vault);
  final Vault vault;
  String source = '#tylog.task(id: "a", text: "Ana")';
  bool fails = false;

  String? get pictures =>
      RegExp('"pictures": "([^"]*)"').firstMatch(source)?.group(1);

  VaultIndex get index => VaultIndex(
    notesByPath: const {'p.typ': _entity},
    backlinksByTarget: const {},
    tasks: [
      TaskRef(
        id: 'a',
        notePath: 'p.typ',
        text: 'Ana',
        properties: {'pictures': ?pictures},
      ),
    ],
  );
}

/// Lets real file reads and writes finish.
Future<void> _settle(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 300; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    if (done()) break;
  }
  await tester.pumpAndSettle();
}

void main() {
  late _Picker picker;
  setUp(() {
    final original = FilePickerPlatform.instance;
    FilePickerPlatform.instance = picker = _Picker();
    addTearDown(() => FilePickerPlatform.instance = original);
  });

  Future<_Note> open(WidgetTester tester, String layout) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('task-pictures'),
    ))!;
    addTearDown(() => deleteTempDir(dir));
    final note = _Note(Vault(dir));
    await tester.runAsync(() async {
      await note.vault.storage.createDirectory('boards');
      await writeBoard(
        note.vault.storage,
        Board(id: 'p', title: 'P', scopeEntity: 'p', layout: layout),
      );
    });
    await tester.pumpWidget(
      MaterialApp(
        home: UnifiedBoard(
          entity: _entity,
          vault: note.vault,
          index: note.index,
          setStatus: (_, _) async {},
          mutateNote: (_, edit) async {
            if (note.fails) return false;
            note.source = edit(note.source);
            return true;
          },
          refreshIndex: () async => note.index,
        ),
      ),
    );
    await _settle(tester, () => find.text('Ana').evaluate().isNotEmpty);
    return note;
  }

  testWidgets('a picture added in the opened task shows on card and table', (
    tester,
  ) async {
    final note = await open(tester, 'columns');
    expect(find.byType(TaskPictureThumb), findsNothing);
    await tester.tap(find.text('Ana'));
    await tester.pumpAndSettle();

    picker.files = [_Picked('face.PNG', _png)];
    await tester.tap(find.byKey(const Key('task-edit-add-picture')));
    await _settle(tester, () => note.pictures != null);
    final path = note.pictures!;
    expect(path, matches(RegExp(r'^assets/boards/p/[0-9a-f]{8}\.png$')));
    expect(
      await tester.runAsync(() => note.vault.storage.readBytes(path)),
      _png,
    );
    expect(note.vault.isPendingSyncWrite(path), isTrue);
    expect(find.byKey(ValueKey('task-picture-$path')), findsOneWidget);

    // A second one joins it; the same picture again changes nothing.
    picker.files = [
      _Picked('shot.png', Uint8List.fromList([..._png, 0])),
      _Picked('face.png', _png),
    ];
    await tester.tap(find.byKey(const Key('task-edit-add-picture')));
    await _settle(tester, () => note.pictures!.contains(','));
    expect(note.pictures!.split(', '), hasLength(2));
    expect(note.pictures, startsWith(path));

    await tester.tapAt(const Offset(640, 10));
    await tester.pumpAndSettle();
    expect(find.byType(TaskPictureThumb), findsOneWidget);
    expect(find.text('+1'), findsOneWidget);

    await tester.tap(find.byTooltip('Table'));
    await _settle(tester, () => find.text('Pictures').evaluate().isNotEmpty);
    expect(find.byType(TaskPictureThumb), findsOneWidget);
    await tester.tap(find.byKey(const Key('grid-cell-0-2')));
    await tester.pumpAndSettle();
    expect(find.byType(TaskPicturesPage), findsOneWidget);
    expect(find.text('1 of 2'), findsOneWidget);
    await tester.tap(find.byTooltip('Next picture'));
    await tester.pumpAndSettle();
    expect(find.text('2 of 2'), findsOneWidget);
    await tester.drag(find.byType(PageView), const Offset(900, 0));
    await tester.pumpAndSettle();
    expect(find.text('1 of 2'), findsOneWidget);
  });

  testWidgets('a removal that was not saved shows the picture again', (
    tester,
  ) async {
    final sent = <List<String>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: TaskPicturesPage(
          title: 'Hub',
          pictures: const ['a.png', 'b.png', 'c.png'],
          read: (_) async => null,
          onChanged: (pictures) async {
            sent.add(pictures);
            return sent.length > 1;
          },
        ),
      ),
    );
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byTooltip('Remove picture'));
      await tester.pumpAndSettle();
    }
    expect(sent.last, ['b.png', 'c.png']);
    expect(sent.first, sent.last);
  });

  testWidgets('a later removal does not save one that failed', (tester) async {
    final first = Completer<bool>();
    final sent = <List<String>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: TaskPicturesPage(
          title: 'Hub',
          pictures: const ['a.png', 'b.png', 'c.png'],
          read: (_) async => null,
          onChanged: (pictures) {
            sent.add(pictures);
            return sent.length > 1 ? Future.value(true) : first.future;
          },
        ),
      ),
    );
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byTooltip('Remove picture'));
      await tester.pump();
    }
    first.complete(false);
    await tester.pumpAndSettle();
    expect(sent, hasLength(1));
    expect(find.text('1 of 3'), findsOneWidget);
  });

  testWidgets('two removals that both fail show all pictures again', (
    tester,
  ) async {
    final answers = [Completer<bool>(), Completer<bool>()];
    final sent = <List<String>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: TaskPicturesPage(
          title: 'Hub',
          pictures: const ['a.png', 'b.png', 'c.png'],
          read: (_) async => null,
          onChanged: (pictures) {
            sent.add(pictures);
            return sent.length > 2
                ? Future.value(true)
                : answers[sent.length - 1].future;
          },
        ),
      ),
    );
    for (final _ in answers) {
      await tester.tap(find.byTooltip('Remove picture'));
      await tester.pump();
    }
    for (final answer in answers) {
      answer.complete(false);
    }
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Remove picture'));
    await tester.pumpAndSettle();
    expect(sent.last, hasLength(2));
  });

  testWidgets('a removed picture comes back with Undo', (tester) async {
    final note = await open(tester, 'columns');
    await tester.tap(find.text('Ana'));
    await tester.pumpAndSettle();
    picker.files = [_Picked('face.png', _png)];
    await tester.tap(find.byKey(const Key('task-edit-add-picture')));
    await _settle(tester, () => note.pictures != null);
    final path = note.pictures!;

    await tester.tap(find.byKey(ValueKey('task-picture-$path')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('task-picture-remove')));
    await tester.pumpAndSettle();
    expect(note.pictures, isNull);
    expect(find.text('No pictures'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(note.pictures, path);

    await tester.tap(find.byKey(const Key('task-picture-remove')));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(TaskPictureThumb), findsNothing);
    expect(find.text('Add picture'), findsOneWidget);
  });

  testWidgets('a picture that could not be written is not shown', (
    tester,
  ) async {
    final note = await open(tester, 'columns');
    note.fails = true;
    await tester.tap(find.text('Ana'));
    await tester.pumpAndSettle();
    picker.files = [_Picked('face.png', _png)];
    await tester.tap(find.byKey(const Key('task-edit-add-picture')));
    // The refusal is said after the write: the state after which to look.
    await _settle(
      tester,
      () => find
          .textContaining('Could not update that task')
          .evaluate()
          .isNotEmpty,
    );
    expect(find.byType(TaskPictureThumb), findsNothing);
    expect(note.pictures, isNull);
  });
}
