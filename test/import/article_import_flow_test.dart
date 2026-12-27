// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:anthorum/app_mobile.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum/vault.dart';
import 'package:cross_file/cross_file.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:typst_flutter/typst_flutter.dart' show MarkdownTypstResult;

import '../support/journal_vault.dart';

Future<void> _emptyStartup() async {}

final class _File extends PlatformFile {
  _File(this.name, String text) : bytes = utf8.encode(text);

  @override
  final String name;
  final Uint8List bytes;
  @override
  Uri get uri => Uri(path: name);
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
  _Picker(this.files);

  final List<PlatformFile> files;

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

/// A vault whose writes can be held or refused.
class _Storage extends MemoryVaultStorage {
  Completer<void>? gate;
  String? refuse;

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    if (path.startsWith('articles/')) {
      if (gate case final gate?) await gate.future;
      if (path == refuse) throw StateError('refused');
    }
    await super.writeBytes(path, bytes);
  }
}

String _article(String id, String title, String body) =>
    '#import "/_system/tylog.typ" as tylog\n\n'
    '#show: tylog.note.with(id: "$id", title: "$title", kind: "article")\n\n'
    '$body\n';

NoteRef _ref(String id) => NoteRef(
  id: id,
  path: 'articles/$id.typ',
  title: id.toUpperCase(),
  kind: 'article',
  outgoingLinks: const [],
);

Future<(dynamic, _Storage)> _mount(
  WidgetTester tester,
  List<NoteRef> notes,
) async {
  final storage = _Storage();
  for (final note in notes) {
    await storage.writeText(note.path, _article(note.id, note.title, 'Mine.'));
  }
  await tester.pumpWidget(
    const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
  );
  await tester.pumpAndSettle();
  final dynamic home = tester.state(find.byType(HomeScreen));
  home.workspace.vault = Vault.withStorage(storage);
  home.workspace.index = VaultIndex(
    notesByPath: {for (final note in notes) note.path: note},
    backlinksByTarget: const {},
  );
  home.workspace.notifyListeners();
  home.markdownConverterForTesting =
      ({
        required String markdown,
        required String title,
        String? baseUrl,
      }) async => MarkdownTypstResult(typst: markdown, diagnostics: const []);
  await tester.pumpAndSettle();
  return (home, storage);
}

void _pick(List<PlatformFile> files) {
  final original = FilePickerPlatform.instance;
  FilePickerPlatform.instance = _Picker(files);
  addTearDown(() => FilePickerPlatform.instance = original);
}

void main() {
  testWidgets('Markdown import shows its work until the last file is written', (
    tester,
  ) async {
    final (home, storage) = await _mount(tester, const []);
    _pick([_File('One.md', '# One\n\nFog.\n')]);
    storage.gate = Completer<void>();
    unawaited(home.importMarkdownForTesting() as Future<void>);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Importing Markdown articles'), findsOneWidget);
    // Back closes neither the dialog nor the page below it.
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Importing Markdown articles'), findsOneWidget);
    storage.gate!.complete();
    storage.gate = null;
    await tester.pumpAndSettle();
    expect(find.text('Markdown import complete'), findsOneWidget);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(await storage.readText('articles/One.typ'), contains('Fog.'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an import stays in the vault it began in', (tester) async {
    final (home, storage) = await _mount(tester, const []);
    final other = _Storage();
    _pick([
      _File('One.md', '# One\n\nFog.\n'),
      _File('Two.md', '# Two\n\nSun.\n'),
    ]);
    storage.gate = Completer<void>();
    unawaited(home.importMarkdownForTesting() as Future<void>);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump(const Duration(seconds: 1));
    home.workspace.vault = Vault.withStorage(other);
    storage.gate!.complete();
    storage.gate = null;
    await tester.pumpAndSettle();
    expect(await storage.exists('articles/Two.typ'), isFalse);
    expect(
      (await other.list(recursive: true)).map((entry) => entry.path),
      isNot(contains(startsWith('articles/'))),
    );
    expect(find.textContaining('Not imported'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Relink goes on after a page that fails, and keeps copies', (
    tester,
  ) async {
    final notes = [
      for (final id in ['a', 'b', 'c']) _ref(id),
    ];
    final (home, storage) = await _mount(tester, notes);
    // An old block with a link that no longer fits.
    for (final note in notes) {
      await storage.writeText(
        note.path,
        '${await storage.readText(note.path)}\n// tylog:auto-related\n'
        '== Related\n- #tylog.ref-note("gone")[Gone]\n',
      );
    }
    storage.refuse = 'articles/a.typ';
    unawaited(home.relinkVaultForTesting() as Future<void>);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Relink'));
    await tester.pumpAndSettle();
    expect(
      find.text('Relinked 2 articles, 1 could not be changed'),
      findsOneWidget,
    );
    expect(
      await storage.readText('articles/c.typ'),
      isNot(contains('Related')),
    );
    final copies = [
      for (final entry in await storage.list(
        path: '.anthorum/undo',
        recursive: true,
      ))
        if (entry.path.endsWith('articles/c.typ')) entry.path,
    ];
    expect(await storage.readText(copies.single), contains('== Related'));
    await tester.pumpWidget(const SizedBox());
  });

  for (final merge in [false, true]) {
    testWidgets('an article that sync changes under the question is asked '
        'about again, ${merge ? 'Merge' : 'Replace'}', (tester) async {
      final note = NoteRef(
        id: 'a',
        path: 'articles/a.typ',
        title: 'A',
        kind: 'article',
        outgoingLinks: const [],
        properties: const {'url': 'https://example.org/a'},
      );
      final (home, storage) = await _mount(tester, [note]);
      _pick([
        _File(
          'A.md',
          '---\nurl: https://example.org/a\ntitle: A\n---\nImported fog.\n',
        ),
      ]);
      // The progress below the question never settles.
      Future<void> pump() async {
        for (var frame = 0; frame < 4; frame++) {
          await tester.pump(const Duration(milliseconds: 500));
        }
      }

      Future<void> choose() async {
        await tester.tap(
          find.text(merge ? 'Save combined text' : 'Use imported'),
        );
        await pump();
      }

      unawaited(home.importMarkdownForTesting() as Future<void>);
      await pump();
      expect(find.text('Article changed: A'), findsOneWidget);
      if (merge) {
        await tester.enterText(find.byType(TextField).last, 'My mix.');
      }
      await storage.writeText(note.path, _article('a', 'A', 'From the phone.'));
      await choose();
      expect(await storage.readText(note.path), contains('From the phone.'));
      expect(find.text('Your page changed again: A'), findsOneWidget);
      expect(find.textContaining('From the phone.'), findsWidgets);
      if (merge) expect(find.text('My mix.'), findsOneWidget);
      await choose();
      expect(find.text('Markdown import complete'), findsOneWidget);
      expect(
        await storage.readText(note.path),
        contains(merge ? 'My mix.' : 'Imported fog.'),
      );
      await tester.pumpWidget(const SizedBox());
    });
  }
}
