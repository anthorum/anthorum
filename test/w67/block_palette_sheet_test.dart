import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/rich_editor/block_palette.dart';
import 'package:anthorum/widgets/ds/ds.dart';

const _approved = [
  ('divider', BlockSection.structure, 'Divider', 'a thin rule'),
  ('page-break', BlockSection.structure, 'Page break', 'new page'),
  ('columns', BlockSection.structure, 'Columns', 'side by side'),
  ('outline', BlockSection.structure, 'Outline', 'heading list'),
  ('note', BlockSection.callouts, 'Note', 'neutral aside'),
  ('tip', BlockSection.callouts, 'Tip', 'helpful hint'),
  ('warning', BlockSection.callouts, 'Warning', 'something to avoid'),
  ('quote', BlockSection.callouts, 'Quote', 'quoted words'),
  ('footnote', BlockSection.references, 'Footnote', 'page-foot note'),
  ('citation', BlockSection.references, 'Citation', 'cited source'),
  ('figure', BlockSection.references, 'Figure', 'picture, caption'),
  ('math', BlockSection.references, 'Math', 'an equation'),
];

Future<void> _open(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: anthorumTheme(Brightness.light),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              await showAppSheet<String>(
                context,
                isScrollControlled: true,
                builder: (_) => const BlockPaletteSheet(ready: {'divider'}),
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  group('w67_block_palette tiles', () {
    test('12 approved tiles in order', () {
      expect(kBlockTiles.length, 12);
      for (var i = 0; i < 12; i++) {
        final t = kBlockTiles[i];
        final a = _approved[i];
        expect((t.id, t.section, t.label, t.preview), a);
      }
      expect(kBlockTiles.where((t) => t.inline).map((t) => t.id), ['footnote']);
      for (final s in BlockSection.values) {
        expect(kBlockTiles.where((t) => t.section == s).length, 4);
      }
    });
  });

  group('w67_block_palette sheet', () {
    testWidgets('lists sections, labels and previews', (tester) async {
      await _open(tester);
      expect(find.text('Blocks'), findsOneWidget);
      for (final h in ['Structure', 'Callouts', 'References']) {
        expect(find.text(h), findsOneWidget);
      }
      for (final a in _approved) {
        expect(find.text(a.$3), findsOneWidget);
        expect(find.text(a.$4), findsOneWidget);
      }
      for (final a in _approved) {
        final size = tester.getSize(find.byKey(Key('block-tile-${a.$1}')));
        expect(size.height, greaterThanOrEqualTo(48));
      }
    });

    testWidgets('only one scrollable', (tester) async {
      await _open(tester);
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(Scrollable),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a ready tile returns its id', (tester) async {
      String? result;
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(Brightness.light),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async => result = await showAppSheet<String>(
                  context,
                  isScrollControlled: true,
                  builder: (_) => const BlockPaletteSheet(ready: {'divider'}),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('block-tile-note')));
      await tester.pumpAndSettle();
      expect(find.text('Blocks'), findsOneWidget);
      expect(result, isNull);
      await tester.tap(find.byKey(const Key('block-tile-divider')));
      await tester.pumpAndSettle();
      expect(find.text('Blocks'), findsNothing);
      expect(result, 'divider');
    });
  });
}
