// Opening a book or PDF from outside (NU.3): it reads with no extension on,
// writes nothing until it is kept, and the same file kept twice stays one.
// The PDF engine is not in a widget test: its two questions are stood in for.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cross_file/cross_file.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/import/outside_file.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/book_view.dart';
import 'package:anthorum/widgets/outside_reader.dart';
import 'package:anthorum_core/book_import.dart' show BookNode, BookProblem, BookSource, readBook;
import 'package:anthorum_core/models.dart';

import '../app_shell/support/mobile_home.dart';
import '../support/main_places.dart';
import '../support/notifications.dart';

void main() {
  FlutterLocalNotificationsPlatform.instance = NoNotifications();
  final book = File(
    'packages/anthorum_core/test/fixtures/books/made-up.azw3',
  ).readAsBytesSync();

  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 300 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(done(), isTrue);
  }

  test('book images can use href', () {
    final book = BookSource(
      title: 'Book',
      docs: [(name: 'one', body: BookNode('image', attrs: {'href': 'a.png'}))],
      pictures: {'a.png': Uint8List(1)},
    );
    expect(bookBlocks(book).single.picture, 'a.png');
  });

  test('a file from outside: its name is made safe, another kind refused', () {
    final file = OutsideFile('../../etc/Harbour\n.pdf', Uint8List(0));
    expect(file.name, 'Harbour.pdf');
    expect(file.stem, 'Harbour');
    // A PDF handed over under a bare number.
    final numbered = OutsideFile(
      '812',
      Uint8List.fromList(utf8.encode('%PDF-1.4')),
    );
    expect(numbered.isPdf, isTrue);
    expect(
      () => OutsideFile('movie.mp4', Uint8List(4)),
      throwsA(isA<BookProblem>()),
    );
  });

  testWidgets('an e-book reads, and the vault to keep it in can be chosen', (
    tester,
  ) async {
    final kept = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: OutsideReaderScreen(
          file: OutsideFile('made-up.azw3', book),
          places: const [
            (id: 'mine', name: 'My notes'),
            (id: 'trip', name: 'Trip together'),
          ],
          place: 'mine',
          onKeep: (id) async {
            kept.add(id);
            return true;
          },
          onTurnIntoPages: (_, _) async => false,
        ),
      ),
    );
    await until(tester, () => find.text('Not saved yet').evaluate().isNotEmpty);
    expect(find.text('Keep in My notes'), findsOneWidget);
    expect(find.text('Copy text to my pages'), findsOneWidget);
    expect(find.byType(BookView), findsOneWidget);
    expect(find.byType(RichText), findsWidgets);
    expect(
      bookBlocks(
        readBook(book, 'made-up.azw3'),
      ).where((block) => block.spans.isNotEmpty),
      isNotEmpty,
    );
    await tester.tap(find.byKey(const ValueKey('outside-place')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Trip together').last);
    await tester.pumpAndSettle();
    expect(kept, isEmpty);
    await tester.tap(find.text('Keep in Trip together'));
    await tester.pumpAndSettle();
    expect(kept, ['trip']);
    expect(find.text('Kept in Trip together'), findsOneWidget);
    expect(find.byKey(const ValueKey('outside-keep')), findsNothing);
  });

  testWidgets('a PDF check error reports the problem', (tester) async {
    final check = outsidePdfCheck;
    outsidePdfCheck = (_) async => throw StateError('check failed');
    addTearDown(() => outsidePdfCheck = check);
    String? reported;
    await tester.pumpWidget(MaterialApp(home: OutsideReaderScreen(
      file: OutsideFile('broken.pdf', Uint8List.fromList([1, 2, 3])),
      places: const [(id: 'mine', name: 'My notes')],
      place: 'mine',
      onKeep: (_) async => true,
      onRead: (problem) => reported = problem,
    )));
    await until(tester, () => reported != null);
    expect(reported, contains('damaged'));
    await until(tester, () => find.textContaining('damaged').evaluate().isNotEmpty);
    expect(find.textContaining('damaged'), findsOneWidget);
  });

  testWidgets('a damaged PDF says so in plain words', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: OutsideReaderScreen(
          file: OutsideFile('broken.pdf', Uint8List.fromList([1, 2, 3])),
          places: const [(id: 'mine', name: 'My notes')],
          place: 'mine',
          onKeep: (_) async => true,
        ),
      ),
    );
    await until(
      tester,
      () => find.text('broken.pdf can\'t be opened').evaluate().isNotEmpty,
    );
    expect(find.textContaining('damaged'), findsOneWidget);
    expect(find.byKey(const ValueKey('outside-bar')), findsNothing);
  });

  testWidgets('a PDF is read without writing, and kept twice is one file', (
    tester,
  ) async {
    final original = FilePickerPlatform.instance;
    FilePickerPlatform.instance = _Picker(_Pdf());
    addTearDown(() => FilePickerPlatform.instance = original);
    final check = outsidePdfCheck;
    outsidePdfCheck = (_) async => true;
    final view = outsidePdfView;
    outsidePdfView = (_, name, bar) =>
        Scaffold(body: Text(name), bottomNavigationBar: bar);
    addTearDown(() {
      outsidePdfCheck = check;
      outsidePdfView = view;
    });
    final home = await mountToday(tester, const Size(400, 900));
    final storage = home.workspace.vault.storage as GatedStorage;
    home.workspace.enabledExtensions.value = <String>{};
    home.workspace.index = VaultIndex(notesByPath: {}, backlinksByTarget: {});
    home.vaultRegistry = VaultRegistry(
      File('${Directory.systemTemp.path}/no-such-vaults.json'),
      [const VaultEntry(id: 'mine', name: 'My notes', path: '/nowhere')],
      'mine',
    );
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();

    Future<void> keep() async {
      tester
          .widget<NavigationBar>(find.byType(NavigationBar))
          .onDestinationSelected!(barIndex(2));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FloatingActionButton, 'New'));
      await tester.pumpAndSettle();
      expect(
        find.text('Read it, keep it, or copy its text to pages'),
        findsOneWidget,
      );
      await tester.tap(find.text('Book or PDF'));
      await until(
        tester,
        () => find.text('Keep in My notes').evaluate().isNotEmpty,
      );
    }

    final before = storage.files.keys.toSet();
    await keep();
    expect(storage.files.keys.toSet(), before);

    Set<String> added() => storage.files.keys.toSet().difference(before);
    await tester.tap(find.byKey(const ValueKey('outside-keep')));
    await until(
      tester,
      () => find.text('Kept in My notes').evaluate().isNotEmpty,
    );
    expect(added(), contains('assets/books/stairs.pdf'));
    final page = added().singleWhere(
      (path) => path.endsWith('.typ') && path.contains('stairs'),
    );
    expect(await storage.readText(page), contains('kind: "paper"'));
    expect(home.workspace.enabledExtensions.value, contains('books'));

    final once = storage.files.keys.toSet();
    Navigator.of(tester.element(find.byType(OutsideReaderScreen))).pop();
    await tester.pump(const Duration(seconds: 1));
    await keep();
    await tester.tap(find.byKey(const ValueKey('outside-keep')));
    await until(
      tester,
      () => find.text('Kept in My notes').evaluate().isNotEmpty,
    );
    expect(storage.files.keys.toSet(), once);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
  });
}

const _pdf =
    'JVBERi0xLjQKMSAwIG9iago8PCAvVHlwZSAvQ2F0YWxvZyAvUGFnZXMgMiAwIFIgPj4KZW5kb2'
    'JqCjIgMCBvYmoKPDwgL1R5cGUgL1BhZ2VzIC9LaWRzIFs0IDAgUiA2IDAgUl0gL0NvdW50IDIg'
    'Pj4KZW5kb2JqCjMgMCBvYmoKPDwgL1R5cGUgL0ZvbnQgL1N1YnR5cGUgL1R5cGUxIC9CYXNlRm'
    '9udCAvSGVsdmV0aWNhID4+CmVuZG9iago0IDAgb2JqCjw8IC9UeXBlIC9QYWdlIC9QYXJlbnQg'
    'MiAwIFIgL01lZGlhQm94IFswIDAgMzAwIDIwMF0gL0NvbnRlbnRzIDUgMCBSIC9SZXNvdXJjZX'
    'MgPDwgL0ZvbnQgPDwgL0YxIDMgMCBSID4+ID4+ID4+CmVuZG9iago1IDAgb2JqCjw8IC9MZW5n'
    'dGggNjEgPj4Kc3RyZWFtCkJUIC9GMSAxOCBUZiAzMCAxNTAgVGQgKFN0YWlycyBvZiB0aGUgaG'
    'FyYm91ciwgcGFnZSAxKSBUaiBFVAplbmRzdHJlYW0KZW5kb2JqCjYgMCBvYmoKPDwgL1R5cGUg'
    'L1BhZ2UgL1BhcmVudCAyIDAgUiAvTWVkaWFCb3ggWzAgMCAzMDAgMjAwXSAvQ29udGVudHMgNy'
    'AwIFIgL1Jlc291cmNlcyA8PCAvRm9udCA8PCAvRjEgMyAwIFIgPj4gPj4gPj4KZW5kb2JqCjcg'
    'MCBvYmoKPDwgL0xlbmd0aCA2MSA+PgpzdHJlYW0KQlQgL0YxIDE4IFRmIDMwIDE1MCBUZCAoU3'
    'RhaXJzIG9mIHRoZSBoYXJib3VyLCBwYWdlIDIpIFRqIEVUCmVuZHN0cmVhbQplbmRvYmoKeHJl'
    'ZgowIDgKMDAwMDAwMDAwMCA2NTUzNSBmIAowMDAwMDAwMDA5IDAwMDAwIG4gCjAwMDAwMDAwNT'
    'ggMDAwMDAgbiAKMDAwMDAwMDEyMSAwMDAwMCBuIAowMDAwMDAwMTkxIDAwMDAwIG4gCjAwMDAw'
    'MDAzMTcgMDAwMDAgbiAKMDAwMDAwMDQyNyAwMDAwMCBuIAowMDAwMDAwNTUzIDAwMDAwIG4gCn'
    'RyYWlsZXIKPDwgL1NpemUgOCAvUm9vdCAxIDAgUiA+PgpzdGFydHhyZWYKNjYzCiUlRU9GCg==';

final class _Pdf extends PlatformFile {
  final bytes = base64Decode(_pdf);
  @override
  String get name => 'stairs.pdf';
  @override
  Uri get uri => Uri.parse('content://documents/stairs');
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
  _Picker(this.file);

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
