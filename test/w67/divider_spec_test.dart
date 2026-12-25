import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/rich_editor/divider_spec.dart';

import '../w48/typst_compile.dart';

void main() {
  test('plain, stroke and dashed forms parse (W67.C-3)', () {
    expect(dividerSpec('#line(length: 100%)'), (thickness: 1.0, dash: 'solid'));
    expect(dividerSpec('#line(length: 100%, stroke: 2pt)'), (
      thickness: 2.0,
      dash: 'solid',
    ));
    expect(
      dividerSpec(
        '#line(length: 100%, stroke: (thickness: 4pt, dash: "dotted"))',
      ),
      (thickness: 4.0, dash: 'dotted'),
    );
  });

  test('anything else is not a divider', () {
    expect(dividerSpec('#line(start: (0pt, 0pt), end: (1cm, 1cm))'), isNull);
    expect(dividerSpec('#pagebreak()'), isNull);
    expect(dividerSpec('x #line(length: 100%)'), isNull);
    expect(
      dividerSpec('#line(length: 100%, stroke: (dash: "dash-dotted"))'),
      isNull,
    );
  });

  test('writer output is canonical and round-trips through the parser', () {
    expect(
      dividerSource((thickness: 1.0, dash: 'solid')),
      '#line(length: 100%)',
    );
    expect(
      dividerSource((thickness: 2.0, dash: 'solid')),
      '#line(length: 100%, stroke: 2pt)',
    );
    expect(
      dividerSource((thickness: 4.0, dash: 'dashed')),
      '#line(length: 100%, stroke: (thickness: 4pt, dash: "dashed"))',
    );
    for (final dash in ['solid', 'dashed', 'dotted']) {
      for (final t in [1.0, 2.0, 4.0]) {
        final spec = (thickness: t, dash: dash);
        expect(dividerSpec(dividerSource(spec)), spec);
      }
    }
  });

  test('every generated divider survives the editor round trip', () {
    for (final dash in ['solid', 'dashed', 'dotted']) {
      for (final t in [1.0, 2.0, 4.0]) {
        final line = dividerSource((thickness: t, dash: dash));
        final source = 'Above\n\n$line\n\nBelow\n';
        expect(AnthorumDocument.parse(source).toSource(), source);
      }
    }
  });

  testWidgets('every generated divider compiles with Typst', (tester) async {
    for (final dash in ['solid', 'dashed', 'dotted']) {
      for (final t in [1.0, 2.0, 4.0]) {
        await expectTypstCompiles(
          tester,
          'Above\n\n${dividerSource((thickness: t, dash: dash))}\n\nBelow\n',
        );
      }
    }
  });
}
