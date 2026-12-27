import 'package:anthorum_audio/anthorum_audio.dart' show formatTimestamp;
import 'package:anthorum_core/values.dart' show escapeMarkup;

import 'audio_note_doc.dart';

enum AudioExportFormat { markdown, pdf }

/// Copy and export use the same ordering, including same-second segments.
List<String> audioTextLines(
  List<AudioComment> rows, {
  List<AudioComment> parallel = const [],
}) {
  final lines =
      [
        for (var i = 0; i < rows.length; i++) (segment: rows[i], order: i * 2),
        for (var i = 0; i < parallel.length; i++)
          (segment: parallel[i], order: i * 2 + 1),
      ]..sort((a, b) {
        final time = a.segment.ms.compareTo(b.segment.ms);
        return time != 0 ? time : a.order.compareTo(b.order);
      });
  return [
    for (final line in lines)
      '${formatTimestamp(line.segment.ms)} ${parseTranscriptText(line.segment.text).text}',
  ];
}

String _flat(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();

String audioTypstText(String text) =>
    escapeMarkup(_flat(text), links: false).replaceAllMapped(
      // What is escaped already stays as it is.
      RegExp(r'(\\.)|[>/]'),
      (match) => match[1] ?? '\\${match[0]}',
    );

String _markdownText(String text) => _flat(text).replaceAllMapped(
  RegExp(r'[\\`*_{}\[\]<>()#+.!|>~-]'),
  (match) => '\\${match[0]}',
);

/// PDF uses standalone Typst with the same sections and text as Markdown.
String audioExportContent({
  required String title,
  required String source,
  required String? language,
  required List<String> lines,
  required AudioExportFormat format,
}) {
  final markdown = format == AudioExportFormat.markdown;
  final literal = markdown ? _markdownText : audioTypstText;
  final heading = markdown ? '#' : '=';
  final out = StringBuffer('$heading ${literal(title)}\n');
  for (final section in [
    ('Summary', audioTextLines(parseSummary(source, language))),
    ('Scenes', audioTextLines(parseScenes(source, language))),
    ('References', audioTextLines(parseReferences(source, language))),
    ('Text', lines),
  ]) {
    out.writeln('\n$heading$heading ${section.$1}\n');
    for (final line in section.$2) {
      out.writeln('- ${literal(line)}');
    }
  }
  return out.toString();
}
