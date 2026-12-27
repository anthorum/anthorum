import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:anthorum_audio/anthorum_audio.dart';
import '../audio/take_spool.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/error_text.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/remove_asks.dart';
import 'package:anthorum_ui/ds/snack.dart';

export '../audio_path.dart';

/// A long take is cut into parts of this length (~5 MB at the speech preset's
/// ~4 kB/s), each saved as its own audio note while recording continues: sync
/// stays under its large-file path, a crash loses at most one part, and each
/// part transcribes on its own.
const kSegmentSeconds = 20 * 60;
const kMaxRecordingSeconds = 4 * 60 * 60;

/// A finished take: an `.m4a` when the ADTS stream could be muxed, else the
/// raw `.aac` the recorder produced.
class AudioTake {
  const AudioTake(
    this.bytes,
    this.extension, [
    this.peaks = const [],
    this.durationMs,
    this.startedAt,
    this.spooled,
  ]);
  final Uint8List bytes;
  final String extension;

  /// Waveform bars (0-255) measured while recording; empty when unknown.
  final List<int> peaks;

  /// Measured before muxing to m4a, which `audioDurationMs` can't read.
  final int? durationMs;

  /// When this part began; names its note so parts sort in order.
  final DateTime? startedAt;

  /// The same sound in the app's own folder. The saver drops it once the note
  /// is in the vault.
  final SpooledTake? spooled;
}

AudioTake finishTake(
  Uint8List raw, [
  List<int> peaks = const [],
  DateTime? startedAt,
  SpooledTake? spooled,
]) {
  final ms = audioDurationMs(raw);
  final m4a = m4aFromAdts(raw);
  if (m4a != null) {
    return AudioTake(m4a, 'm4a', peaks, ms, startedAt, spooled);
  }
  return AudioTake(
    raw,
    AudioNoteRecorder.extension,
    peaks,
    ms,
    startedAt,
    spooled,
  );
}

/// Writes [bytes] to a cache-dir temp file for `just_audio`: the vault may be
/// an Android SAF tree with no real path to open.
Future<File> writeTempAudio(Uint8List bytes, String extension) async {
  // macOS can clear ~/Library/Caches/<app id>; writeAsBytes won't recreate it.
  final dir = await getTemporaryDirectory().then(
    (d) => d.create(recursive: true),
  );
  final file = File(
    '${dir.path}/anthorum-audio-${DateTime.now().microsecondsSinceEpoch}.$extension',
  );
  return file.writeAsBytes(bytes, flush: true);
}

String formatClock(Duration d) {
  final m = d.inMinutes.toString().padLeft(2, '0');
  final s = (d.inSeconds % 60).toString().padLeft(2, '0');
  return '$m:$s';
}

/// Records until Stop; null when cancelled or the mic is denied. Every
/// [kSegmentSeconds] a finished part goes to [onPart]; the
/// result is the last part. [beginPart] gives the file that keeps a part from
/// its first second on.
Future<AudioTake?> showAudioRecorder(
  BuildContext context, {
  Future<void> Function(AudioTake part)? onPart,
  SpooledTake Function(DateTime startedAt)? beginPart,
}) {
  return showAppSheet<AudioTake>(
    context,
    isDismissible: false,
    enableDrag: false,
    builder: (_) => _RecorderSheet(onPart, beginPart),
  );
}

class _RecorderSheet extends StatefulWidget {
  const _RecorderSheet(this.onPart, this.beginPart);

  final Future<void> Function(AudioTake part)? onPart;
  final SpooledTake Function(DateTime startedAt)? beginPart;

  @override
  State<_RecorderSheet> createState() => _RecorderSheetState();
}

class _RecorderSheetState extends State<_RecorderSheet> {
  final _audio = AudioRecorder();
  late final AudioNoteRecorder _recorder = AudioNoteRecorder(_audio);
  Timer? _ticker;
  int _seconds = 0;
  DateTime _partStart = DateTime.now();
  SpooledTake? _spooled;
  final List<double> _recent = []; // 0..1, newest last
  String? _error;

  /// A part that is lost although the recording goes on.
  String? _partProblem;
  bool _stopping = false;
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    try {
      // `record` asks the OS itself; no permission_handler Podfile macro to
      // forget (repsync's macOS build silently reports "denied" without it).
      if (!await _audio.hasPermission()) {
        if (mounted) setState(() => _error = 'Microphone access denied');
        return;
      }
      _recorder.onLevel = (db) {
        if (!mounted) return;
        setState(() {
          _recent.add(((db + 60) / 60).clamp(0.0, 1.0));
          if (_recent.length > 60) _recent.removeAt(0);
        });
      };
      _beginPart();
      _recorder.onChunk = (chunk) => _spooled?.add(chunk);
      await _recorder.start();
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() => _seconds++);
        if (_seconds >= kMaxRecordingSeconds) {
          unawaited(_stop());
        } else if (_seconds % kSegmentSeconds == 0 && widget.onPart != null) {
          unawaited(_flushPart());
        }
      });
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('record', error, stack));
      if (mounted) setState(() => _error = errorText(error, doing: 'record'));
    }
  }

  void _beginPart() {
    _partStart = DateTime.now();
    _spooled = widget.beginPart?.call(_partStart);
  }

  Future<void> _flushPart() async {
    final part = _recorder.rotate();
    final started = _partStart;
    final spooled = _spooled?..close();
    _beginPart();
    if (audioDurationMs(part.bytes) == null) {
      unawaited(
        AppLog.instance?.record(
          'read a part of the recording',
          StateError('${part.bytes.length} bytes without sound'),
          StackTrace.current,
        ),
      );
      spooled?.drop();
      if (mounted) {
        setState(
          () => _partProblem =
              'No sound came in from ${formatClock(Duration(seconds: _seconds - kSegmentSeconds))} '
              'to ${formatClock(Duration(seconds: _seconds))}. That part is not saved.',
        );
      }
      return;
    }
    try {
      await widget.onPart!(
        finishTake(part.bytes, peaksFromLevels(part.levels), started, spooled),
      );
    } catch (_) {
      // Surfaced by the saver; the take itself keeps recording.
    }
  }

  Future<void> _stop() async {
    if (_stopping) return; // double-tap / cap timer racing a tap
    _stopping = true;
    _ticker?.cancel();
    final raw = await _recorder.stop();
    _spooled?.close();
    if (!mounted) return; // the next start saves what is on disk
    // A take that doesn't parse as audio is discarded rather than saved.
    if (audioDurationMs(raw) == null) {
      _spooled?.drop();
      setState(() => _error = 'Nothing was recorded');
      return;
    }
    final take = finishTake(
      raw,
      peaksFromLevels(_recorder.levels),
      _partStart,
      _spooled,
    );
    // Back may have put its question on top at this very moment.
    Navigator.popUntil(context, (route) => route == ModalRoute.of(context));
    // The message outlives this sheet.
    final page = Navigator.of(context).context;
    Navigator.pop(context, take);
    if (_recorder.cutShort && page.mounted) {
      showSnack(
        page,
        'The microphone did not answer. The end of the recording may be '
        'missing.',
      );
    }
  }

  /// Back during a recording asks first; the recording goes on meanwhile.
  Future<void> _askDiscard() async {
    if (_stopping || _asking) return;
    _asking = true;
    final discard = await confirmDiscardRecording(
      context,
      earlierParts: widget.onPart != null && _seconds >= kSegmentSeconds,
    );
    _asking = false;
    if (discard && mounted && !_stopping) await _cancel();
  }

  Future<void> _cancel() async {
    _stopping = true;
    _ticker?.cancel();
    try {
      await _recorder.cancel();
    } catch (_) {
      // Thrown away all the same.
    }
    _spooled?.drop();
    if (mounted) Navigator.pop(context);
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _recorder.onChunk = null;
    _spooled?.close();
    unawaited(_audio.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PopScope(
      canPop: _error != null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_askDiscard());
      },
      child: AppSheet(
        title: 'Record audio',
        children: [
          if (_error != null) ...[
            Text(_error!),
            const SizedBox(height: kSpace16),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ] else ...[
            Text(
              '${formatClock(Duration(seconds: _seconds))} / '
              '${formatClock(const Duration(seconds: kMaxRecordingSeconds))}',
              style: Theme.of(context).textTheme.displaySmall,
            ),
            if (_partProblem case final problem?) Text(problem),
            const SizedBox(height: kSpace12),
            SizedBox(
              height: 56,
              child: CustomPaint(
                size: const Size(double.infinity, 56),
                painter: _LiveWavePainter(_recent, scheme.primary),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                TextButton(
                  onPressed: () => unawaited(_askDiscard()),
                  child: const Text('Cancel'),
                ),
                FilledButton.icon(
                  onPressed: _stop,
                  icon: const Icon(Icons.stop),
                  label: const Text('Save'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Scrolling level history: the last ~6 s of the mic, newest on the right.
class _LiveWavePainter extends CustomPainter {
  _LiveWavePainter(this.levels, this.color);

  final List<double> levels;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final slot = size.width / 60;
    final paint = Paint()
      ..color = color
      ..strokeCap = StrokeCap.round
      ..strokeWidth = (slot * 0.6).clamp(1.0, 6.0);
    final offset = 60 - levels.length;
    for (var i = 0; i < levels.length; i++) {
      final x = slot * (offset + i + 0.5);
      final h = (levels[i] * size.height).clamp(3.0, size.height);
      canvas.drawLine(
        Offset(x, size.height / 2 - h / 2),
        Offset(x, size.height / 2 + h / 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_LiveWavePainter old) => true;
}
