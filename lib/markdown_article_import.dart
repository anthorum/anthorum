import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:anthorum_core/book_import.dart' show pictureType;
import 'package:anthorum_core/helper_name.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/scanner.dart';
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/safe_file_name.dart' show exportFileStem;
import 'package:typst_flutter/typst_flutter.dart';
import 'package:yaml/yaml.dart';
import 'package:anthorum_core/values.dart' show unescapeTypstString;

import 'free_asset.dart';
import 'article_status.dart';
import 'package:anthorum_ui/http_limits.dart';

class MarkdownArticleDiagnostic {
  const MarkdownArticleDiagnostic({
    required this.code,
    required this.message,
    this.line,
  });

  final String code;
  final String message;
  final int? line;
}

class MarkdownArticleDraft {
  const MarkdownArticleDraft({
    required this.id,
    required this.title,
    required this.date,
    required this.tags,
    required this.aliases,
    required this.properties,
    required this.sourceHash,
    required this.typstSource,
    required this.diagnostics,
  });

  final String id;
  final String title;
  final String? date;
  final List<String> tags;
  final List<String> aliases;
  final Map<String, Object?> properties;
  final String sourceHash;
  final String typstSource;
  final List<MarkdownArticleDiagnostic> diagnostics;
}

typedef MarkdownBodyConverter =
    Future<MarkdownTypstResult> Function({
      required String markdown,
      required String title,
      String? baseUrl,
    });

Future<MarkdownArticleDraft> buildMarkdownArticleDraft({
  required List<int> bytes,
  required String sourceName,
  MarkdownBodyConverter? converter,
}) async {
  final diagnostics = <MarkdownArticleDiagnostic>[];
  final source = _decodeSource(bytes, sourceName);
  final parsed = _parseFrontmatter(source, sourceName);
  final metadata = parsed.metadata;
  final title =
      _firstText(metadata['title']) ??
      _firstHeading(parsed.markdown) ??
      _filenameTitle(sourceName);
  if (title.isEmpty) {
    throw FormatException('No article title found in $sourceName');
  }

  final tags = _stringList(metadata['tags'], stripHash: true);
  final aliases = _stringList(metadata['aliases']);
  final date = _canonicalDate(
    metadata['journal_day'] ?? metadata['date'] ?? metadata['created'],
  );
  if ((metadata['journal_day'] ?? metadata['date'] ?? metadata['created']) !=
          null &&
      date == null) {
    diagnostics.add(
      const MarkdownArticleDiagnostic(
        code: 'invalid-date',
        message: 'The source date could not be mapped to YYYY-MM-DD',
      ),
    );
  }

  final properties = <String, Object?>{};
  const canonicalKeys = {
    'title',
    'tags',
    'aliases',
    'journal_day',
    'date',
    'created',
    'type',
  };
  for (final entry in metadata.entries) {
    if (!canonicalKeys.contains(entry.key)) {
      properties[entry.key] = entry.value;
    }
  }
  // Frontmatter keys are copied through verbatim, so a Logseq/Obsidian source
  // brings whatever reading vocabulary it was written with — "processed",
  // "summarized", a stale "read_status" pair. Fold it onto the app's five
  // stages here, at the one place source data enters the vault, so the shelf
  // never has to guess and a one-off data migration can't decay on re-import.
  if (properties.remove('read_status') case final legacy?) {
    properties['status'] = laterArticleStatusStage(
      _firstText(properties['status']),
      _firstText(legacy),
    );
  } else if (properties['status'] case final raw?) {
    properties['status'] = articleStatusStage(_firstText(raw));
  }

  final sourceType = _firstText(metadata['type']);
  if (sourceType != null && sourceType.toLowerCase() != 'article') {
    properties['source_type'] = sourceType;
    diagnostics.add(
      MarkdownArticleDiagnostic(
        code: 'source-type',
        message: 'Source type "$sourceType" was preserved; kind is article',
      ),
    );
  }

  final sourceHash = sha256.convert(utf8.encode(source)).toString();
  properties
    ..['import_format'] = 'markdown'
    ..['import_source_name'] = sourceName
    ..['import_sha256'] = sourceHash;
  final baseUrl = _firstText(metadata['url'])?.trim();
  final idBasis = baseUrl == null || baseUrl.isEmpty ? source : baseUrl;
  final idHash = sha256.convert(utf8.encode(idBasis)).toString();
  final nativeResult = await (converter ?? convertMarkdown)(
    markdown: parsed.markdown,
    title: title,
    baseUrl: baseUrl == null || baseUrl.isEmpty ? null : baseUrl,
  );
  diagnostics.addAll(
    nativeResult.diagnostics.map(
      (item) => MarkdownArticleDiagnostic(
        code: item.code,
        message: item.message,
        line: item.line?.toInt(),
      ),
    ),
  );

  final header = serializeNoteHeader(
    NoteMetadataDraft(
      id: 'md-${idHash.substring(0, 16)}',
      title: title,
      kind: 'article',
      date: date,
      tags: tags,
      aliases: aliases,
      properties: properties,
    ),
  );
  return MarkdownArticleDraft(
    id: 'md-${idHash.substring(0, 16)}',
    title: title,
    date: date,
    tags: tags,
    aliases: aliases,
    properties: properties,
    sourceHash: sourceHash,
    typstSource:
        '#import "/_system/$helperName.typ" as $helperName\n\n$header\n\n${renameHelperCalls(nativeResult.typst, to: helperName).text}',
    diagnostics: diagnostics,
  );
}

/// Downloads the images the converter marked as `#link("<url>")[Image: <alt>]`,
/// saves them under `assets/articles/<articleId>/<n>.<ext>`, and rewrites those
/// references to `#image("/assets/...")` so the article renders. A download
/// that fails leaves the original link in place and adds a `remote-image-failed`
/// diagnostic — the article still imports, just without that picture.
Future<({String typst, List<MarkdownArticleDiagnostic> diagnostics})>
downloadArticleImages({
  required String typst,
  required String articleId,
  required VaultStorage storage,
  HttpClient? client,
  Duration fetchTimeout = const Duration(seconds: 20),
  int maxImageBytes = 20 * 1024 * 1024,
}) async {
  final matches = _imageLinkPattern.allMatches(typst).toList();
  if (matches.isEmpty) {
    return (typst: typst, diagnostics: const <MarkdownArticleDiagnostic>[]);
  }
  final http = client ?? (limitedClient()..connectionTimeout = fetchTimeout);
  final diagnostics = <MarkdownArticleDiagnostic>[];
  final out = StringBuffer();
  var cursor = 0;
  var index = 0;
  try {
    for (final match in matches) {
      out.write(typst.substring(cursor, match.start));
      cursor = match.end;
      final url = unescapeTypstString(match.group(1)!);
      try {
        final bytes = await _fetchBytes(http, url, fetchTimeout, maxImageBytes);
        // Named by what it is: the address and the server can both be wrong,
        // and a picture Typst can't read stops the whole page.
        final type = pictureType(bytes);
        if (type == null) {
          throw const FormatException('not a picture that can be shown');
        }
        // A picture of an earlier import belongs to the page that is there,
        // which may be kept.
        final relative = await writeFreeAsset(
          storage,
          (_) => 'assets/articles/$articleId/${++index}.$type',
          bytes,
        );
        out.write('#image("/$relative")');
      } catch (error) {
        out.write(match.group(0));
        diagnostics.add(
          MarkdownArticleDiagnostic(
            code: 'remote-image-failed',
            message: 'Could not download image $url: $error',
          ),
        );
      }
    }
    out.write(typst.substring(cursor));
  } finally {
    if (client == null) http.close(force: true);
  }
  return (typst: out.toString(), diagnostics: diagnostics);
}

final _imageLinkPattern = RegExp(
  r'#link\("((?:\\.|[^"\\])*)"\)\[Image: ?((?:\\.|[^\]\\])*)\]',
);

Future<Uint8List> _fetchBytes(
  HttpClient client,
  String url,
  Duration timeout,
  int maxBytes,
) async {
  final request = await client.getUrl(Uri.parse(url)).timeout(timeout);
  final response = await request.close().timeout(timeout);
  if (response.statusCode != 200) {
    throw HttpException('HTTP ${response.statusCode}');
  }
  if (response.contentLength > maxBytes) {
    response.listen(null).cancel();
    throw const HttpException('Image too large');
  }
  final builder = BytesBuilder(copy: false);
  await for (final chunk in response.timeout(timeout)) {
    if (builder.length + chunk.length > maxBytes) {
      throw const HttpException('Image too large');
    }
    builder.add(chunk);
  }
  final bytes = builder.takeBytes();
  if (bytes.isEmpty) throw const HttpException('Empty response');
  return bytes;
}

enum MarkdownDuplicateKind { newArticle, unchanged, changed }

class MarkdownDuplicateMatch {
  const MarkdownDuplicateMatch(this.kind, [this.existing]);

  final MarkdownDuplicateKind kind;
  final NoteRef? existing;
}

MarkdownDuplicateMatch classifyMarkdownDuplicate(
  MarkdownArticleDraft draft,
  Iterable<NoteRef> articles,
) {
  final incomingUrl = _comparedAddress(draft.properties['url']);
  for (final article in articles) {
    final sameUrl =
        incomingUrl != null &&
        _comparedAddress(article.properties['url']) == incomingUrl;
    if (article.id != draft.id && !sameUrl) continue;
    final unchanged = article.properties['import_sha256'] == draft.sourceHash;
    return MarkdownDuplicateMatch(
      unchanged
          ? MarkdownDuplicateKind.unchanged
          : MarkdownDuplicateKind.changed,
      article,
    );
  }
  return const MarkdownDuplicateMatch(MarkdownDuplicateKind.newArticle);
}

// `#:~:text=` is a marked passage, a place on the page.
final _pageFragment = RegExp('^#(?!:~:).*[/=!]');
final _trackingName = RegExp(r'^(?:utm_.*|gclid|fbclid|mc_cid|mc_eid|igshid)$');

/// An address as two articles are compared by it: without tracking parameters
/// and without a `#place` on the page. A fragment with a `/`, `=` or `!` can be
/// a page of its own. Notes keep the address as it was saved.
String? _comparedAddress(Object? value) {
  var url = _firstText(value);
  if (url == null) return null;
  var hash = url.indexOf('#');
  if (hash >= 0 && !_pageFragment.hasMatch(url.substring(hash))) {
    url = url.substring(0, hash);
    hash = -1;
  }
  final end = hash < 0 ? url.length : hash;
  final at = url.indexOf('?');
  if (at < 0 || at > end) return url;
  final kept = url
      .substring(at + 1, end)
      .split('&')
      .where((part) => !_trackingName.hasMatch(part.split('=').first))
      .join('&');
  return '${url.substring(0, at)}${kept.isEmpty ? '' : '?$kept'}'
      '${url.substring(end)}';
}

Future<String> nextMarkdownArticlePath(
  VaultStorage storage,
  String title,
) async {
  final base = exportFileStem(title.trim().replaceAll(RegExp(r'\s+'), ' '));
  var path = 'articles/$base.typ';
  var suffix = 2;
  while (await storage.exists(path)) {
    path = 'articles/$base (${suffix++}).typ';
  }
  return path;
}

String _decodeSource(List<int> bytes, String sourceName) {
  try {
    var value = utf8.decode(bytes, allowMalformed: false);
    if (value.startsWith('\uFEFF')) value = value.substring(1);
    return value.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  } on FormatException catch (error) {
    throw FormatException('Invalid UTF-8 in $sourceName: ${error.message}');
  }
}

({Map<String, Object?> metadata, String markdown}) _parseFrontmatter(
  String source,
  String sourceName,
) {
  if (!source.startsWith('---\n')) {
    return (metadata: const {}, markdown: source);
  }
  final lines = source.split('\n');
  var closing = -1;
  for (var index = 1; index < lines.length; index++) {
    if (lines[index] == '---' || lines[index] == '...') {
      closing = index;
      break;
    }
  }
  if (closing < 0) {
    throw FormatException('Unclosed YAML frontmatter in $sourceName');
  }
  try {
    final yaml = loadYaml(lines.sublist(1, closing).join('\n'));
    if (yaml != null && yaml is! Map) {
      throw FormatException('YAML frontmatter must be a map in $sourceName');
    }
    final metadata = <String, Object?>{};
    if (yaml is Map) {
      for (final entry in yaml.entries) {
        metadata[entry.key.toString()] = _plainYaml(entry.value);
      }
    }
    return (
      metadata: metadata,
      markdown: lines
          .skip(closing + 1)
          .join('\n')
          .replaceFirst(RegExp(r'^\n+'), ''),
    );
  } on YamlException catch (error) {
    throw FormatException('Invalid YAML in $sourceName: ${error.message}');
  }
}

Object? _plainYaml(Object? value) => switch (value) {
  YamlMap() => {
    for (final entry in value.entries)
      entry.key.toString(): _plainYaml(entry.value),
  },
  Map() => {
    for (final entry in value.entries)
      entry.key.toString(): _plainYaml(entry.value),
  },
  YamlList() => value.map(_plainYaml).toList(),
  List() => value.map(_plainYaml).toList(),
  DateTime() => value.toIso8601String(),
  null || bool() || num() || String() => value,
  _ => value.toString(),
};

String? _firstText(Object? value) {
  if (value == null) return null;
  final text = value.toString().trim();
  return text.isEmpty ? null : text;
}

List<String> _stringList(Object? value, {bool stripHash = false}) {
  final values = value is Iterable && value is! String ? value : [value];
  return values
      .where((item) => item != null)
      .map((item) => item.toString().trim())
      .map((item) => stripHash ? item.replaceFirst(RegExp(r'^#+'), '') : item)
      .where((item) => item.isNotEmpty)
      .toSet()
      .toList();
}

String? _canonicalDate(Object? value) {
  final text = _firstText(value);
  if (text == null) return null;
  final compact = RegExp(r'^(\d{4})(\d{2})(\d{2})$').firstMatch(text);
  final candidate = compact == null
      ? text
      : '${compact[1]}-${compact[2]}-${compact[3]}';
  final parsed = DateTime.tryParse(candidate);
  if (parsed == null) return null;
  return '${parsed.year.toString().padLeft(4, '0')}-'
      '${parsed.month.toString().padLeft(2, '0')}-'
      '${parsed.day.toString().padLeft(2, '0')}';
}

String? _firstHeading(String markdown) {
  final match = RegExp(
    r'^#\s+(.+?)\s*#?$',
    multiLine: true,
  ).firstMatch(markdown);
  if (match == null) return null;
  var title = match.group(1)!.trim();
  title = title.replaceAllMapped(
    RegExp(r'!?(?:\[([^]]*)\])\([^)]*\)'),
    (m) => m[1] ?? '',
  );
  title = title.replaceAll(RegExp(r'[*_~`]'), '').trim();
  return title.isEmpty ? null : title;
}

String _filenameTitle(String sourceName) {
  final name = sourceName.split(RegExp(r'[/\\]')).last;
  return name
      .replaceFirst(RegExp(r'\.(?:md|markdown)$', caseSensitive: false), '')
      .trim();
}
