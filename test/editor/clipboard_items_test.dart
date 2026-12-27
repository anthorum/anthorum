import 'package:anthorum/rich_editor/clipboard_items.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('a page that is only read offers Copy, and a refusal is told', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (inside) {
              context = inside;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    var hidden = 0;
    List<ContextMenuButtonItem> items({required bool readOnly}) =>
        clipboardItems(
          context,
          selected: true,
          readOnly: readOnly,
          hideMenu: () => hidden++,
          copy: () async => throw StateError('refused'),
          cut: () async {},
          paste: () async {},
        );
    expect(
      [for (final item in items(readOnly: false)) item.type],
      [
        ContextMenuButtonType.copy,
        ContextMenuButtonType.cut,
        ContextMenuButtonType.paste,
      ],
    );
    final only = items(readOnly: true).single;
    expect(only.type, ContextMenuButtonType.copy);
    only.onPressed!();
    await tester.pump();
    expect(hidden, 1);
    expect(find.textContaining('copy the text'), findsOneWidget);
  });
}
