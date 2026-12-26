import 'dart:typed_data';

import 'package:anthorum/app_mobile/audio_flow.dart';
import 'package:anthorum/audio/audio_note_doc.dart';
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
    expect(
      'attachment('.allMatches(await workspace.readNote(path)),
      hasLength(1),
    );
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
  });
}
