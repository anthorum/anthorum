// Gold Dart declarations and imports via the analyzer's parser.
import 'dart:convert';
import 'dart:io';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';

void main(List<String> args) {
  final root = Directory(args[0]);
  final out = <String, Object>{};
  for (final f in root.listSync(recursive: true).whereType<File>()) {
    final rel = f.path.substring(root.path.length + 1);
    if (!rel.endsWith('.dart') || rel.split('/').any((p) => {'.dart_tool','build','.git'}.contains(p))) continue;
    if (rel.endsWith('.g.dart') || rel.endsWith('.freezed.dart') || rel.endsWith('.pb.dart')) continue;
    final res = parseString(content: f.readAsStringSync(), throwIfDiagnostics: false);
    final defs = <String>[];
    for (final d in res.unit.declarations) {
      if (d is ClassDeclaration) defs.add(d.namePart.typeName.lexeme);
      else if (d is MixinDeclaration) defs.add(d.name.lexeme);
      else if (d is EnumDeclaration) defs.add(d.namePart.typeName.lexeme);
      else if (d is ExtensionDeclaration) { if (d.name != null) defs.add(d.name!.lexeme); }
      else if (d is ExtensionTypeDeclaration) defs.add(d.primaryConstructor.typeName.lexeme);
      else if (d is FunctionDeclaration) defs.add(d.name.lexeme);
      else if (d is TypeAlias) defs.add(d.name.lexeme);
      else if (d is TopLevelVariableDeclaration) { for (final v in d.variables.variables) defs.add('var:${v.name.lexeme}'); }
    }
    final uris = <String>[
      for (final dir in res.unit.directives)
        if (dir is UriBasedDirective && dir.uri.stringValue != null) dir.uri.stringValue!,
    ];
    out[rel] = {'defs': defs, 'uris': uris};
  }
  stdout.write(jsonEncode(out));
}
