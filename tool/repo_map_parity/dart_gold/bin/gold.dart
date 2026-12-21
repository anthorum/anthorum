// Gold Dart declarations and imports for the Repo map accuracy check, read
// with the analyzer's parser. Usage: dart run bin/gold.dart <repo dir>
import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';

const _skipDirs = {'.dart_tool', 'build', '.git'};

List<String> _names(CompilationUnitMember d) => switch (d) {
  ClassDeclaration() => [d.namePart.typeName.lexeme],
  MixinDeclaration() => [d.name.lexeme],
  EnumDeclaration() => [d.namePart.typeName.lexeme],
  ExtensionDeclaration() => [?d.name?.lexeme],
  // `namePart` exists only in newer analyzers; CI resolves an older one.
  // ignore: deprecated_member_use
  ExtensionTypeDeclaration() => [d.primaryConstructor.typeName.lexeme],
  FunctionDeclaration() => [d.name.lexeme],
  TypeAlias() => [d.name.lexeme],
  TopLevelVariableDeclaration() => [
    for (final v in d.variables.variables) 'var:${v.name.lexeme}',
  ],
  _ => const [],
};

void main(List<String> args) {
  final root = Directory(args[0]);
  final out = <String, Object>{};
  for (final f in root.listSync(recursive: true).whereType<File>()) {
    final rel = f.path.substring(root.path.length + 1);
    if (!rel.endsWith('.dart') ||
        rel.split('/').any(_skipDirs.contains) ||
        rel.endsWith('.g.dart') ||
        rel.endsWith('.freezed.dart') ||
        rel.endsWith('.pb.dart')) {
      continue;
    }
    final res = parseString(
      content: f.readAsStringSync(),
      throwIfDiagnostics: false,
    );
    out[rel] = {
      'defs': [for (final d in res.unit.declarations) ..._names(d)],
      'uris': [
        for (final dir in res.unit.directives)
          if (dir is UriBasedDirective && dir.uri.stringValue != null)
            dir.uri.stringValue!,
      ],
    };
  }
  stdout.write(jsonEncode(out));
}
