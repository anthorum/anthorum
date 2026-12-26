/// Reads the app's sources as code (not as text) for the two lists that must know what a
/// person can meet in the app: `test/app_shell/surfaces_test.dart` (menu entries and
/// pages, FAST.45) and `test/design/screen_inventory_test.dart` (dialogs and
/// sheets built in a function, FAST.46).
library;

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/source/line_info.dart';

/// A row, menu item or bottom bar place with a fixed name, or a block of a
/// note that is drawn as a whole.
typedef MenuEntry = ({String file, String label});

/// A page pushed on a route, named after its widget class.
typedef PageEntry = ({String file, String name});

/// A call that puts up a dialog, sheet or menu, with what its builder makes.
typedef DialogCall = ({
  String file,
  int line,
  String function,
  String? title,
  Set<String> classes,
});

/// Classes that only frame what a function puts in them.
const _shells = {
  'AlertDialog',
  'AppSheet',
  'AppSheet.body',
  'Dialog',
  'Dialog.fullscreen',
  'DraggableScrollableSheet',
  'LoadingIndicator',
  'SimpleDialog',
};

class AppCode {
  AppCode(this.entries, this.pages, this.dialogs);

  factory AppCode.read(Iterable<File> sources) {
    final code = AppCode([], [], []);
    final files = sources.where((f) => !f.path.endsWith('.g.dart')).toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final file in files) {
      code.add(file.path.replaceAll(r'\', '/'), file.readAsStringSync());
    }
    return code;
  }

  final List<MenuEntry> entries;
  final List<PageEntry> pages;
  final List<DialogCall> dialogs;

  /// The dialogs and sheets that no class of [listed] stands for, with their
  /// file and line. The key is the widget class that is shown, or the function
  /// that builds it with the title: `_askTableSize: Table size`. A key does not
  /// name the file, so moving a function to another file changes nothing.
  Map<String, String> functionDialogs(Set<String> listed) {
    final found = <String, String>{};
    for (final d in dialogs) {
      if (d.classes.any(listed.contains)) continue;
      final where = '${d.file}:${d.line}';
      final own = d.classes.difference(_shells).firstOrNull;
      if (own != null && !own.endsWith('()')) {
        found.putIfAbsent(own, () => where);
        continue;
      }
      final title = own ?? d.title;
      final name = title == null ? d.function : '${d.function}: $title';
      var key = name;
      for (var n = 2; found.containsKey(key); n++) {
        key = '$name ($n)';
      }
      found[key] = where;
    }
    return found;
  }

  /// The fixed names in each file, for the files that have any.
  Map<String, Set<String>> get labelsByFile {
    final found = <String, Set<String>>{};
    for (final entry in entries) {
      (found[entry.file] ??= {}).add(entry.label);
    }
    return found;
  }

  void add(String file, String source) {
    final parsed = parseString(content: source, throwIfDiagnostics: false);
    parsed.unit.accept(_Reader(this, file, parsed.lineInfo));
  }
}

/// Widgets and data classes that are one entry with a name.
const _entryCalls = {
  'AppTile',
  'BlockTile',
  'CheckedPopupMenuItem',
  'ContextMenuButtonItem',
  'ListAction',
  'ListTile',
  'MenuItemButton',
  'NavigationDestination',
  'NavigationRailDestination',
  'PopupMenuItem',
  'SettingsSearchEntry',
  'SwitchListTile',
};

/// Of those, the ones that are plain text unless something happens on a tap.
const _tapOnly = {'AppTile', 'ListTile'};

const _labelArguments = {'title', 'label', 'child', 'name', 'protectedLabel'};

final _icon = RegExp(r'^(?:const )?(?:Icon\()?(?:Icons|AppIcons)\.\w+');
final _route = RegExp(r'PageRoute(?:Builder)?(?:<.*>)?$');
final _dialogCall = RegExp(
  r'^(?:show(?:App|Bottom|ModalBottom|Cupertino\w*)?(?:Sheet|Dialog)|show(?:General|Adaptive)Dialog|showCupertino\w+|(?:Raw)?DialogRoute|ModalBottomSheetRoute)$',
);

/// Builders and wrappers around the widget that is meant.
const _wrappers = {
  'AnimatedBuilder',
  'Builder',
  'Center',
  'ConstrainedBox',
  'FutureBuilder',
  'ListenableBuilder',
  'Padding',
  'PopScope',
  'SafeArea',
  'SizedBox',
  'StatefulBuilder',
  'StreamBuilder',
  'Theme',
  'ValueListenableBuilder',
};

/// A string as written; what is filled in at run time is `…`.
String? _text(Expression? e) => switch (e) {
  SimpleStringLiteral() => e.value,
  AdjacentStrings() => e.strings.map(_text).join(),
  StringInterpolation() =>
    e.elements.map((p) => p is InterpolationString ? p.value : '…').join(),
  // `Surface.createBook.label`: the list itself gives the name.
  PropertyAccess(
    target: PrefixedIdentifier(
      prefix: SimpleIdentifier(name: 'Surface'),
      :final identifier,
    ),
    propertyName: SimpleIdentifier(name: 'label'),
  ) =>
    'Surface.${identifier.name}',
  ConditionalExpression() => _text(e.thenExpression) ?? _text(e.elseExpression),
  _ => null,
};

/// The text of [e], or of the `Text` that [e] is.
String? _label(Expression? e) {
  final text = _text(e);
  if (text != null) return text;
  final (name, arguments) = _call(e);
  if (name != 'Text' && name != 'AppSheetTitle') return null;
  return _text(
    arguments!.arguments
        .where((a) => a is! NamedArgument)
        .firstOrNull
        ?.argumentExpression,
  );
}

(String?, ArgumentList?) _call(AstNode? e) => switch (e) {
  InstanceCreationExpression() => (
    e.constructorName.toSource().replaceFirst(RegExp('<.*>'), ''),
    e.argumentList,
  ),
  MethodInvocation(target: null) => (e.methodName.name, e.argumentList),
  // Without types `Dialog.fullscreen(...)` reads as a method call.
  MethodInvocation(:final SimpleIdentifier target)
      when RegExp('^_?[A-Z]').hasMatch(target.name) =>
    ('${target.name}.${e.methodName.name}', e.argumentList),
  _ => (null, null),
};

Expression? _named(ArgumentList arguments, String name) => arguments.arguments
    .whereType<NamedArgument>()
    .where((a) => a.name.lexeme == name)
    .firstOrNull
    ?.argumentExpression;

class _Reader extends RecursiveAstVisitor<void> {
  _Reader(this.code, this.file, this.lines);

  final AppCode code;
  final String file;
  final LineInfo lines;

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    _visitCall(node);
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    _visitCall(node);
    super.visitMethodInvocation(node);
  }

  /// `(icon: Icons.gesture, name: 'Whiteboard')` and `(Icons.tag, 'Tag')`: the
  /// lists that menus are drawn from.
  @override
  void visitRecordLiteral(RecordLiteral node) {
    final values = [for (final field in node.fields) field.fieldExpression];
    if (values.any((v) => _icon.hasMatch(v.toSource()))) {
      final named = node.fields
          .whereType<RecordLiteralNamedField>()
          .where((f) => _labelArguments.contains(f.name.lexeme))
          .firstOrNull;
      // `('read', 'Read', icon)`: the value comes first, the name has a capital.
      final texts = values.map(_text).nonNulls;
      _addEntry(
        _text(named?.fieldExpression) ??
            texts.where((t) => t.startsWith(RegExp('[A-Z]'))).firstOrNull ??
            texts.firstOrNull,
      );
    }
    super.visitRecordLiteral(node);
  }

  void _addEntry(String? label) {
    if (label == null || !label.contains(RegExp('[A-Za-z]'))) return;
    code.entries.add((file: file, label: label));
  }

  void _visitCall(Expression node) {
    final (name, arguments) = _call(node);
    if (name == null) return;
    if (_route.hasMatch(name)) {
      code.pages.add((file: file, name: _pageName(node, arguments!)));
    } else if (_dialogCall.hasMatch(name)) {
      _visitDialog(node, arguments!);
    } else if (name == 'ExtensionEntry' || name == 'ExtensionLine') {
      // Its name is the one of its surface.
      _addEntry(arguments!.arguments.first.argumentExpression.toSource());
    } else if (_entryCalls.contains(name)) {
      if (_tapOnly.contains(name)) {
        final tap = _named(arguments!, 'onTap');
        if (tap == null || tap is NullLiteral) return;
      }
      _addEntry(_entryLabel(arguments!));
    } else if (arguments!.arguments.any(
          (a) => a.argumentExpression.toSource().startsWith('_ShellAction.'),
        ) &&
        name != '_runShellAction') {
      // The More sheet and the page menu draw their rows with a small helper;
      // a row without a fixed name goes by its action.
      final values = arguments.arguments.map((a) => a.argumentExpression);
      _addEntry(
        values.map(_text).nonNulls.firstOrNull ??
            values
                .map((v) => v.toSource())
                .firstWhere((v) => v.startsWith('_ShellAction.')),
      );
    } else {
      final block = _named(arguments, 'protectedLabel');
      if (block is SwitchExpression) {
        for (final c in block.cases) {
          _addEntry(_text(c.expression));
        }
      } else {
        _addEntry(_text(block));
      }
    }
  }

  String? _entryLabel(ArgumentList arguments) {
    for (final a in arguments.arguments) {
      if (a is NamedArgument && !_labelArguments.contains(a.name.lexeme)) {
        continue;
      }
      final label = _label(a.argumentExpression);
      if (label != null) return label;
    }
    // A menu item around a row: its first text.
    final text = _FirstText();
    _named(arguments, 'child')?.accept(text);
    return text.found;
  }

  String _pageName(AstNode node, ArgumentList arguments) {
    final builder =
        _named(arguments, 'builder') ?? _named(arguments, 'pageBuilder');
    final built = _built(builder);
    final own = built.where(
      (n) => !const {'Scaffold', 'SettingsPage'}.contains(n),
    );
    return own.firstOrNull ?? '${_functionOf(node, owner: true)}()';
  }

  void _visitDialog(Expression node, ArgumentList arguments) {
    final builder =
        _named(arguments, 'builder') ??
        _named(arguments, 'pageBuilder') ??
        arguments.arguments
            .map((a) => a.argumentExpression)
            .whereType<FunctionExpression>()
            .firstOrNull;
    var classes = _built(builder);
    AstNode? titleFrom = builder;
    if (classes.isEmpty) {
      // `builder: (_) => dialog`: made a few lines up in the same function.
      titleFrom = node.thisOrAncestorOfType<FunctionBody>();
      final names = _Classes();
      titleFrom?.accept(names);
      classes = names.found.where(_isShell).toSet();
    }
    final title = _Title();
    titleFrom?.accept(title);
    code.dialogs.add((
      file: file,
      line: lines.getLocation(node.offset).lineNumber,
      function: _functionOf(node),
      title: title.found,
      classes: classes,
    ));
  }

  static bool _isShell(String name) => RegExp(r'Dialog|Sheet').hasMatch(name);

  /// The widget classes [builder] returns, through [_wrappers].
  Set<String> _built(Expression? builder) {
    if (builder is! FunctionExpression) return {};
    final returned = <Expression>[];
    final body = builder.body;
    if (body is ExpressionFunctionBody) {
      returned.add(body.expression);
    } else {
      final returns = _Returns();
      body.accept(returns);
      returned.addAll(returns.found);
    }
    return {for (final e in returned) ..._widgets(e)};
  }

  Set<String> _widgets(Expression e) {
    if (e is ConditionalExpression) {
      return {..._widgets(e.thenExpression), ..._widgets(e.elseExpression)};
    }
    if (e is ParenthesizedExpression) return _widgets(e.expression);
    if (e is SwitchExpression) {
      return {for (final c in e.cases) ..._widgets(c.expression)};
    }
    final (name, arguments) = _call(e);
    if (name == null) return {};
    // `builder: (_) => namespaceImportDialog(plan)`: a function of its own.
    if (!RegExp('^_?[A-Z]').hasMatch(name)) return {'$name()'};
    if (!_wrappers.contains(name)) return {name};
    final builder = _named(arguments!, 'builder');
    if (builder != null) return _built(builder);
    final child = _named(arguments, 'child');
    return child == null ? {name} : _widgets(child);
  }

  /// The named function or method around [node]. `build` says its class too,
  /// and with [owner] every method does.
  String _functionOf(AstNode node, {bool owner = false}) {
    final function = node.thisOrAncestorMatching(
      (n) =>
          n is MethodDeclaration ||
          n is FunctionDeclaration && n.parent is CompilationUnit,
    );
    if (function is FunctionDeclaration) return function.name.lexeme;
    if (function is! MethodDeclaration) return 'top level';
    final name = function.name.lexeme;
    if (!owner && name != 'build') return name;
    final type = function.thisOrAncestorMatching(
      (n) => n.parent is CompilationUnit,
    );
    final of = RegExp(
      r'(?:class|mixin|extension) (\w+)',
    ).firstMatch(type!.toSource())?.group(1);
    return '$of.$name';
  }
}

/// The returns of one function, not of the functions inside it.
class _Returns extends RecursiveAstVisitor<void> {
  final found = <Expression>[];

  @override
  void visitReturnStatement(ReturnStatement node) {
    if (node.expression case final e?) found.add(e);
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {}
}

class _Classes extends RecursiveAstVisitor<void> {
  final found = <String>{};

  void _add(AstNode node) {
    final (name, _) = _call(node);
    if (name != null && RegExp('^_?[A-Z]').hasMatch(name)) found.add(name);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    _add(node);
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    _add(node);
    super.visitMethodInvocation(node);
  }
}

class _FirstText extends RecursiveAstVisitor<void> {
  String? found;

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    found ??= _label(node);
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    found ??= _label(node);
    super.visitMethodInvocation(node);
  }
}

/// The first `title:` with words in it.
class _Title extends RecursiveAstVisitor<void> {
  String? found;

  @override
  void visitNamedArgument(NamedArgument node) {
    if (node.name.lexeme == 'title') {
      found ??= _label(node.argumentExpression);
    }
    super.visitNamedArgument(node);
  }
}
