import 'dart:async';
import 'dart:typed_data';

import 'package:record/record.dart';

/// Captures an audio note as `aacLc`, which `record` delivers as self-contained
/// ADTS frames (one per chunk). Speech preset ~4 kB/s, so a 2 h take is ~29 MB
/// and a shared file stays messenger-sized.
class AudioNoteRecorder {
  AudioNoteRecorder(this._recorder);

  /// What [stop] returns.
  static const extension = 'aac';

  final AudioRecorder _recorder;
  final BytesBuilder _buffer = BytesBuilder(copy: false);
  final List<double> _levels = [];
  StreamSubscription<Uint8List>? _sub;
  StreamSubscription<Amplitude>? _ampSub;
  Completer<void> _ended = Completer();

  /// Called with the level of each incoming chunk in dBFS (~-90..0).
  void Function(double dbfs)? onLevel;

  /// Called with each piece of sound as it arrives, to keep it on disk too.
  void Function(Uint8List chunk)? onChunk;

  bool get isRecording => _sub != null;

  /// Every level of the take so far, for reducing to waveform peaks.
  List<double> get levels => List.unmodifiable(_levels);

  Future<void> start() async {
    if (_sub != null) return;
    _buffer.clear();
    _levels.clear();
    final stream = await _recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.aacLc,
        numChannels: 1,
        // Speech preset: 16 kHz is what Whisper resamples to anyway, and
        // 32 kbps (~4 kB/s) keeps a 90 min call near 22 MB. Knob — raise both
        // for music.
        sampleRate: 16000,
        bitRate: 32000,
        // No streamBufferSize: an explicit one bypasses
        // AudioRecord.getMinBufferSize on Android and hard-fails init on
        // devices that need more.
        // The raw mic rather than a voice-tuned source: music in a note must
        // not be smeared. Knob — drop back to defaultSource if a
        // device records too hot. autoGain/echoCancel/noiseSuppress are already
        // off by default and stay off for the same reason.
        androidConfig: AndroidRecordConfig(audioSource: AndroidAudioSource.mic),
      ),
    );
    final ended = _ended = Completer<void>();
    _sub = stream.listen(
      (chunk) {
        _buffer.add(chunk);
        onChunk?.call(chunk);
      },
      onDone: () {
        if (!ended.isCompleted) ended.complete();
      },
    );
    // AAC chunks aren't PCM, so their bytes say nothing about loudness.
    // `record` measures amplitude on the mic buffer before encoding, which is
    // exactly what we want and is encoder-independent.
    _ampSub = _recorder
        .onAmplitudeChanged(const Duration(milliseconds: 100))
        .listen((a) => _publish(a.current));
  }

  void _publish(double dbfs) {
    _levels.add(dbfs);
    onLevel?.call(dbfs);
  }

  /// Hands back the take so far and keeps recording. ADTS chunks are whole
  /// frames, so the cut is gapless.
  ({Uint8List bytes, List<double> levels}) rotate() {
    final levels = List<double>.of(_levels);
    _levels.clear();
    return (bytes: _buffer.takeBytes(), levels: levels);
  }

  /// A microphone that does not stop must not keep the take, or the sheet.
  static const _patience = Duration(seconds: 5);

  /// Whether the last [stop] may have lost the end of the take: the microphone
  /// did not answer.
  bool cutShort = false;

  /// Stops capture and returns the take, raw ADTS.
  Future<Uint8List> stop() async {
    cutShort = false;
    final sub = _sub;
    _sub = null;
    try {
      unawaited(_ampSub?.cancel());
      _ampSub = null;
      try {
        // Listen until the recorder has closed its stream: the encoder hands
        // over its last frames while it stops.
        await _recorder.stop().timeout(_patience);
        if (sub != null) {
          await _ended.future.timeout(
            const Duration(milliseconds: 500),
            onTimeout: () {},
          );
        }
      } finally {
        await sub?.cancel().timeout(_patience);
      }
    } catch (_) {
      // The microphone did not stop cleanly: what it gave is still the take.
      cutShort = true;
    }
    return _buffer.takeBytes();
  }

  Future<void> cancel() async {
    unawaited(_sub?.cancel());
    _sub = null;
    unawaited(_ampSub?.cancel());
    _ampSub = null;
    await _recorder.stop().timeout(_patience);
    _buffer.clear();
    _levels.clear();
  }
}
