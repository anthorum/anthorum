import 'dart:async';
import 'dart:typed_data';

import 'package:anthorum_audio/anthorum_audio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:record/record.dart';

/// A microphone whose encoder hands over one last chunk while it stops.
class _Mic extends RecordPlatform {
  final sound = StreamController<Uint8List>();
  bool closes = true;
  bool fails = false;

  @override
  Future<void> create(String recorderId) async {}
  @override
  Future<Amplitude> getAmplitude(String recorderId) async =>
      Amplitude(current: -20, max: -10);
  @override
  Future<Stream<Uint8List>> startStream(
    String recorderId,
    RecordConfig config,
  ) async => sound.stream;
  @override
  Future<String?> stop(String recorderId) async {
    sound.add(Uint8List.fromList([4, 5]));
    if (fails) throw StateError('The microphone is gone');
    if (closes) unawaited(sound.close());
    return null;
  }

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final closes in [true, false]) {
    test('stop keeps the last sound (stream closes: $closes)', () async {
      final mic = _Mic()..closes = closes;
      RecordPlatform.instance = mic;
      final kept = <int>[];
      final recorder = AudioNoteRecorder(AudioRecorder())
        ..onChunk = kept.addAll;
      await recorder.start();
      mic.sound.add(Uint8List.fromList([1, 2, 3]));
      await pumpEventQueue();
      expect(await recorder.stop(), [1, 2, 3, 4, 5]);
      expect(kept, [1, 2, 3, 4, 5], reason: 'the copy on disk has it too');
      expect(recorder.isRecording, isFalse);
      expect(recorder.cutShort, isFalse);
    });
  }

  test('a microphone that does not stop is told', () async {
    final mic = _Mic()..fails = true;
    RecordPlatform.instance = mic;
    final recorder = AudioNoteRecorder(AudioRecorder());
    await recorder.start();
    mic.sound.add(Uint8List.fromList([1, 2, 3]));
    await pumpEventQueue();
    expect((await recorder.stop()).take(3), [1, 2, 3]);
    expect(recorder.cutShort, isTrue);
  });
}
