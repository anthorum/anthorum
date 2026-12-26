/// What [findDeadCode] found, as the repo map saves it.
library;

/// A declaration that is `unused` or `testOnly`.
class DeadDecl {
  const DeadDecl(
    this.status,
    this.path,
    this.line,
    this.kind,
    this.name,
    this.lines,
    this.why, {
    this.group = 'code',
  });
  final String status, path, kind, name;
  final int line, lines;

  /// `code`, `data` (a table: values, no logic) or `fixture` (made for tests).
  final String group;

  /// Reasons it may still be needed.
  final List<String> why;
  bool get sure => why.isEmpty;

  Map<String, Object> toJson() => {
    'status': status,
    'path': path,
    'line': line,
    'kind': kind,
    'name': name,
    'lines': lines,
    if (group != 'code') 'group': group,
    'sure': sure,
    'why': why,
  };

  factory DeadDecl.fromJson(Map<String, dynamic> json) => DeadDecl(
    json['status'] as String,
    json['path'] as String,
    json['line'] as int,
    json['kind'] as String,
    json['name'] as String,
    json['lines'] as int,
    (json['why'] as List? ?? const []).cast<String>(),
    group: json['group'] as String? ?? 'code',
  );
}

/// A code file that nothing imports (`unused`) or only tests do (`testOnly`).
class DeadFile {
  const DeadFile(
    this.status,
    this.path,
    this.lines,
    this.why, {
    this.group = 'code',
  });
  final String status, path;

  /// As [DeadDecl.group], or `script`: a file run by itself that nothing calls.
  final String group;
  final int lines;
  final List<String> why;
  bool get sure => why.isEmpty;

  Map<String, Object> toJson() => {
    'status': status,
    'path': path,
    'lines': lines,
    if (group != 'code') 'group': group,
    'sure': sure,
    'why': why,
  };

  factory DeadFile.fromJson(Map<String, dynamic> json) => DeadFile(
    json['status'] as String,
    json['path'] as String,
    json['lines'] as int,
    (json['why'] as List? ?? const []).cast<String>(),
    group: json['group'] as String? ?? 'code',
  );
}

/// Each list is sure ones first, then largest first.
class DeadCodeReport {
  const DeadCodeReport(
    this.declarations,
    this.files, {
    this.dataDeclarations = const [],
    this.dataFiles = const [],
    this.members = const [],
  });
  final List<DeadDecl> declarations;
  final List<DeadFile> files;

  /// Data tables and test fixtures: unused or used only by tests too, but not
  /// code to remove without a look, so they are not counted as dead code.
  final List<DeadDecl> dataDeclarations;
  final List<DeadFile> dataFiles;

  /// Members of Dart types, by the words alone: not part of [certain].
  final List<DeadDecl> members;

  /// Only what is at or below one of [paths].
  DeadCodeReport under(Iterable<String> paths) {
    final clean = {for (final p in paths) cleanRepoPath(p)};
    bool inside(String p) =>
        clean.any((c) => c.isEmpty || p == c || p.startsWith('$c/'));
    return DeadCodeReport(
      [
        for (final d in declarations)
          if (inside(d.path)) d,
      ],
      [
        for (final f in files)
          if (inside(f.path)) f,
      ],
      dataDeclarations: [
        for (final d in dataDeclarations)
          if (inside(d.path)) d,
      ],
      dataFiles: [
        for (final f in dataFiles)
          if (inside(f.path)) f,
      ],
      members: [
        for (final d in members)
          if (inside(d.path)) d,
      ],
    );
  }

  /// Without the ones that may still be needed, and without data tables and
  /// fixtures: what a repo map keeps.
  DeadCodeReport get certain => DeadCodeReport(
    [
      for (final d in declarations)
        if (d.sure) d,
    ],
    [
      for (final f in files)
        if (f.sure) f,
    ],
  );

  factory DeadCodeReport.fromJson(Map<String, dynamic> json) => DeadCodeReport(
    [
      for (final d in json['declarations'] as List? ?? const [])
        DeadDecl.fromJson(d as Map<String, dynamic>),
    ],
    [
      for (final f in json['files'] as List? ?? const [])
        DeadFile.fromJson(f as Map<String, dynamic>),
    ],
    dataDeclarations: [
      for (final d in json['dataDeclarations'] as List? ?? const [])
        DeadDecl.fromJson(d as Map<String, dynamic>),
    ],
    dataFiles: [
      for (final f in json['dataFiles'] as List? ?? const [])
        DeadFile.fromJson(f as Map<String, dynamic>),
    ],
    members: [
      for (final d in json['members'] as List? ?? const [])
        DeadDecl.fromJson(d as Map<String, dynamic>),
    ],
  );

  /// [limit] caps each list; the counts stay exact.
  Map<String, Object> toJson({int? limit}) {
    List<Object> capped(List<Object> all) =>
        all.take(limit ?? all.length).toList();
    return {
      'declarationCount': declarations.length,
      'fileCount': files.length,
      if (dataDeclarations.isNotEmpty || dataFiles.isNotEmpty) ...{
        'dataDeclarationCount': dataDeclarations.length,
        'dataFileCount': dataFiles.length,
      },
      'declarations': capped([for (final d in declarations) d.toJson()]),
      'files': capped([for (final f in files) f.toJson()]),
      if (dataDeclarations.isNotEmpty)
        'dataDeclarations': capped([
          for (final d in dataDeclarations) d.toJson(),
        ]),
      if (dataFiles.isNotEmpty)
        'dataFiles': capped([for (final f in dataFiles) f.toJson()]),
      if (members.isNotEmpty) ...{
        'memberCount': members.length,
        'members': capped([for (final d in members) d.toJson()]),
      },
    };
  }

  /// At most [lines] lines. When not all fit, files, scripts and data get up to
  /// a quarter of them each.
  String toText({int lines = 60}) {
    String tail(List<String> why) =>
        why.isEmpty ? '' : ' (unsure: ${why.join('; ')})';
    String decl(DeadDecl d, [String group = '']) =>
        '$group${d.status} ${d.path}:${d.line} ${d.kind} ${d.name}, '
        '${d.lines} lines${tail(d.why)}';
    String file(DeadFile f, [String group = '']) =>
        '$group${f.status} ${f.group == 'script' ? 'script' : 'file'} '
        '${f.path}, ${f.lines} lines${tail(f.why)}';
    final scripts = files.where((f) => f.group == 'script').length;
    final data = dataDeclarations.length + dataFiles.length;
    // Declarations first: they take what the other sections leave.
    final sections = [
      [for (final d in declarations) decl(d)],
      [
        for (final f in files)
          if (f.group != 'script') file(f),
      ],
      [
        for (final f in files)
          if (f.group == 'script') file(f),
      ],
      [for (final d in members) decl(d)],
      [
        for (final f in dataFiles) file(f, '${f.group}: '),
        for (final d in dataDeclarations) decl(d, '${d.group}: '),
      ],
    ];
    final out = [
      '${declarations.length} declarations, ${files.length - scripts} files: '
          'unused or used only by tests'
          '${scripts == 0 ? '' : '; $scripts scripts that nothing, or only a test, calls'}'
          '${members.isEmpty ? '' : '; ${members.length} members of classes'}'
          '${data == 0 ? '' : '; apart from those, $data data tables and test fixtures'}',
    ];
    final all = sections.fold(0, (sum, s) => sum + s.length);
    final room = lines - 1;
    if (all <= room) {
      out.addAll(sections.expand((s) => s));
    } else if (room > 0) {
      // One line is kept for what was left out.
      final left = room - 1;
      final share = [
        0,
        for (final s in sections.skip(1))
          s.length < left ~/ 4 ? s.length : left ~/ 4,
      ];
      int free = left - share.fold<int>(0, (sum, n) => sum + n);
      for (final (i, s) in sections.indexed) {
        final more = s.length - share[i] < free ? s.length - share[i] : free;
        share[i] += more;
        free -= more;
      }
      for (final (i, s) in sections.indexed) {
        out.addAll(s.take(share[i]));
      }
      out.add('… ${all - left} more');
    }
    return out.join('\n');
  }
}

String cleanRepoPath(String path) {
  var p = path.replaceAll(r'\', '/');
  while (p.startsWith('./')) {
    p = p.substring(2);
  }
  while (p.endsWith('/')) {
    p = p.substring(0, p.length - 1);
  }
  return p == '.' ? '' : p;
}
