import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum/audio/take_spool.dart';
import 'package:anthorum/widgets/audio_sheets.dart';
import 'package:anthorum_audio/anthorum_audio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:record/record.dart';

import '../support/settle.dart';
import '../support/temp_dir.dart';

/// A microphone that gives what the test puts into [sound].
class _Mic extends RecordPlatform {
  final sound = StreamController<Uint8List>.broadcast(sync: true);
  bool stopFails = false;

  @override
  Future<void> create(String recorderId) async {}
  @override
  Future<void> dispose(String recorderId) async {}
  @override
  Future<bool> hasPermission(String recorderId, {bool request = true}) async =>
      true;
  @override
  Future<bool> isRecording(String recorderId) async => true;
  @override
  Future<bool> isPaused(String recorderId) async => false;
  @override
  Future<Amplitude> getAmplitude(String recorderId) async =>
      Amplitude(current: -20, max: -10);
  @override
  Future<Stream<Uint8List>> startStream(
    String recorderId,
    RecordConfig config,
  ) async => sound.stream;
  @override
  Future<String?> stop(String recorderId) async =>
      stopFails ? throw StateError('the microphone is gone') : null;
  @override
  Future<void> cancel(String recorderId) async {}
  @override
  Stream<RecordState> onStateChanged(String recorderId) => const Stream.empty();
  @override
  void setOnConfigChanged(
    String recorderId,
    void Function(RecordConfig config)? handler,
  ) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// One AAC frame (16 kHz, mono) with [size] bytes of made-up sound.
Uint8List _frame([int size = 20]) {
  final length = size + 7;
  return Uint8List.fromList([
    0xFF, 0xF1, 0x60, 0x40 | length >> 11, length >> 3 & 0xFF, //
    (length & 7) << 5 | 0x1F, 0xFC, ...List.filled(size, 7),
  ]);
}

void main() {
  late _Mic mic;
  late Directory root;
  setUp(() {
    RecordPlatform.instance = mic = _Mic();
    root = Directory.systemTemp.createTempSync('takes');
  });
  tearDown(() => deleteTempDir(root));

  /// Opens the recorder; what it returns lands in the list.
  Future<List<AudioTake?>> record(
    WidgetTester tester, {
    TakeSpool? spool,
  }) async {
    final out = <AudioTake?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => out.add(
                await showAudioRecorder(
                  context,
                  beginPart: spool == null
                      ? null
                      : (at) => spool.begin('v', at),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    mic.sound.add(_frame());
    await tester.pump(const Duration(seconds: 1));
    return out;
  }

  testWidgets('Back during a recording asks, and the recording goes on', (
    tester,
  ) async {
    final out = await record(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(out, isEmpty);
    expect(find.text('Discard recording?'), findsOneWidget);
    await tester.tap(find.text('Cancel').last);
    await tester.pumpAndSettle();
    mic.sound.add(_frame());
    await tester.tap(find.text('Save'));
    await settleUntil(tester, () => out.isNotEmpty);
    expect(out.single!.durationMs, 128); // both frames
  });

  testWidgets('Cancel during a recording asks too', (tester) async {
    final out = await record(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(out, isEmpty);
    expect(find.text('Discard recording?'), findsOneWidget);
    await tester.tap(find.text('Discard'));
    await settleUntil(tester, () => out.isNotEmpty);
    expect(out.single, isNull);
  });

  testWidgets('Back and Discard ends it and leaves no file', (tester) async {
    final out = await record(tester, spool: TakeSpool(root));
    expect(root.listSync(), hasLength(1));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await settleUntil(tester, () => out.isNotEmpty);
    expect(out, [null]);
    expect(root.listSync(), isEmpty);
  });

  testWidgets('a microphone that does not stop cleanly still gives the take', (
    tester,
  ) async {
    mic.stopFails = true;
    final out = await record(tester);
    await tester.tap(find.text('Save'));
    await settleUntil(tester, () => out.isNotEmpty);
    expect(out.single!.durationMs, 64);
    await tester.pump();
    expect(
      find.textContaining('The microphone did not answer'),
      findsOneWidget,
    );
  });

  testWidgets('a part without sound is named while the recording goes on', (
    tester,
  ) async {
    final parts = <AudioTake>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showAudioRecorder(
              context,
              onPart: (part) async => parts.add(part),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    for (var i = 0; i < kSegmentSeconds; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(parts, isEmpty);
    expect(
      find.text(
        'No sound came in from 00:00 to 20:00. That part is not saved.',
      ),
      findsOneWidget,
    );
    expect(find.text('Save'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Save with no sound says so', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showAudioRecorder(context),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await settleUntil(
      tester,
      () => find.text('Nothing was recorded').evaluate().isNotEmpty,
    );
    expect(find.text('Nothing was recorded'), findsOneWidget);
  });

  testWidgets('the next start finds the sound of an app that was closed', (
    tester,
  ) async {
    await record(tester, spool: TakeSpool(root));
    mic.sound.add(_frame());
    // Killed here: the sheet never ends.
    await tester.runAsync(() async {
      final next = TakeSpool(root);
      expect(await next.left('another vault'), isEmpty);
      final left = (await next.left('v')).single;
      expect(audioDurationMs(await left.file.readAsBytes()), 128);
      expect(finishTake(await left.file.readAsBytes()).extension, 'm4a');
      left.drop();
      expect(await next.left('v'), isEmpty);
    });
  });

  test('a start does not take its own recordings', () async {
    final spool = TakeSpool(root);
    spool.begin('v', DateTime(2026, 12, 25, 10)).add(_frame());
    expect(await spool.left('v'), isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 2));
    expect(await TakeSpool(root).left('v'), hasLength(1));
  });
}
