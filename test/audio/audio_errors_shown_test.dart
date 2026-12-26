import 'dart:async';
import 'dart:io';

import 'package:anthorum/audio/processing_policy.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum/widgets/audio_inline_card.dart';
import 'package:anthorum/widgets/audio_note_screen.dart';
import 'package:anthorum/widgets/ai_processing_settings.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/settle.dart';
import '../support/temp_dir.dart';

const _transcribed =
    '#tylog.attachment("/assets/a.m4a", kind: "audio")[A]\n'
    '== Transcript\n- 00:05 Olá\n';

void main() {
  testWidgets('a card that is gone before its sound was read plays nothing', (
    tester,
  ) async {
    final temp = Directory.systemTemp.createTempSync('card');
    addTearDown(() => deleteTempDir(temp));
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => temp.path,
    );
    final players = <MethodCall>[];
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.just_audio.methods'),
      (call) async {
        players.add(call);
        return null;
      },
    );
    final sound = Completer<Uint8List>();
    var read = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AudioInlineCard(
            label: 'a.m4a',
            peaks: const [1, 200],
            readBytes: () {
              read = true;
              return sound.future;
            },
            extension: 'm4a',
            onExpand: (_) async {},
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Play'));
    await tester.pump();
    expect(read, isTrue);
    await tester.pumpWidget(const SizedBox());
    // Its file comes and goes again, and no player is made for it.
    final made = temp.watch(events: FileSystemEvent.create).listen(null);
    var seen = false;
    made.onData((_) => seen = true);
    sound.complete(Uint8List(8));
    await settleUntil(
      tester,
      () => seen && temp.listSync(recursive: true).isEmpty,
    );
    await tester.runAsync(made.cancel);
    expect(seen, isTrue);
    expect(temp.listSync(recursive: true), isEmpty);
    expect(players, isEmpty);
  });

  Future<void> open(
    WidgetTester tester, {
    required Future<String> Function(String) readSource,
    Future<void> Function()? translate,
    Future<String?> Function(String)? status,
  }) => tester.pumpWidget(
    MaterialApp(
      home: AudioNoteScreen(
        note: const NoteRef(
          id: 'a',
          path: 'notes/a.typ',
          title: 'A',
          kind: 'audio',
          outgoingLinks: [],
        ),
        initialTab: AudioTab.transcribe,
        selectedLanguages: const ['en'],
        readSource: readSource,
        readBytes: (_) => Completer<Uint8List>().future,
        writeBytes: (_, _) async {},
        mutate: (_, _) async => true,
        transcriptStatus: status ?? (_) async => 'done',
        transcriptLang: (_) async => 'pt',
        requestTranscript: (_, _) async {},
        translationStatus: (_, _) async => 'failed',
        requestTranslation: (_, _, _, _, _) => (translate ?? () async {})(),
      ),
    ),
  );

  testWidgets('a translation that cannot be requested says so', (tester) async {
    await open(
      tester,
      readSource: (_) async => _transcribed,
      translate: () async => throw const FileSystemException('read-only'),
    );
    await tester.pump();
    await tester.tap(find.byTooltip('Retry EN'));
    await tester.pump();
    await tester.pump();
    expect(
      find.textContaining('Could not request the translation'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a note removed while its screen is open says so', (
    tester,
  ) async {
    await open(
      tester,
      readSource: (_) async => _transcribed,
      status: (_) async => throw const FileSystemException('gone'),
    );
    await tester.pump();
    await tester.pump();
    expect(
      find.textContaining('Could not read how far the text is'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  group('audio settings', () {
    Future<void> show(
      WidgetTester tester,
      Future<AudioPolicy> Function() read, [
      Future<void> Function(AudioPolicy)? write,
    ]) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AiProcessingSettings(
              read: read,
              write: write ?? (_) async {},
              processNow: () async {},
            ),
          ),
        ),
      ),
    );

    testWidgets('that cannot be read offer Retry', (tester) async {
      var broken = true;
      await show(
        tester,
        () async => broken
            ? throw const FileSystemException('busy')
            : const AudioPolicy(),
      );
      await tester.pump();
      expect(find.text('Audio settings unavailable'), findsOneWidget);
      expect(find.text('Loading…'), findsNothing);
      broken = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Audio settings unavailable'), findsNothing);
      expect(find.text('Add language'), findsOneWidget);
    });

    testWidgets('that cannot be written go back to what is saved', (
      tester,
    ) async {
      await show(
        tester,
        () async => const AudioPolicy(translateTo: ['pt']),
        (_) async => throw const FileSystemException('full'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add language'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(MenuItemButton, 'English'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Could not save'), findsOneWidget);
      expect(find.widgetWithText(InputChip, 'English'), findsNothing);
      expect(find.widgetWithText(InputChip, 'Português'), findsOneWidget);
    });
  });
}
