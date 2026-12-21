// Resolved call sites for the repo map parity check.
import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';

bool generated(String p) =>
    p.endsWith('.g.dart') || p.endsWith('.freezed.dart');

String? declarationName(CompilationUnitMember d) => switch (d) {
  ClassDeclaration() => d.namePart.typeName.lexeme,
  MixinDeclaration() => d.name.lexeme,
  EnumDeclaration() => d.namePart.typeName.lexeme,
  ExtensionDeclaration() => d.name?.lexeme,
  // `namePart` exists only in newer analyzers; CI resolves an older one.
  // ignore: deprecated_member_use
  ExtensionTypeDeclaration() => d.primaryConstructor.typeName.lexeme,
  FunctionDeclaration() => d.name.lexeme,
  TypeAlias() => d.name.lexeme,
  _ => null,
};

class Calls extends RecursiveAstVisitor<void> {
  Calls(this.root, this.file, this.unit, this.edges, this.sites, this.types);
  final String root, file;
  final ResolvedUnitResult unit;
  final List<Map<String, Object>> edges;
  final Map<String, String> sites;

  /// Type uses (GF.7b): a named type of the repository written outside a
  /// constructor call, from the top-level declaration that writes it.
  final List<Map<String, Object>> types;

  String kind(Element? e) {
    if (e == null) return 'unresolved';
    if (e is ConstructorElement) return 'constructor';
    if (e is TopLevelFunctionElement) return 'topLevelFunction';
    if (e is LocalFunctionElement) return 'localFunction';
    if (e is LocalVariableElement) return 'localVariable';
    if (e is FormalParameterElement) return 'parameter';
    if (e is MethodElement) {
      if (e.isStatic) return 'staticMethod';
      if (e.enclosingElement is ExtensionElement) return 'extensionMethod';
      return 'instanceMethod';
    }
    return e.kind.toString();
  }

  void record(AstNode node, String name, Element? element, String how) {
    final line = unit.lineInfo.getLocation(node.offset).lineNumber;
    sites['$file:$line:$name'] = kind(element);
    if (node.thisOrAncestorOfType<Annotation>() != null) return;
    Element? target;
    if (element is TopLevelFunctionElement) {
      target = element;
    } else if (element is ConstructorElement ||
        element is MethodElement && element.isStatic) {
      target = element?.enclosingElement;
    }
    if (target == null || target.name == null) return;
    final path = target.firstFragment.libraryFragment?.source.fullName;
    if (path == null || !path.startsWith('$root/') || generated(path)) return;
    // The top-level member: a local function is a CompilationUnitMember too.
    AstNode? top = node;
    while (top != null && top.parent is! CompilationUnit) {
      top = top.parent;
    }
    if (top is! CompilationUnitMember) return;
    final member = top;
    String? from = declarationName(member);
    if (member is TopLevelVariableDeclaration) {
      final variable = node.thisOrAncestorOfType<VariableDeclaration>();
      if (variable != null) from = 'var:${variable.name.lexeme}';
    }
    if (from == null) return;
    edges.add({
      'file': file,
      'from': from,
      'line': line,
      'toFile': path.substring(root.length + 1).replaceAll('\\', '/'),
      'to': target.name!,
      'how': how,
    });
  }

  @override
  void visitNamedType(NamedType node) {
    super.visitNamedType(node);
    final element = node.element;
    if (element is! InterfaceElement && element is! TypeAliasElement) return;
    // `X(...)` / `X.named(...)`: a constructor call, counted as a call.
    if (node.parent is ConstructorName) return;
    if (node.thisOrAncestorOfType<Annotation>() != null) return;
    final path = element!.firstFragment.libraryFragment?.source.fullName;
    if (path == null || !path.startsWith('$root/') || generated(path)) return;
    AstNode? top = node;
    while (top != null && top.parent is! CompilationUnit) {
      top = top.parent;
    }
    if (top is! CompilationUnitMember) return;
    String? from = declarationName(top);
    if (top is TopLevelVariableDeclaration) {
      from = top.variables.variables.first.name.lexeme;
    }
    if (from == null || from == element.name) return;
    types.add({
      'file': file,
      'from': from,
      'line': unit.lineInfo.getLocation(node.offset).lineNumber,
      'toFile': path.substring(root.length + 1).replaceAll('\\', '/'),
      'to': element.name!,
    });
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final element = node.methodName.element;
    final target = node.target;
    final prefix =
        target is SimpleIdentifier && target.element is PrefixElement;
    final how = prefix
        ? 'prefixed'
        : element is MethodElement && element.isStatic
        ? (target == null ? 'unqualifiedStatic' : 'qualified')
        : 'plain';
    record(node, node.methodName.name, element, how);
    super.visitMethodInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final type = node.constructorName.type;
    record(
      node,
      type.name.lexeme,
      node.constructorName.element,
      type.importPrefix == null ? 'plain' : 'prefixed',
    );
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitFunctionExpressionInvocation(FunctionExpressionInvocation node) {
    final function = node.function;
    final name = function is SimpleIdentifier
        ? function.name
        : function.toSource();
    final element = function is SimpleIdentifier
        ? function.element
        : node.element;
    final line = unit.lineInfo.getLocation(node.offset).lineNumber;
    sites['$file:$line:$name'] = kind(element);
    super.visitFunctionExpressionInvocation(node);
  }
}

Future<void> main(List<String> args) async {
  if (args.length < 2) {
    stderr.writeln('Usage: calls.dart <repo> <subdir>...');
    exitCode = 64;
    return;
  }
  final root = Directory(
    args.first,
  ).absolute.path.replaceAll(RegExp(r'/+$'), '');
  final dirs = args
      .skip(1)
      .map((s) => Directory('$root/$s').absolute.path)
      .toList();
  final collection = AnalysisContextCollection(includedPaths: dirs);
  final paths = <String>{};
  for (final dir in dirs) {
    for (final f in Directory(
      dir,
    ).listSync(recursive: true, followLinks: false).whereType<File>()) {
      if (f.path.endsWith('.dart') &&
          !generated(f.path) &&
          !f.path.split('/').any({'.dart_tool', 'build', '.git'}.contains)) {
        paths.add(f.absolute.path);
      }
    }
  }
  final edges = <Map<String, Object>>[];
  final types = <Map<String, Object>>[];
  final sites = <String, String>{};
  final sorted = paths.toList()..sort();
  for (final path in sorted) {
    final result = await collection
        .contextFor(path)
        .currentSession
        .getResolvedUnit(path);
    if (result is! ResolvedUnitResult) continue;
    result.unit.accept(
      Calls(
        root,
        path.substring(root.length + 1).replaceAll('\\', '/'),
        result,
        edges,
        sites,
        types,
      ),
    );
  }
  stdout.write(jsonEncode({'edges': edges, 'sites': sites, 'types': types}));
}
