/// What a day's record says is mentioned, and how names and lines are read.
library;

import 'dart:typed_data';

import 'package:unorm_dart/unorm_dart.dart' as unorm;

import 'scanner.dart';
import 'values.dart';

/// Lowercase, no accents, letters and digits only: "Kátia Z." -> "katiaz".
String enrichKey(String s) =>
    _asciiKey(s) ??
    unorm
        .nfd(s)
        .replaceAll(_marks, '')
        .toLowerCase()
        .replaceAll(_notLetters, '');

final _marks = RegExp(r'\p{M}', unicode: true);
final _notLetters = RegExp(r'[^\p{L}\p{N}]', unicode: true);

/// The key of a plain ASCII name, null for any other: most names are, and a
/// look for new names makes tens of thousands of keys.
String? _asciiKey(String s) {
  final out = Uint8List(s.length);
  var length = 0;
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c > 0x7f) return null;
    if (c >= 0x41 && c <= 0x5a) {
      out[length++] = c + 0x20;
    } else if (c >= 0x61 && c <= 0x7a || c >= 0x30 && c <= 0x39) {
      out[length++] = c;
    }
  }
  return String.fromCharCodes(out, 0, length);
}

/// Normalizes equipment names while ignoring unit-number markers.
String enrichEquipmentKey(String s) {
  var value = unorm
      .nfd(s)
      .replaceAll(RegExp(r'\p{M}', unicode: true), '')
      .toLowerCase();
  const ordinals = {
    '1': r'first|primeir[oa]s?|перв(?:ыи|ого|ому|ым|ом|ая|ои|ую|ое|ые|ых|ыми)',
    '2': r'second|segund[oa]s?|втор(?:ои|ого|ому|ым|ом|ая|ую|ое|ые|ых|ыми)',
    '3':
        r'third|terceir[oa]s?|трет(?:ии|ьего|ьему|ьим|ьем|ья|ью|ье|ьи|ьих|ьими)',
    '4':
        r'fourth|quart[oa]s?|четверт(?:ыи|ого|ому|ым|ом|ая|ои|ую|ое|ые|ых|ыми)',
    '5': r'fifth|quint[oa]s?|пят(?:ыи|ого|ому|ым|ом|ая|ои|ую|ое|ые|ых|ыми)',
  };
  for (final entry in ordinals.entries) {
    value = value.replaceAll(
      RegExp(
        '(?<![\\p{L}\\p{N}])(?:${entry.value})(?![\\p{L}\\p{N}])',
        unicode: true,
      ),
      entry.key,
    );
  }
  return value
      .replaceAll(
        RegExp(
          r'(?<![\p{L}\p{N}])(?:unit|number|номер|num|no|nr|n\.?[°º]?|№|#)\.?(?=$|[^\p{L}\p{N}]|\p{N})',
          unicode: true,
        ),
        '',
      )
      .replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');
}

class EnrichMention {
  const EnrichMention({
    required this.surface,
    required this.type,
    required this.line,
    this.hints = const [],
    this.entity,
    this.candidateIds,
  });

  /// Set by the alias scan ([EnrichAliasIndex]): the equipment ids the text
  /// names. One id is a unique alias, several ask the user to choose.
  final List<String>? candidateIds;

  final String surface;
  final String type;
  final int line;
  final List<String> hints;

  /// The model's guess at a known entity id. Unverified: it has been seen
  /// pointing at the wrong person.
  final String? entity;

  factory EnrichMention.fromJson(Map<String, Object?> json) => EnrichMention(
    surface: json['surface'] as String,
    type: json['type'] as String? ?? 'topic',
    line: json['line'] as int,
    hints: stringList(json['hints']),
    entity: json['entity'] as String?,
  );
}

class EnrichLoanHint {
  const EnrichLoanHint({
    required this.line,
    this.borrower,
    this.purpose,
    this.topic,
  });

  final int line;
  final String? borrower;
  final String? purpose;
  final String? topic;
}

/// Whether a model gave page code as a name: `#anthorum.ref-note`, `#link(`,
/// `tylog.typ`. A plain hashtag (`#Blender`) and `anthorum.org` are names.
/// `is_code` in `tool/enrich_worker.py` must say the same.
bool enrichIsCode(String surface) => _code.hasMatch(surface.trim());

final _code = RegExp(
  r'^(?:#[\w.-]+[(\[]|#(?:tylog|anthorum)\.\w'
  r'|(?:tylog|anthorum)\.(?:typ|note|ref-note|tag|date-ref|attachment|passage|task|document)(?![\w-]))',
);

class EnrichMentions {
  const EnrichMentions({
    required this.note,
    required this.contentSha,
    this.model,
    this.host,
    this.requestSha,
    this.mentions = const [],
    this.keywords = const [],
    this.markers = const [],
    this.loans = const [],
  });

  final String note;
  final String contentSha;
  final String? model;

  /// The computer that read the note, named as [healHost] names it.
  final String? host;

  /// Hash of the rendered request that produced this record (worker).
  final String? requestSha;
  final List<EnrichMention> mentions;
  final List<String> keywords;

  /// Lines the model would file under a marker page (e.g. fixit), as
  /// (line, marker note id).
  final List<(int, String)> markers;
  final List<EnrichLoanHint> loans;

  /// Null when [json] is not a schema-1 mentions file.
  static EnrichMentions? tryParse(Object? json) {
    if (json is! Map || json['schema'] != 1) return null;
    try {
      return EnrichMentions(
        note: json['note'] as String,
        contentSha: json['content_sha'] as String,
        model: json['model'] as String?,
        host: json['host'] as String?,
        requestSha: json['request_sha'] as String?,
        mentions: [
          for (final item in json['mentions'] as List? ?? const [])
            if (item is Map)
              if (EnrichMention.fromJson(item.cast()) case final mention
                  when !enrichIsCode(mention.surface))
                mention,
        ],
        keywords: stringList(json['keywords']),
        markers: [
          for (final item in json['markers'] as List? ?? const [])
            if (item case {'line': final int line, 'marker': final String id})
              (line, id),
        ],
        loans: [
          for (final item
              in json['loans'] is List ? json['loans'] as List : const [])
            if (item is Map &&
                item['line'] is int &&
                (item['borrower'] == null || item['borrower'] is String) &&
                (item['purpose'] == null || item['purpose'] is String) &&
                (item['topic'] == null || item['topic'] is String))
              EnrichLoanHint(
                line: item['line'] as int,
                borrower: item['borrower'] as String?,
                purpose: item['purpose'] as String?,
                topic: item['topic'] as String?,
              ),
        ],
      );
    } catch (_) {
      return null;
    }
  }
}

/// A line as the user reads it: no list marker, time or markup. Also what the
/// ledger stores, so the worker can show rejected lines as counter-examples.
String enrichPlainLine(String line) => line
    .replaceAllMapped(
      RegExp(r'#(?:tylog|anthorum)\.[\w-]+\([^)]*\)(\[([^\]]*)\])?'),
      (m) => m.group(2) ?? '',
    )
    .replaceFirst(RegExp(r'^\s*(?:\\-|[-+*]|\d+\.)\s+'), '')
    .replaceFirst(RegExp(r'^\d{1,2}:\d{2}\s+'), '')
    .trim();

/// Lines occupied by multi-line Typst calls, shared by enrichment writers.
Set<int> enrichCodeLines(String source) => _enrichCodeLines(source);

Set<int> _enrichCodeLines(String source) {
  // Lines inside a multi-line call (`#tylog.task(` ... `)`) are code: showing
  // them reads as raw Typst, and filing one would put a link inside the call.
  final lines = source.split('\n');
  final code = <int>{};
  var offset = 0;
  final starts = <int>[];
  for (final line in lines) {
    starts.add(offset);
    offset += line.length + 1;
  }
  for (final call in locateTypstCalls(source, anyName: true)) {
    if (!call.source.contains('\n')) continue;
    for (var i = 0; i < lines.length; i++) {
      final lineEnd = starts[i] + lines[i].length;
      if (starts[i] < call.end && lineEnd > call.start && call.end > lineEnd) {
        code.add(i + 1);
      } else if (starts[i] >= call.start && starts[i] < call.end) {
        code.add(i + 1);
      }
    }
  }
  return code;
}
