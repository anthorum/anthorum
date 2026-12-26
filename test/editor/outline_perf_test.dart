import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/widgets/fold_store.dart';
import '../../packages/anthorum_core/test/support/timing.dart';
import '../support/temp_dir.dart';

/// Typing rebuilds the editor's span on every keystroke, so outline work for
/// folding must stay cheap on long imported pages.
void main() {
  tearDown(() => FoldStore.instance = null);

  testWidgets('span build on a 2,000-block page with 500 folds stays fast', (
    tester,
  ) async {
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('outline-perf-'),
    ))!;
    addTearDown(() => deleteTempDir(dir));
    FoldStore.instance = (await tester.runAsync(
      () => FoldStore.open(File('${dir.path}/fold_state.json')),
    ))!;
    final source = [
      for (var i = 0; i < 1000; i++) ...[
        '- item $i',
        '  - #tylog.task(id: "t$i", text: "task $i", status: "todo", priority: "normal")',
      ],
    ].join('\n');
    final controller = AnthorumEditingController(
      source: source,
      onSourceChanged: (_) {},
      onError: (_) {},
      onProtectedTap: (_) {},
      foldScope: 'notes/long.typ',
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumRichEditor(controller: controller, onInsert: () async {}),
        ),
      ),
    );
    final lines = outlineOf(controller.document);
    final keys = foldKeysOf('notes/long.typ', lines);
    for (final key in keys.values.take(500)) {
      await tester.runAsync(() => FoldStore.instance!.toggle(key));
    }
    expect(controller.foldedParentLineStarts, hasLength(500));
    final context = tester.element(find.byType(EditableText));
    // ~one keystroke each. The fastest one counts: a busy machine slows some
    // of them, slow code slows them all.
    var fastest = const Duration(days: 1);
    for (var i = 0; i < 20; i++) {
      final watch = Stopwatch()..start();
      controller.buildTextSpan(context: context, withComposing: false);
      if (watch.elapsed < fastest) fastest = watch.elapsed;
    }
    expect(fastest, lessThan(timeLimit(const Duration(milliseconds: 40))));
  });
}
