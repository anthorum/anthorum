import 'dart:isolate';
import 'dart:typed_data';

import 'package:anthorum_audio/anthorum_audio.dart' show peaksFromWav;

import 'package:anthorum_core/models.dart';

final _byAsset = Expando<Map<String, NoteRef>>();

/// The `kind: audio` page of the recording [asset] (a vault path), or null.
/// Every card of a page asks on every build, so the pages of an [index] are
/// gone through once.
NoteRef? audioNoteOf(VaultIndex? index, String asset) {
  if (index == null) return null;
  final notes = _byAsset[index] ??= () {
    final out = <String, NoteRef>{};
    for (final note in index.notes) {
      if (note.kind != 'audio') continue;
      for (final attachment in note.attachments) {
        out.putIfAbsent(_plain(attachment.path), () => note);
      }
    }
    return out;
  }();
  return notes[_plain(asset)];
}

String _plain(String path) => path.replaceFirst(RegExp(r'^/+'), '');

/// The bars of a WAV file, measured off the UI thread: an hour of sound is
/// hundreds of megabytes.
Future<List<int>> wavPeaks(Uint8List wav) async =>
    await Isolate.run<List<int>?>(() => peaksFromWav(wav)) ?? const [];
