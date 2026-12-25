import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/rich_editor.dart';

void main() {
  testWidgets(
    'inline code and fences use a monospace fallback list (W67.C-11)',
    (tester) async {
      final c = AnthorumEditingController(
        source: 'Use `mono` here\n\n```\nfence line\n```\n',
        onSourceChanged: (_) {},
        onError: (e) => fail('$e'),
        onProtectedTap: (_) {},
        nextTaskId: (_) async => 'x',
      );
      addTearDown(c.dispose);
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) {
              context = ctx;
              return const SizedBox();
            },
          ),
        ),
      );
      final base = Theme.of(context).textTheme.bodyLarge!;
      final spans = <TextSpan>[];
      c
          .buildTextSpan(context: context, style: base, withComposing: false)
          .visitChildren((span) {
            if (span is TextSpan && (span.text ?? '').isNotEmpty)
              spans.add(span);
            return true;
          });
      for (final text in ['mono', 'fence line']) {
        final span = spans.firstWhere((s) => s.text!.contains(text));
        expect(span.style!.fontFamily, 'monospace');
        expect(span.style!.fontFamilyFallback, contains('Menlo'));
        expect(span.style!.fontFamilyFallback, contains('Consolas'));
      }
      final prose = spans.firstWhere((s) => s.text!.contains('Use'));
      expect(prose.style!.fontFamilyFallback, isNot(contains('Menlo')));
    },
  );
}
