import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

/// What a screen reader can press or type into on this screen and has no name
/// for: one line each. Needs `tester.ensureSemantics()`.
List<String> unnamed(WidgetTester tester) {
  final found = <String>[];
  void visit(SemanticsNode node) {
    if (node.isMergedIntoParent) return;
    final data = node.getSemanticsData();
    final flags = data.flagsCollection;
    if (flags.isHidden) return;
    final typing = flags.isTextField && !flags.isReadOnly;
    final can =
        typing ||
        flags.isButton ||
        data.hasAction(SemanticsAction.tap) ||
        data.hasAction(SemanticsAction.longPress);
    final name = [data.label, data.tooltip, data.hint, if (!typing) data.value];
    if (can && name.every((text) => text.trim().isEmpty)) {
      found.add(
        '${typing ? 'field' : 'button'} "${data.value}" at ${node.rect}',
      );
    }
    if (node.mergeAllDescendantsIntoThisNode) return;
    node.visitChildren((child) {
      visit(child);
      return true;
    });
  }

  visit(
    tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!,
  );
  return found;
}
