/// Review annotations: highlights, comments, tags and entity links on any
/// note, chapter or shared note, kept outside the text they point at.
///
/// Each reader keeps one app-owned review note per target document
/// (`notes/reviews/<target>.typ`, or `mine/reviews/<target>.typ` in a shared
/// space). Its body is rewritten from the annotation list on every change;
/// each annotation is one `#metadata("<json>") <tylog-annotation>` line, so
/// the note compiles with any helper version. Anchoring uses the quoted text
/// plus up to 32 characters before and after it, as passages do (and as the
/// W3C Web Annotation text-quote selector does).
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';

import 'helper_name.dart';
import 'validation.dart' show isSafeVaultPath;

/// Folder of the owner's review notes (a note root, so search finds them).
const reviewsDir = 'notes/reviews';

/// Folder of a reviewer's notes inside a shared space.
const shareReviewsDir = 'mine/reviews';

/// What an annotation does.
enum AnnotationKind { highlight, comment, tag, entity }

AnnotationKind? _kindNamed(Object? name) {
  for (final kind in AnnotationKind.values) {
    if (kind.name == name) return kind;
  }
  return null;
}

/// One highlight, comment, tag or entity link on a quoted span of a target.
class Annotation {
  const Annotation({
    required this.id,
    required this.target,
    required this.kind,
    required this.quote,
    this.prefix = '',
    this.suffix = '',
    this.comment,
    this.color,
    this.tag,
    this.entity,
    this.author = '',
    this.created = '',
    this.resolved = false,
  });

  final String id;

  /// Note id or project-file id of the annotated document.
  final String target;
  final AnnotationKind kind;
  final String quote, prefix, suffix;
  final String? comment;

  /// Highlight colour name (`yellow`, `green`, `blue`, `pink`); null = yellow.
  final String? color;

  /// Tag name for [AnnotationKind.tag].
  final String? tag;

  /// Linked note id for [AnnotationKind.entity].
  final String? entity;
  final String author;

  /// ISO 8601 time the annotation was made.
  final String created;
  final bool resolved;

  Annotation copyWith({String? comment, bool? resolved, String? color}) =>
      Annotation(
        id: id,
        target: target,
        kind: kind,
        quote: quote,
        prefix: prefix,
        suffix: suffix,
        comment: comment ?? this.comment,
        color: color ?? this.color,
        tag: tag,
        entity: entity,
        author: author,
        created: created,
        resolved: resolved ?? this.resolved,
      );

  Map<String, Object?> toJson() => {
    'schema': 1,
    'id': id,
    'target': target,
    'kind': kind.name,
    'quote': quote,
    if (prefix.isNotEmpty) 'prefix': prefix,
    if (suffix.isNotEmpty) 'suffix': suffix,
    if (comment != null) 'comment': comment,
    if (color != null) 'color': color,
    if (tag != null) 'tag': tag,
    if (entity != null) 'entity': entity,
    if (author.isNotEmpty) 'author': author,
    if (created.isNotEmpty) 'created': created,
    if (resolved) 'resolved': true,
  };

  /// Null for anything that is not a schema-1 annotation with an id, a
  /// target, a known kind and a non-empty quote.
  static Annotation? fromJson(Object? json) {
    if (json is! Map || json['schema'] != 1) return null;
    final kind = _kindNamed(json['kind']);
    String? str(String key) => json[key] is String ? json[key] as String : null;
    final id = str('id'), target = str('target'), quote = str('quote');
    if (kind == null ||
        id == null ||
        id.isEmpty ||
        target == null ||
        target.isEmpty ||
        quote == null ||
        quote.isEmpty) {
      return null;
    }
    return Annotation(
      id: id,
      target: target,
      kind: kind,
      quote: quote,
      prefix: str('prefix') ?? '',
      suffix: str('suffix') ?? '',
      comment: str('comment'),
      color: str('color'),
      tag: str('tag'),
      entity: str('entity'),
      author: str('author') ?? '',
      created: str('created') ?? '',
      resolved: json['resolved'] == true,
    );
  }
}

/// Builds an annotation from a selection in [text] with up to 32 characters
/// of context on each side.
Annotation annotationFromSelection({
  required String text,
  required int start,
  required int end,
  required String id,
  required String target,
  required AnnotationKind kind,
  String? comment,
  String? color,
  String? tag,
  String? entity,
  String author = '',
  String created = '',
}) {
  if (start < 0 || end > text.length || start >= end) {
    throw RangeError('Empty or out-of-range selection $start..$end');
  }
  return Annotation(
    id: id,
    target: target,
    kind: kind,
    quote: text.substring(start, end),
    prefix: text.substring(math.max(0, start - 32), start),
    suffix: text.substring(end, math.min(text.length, end + 32)),
    comment: comment,
    color: color,
    tag: tag,
    entity: entity,
    author: author,
    created: created,
  );
}

/// A readable annotation id: `a-<yyyymmdd>-<6 random>`.
String newAnnotationId(DateTime now, math.Random random) {
  const alphabet = 'abcdefghijklmnopqrstuvwxyz0123456789';
  final date =
      '${now.year.toString().padLeft(4, '0')}'
      '${now.month.toString().padLeft(2, '0')}'
      '${now.day.toString().padLeft(2, '0')}';
  final suffix = StringBuffer();
  for (var i = 0; i < 6; i++) {
    suffix.write(alphabet[random.nextInt(alphabet.length)]);
  }
  return 'a-$date-$suffix';
}

/// Where [annotation] sits in [text] now, or null when its quote is gone or
/// cannot be told apart from another copy.
///
/// Every occurrence of the quote is scored by how many characters of the
/// saved prefix (read backwards) and suffix match around it. The best score
/// wins; a tie between two best occurrences is ambiguous and returns null.
({int start, int end})? anchorAnnotation(String text, Annotation annotation) {
  final quote = annotation.quote;
  if (quote.isEmpty) return null;
  var bestScore = -1;
  var best = -1;
  var tie = false;
  var from = 0;
  while (true) {
    final found = text.indexOf(quote, from);
    if (found < 0) break;
    final score =
        _commonSuffix(text.substring(0, found), annotation.prefix) +
        _commonPrefix(text.substring(found + quote.length), annotation.suffix);
    if (score > bestScore) {
      bestScore = score;
      best = found;
      tie = false;
    } else if (score == bestScore) {
      tie = true;
    }
    from = found + 1;
  }
  if (best < 0 || tie) return null;
  return (start: best, end: best + quote.length);
}

int _commonPrefix(String a, String b) {
  final n = math.min(a.length, b.length);
  var i = 0;
  while (i < n && a.codeUnitAt(i) == b.codeUnitAt(i)) {
    i++;
  }
  return i;
}

int _commonSuffix(String a, String b) {
  final n = math.min(a.length, b.length);
  var i = 0;
  while (i < n &&
      a.codeUnitAt(a.length - 1 - i) == b.codeUnitAt(b.length - 1 - i)) {
    i++;
  }
  return i;
}

final _annotationLine = RegExp(
  r'^#metadata\(("(?:\\.|[^"\\])*")\)\s*<tylog-annotation>\s*$',
  multiLine: true,
);

/// Annotations in a review note's [source], in file order; malformed lines
/// are skipped. A repeated id keeps its last line.
List<Annotation> parseAnnotations(String source) {
  final byId = <String, Annotation>{};
  for (final match in _annotationLine.allMatches(source)) {
    final raw = _decodeTypstString(match[1]!);
    if (raw == null) continue;
    try {
      final annotation = Annotation.fromJson(jsonDecode(raw));
      if (annotation != null) {
        byId.remove(annotation.id);
        byId[annotation.id] = annotation;
      }
    } on FormatException {
      continue;
    }
  }
  return byId.values.toList();
}

/// One `#metadata("<json>") <tylog-annotation>` line.
String annotationLine(Annotation annotation) =>
    '#metadata(${_typstString(jsonEncode(annotation.toJson()))}) '
    '<tylog-annotation>';

/// Vault path of the review note for [target]; [inShare] puts it under the
/// shared space's own `mine/` folder.
String reviewNotePath(String target, {bool inShare = false}) =>
    '${inShare ? shareReviewsDir : reviewsDir}/${_reviewName(target)}.typ';

/// Every path that can hold [target]'s marks, the oldest name first. Before
/// 0.50.2 targets that differ only in letters outside a-z shared one note.
List<String> reviewNotePaths(String target, {bool inShare = false}) => {
  '${inShare ? shareReviewsDir : reviewsDir}/${_safeSegment(target)}.typ',
  reviewNotePath(target, inShare: inShare),
}.toList();

/// The note id of the review note for [target].
String reviewNoteId(String target) => 'review-${_reviewName(target)}';

/// A readable file name for [target]. When that name leaves out letters or an
/// end, a short hash of the whole target keeps two targets apart.
String _reviewName(String target) {
  final safe = _safeSegment(target);
  if (target.length <= 80 && !target.codeUnits.any((code) => code > 127)) {
    return safe;
  }
  final hash = sha256.convert(utf8.encode(target)).toString().substring(0, 10);
  return '$safe-$hash';
}

String _safeSegment(String value) {
  final cleaned = value
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9._-]+'), '-')
      .replaceAll(RegExp(r'-{2,}'), '-')
      .replaceAll(RegExp(r'^[-.]+|[-.]+$'), '');
  final base = cleaned.isEmpty ? 'note' : cleaned;
  return base.length > 80 ? base.substring(0, 80) : base;
}

/// The whole review note for [target]: header, then per annotation its
/// metadata line and a readable quote with the comment, tag or link.
String renderReviewNote({
  required String target,
  required String targetTitle,
  required List<Annotation> annotations,
  String date = '',
}) {
  final buffer = StringBuffer()
    ..writeln('#import "/_system/$helperName.typ" as $helperName')
    ..writeln()
    ..writeln('#show: $helperName.note.with(')
    ..writeln('  id: ${_typstString(reviewNoteId(target))},')
    ..writeln('  title: ${_typstString('Review: $targetTitle')},')
    ..writeln('  kind: "review",')
    ..writeln('  date: ${date.isEmpty ? 'none' : _typstString(date)},')
    ..writeln('  tags: ("review",),')
    ..writeln('  aliases: (),')
    ..writeln('  project: none,')
    ..writeln('  properties: ("target": ${_typstString(target)},),')
    ..writeln(')')
    ..writeln()
    ..writeln(
      '#$helperName.ref-note(${_typstString(target)})[${_typstText(targetTitle)}]',
    );
  for (final a in annotations) {
    buffer
      ..writeln()
      ..writeln(annotationLine(a))
      ..write('- ')
      ..write(a.resolved ? '(resolved) ' : '');
    final quoted = '#emph(${_typstString(a.quote)})';
    switch (a.kind) {
      case AnnotationKind.highlight:
      case AnnotationKind.comment:
        buffer.write(quoted);
      case AnnotationKind.tag:
        buffer.write(quoted);
        if (a.tag != null) {
          buffer.write(' #$helperName.tag(${_typstString(a.tag!)})');
        }
      case AnnotationKind.entity:
        buffer.write(
          a.entity == null
              ? quoted
              : '#$helperName.ref-note(${_typstString(a.entity!)})[$quoted]',
        );
    }
    if (a.comment != null && a.comment!.trim().isNotEmpty) {
      buffer.write(': #${_typstString(a.comment!.trim())}');
    }
    buffer.writeln();
  }
  return buffer.toString();
}

/// [annotations] with [added] put in (replacing one with the same id).
List<Annotation> upsertAnnotation(
  List<Annotation> annotations,
  Annotation added,
) => [
  for (final a in annotations)
    if (a.id != added.id) a,
  added,
];

/// True when [path] is a review note path a review package may carry.
bool isReviewNotePath(String path) =>
    isSafeVaultPath(path) &&
    path.startsWith('$shareReviewsDir/') &&
    path.endsWith('.typ') &&
    !path.substring('$shareReviewsDir/'.length).contains('/');

String _typstString(String value) =>
    '"${value.replaceAll(r'\', r'\\').replaceAll('"', r'\"').replaceAll('\n', r'\n').replaceAll('\t', r'\t')}"';

String _typstText(String value) =>
    value.replaceAllMapped(RegExp(r'[\\#\[\]*_`$<>@=/~-]'), (m) => '\\${m[0]}');

String? _decodeTypstString(String raw) {
  if (raw.length < 2 || !raw.startsWith('"') || !raw.endsWith('"')) {
    return null;
  }
  final out = StringBuffer();
  for (var i = 1; i < raw.length - 1; i++) {
    final c = raw[i];
    if (c != r'\') {
      out.write(c);
      continue;
    }
    if (i + 1 >= raw.length - 1) return null;
    final e = raw[++i];
    switch (e) {
      case 'n':
        out.write('\n');
      case 't':
        out.write('\t');
      case 'r':
        out.write('\r');
      case '"':
      case r'\':
        out.write(e);
      default:
        out
          ..write(r'\')
          ..write(e);
    }
  }
  return out.toString();
}

/// [source] (a review note) with annotation [id] marked [resolved]: its
/// metadata line and the `(resolved)` mark of its list line. Unchanged when
/// the note has no such annotation.
String setAnnotationResolved(String source, String id, bool resolved) {
  final lines = source.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final match = _annotationLine.firstMatch(lines[i]);
    if (match == null) continue;
    final raw = _decodeTypstString(match[1]!);
    if (raw == null) continue;
    final Annotation? annotation;
    try {
      annotation = Annotation.fromJson(jsonDecode(raw));
    } on FormatException {
      continue;
    }
    if (annotation == null || annotation.id != id) continue;
    lines[i] = annotationLine(annotation.copyWith(resolved: resolved));
    if (i + 1 < lines.length && lines[i + 1].startsWith('- ')) {
      final rest = lines[i + 1]
          .substring(2)
          .replaceFirst(RegExp(r'^\(resolved\) '), '');
      lines[i + 1] = '- ${resolved ? '(resolved) ' : ''}$rest';
    }
  }
  return lines.join('\n');
}

/// A reviewer id from a display name: lowercase letters, digits and
/// dashes, as review package folders need (`from-<id>-<share>`).
String reviewerIdFromName(String name) {
  final slug = name
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  final cut = slug.length > 40 ? slug.substring(0, 40) : slug;
  return cut.isEmpty ? 'reviewer' : cut.replaceAll(RegExp(r'-+$'), '');
}
