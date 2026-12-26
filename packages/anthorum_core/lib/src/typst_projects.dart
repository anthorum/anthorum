import 'dart:convert';
import 'values.dart' show unescapeTypstString;

/// Path to the tylog Typst projects manifest inside the vault.
const kTypstProjectsPath = '_system/settings/typst-projects.json';

/// A single Typst project: a vault-relative root and its main file. Each
/// entry is one Document (a thing handed in, DV.1): the optional fields
/// name it, pick its citation style and bibliography, and record the
/// template it came from and its deadline. A project root may carry several
/// entries, one per Document.
class TypstProject {
  /// Creates a project with a vault-relative `root` (no trailing slash)
  /// and a `main` file path relative to that root.
  const TypstProject({
    required this.root,
    required this.main,
    this.name,
    this.style,
    this.bibliography,
    this.template,
    this.deadline,
  });

  /// Vault-relative project root, e.g. `projects/thesis`.
  final String root;

  /// Main entry file relative to [root], e.g. `thesis/main.typ`.
  final String main;

  /// Display name, e.g. `Dissertation`; null uses the root's last segment.
  final String? name;

  /// Citation style passed to the build as `sys.inputs.style`: a Typst
  /// built-in name (`apa` is APA 7) or a `.csl` path beside the main file.
  final String? style;

  /// Bibliography file beside the main file (default `references.bib`),
  /// passed as `sys.inputs.bibliography`.
  final String? bibliography;

  /// Template folder it was made from, e.g. `templates/iade`.
  final String? template;

  /// Hand-in date `YYYY-MM-DD`.
  final String? deadline;

  String get displayName => name ?? root.split('/').last;

  Map<String, Object?> toJson() => {
    'root': root,
    'main': main,
    'name': ?name,
    'style': ?style,
    'bibliography': ?bibliography,
    'template': ?template,
    'deadline': ?deadline,
  };
}

/// Parses a JSON list of `{root, main}` string maps into [TypstProject]s,
/// returning `[]` on malformed JSON, a non-list, or any wrong-typed entry,
/// and skipping roots that are empty, absolute, or contain a `..` segment.
List<TypstProject> parseTypstProjects(String json) {
  late final dynamic decoded;
  try {
    decoded = jsonDecode(json);
  } on FormatException {
    return const [];
  }
  if (decoded is! List) return const [];
  final result = <TypstProject>[];
  for (final entry in decoded) {
    if (entry is! Map || entry['root'] is! String || entry['main'] is! String) {
      return const [];
    }
    var root = entry['root'] as String;
    if (root.isEmpty ||
        root.startsWith('/') ||
        root.split('/').contains('..')) {
      continue;
    }
    root = root.replaceAll(RegExp(r'/+$'), '');
    String? text(String key) {
      final value = entry[key];
      return value is String && value.trim().isNotEmpty ? value.trim() : null;
    }

    result.add(
      TypstProject(
        root: root,
        main: entry['main'] as String,
        name: text('name'),
        style: text('style'),
        bibliography: text('bibliography'),
        template: text('template'),
        deadline: text('deadline'),
      ),
    );
  }
  return result;
}

/// Returns the first project whose root is a path-segment prefix of [path].
TypstProject? typstProjectFor(String path, List<TypstProject> projects) {
  for (final project in projects) {
    if (path.startsWith('${project.root}/')) return project;
  }
  return null;
}

/// Detects a tylog note show-setter in [source].
bool hasAnthorumHeader(String source) =>
    RegExp(r'#show:\s*(?:tylog|anthorum)\.note\.with\(').hasMatch(source);

/// Classifies a file as `'chapter'` if it lives under a `chapters` segment,
/// otherwise `'typst-file'`.
String projectFileKind(String path, TypstProject project) {
  final rest = path.substring(project.root.length + 1);
  final segments = rest.split('/');
  return segments.contains('chapters') ? 'chapter' : 'typst-file';
}

/// Where the arguments of a call end whose `(` stands just before [start]:
/// the offset of its `)`, or [start] when the call is not closed. A bracket in
/// a string, a comment or `[content]` closes nothing.
int callArgumentsEnd(String source, int start) {
  final open = ['('];
  for (var i = start; i < source.length; i++) {
    final c = source[i];
    if (c == r'\') {
      i++;
    } else if (c == '[') {
      open.add(c);
    } else if (open.last == '[') {
      if (c == ']') open.removeLast();
    } else if (c == '"') {
      i++;
      while (i < source.length && source[i] != '"') {
        i += source[i] == r'\' ? 2 : 1;
      }
    } else if (source.startsWith('//', i)) {
      final newline = source.indexOf('\n', i);
      if (newline < 0) return start;
      i = newline;
    } else if (source.startsWith('/*', i)) {
      final close = source.indexOf('*/', i + 2);
      if (close < 0) return start;
      i = close + 1;
    } else if (c == '(') {
      open.add(c);
    } else if (c == ')') {
      open.removeLast();
      if (open.isEmpty) return i;
    }
  }
  return start;
}

/// Returns the first level-1 heading in [source] with any trailing `<label>`
/// removed, falling back to [stem] when there is none or it is empty.
String projectFileTitle(String source, String stem) {
  String? stringValue(RegExp pattern) {
    final value = pattern.firstMatch(source)?.group(1);
    return value == null ? null : unescapeTypstString(value);
  }

  final documentTitle = stringValue(
    RegExp(
      r'#set\s+document\s*\([^)]*?title\s*:\s*"((?:\\.|[^"\\])*)"',
      dotAll: true,
    ),
  );
  if (documentTitle != null && documentTitle.trim().isNotEmpty) {
    return documentTitle.trim();
  }
  final showCall = RegExp(r'#show\s*:\s*[\w.-]+\.with\s*\(').firstMatch(source);
  if (showCall != null) {
    // Only this call's arguments: a later `#outline(title: …)` is not the title.
    final args = source.substring(
      showCall.end,
      callArgumentsEnd(source, showCall.end),
    );
    final match = RegExp(r'\btitle\s*:\s*"((?:\\.|[^"\\])*)"').firstMatch(args);
    final title = match == null ? null : unescapeTypstString(match.group(1)!);
    if (title != null && title.trim().isNotEmpty) return title.trim();
  }
  final match = RegExp(r'^=\s+(.+)$', multiLine: true).firstMatch(source);
  if (match == null) return stem;
  var title = match.group(1)!;
  title = title.replaceAll(RegExp(r'\s*<[^<>]*>\s*$'), '').trim();
  final call = RegExp(r'^#\w+\(([^()]*)\)$').firstMatch(title);
  final content =
      call?.group(1) ??
      RegExp(r'^#\w+\[([^\]]*)\]$').firstMatch(title)?.group(1);
  if (content != null) {
    title = unescapeTypstString(content);
    if (title.startsWith('"') && title.endsWith('"')) {
      title = title.substring(1, title.length - 1);
    }
  }
  title = title.replaceAll('*', '').replaceAll('_', '');
  return title.isEmpty ? stem : title;
}

/// The manifest text for [projects], one entry per Document.
String encodeTypstProjects(List<TypstProject> projects) =>
    '${const JsonEncoder.withIndent('  ').convert([for (final p in projects) p.toJson()])}\n';
