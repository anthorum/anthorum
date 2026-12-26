import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/audio/audio_note_doc.dart';
import 'package:anthorum/audio/audio_notes.dart';
import 'package:anthorum/audio/processing_policy.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum/index_views.dart';
import 'package:anthorum/widgets/audio_inline_card.dart';
import 'package:anthorum/widgets/audio_note_screen.dart';

const _transcribed =
    '#tylog.attachment("/assets/a.m4a", kind: "audio")[A]\n\n'
    '== Transcript\n\n- 00:01 bom dia\n';

NoteRef _recording(String id, String asset) => NoteRef(
  id: id,
  path: 'notes/$id.typ',
  title: id,
  kind: 'audio',
  outgoingLinks: const [],
  attachments: [AttachmentRef(path: asset, kind: 'audio', title: id)],
);

void main() {
  test('a comment written by hand is removed too', () {
    const source =
        '= A\n\n== Comments\n\n-   00:12   first (really)\n- 01:05 second\n';
    final comment = parseComments(source).first;
    final left = removeComment(source, comment.ms, comment.text);
    expect(parseComments(left).map((c) => c.text), ['second']);
    expect(removeComment(left, comment.ms, comment.text), left);
  });

  test('a recording finds its page, with or without the leading slash', () {
    final index = VaultIndex(
      notesByPath: {
        for (final note in [
          _recording('one', '/assets/audio/one.m4a'),
          _recording('two', 'assets/audio/two.m4a'),
        ])
          note.path: note,
      },
      backlinksByTarget: const {},
    );
    expect(audioNoteOf(index, 'assets/audio/one.m4a')?.id, 'one');
    expect(audioNoteOf(index, '/assets/audio/two.m4a')?.id, 'two');
    expect(audioNoteOf(index, 'assets/audio/three.m4a'), isNull);
    expect(audioNoteOf(null, 'assets/audio/one.m4a'), isNull);

    // The workspace changes its index in place.
    final three = _recording('three', 'assets/audio/three.m4a');
    index.notesByPath[three.path] = three;
    index.viewsChanged();
    expect(audioNoteOf(index, 'assets/audio/three.m4a')?.id, 'three');
  });

  testWidgets('a card reads no sound before it is played', (tester) async {
    var reads = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AudioInlineCard(
            label: 'lesson.mp3',
            peaks: const [],
            readPeaks: () async => const [],
            readBytes: () {
              reads++;
              return Completer<Uint8List>().future;
            },
            extension: 'mp3',
            onExpand: (_) async {},
            waveformAvailable: true,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(reads, 0);
    await tester.tap(find.byTooltip('Play'));
    await tester.pump();
    expect(reads, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the waveform can be read and moved without a finger', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final sought = <double>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WaveformSeekBar(
            peaks: const [1, 200],
            progress: 0.5,
            markers: const [],
            onSeek: sought.add,
          ),
        ),
      ),
    );
    final wave = find.semantics.byLabel('Waveform');
    expect(wave.evaluate().single.value, '50%');
    tester.semantics.increase(wave);
    tester.semantics.decrease(wave);
    expect(sought, [closeTo(0.55, 1e-9), closeTo(0.45, 1e-9)]);
    semantics.dispose();
  });

  Future<int Function()> openText(
    WidgetTester tester,
    String? Function(String target) job, {
    String source = _transcribed,
  }) async {
    var reads = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: AudioNoteScreen(
          note: _recording('a', 'assets/a.m4a'),
          initialTab: AudioTab.transcribe,
          readSource: (_) async {
            reads++;
            return source;
          },
          readBytes: (_) => Completer<Uint8List>().future,
          writeBytes: (_, _) async {},
          mutate: (_, _) async => true,
          transcriptStatus: (_) async => 'done',
          transcriptLang: (_) async => 'pt',
          requestTranscript: (_, _) async {},
          translationStatus: (_, target) async => job(target),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    return () => reads;
  }

  testWidgets('an open text reads its note again only while a job runs', (
    tester,
  ) async {
    var looks = 0;
    var reads = await openText(tester, (_) {
      looks++;
      return null;
    });
    var before = reads();
    looks = 0;
    for (var i = 0; i < 16; i++) {
      await tester.pump(const Duration(seconds: 8));
    }
    expect(reads(), before);
    // Two languages are missing, looked for 5 times in 128 seconds.
    expect(looks, 10);
    await tester.pumpWidget(const SizedBox());

    reads = await openText(tester, (t) => t == 'en' ? 'queued' : null);
    before = reads();
    await tester.pump(const Duration(seconds: 9));
    expect(reads(), greaterThan(before));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a transcript without speech is read again less and less', (
    tester,
  ) async {
    final reads = await openText(
      tester,
      (_) => null,
      source: '#tylog.attachment("/assets/a.m4a", kind: "audio")[A]\n',
    );
    final before = reads();
    for (var i = 0; i < 16; i++) {
      await tester.pump(const Duration(seconds: 8));
    }
    expect(reads() - before, 5);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the signs on a card are large enough to tap', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AudioInlineCard(
            label: 'lesson.mp3',
            peaks: const [1],
            readBytes: () async => Uint8List(0),
            extension: 'mp3',
            onExpand: (_) async {},
          ),
        ),
      ),
    );
    final sign = find.ancestor(
      of: find.byIcon(Icons.subtitles_outlined),
      matching: find.byType(InkResponse),
    );
    expect(tester.getSize(sign.first).shortestSide, greaterThanOrEqualTo(48));
  });

  test('the languages that always come have a name', () {
    expect(const AudioPolicy().translateTo, kTranslatedLanguages);
    expect(kLanguageNames.keys, containsAll(kTranslatedLanguages));
  });
}
