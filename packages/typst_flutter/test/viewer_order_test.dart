import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:typst_flutter/src/rust/api/typst.dart' as api;
import 'package:typst_flutter/src/rust/frb_generated.dart';
import 'package:typst_flutter/typst_flutter.dart';

class _Handle implements api.CompiledDocument, api.TypstEngine {
  _Handle(this.name);
  final String name;
  bool _gone = false;
  @override
  void dispose() => _gone = true;
  @override
  bool get isDisposed => _gone;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// An engine whose answers the test gives, in any order.
class _Engine extends _Handle {
  _Engine() : super('engine');
  final compiles = <String, Completer<api.CompiledDocument>>{};
  @override
  Future<api.CompiledDocument> compile({
    required String markup,
    required List<api.VirtualFile> files,
    PlatformInt64? sysTime,
    Map<String, String>? inputs,
    int? number,
  }) {
    numbers[markup] = number!;
    return (compiles[markup] = Completer()).future;
  }

  final numbers = <String, int>{};
}

class _Library implements RustLibApi {
  final engine = _Engine();
  @override
  api.TypstEngine crateApiTypstTypstEngineNew() => engine;
  final stopped = <int>[];
  int _last = 0;
  @override
  int crateApiTypstNewDrawing() => ++_last;
  @override
  void crateApiTypstStopDrawing({required int number}) => stopped.add(number);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A compiled page that renders when the test says so.
class _Page extends _Handle {
  _Page(super.name);
  final svg = Completer<String>();
  @override
  BigInt pageCount() => BigInt.one;
  @override
  api.PageInfo pageInfo({required BigInt index}) =>
      const api.PageInfo(widthPt: 100, heightPt: 100);
  @override
  Future<String> exportSvg({required BigInt index}) => svg.future;
}

String _svg(String name) =>
    '<svg viewBox="0 0 10 10" width="10" height="10" '
    'xmlns="http://www.w3.org/2000/svg"><!--$name-->'
    '<path d="M 0 0h 9v 9h -9Z" fill="#000000"/></svg>';

void main() {
  final library = _Library();
  setUpAll(() => RustLib.initMock(api: library));

  Widget viewer(String source) => MaterialApp(
    home: TypstDocumentViewer(
      source: source,
      errorBuilder: (_, error) => Text('error $error'),
    ),
  );

  testWidgets('a slow older compile does not replace the newer one', (
    tester,
  ) async {
    await tester.pumpWidget(viewer('old'));
    await tester.pump();
    await tester.pumpWidget(viewer('new'));
    await tester.pump();
    final (old, fresh) = (_Page('old'), _Page('new'));
    library.engine.compiles['new']!.complete(fresh);
    await tester.pump();
    library.engine.compiles['old']!.complete(old);
    await tester.pump();

    final shown = tester.widget<TypstView>(find.byType(TypstView)).document;
    expect((shown.inner as _Page).name, 'new');
    expect(fresh.isDisposed, isFalse);
    expect(old.isDisposed, isTrue, reason: 'nobody shows it');
  });

  testWidgets('newer text and leaving the page stop the drawing', (
    tester,
  ) async {
    await tester.pumpWidget(viewer('slow'));
    await tester.pump();
    final slow = library.engine.numbers['slow']!;
    expect(library.stopped, isNot(contains(slow)));
    await tester.pumpWidget(viewer('newer'));
    await tester.pump();
    expect(library.stopped, contains(slow));
    final newer = library.engine.numbers['newer']!;
    expect(library.stopped, isNot(contains(newer)));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(library.stopped, contains(newer));
    for (final name in ['slow', 'newer']) {
      library.engine.compiles[name]!.completeError(StateError('stopped'));
    }
    await tester.pump();
  });

  testWidgets('the same page and files built again do not draw it again', (
    tester,
  ) async {
    Widget page(int byte) => MaterialApp(
      home: TypstDocumentViewer(
        source: 'with files',
        files: {
          'helper.typ': Uint8List.fromList([1, 2, byte]),
        },
      ),
    );
    await tester.pumpWidget(page(3));
    await tester.pump();
    final first = library.engine.numbers['with files']!;
    await tester.pumpWidget(page(3));
    await tester.pump();
    expect(library.engine.numbers['with files'], first);
    expect(library.stopped, isNot(contains(first)));

    await tester.pumpWidget(page(4));
    await tester.pump();
    expect(library.engine.numbers['with files'], isNot(first));
    expect(library.stopped, contains(first));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a late error of older text does not hide the page', (
    tester,
  ) async {
    await tester.pumpWidget(viewer('broken'));
    await tester.pump();
    await tester.pumpWidget(viewer('good'));
    await tester.pump();
    library.engine.compiles['good']!.complete(_Page('good'));
    await tester.pump();
    library.engine.compiles['broken']!.completeError(StateError('late'));
    await tester.pump();
    expect(find.textContaining('error'), findsNothing);
    expect(find.byType(TypstView), findsOneWidget);
  });

  testWidgets('a slow older page does not replace the newer one', (
    tester,
  ) async {
    final (old, fresh) = (_Page('old'), _Page('new'));
    Widget view(_Page page) =>
        MaterialApp(home: TypstView(document: TypstDocument.fromInner(page)));
    String? shown() {
      final picture = find.byType(SvgPicture);
      if (picture.evaluate().isEmpty) return null;
      final loader = tester.widget<SvgPicture>(picture).bytesLoader;
      return (loader as SvgStringLoader).provideSvg(null);
    }

    await tester.runAsync(() async {
      await tester.pumpWidget(view(old));
      await tester.pumpWidget(view(fresh));
      fresh.svg.complete(_svg('new'));
      for (var i = 0; i < 50 && shown() == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
      expect(shown(), isNotNull);
      old.svg.complete(_svg('old'));
      for (var i = 0; i < 25; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
      expect(shown(), contains('<!--new-->'));
    });
  });
}
