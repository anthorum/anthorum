// The formulas drawn by the real engine need its library:
//   ANTHORUM_TYPST_LIB=<libtypst_flutter.so> flutter test test/math
// With MATH_OUT=<dir> the pages are saved as pictures.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/rich_editor/math_view.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
// The app starts the engine by itself; a test has to name its library.
// ignore: implementation_imports
import 'package:typst_flutter/src/rust/frb_generated.dart' show RustLib;

import 'hard_formulas.dart';

class _FakePainter extends MathPainter {
  final asked = <String>[];
  Duration? pause;

  @override
  Future<MathPicture?> compile(
    String source,
    String rules,
    double size,
    Color color,
  ) async {
    asked.add('$rules|$source');
    if (pause case final pause?) await Future<void>.delayed(pause);
    if (source.contains('broken')) throw const FormatException('unknown');
    return (
      svg:
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 80 20">'
          '<rect width="80" height="20"/></svg>',
      width: source.contains('long') ? 2000.0 : 80.0,
      height: 20.0,
      baseline: source.startsWith(r'$ ') ? null : 15.0,
    );
  }
}

Future<List<String>> _show(
  WidgetTester tester,
  String source, {
  Brightness brightness = Brightness.light,
  Key? key,
  VoidCallback? onFrame,
}) async {
  final tapped = <String>[];
  final c = AnthorumEditingController(
    source: source,
    onSourceChanged: (_) {},
    onError: (_) {},
    onProtectedTap: tapped.add,
  );
  addTearDown(c.dispose);
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: anthorumTheme(brightness),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: AnthorumRichEditor(controller: c, onInsert: () async {}),
          ),
        ),
      ),
    ),
  );
  if (onFrame != null) {
    for (var i = 0; i < 200; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      onFrame();
    }
  }
  await tester.pumpAndSettle();
  return tapped;
}

void main() {
  group('in the editor', () {
    late _FakePainter painter;
    setUp(() => MathPainter.instance = painter = _FakePainter());
    tearDown(() => MathPainter.instance = MathPainter());

    testWidgets('a formula is drawn, in a line and on its own', (tester) async {
      final tapped = await _show(tester, 'So \$x_1\$ is.\n\n\$ y_2 \$\n');
      expect(painter.asked, [r'|$x_1$', r'|$ y_2 $']);
      expect(find.text('Equation'), findsNothing);
      expect(find.byType(MathView), findsNWidgets(2));
      await tester.tap(find.byType(MathView).last);
      expect(tapped, hasLength(1));
    });

    testWidgets('many formulas come on screen together', (tester) async {
      painter.pause = const Duration(milliseconds: 30);
      var layouts = 0;
      Object? last;
      final source = [for (var i = 0; i < 40; i++) 'So \$x_$i\$ is.'].join(' ');
      await _show(
        tester,
        source,
        onFrame: () {
          final sizes = tester
              .renderObjectList<RenderBox>(find.byType(MathView))
              .where((box) => box.hasSize)
              .map((box) => box.size.width)
              .join(' ');
          if (last != null && last != sizes) layouts++;
          last = sizes;
        },
      );
      expect(painter.asked, hasLength(40));
      expect(layouts, inInclusiveRange(1, 6));
    });

    testWidgets('a formula with an error shows its source', (tester) async {
      await _show(tester, r'$ broken_1 $');
      expect(find.text(r'$ broken_1 $'), findsOneWidget);
    });

    testWidgets('a wide formula scrolls inside the page', (tester) async {
      tester.view.physicalSize = const Size(360, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _show(tester, r'$ long $');
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(MathView)).width, lessThan(361));
    });

    testWidgets('a formula gets the #let lines it uses', (tester) async {
      await _show(
        tester,
        '#let Tr = math.op("Tr")\n\n#let other = 1\n\n\$ Tr(A) \$',
      );
      expect(painter.asked, ['#let Tr = math.op("Tr")|\$ Tr(A) \$']);
    });
  });

  final library = Platform.environment['ANTHORUM_TYPST_LIB'];
  group('with the real engine', skip: library == null, () {
    setUpAll(() async {
      await RustLib.init(externalLibrary: ExternalLibrary.open(library!));
      for (final family in ['Roboto', 'Inter', '.SF UI Text']) {
        final bytes = File('docs/fonts/InterVariable.ttf').readAsBytesSync();
        await (FontLoader(
          family,
        )..addFont(Future.value(ByteData.view(bytes.buffer)))).load();
      }
    });

    for (final dark in [false, true]) {
      testWidgets('every hard formula is drawn (dark: $dark)', (tester) async {
        final color = dark ? const Color(0xffe0e0e0) : const Color(0xff202020);
        await tester.runAsync(() async {
          for (final MapEntry(:key, :value) in hardFormulas.entries) {
            final picture = await MathPainter.instance.compile(
              value,
              '',
              16,
              color,
            );
            expect(picture!.width, greaterThan(20), reason: key);
            expect(picture.svg, contains('<svg'), reason: key);
          }
        });
      });
    }

    testWidgets('a phone page of them', (tester) async {
      tester.view.physicalSize = const Size(780, 4600);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final inline = [
        for (final MapEntry(:key, :value) in hardFormulas.entries)
          if (key.startsWith('inline')) value,
      ];
      final source = [
        '= Formulas',
        'Euler wrote ${inline[0]}, the estimate is ${inline[1]} and the '
            '${inline[2]} is small. A line with \$x_1\$ stands level.',
        for (final MapEntry(:key, :value) in hardFormulas.entries)
          if (!key.startsWith('inline')) ...['The $key formula:', value],
      ].join('\n\n');
      for (final brightness in Brightness.values) {
        MathPainter.instance = MathPainter();
        final key = GlobalKey();
        await _show(tester, source, brightness: brightness, key: key);
        for (var i = 0; i < 40; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 60)),
          );
          await tester.pump();
        }
        expect(tester.takeException(), isNull);
        expect(find.byType(MathView), findsNWidgets(hardFormulas.length + 1));
        final out = Platform.environment['MATH_OUT'];
        if (out == null) continue;
        await tester.runAsync(() async {
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 1.5);
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          File(
            '$out/math_${brightness.name}.png',
          ).writeAsBytesSync(png!.buffer.asUint8List());
        });
      }
    });
  });
}
