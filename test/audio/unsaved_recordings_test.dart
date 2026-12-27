import 'dart:async';
import 'dart:io';

import 'package:anthorum/app_mobile/audio_flow.dart';
import 'package:anthorum/audio/audio_note_doc.dart';
import 'package:anthorum/audio/take_spool.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/flow_host.dart';
import '../support/memory_vault.dart';

void main() {
  late MemoryVault storage;
  late StillWorkspace workspace;
  setUp(() {
    storage = MemoryVault();
    workspace = StillWorkspace(storage);
  });
  tearDown(() => workspace.dispose());

  Iterable<String> pages() =>
      storage.files.keys.where((path) => path.startsWith('notes/'));

  testWidgets('a recording started at once still has its spare folder', (
    tester,
  ) async {
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(paths, (_) async => '/spare');
    addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
    final host = await flowHost(tester, workspace);
    expect(readyTakeSpool, isNull);
    unawaited(AudioFlow(host).recordAudioNote());
    await tester.pump();
    expect(readyTakeSpool?.folder.path, '/spare/recordings');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a file that waits for another try keeps its name', (
    tester,
  ) async {
    final host = await flowHost(tester, workspace);
    final audio = AudioFlow(host);
    const path = 'assets/x.jpg';
    final copies = <int>[];
    void copy(int bytes) {
      host.pendingAttach[path] = File('x.jpg');
      audio.trackSave(
        'x.jpg',
        path,
        storage.writeBytes(path, Uint8List(bytes)),
        retry: () => copy(bytes),
      );
      copies.add(bytes);
    }

    Future<void> settle() async {
      await tester.pump();
      await tester.pump();
    }

    storage.full = true;
    copy(3);
    await settle();
    expect(host.pendingAttach.keys, [path]);
    storage.full = false;
    audio.saveUnsaved();
    await settle();
    expect(copies, [3, 3]);
    expect(host.pendingAttach, isEmpty);
    expect(await storage.readBytes(path), hasLength(3));
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('a save that failed is not lost behind the next message', (
    tester,
  ) async {
    final audio = AudioFlow(await flowHost(tester, workspace));
    Future<void> save(String name, void Function() retry) async {
      audio.trackSave(
        name,
        'assets/$name',
        storage.writeBytes('assets/$name', Uint8List(3)),
        retry: retry,
      );
      await tester.pump();
      await tester.pump();
    }

    var again = 0;
    storage.full = true;
    await save('first', () => again++);
    await save('second', () => again++);
    expect(again, 0);
    storage.full = false;
    await save('third', () => again++);
    expect(again, 2, reason: 'the first two start again, the third is saved');
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  test('a renamed recording changes its own link only', () {
    const asset = 'assets/audio/a.wav';
    String chip(String name) => '#attachment("/$name", "x")';
    final before = 'One ${chip(asset)}\nTwo ${chip(asset)}\n';
    for (final at in [0, before.indexOf('Two'), before.length]) {
      final after = before.replaceRange(at, at, 'New ${chip(asset)}\n');
      expect(
        withNthLink(
          after,
          asset,
          'b.wav',
          linksBeforeChange(before, after, asset),
          3,
        ),
        before.replaceRange(at, at, 'New ${chip('b.wav')}\n'),
      );
    }
    expect(withNthLink(chip(asset), asset, 'b.wav', 2, 3), chip(asset));
    expect(withNthLink('none', asset, 'b.wav', 0, 1), 'none');
  });

  testWidgets('a page left without its recording gets it', (tester) async {
    final audio = AudioFlow(await flowHost(tester, workspace));
    const asset = 'assets/audio/lesson.mp3';
    storage.failNotes = false;
    final (:id, :title) = audioAssetNote(asset);
    final path = await workspace.createPage(title, kind: 'audio', id: id);
    expect(audioPathOf(await workspace.readNote(path)), isNull);

    await audio.openAudioAsset(asset, open: false);
    expect(audioPathOf(await workspace.readNote(path)), asset);
    await audio.openAudioAsset(asset, open: false);
    expect(pages(), [path]);
    // A page just made gets the name of the app the sound came from.
    await audio.openAudioAsset(
      'assets/audio/new.mp3',
      open: false,
      shared: true,
      sourceApp: 'Telegram',
    );
    final made = pages().singleWhere((page) => page != path);
    expect(
      await workspace.readNote(made),
      contains('"source_app": "Telegram"'),
    );
    expect(
      'attachment('.allMatches(await workspace.readNote(path)),
      hasLength(1),
    );
  });

  testWidgets('words on a page without its player stay', (tester) async {
    final audio = AudioFlow(await flowHost(tester, workspace));
    const asset = 'assets/audio/lesson.mp3';
    storage.failNotes = false;
    final (:id, :title) = audioAssetNote(asset);
    final path = await workspace.createPage(title, kind: 'audio', id: id);
    await workspace.mutateNote(path, (source) => '$source\nMy own words.\n');
    await audio.openAudioAsset(asset, open: false);
    final source = await workspace.readNote(path);
    expect(audioPathOf(source), asset);
    expect(source, contains('My own words.'));
  });

  testWidgets('two recordings with one file name get a page each', (
    tester,
  ) async {
    final audio = AudioFlow(await flowHost(tester, workspace));
    const assets = ['assets/one/lesson.mp3', 'assets/two/lesson.mp3'];
    for (final asset in assets) {
      await audio.openAudioAsset(asset, open: false);
    }
    expect({
      for (final path in pages()) audioPathOf(await workspace.readNote(path)),
    }, assets.toSet());
    // The index has seen neither page yet.
    await Future.wait([
      for (var i = 0; i < 2; i++)
        audio.openAudioAsset(assets.last, open: false),
    ]);
    await audio.openAudioAsset(assets.last, open: false);
    expect(pages(), hasLength(2));
  });
}
