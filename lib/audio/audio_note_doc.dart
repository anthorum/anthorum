import 'dart:convert';
import 'dart:typed_data';

import 'package:anthorum_core/helper_name.dart';
import 'package:anthorum_core/values.dart' show escapeMarkup;

/// An audio recording is a normal Anthorum note (`kind: audio`): header, one
/// `#tylog.attachment(..., kind: "audio")` call, and timestamped comments as
/// list lines in the body (`- 00:42 good chorus entry`). Comments therefore
/// sync, search and link like any note text, and a later transcript can be
/// another body section.
typedef AudioComment = ({int ms, String text});

String _two(int v) => v.toString().padLeft(2, '0');

/// `20261014-153042`; pass [withMillis] to disambiguate a same-second take.
String audioStamp(DateTime t, {bool withMillis = false}) =>
    '${t.year.toString().padLeft(4, '0')}${_two(t.month)}${_two(t.day)}-'
    '${_two(t.hour)}${_two(t.minute)}${_two(t.second)}'
    '${withMillis ? '-${t.millisecond.toString().padLeft(3, '0')}' : ''}';

/// Same readable id as the file name: `Audio 20261014-153042`.
String audioTitle(String stamp) => 'Audio $stamp';

({String id, String title}) audioAssetNote(String assetPath) {
  final slug = assetPath
      .replaceFirst(RegExp(r'^assets/'), '')
      .replaceFirst(RegExp(r'\.[^./]+$'), '')
      .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '-');
  final base = assetPath.split('/').last.replaceFirst(RegExp(r'\.[^.]+$'), '');
  return (id: 'audio-$slug', title: audioTitle(base));
}

/// Waveform peaks (0-255) as hex, two chars each, to fit a header property.
String encodePeaks(List<int> peaks) =>
    peaks.map((p) => p.clamp(0, 255).toRadixString(16).padLeft(2, '0')).join();

List<int> decodePeaks(Object? value) {
  if (value is! String || value.length < 2) return const [];
  return [
    for (var i = 0; i + 1 < value.length; i += 2)
      int.tryParse(value.substring(i, i + 2), radix: 16) ?? 0,
  ];
}

Future<void> writePeakSidecar(
  String audioPath,
  List<int> peaks,
  Future<void> Function(String path, List<int> bytes) writeBytes,
) => writeBytes('$audioPath.peaks', ascii.encode(encodePeaks(peaks)));

/// Reads an optional sidecar; absent or invalid data falls back to the codec.
Future<List<int>> readPeakSidecar(
  String audioPath,
  Future<Uint8List> Function(String path) readBytes,
) async {
  try {
    final hex = ascii.decode(await readBytes('$audioPath.peaks')).trim();
    if (!RegExp(r'^(?:[0-9a-fA-F]{2})+$').hasMatch(hex)) return const [];
    return decodePeaks(hex);
  } catch (_) {
    return const [];
  }
}

final _commentLine = RegExp(r'^\s*-\s+(\d{1,3}):([0-5]\d)\s+(.+?)\s*$');

String _unescape(String s) =>
    s.replaceAllMapped(RegExp(r'\\(.)'), (m) => m.group(1)!);

String _commentSource(int ms, String text) {
  final total = ms ~/ 1000;
  final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  return '- ${_two(total ~/ 60)}:${_two(total % 60)} ${escapeMarkup(flat)}';
}

/// Line range `[start, end)` of the body under `== [heading]`, or null.
/// Comments and transcript segments share one line format, so they are told
/// apart by section only.
(int, int)? _section(List<String> lines, String heading) {
  final start = lines.indexWhere((l) => l.trim() == '== $heading');
  if (start < 0) return null;
  var end = start + 1;
  while (end < lines.length && !lines[end].startsWith('== ')) {
    end++;
  }
  return (start + 1, end);
}

List<AudioComment> _parseSection(
  String source,
  String heading, [
  String? lang,
]) {
  final lines = source.split('\n');
  final range =
      (lang == null ? null : _section(lines, '$heading $lang')) ??
      _section(lines, heading);
  if (range == null) return const [];
  final out = <({int ms, int line, String text})>[];
  for (var i = range.$1; i < range.$2; i++) {
    final m = _commentLine.firstMatch(lines[i]);
    if (m == null) continue;
    out.add((ms: _lineMs(m), line: i, text: _unescape(m[3]!)));
  }
  // List.sort is not stable: same-second lines tie-break on file order.
  out.sort(
    (a, b) => a.ms != b.ms ? a.ms.compareTo(b.ms) : a.line.compareTo(b.line),
  );
  return [for (final c in out) (ms: c.ms, text: c.text)];
}

int _lineMs(RegExpMatch line) =>
    (int.parse(line[1]!) * 60 + int.parse(line[2]!)) * 1000;

List<AudioComment> parseComments(String source) =>
    _parseSection(source, 'Comments');

/// Timestamped segments a transcription worker wrote under `== Transcript`.
List<AudioComment> parseTranscript(String source) =>
    _parseSection(source, 'Transcript');

/// A translation of the transcript, `== Translation <lang>`.
List<AudioComment> parseTranslation(String source, String lang) =>
    _parseSection(source, 'Translation $lang');

/// Worker markers are presentation only; the note keeps its original text.
({String text, bool doubtful, bool nonSpeech, bool untranslated})
parseTranscriptText(String text) {
  final doubtful = text.startsWith('(?) ');
  if (doubtful) text = text.substring(4);
  final nonSpeech = text == '[—]';
  final untranslated = text == '[sem tradução]';
  return (
    text: nonSpeech
        ? '—'
        : untranslated
        ? 'no translation'
        : text,
    doubtful: doubtful,
    nonSpeech: nonSpeech,
    untranslated: untranslated,
  );
}

/// Language-specific worker sections fall back to the legacy heading if absent.
List<AudioComment> parseSummary(String source, [String? lang]) =>
    _parseSection(source, 'Summary', lang);

List<AudioComment> parseScenes(String source, [String? lang]) =>
    _parseSection(source, 'Scenes', lang);

List<AudioComment> parseReferences(String source, [String? lang]) =>
    _parseSection(source, 'References', lang);

/// Languages that already have a `== Translation <lang>` section.
List<String> translationLangs(String source) => [
  for (final m in RegExp(
    r'^== Translation (\S+)\s*$',
    multiLine: true,
  ).allMatches(source))
    m[1]!,
];

/// Appends at the end of `== Comments` (section added if missing). Empty text
/// is a no-op.
String appendComment(String source, int ms, String text) {
  if (text.trim().isEmpty) return source;
  final line = _commentSource(ms, text);
  final lines = source.split('\n');
  final range = _section(lines, 'Comments');
  if (range == null) {
    final base = source.endsWith('\n') ? source : '$source\n';
    return '$base\n== Comments\n\n$line\n';
  }
  var at = range.$2;
  while (at > range.$1 && lines[at - 1].trim().isEmpty) {
    at--;
  }
  lines.insert(at, line);
  return lines.join('\n');
}

/// Removes the first comment line that reads as this one, also when it was
/// written by hand with other spacing or escapes; other lines are untouched.
String removeComment(String source, int ms, String text) {
  final lines = source.split('\n');
  final range = _section(lines, 'Comments');
  if (range == null) return source;
  for (var i = range.$1; i < range.$2; i++) {
    final m = _commentLine.firstMatch(lines[i]);
    if (m != null && _lineMs(m) == ms && _unescape(m[3]!) == text) {
      return (lines..removeAt(i)).join('\n');
    }
  }
  return source;
}

/// Vault path of the first audio attachment in [source], or null.
String? audioPathOf(String source) {
  final m = RegExp(
    r'#(?:tylog|anthorum)\.attachment\(\s*"((?:\\.|[^"])*)"\s*,\s*kind:\s*"audio"',
  ).firstMatch(source);
  if (m == null) return null;
  final path = m[1]!.replaceAll(r'\"', '"').replaceAll(r'\\', r'\');
  return path.replaceFirst(RegExp(r'^/+'), '');
}

/// Body appended to a freshly created `= Title` page. [from] links back to
/// the note whose audio chip first opened this recording (a lesson, say).
String audioNoteBody(
  String assetPath,
  String label, {
  String? fromId,
  String? fromTitle,
}) =>
    '\n#$helperName.attachment("/$assetPath", kind: "audio")[${escapeMarkup(label)}]\n'
    '${fromId == null ? '' : '\nFrom: #$helperName.ref-note("${fromId.replaceAll('"', '')}")[${escapeMarkup(fromTitle ?? fromId)}]\n'}'
    '\n== Comments\n';
