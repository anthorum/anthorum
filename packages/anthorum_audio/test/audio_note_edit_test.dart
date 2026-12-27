import 'dart:typed_data';

import 'package:anthorum_audio/src/audio_note_edit.dart';
import 'package:flutter_test/flutter_test.dart';

const _rate = 8000; // small enough to keep fixtures readable
const _bytesPerMs = _rate * 2 ~/ 1000; // mono 16-bit -> 16 bytes/ms

/// Mono 16-bit PCM ramp of [ms] milliseconds, wrapped as WAV.
Uint8List _wav(int ms) => wavFromPcm16(
  Uint8List.fromList(List.generate(ms * _bytesPerMs, (i) => i % 256)),
  sampleRate: _rate,
);

/// The same audio, but with a LIST chunk sitting between `fmt ` and `data` —
/// what a WAV exported by another tool and attached here looks like.
Uint8List _wavWithListChunk(int ms) {
  final plain = _wav(ms);
  final info = parseWav(plain)!;
  const listBody = 'INFOISFT'; // 8 bytes, even, no pad needed
  final out = BytesBuilder()
    ..add(plain.sublist(0, info.offset - 8)) // through the fmt chunk
    ..add('LIST'.codeUnits)
    ..add(
      (ByteData(
        4,
      )..setUint32(0, listBody.length, Endian.little)).buffer.asUint8List(),
    )
    ..add(listBody.codeUnits)
    ..add(plain.sublist(info.offset - 8)); // data header + samples
  final bytes = out.toBytes();
  // Fix the RIFF size so the file stays well-formed.
  ByteData.sublistView(bytes).setUint32(4, bytes.length - 8, Endian.little);
  return bytes;
}

/// Index into the ADTS sample-rate table: 4 = 44100, 7 = 22050.
const _freqIdx44k = 4;

/// One synthesised ADTS frame. The payload is opaque to every function under
/// test, so no encoder is needed — only the 7 header bytes have to be real.
/// [mpeg2] picks Android's 0xF9 over iOS/macOS's 0xF1.
Uint8List _adtsFrame({
  int payload = 100,
  int freqIdx = _freqIdx44k,
  bool mpeg2 = false,
}) {
  final length = 7 + payload;
  final f = Uint8List(length);
  f[0] = 0xFF;
  f[1] = mpeg2 ? 0xF9 : 0xF1; // sync + id + layer 00 + protection_absent
  f[2] = (1 << 6) | (freqIdx << 2); // AAC-LC profile, channel cfg high bit 0
  f[3] = (1 << 6) | ((length >> 11) & 0x03); // channel cfg 1 (mono) + len hi
  f[4] = (length >> 3) & 0xFF;
  f[5] = ((length & 0x07) << 5) | 0x1F; // len lo + buffer fullness
  f[6] = 0xFC; // 1 frame per block
  return f;
}

/// [count] identical frames concatenated, as `record` delivers them.
Uint8List _adts(int count, {int freqIdx = _freqIdx44k, bool mpeg2 = false}) {
  final out = BytesBuilder();
  for (var i = 0; i < count; i++) {
    out.add(_adtsFrame(freqIdx: freqIdx, mpeg2: mpeg2));
  }
  return out.toBytes();
}

/// 1024 samples at 44.1kHz.
const _frameMs = 1024 * 1000 / 44100; // 23.219...

void main() {
  group('parseWav', () {
    test('finds the data chunk of a plain 44-byte-header WAV', () {
      final info = parseWav(_wav(100))!;
      expect(info.offset, 44);
      expect(info.length, 100 * _bytesPerMs);
      expect(info.sampleRate, _rate);
      expect(info.channels, 1);
      expect(info.bytesPerSample, 2);
    });

    test('skips a LIST chunk instead of assuming byte 44', () {
      final info = parseWav(_wavWithListChunk(100))!;
      expect(info.offset, greaterThan(44), reason: 'data moved past LIST');
      expect(info.length, 100 * _bytesPerMs);
    });

    test('returns null for non-RIFF bytes (m4a guard)', () {
      final m4a = Uint8List.fromList([
        0,
        0,
        0,
        32,
        ...'ftypM4A '.codeUnits,
        0,
        0,
        0,
        0,
      ]);
      expect(parseWav(m4a), isNull);
    });

    test('returns null for a header of zeros, which nothing can divide by', () {
      for (final (at, bytes) in [(22, 2), (24, 4), (34, 2)]) {
        final wav = _wav(50)..fillRange(at, at + bytes, 0);
        expect(parseWav(wav), isNull, reason: 'field at $at');
        expect(audioDurationMs(wav), isNull, reason: 'field at $at');
      }
      final fourBit = _wav(50);
      ByteData.sublistView(fourBit).setUint16(34, 4, Endian.little);
      expect(audioDurationMs(fourBit), isNull);
    });

    test('returns null for a truncated header', () {
      expect(parseWav(Uint8List(8)), isNull);
    });

    test('clamps a data size that overruns the buffer', () {
      final wav = _wav(50);
      // Claim twice as many sample bytes as are actually present.
      ByteData.sublistView(
        wav,
      ).setUint32(40, 50 * _bytesPerMs * 2, Endian.little);
      expect(parseWav(wav)!.length, 50 * _bytesPerMs);
    });
  });

  group('wavDurationMs', () {
    test('round-trips the fixture duration', () {
      expect(wavDurationMs(_wav(2500)), 2500);
    });

    test('is null for non-WAV', () {
      expect(wavDurationMs(Uint8List.fromList('not audio'.codeUnits)), isNull);
    });
  });

  group('parseAdtsFrames', () {
    test('walks every frame of a multi-frame stream', () {
      final frames = parseAdtsFrames(_adts(10))!;
      expect(frames.length, 10);
      expect(frames.first.offset, 0);
      expect(frames.first.length, 107);
      expect(frames.last.offset, 9 * 107);
    });

    test('parses Android 0xF9 and iOS 0xF1 headers identically', () {
      final mpeg4 = parseAdtsFrames(_adts(5))!;
      final mpeg2 = parseAdtsFrames(_adts(5, mpeg2: true))!;
      expect(mpeg2.length, mpeg4.length);
      expect(mpeg2.map((f) => f.length), mpeg4.map((f) => f.length));
    });

    test('rejects a bad syncword', () {
      final bytes = _adts(3);
      bytes[1] = 0x0F;
      expect(parseAdtsFrames(bytes), isNull);
    });

    test('rejects a non-zero layer field', () {
      final bytes = _adts(3);
      bytes[1] = 0xF7; // layer = 11
      expect(parseAdtsFrames(bytes), isNull);
    });

    test('rejects WAV and m4a', () {
      expect(parseAdtsFrames(_wav(100)), isNull);
      expect(
        parseAdtsFrames(
          Uint8List.fromList([0, 0, 0, 32, ...'ftypM4A '.codeUnits]),
        ),
        isNull,
      );
    });

    test('stops at a truncated tail frame instead of failing the stream', () {
      final full = _adts(4);
      final truncated = Uint8List.sublistView(full, 0, full.length - 40);
      expect(parseAdtsFrames(Uint8List.fromList(truncated))!.length, 3);
    });
  });

  group('adtsDurationMs', () {
    test('is frames x 1024 / sampleRate', () {
      expect(adtsDurationMs(_adts(43)), (43 * _frameMs).floor());
      expect(adtsConfig(_adts(1))!.sampleRate, 44100);
    });

    test('reads the rate out of the frequency index', () {
      expect(adtsConfig(_adts(1, freqIdx: 7))!.sampleRate, 22050);
      // Half the rate, so the same frame count is twice the wall time.
      expect(adtsDurationMs(_adts(10, freqIdx: 7)), 10 * 1024 * 1000 ~/ 22050);
    });

    test('is null for non-ADTS', () {
      expect(adtsDurationMs(_wav(100)), isNull);
    });
  });

  group('audioDurationMs', () {
    test('reads WAV and ADTS, and answers null for m4a', () {
      expect(audioDurationMs(_wav(2500)), 2500);
      expect(audioDurationMs(_adts(43)), (43 * _frameMs).floor());
      final m4a = Uint8List.fromList([
        0,
        0,
        0,
        32,
        ...'ftypM4A '.codeUnits,
        0,
        0,
        0,
        0,
      ]);
      expect(audioDurationMs(m4a), isNull);
    });
  });

  group('peaksFromLevels', () {
    test('reduces to the bucket count and takes the loudest per bucket', () {
      final levels = [for (var i = 0; i < 1000; i++) i.isEven ? -60.0 : -30.0];
      final peaks = peaksFromLevels(levels, buckets: 10);
      expect(peaks.length, 10);
      expect(
        peaks.every((p) => p == 128),
        isTrue,
        reason: '-30dB -> mid scale',
      );
    });

    test('maps the floor to 0 and 0dBFS to 255', () {
      expect(peaksFromLevels([-60], buckets: 1), [0]);
      expect(peaksFromLevels([0], buckets: 1), [255]);
      expect(peaksFromLevels([-90], buckets: 1), [
        0,
      ], reason: 'below the floor');
    });

    test('never pads past the sample count', () {
      expect(peaksFromLevels([-10, -20]).length, 2);
    });

    test('is empty for no input', () {
      expect(peaksFromLevels(const []), isEmpty);
    });
  });

  group('peaksFromWav', () {
    /// A WAV whose samples ramp 0 -> full scale across [ms].
    Uint8List rampWav(int ms) {
      final frames = ms * _rate ~/ 1000;
      final pcm = Uint8List(frames * 2);
      final view = ByteData.sublistView(pcm);
      for (var i = 0; i < frames; i++) {
        view.setInt16(i * 2, (32767 * i / frames).round(), Endian.little);
      }
      return wavFromPcm16(pcm, sampleRate: _rate);
    }

    test('rises with the audio it describes', () {
      final peaks = peaksFromWav(rampWav(2000), buckets: 20)!;
      expect(peaks.length, 20);
      expect(peaks.first, lessThan(peaks.last));
      expect(peaks, orderedEquals(List.of(peaks)..sort()));
      expect(peaks.last, greaterThan(240), reason: 'full scale -> near 255');
    });

    test('maps silence to zero', () {
      final silent = wavFromPcm16(
        Uint8List(1000 * _bytesPerMs),
        sampleRate: _rate,
      );
      expect(peaksFromWav(silent, buckets: 8), everyElement(0));
    });

    test('is null for non-WAV and for an empty data chunk', () {
      expect(
        peaksFromWav(Uint8List.fromList('not audio!!!'.codeUnits)),
        isNull,
      );
      expect(
        peaksFromWav(wavFromPcm16(Uint8List(0), sampleRate: _rate)),
        isNull,
      );
    });

    test('never returns more bars than there are frames', () {
      expect(peaksFromWav(rampWav(2))!.length, lessThanOrEqualTo(16));
    });

    test('handles a full-length take without reading every sample', () {
      // 4 minutes at 44.1kHz is ~10.6M frames; striding keeps this instant.
      final wav = wavFromPcm16(
        Uint8List(240000 * 44100 * 2 ~/ 1000),
        sampleRate: 44100,
      );
      final peaks = peaksFromWav(wav)!;
      expect(peaks.length, waveformPeakCount);
    });

    test('reads the first channel of a stereo source', () {
      const frames = 400;
      final pcm = Uint8List(frames * 4);
      final view = ByteData.sublistView(pcm);
      for (var i = 0; i < frames; i++) {
        view.setInt16(i * 4, 16384, Endian.little); // left: half scale
        view.setInt16(i * 4 + 2, 0, Endian.little); // right: silent
      }
      final peaks = peaksFromWav(
        wavFromPcm16(pcm, sampleRate: _rate, channels: 2),
        buckets: 4,
      )!;
      expect(peaks, everyElement(greaterThan(120)));
    });
  });

  test('formatTimestamp pads minutes for lines, not for readouts', () {
    expect(formatTimestamp(42000), '00:42');
    expect(formatTimestamp(42000, padMinutes: false), '0:42');
    expect(formatTimestamp(605000), '10:05');
  });
}

/// Wraps raw little-endian PCM16 in a standard 44-byte RIFF/WAVE header.
Uint8List wavFromPcm16(
  Uint8List pcm, {
  required int sampleRate,
  int channels = 1,
}) {
  const bitsPerSample = 16;
  final byteRate = sampleRate * channels * bitsPerSample ~/ 8;
  final blockAlign = channels * bitsPerSample ~/ 8;
  final header = ByteData(44);

  void writeAscii(int offset, String s) {
    for (var i = 0; i < s.length; i++) {
      header.setUint8(offset + i, s.codeUnitAt(i));
    }
  }

  writeAscii(0, 'RIFF');
  header.setUint32(4, 36 + pcm.length, Endian.little);
  writeAscii(8, 'WAVE');
  writeAscii(12, 'fmt ');
  header.setUint32(16, 16, Endian.little); // PCM fmt chunk size
  header.setUint16(20, 1, Endian.little); // PCM format
  header.setUint16(22, channels, Endian.little);
  header.setUint32(24, sampleRate, Endian.little);
  header.setUint32(28, byteRate, Endian.little);
  header.setUint16(32, blockAlign, Endian.little);
  header.setUint16(34, bitsPerSample, Endian.little);
  writeAscii(36, 'data');
  header.setUint32(40, pcm.length, Endian.little);

  final out = Uint8List(44 + pcm.length)
    ..setRange(0, 44, header.buffer.asUint8List())
    ..setRange(44, 44 + pcm.length, pcm);
  return out;
}
