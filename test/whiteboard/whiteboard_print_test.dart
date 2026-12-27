// frame: w64_whiteboard
// frame: w64_whiteboard_desktop
// frame: board_print_sheet
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../design/support/frame_digest.dart';
import '../design/support/screen_compare.dart';
import '../support/memory_vault.dart';
import '../support/temp_dir.dart';

void main() {
  late Directory dir;
  late LocalVaultStorage storage;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('wb-print');
    storage = LocalVaultStorage(dir);
  });
  tearDown(() => deleteTempDir(dir));

  const board = Board(
    id: 'p',
    title: 'Print me',
    layout: 'free',
    cards: [
      BoardCard(id: 'a', type: 'text', text: 'A', x: 0, y: 0, w: 100, h: 70),
      BoardCard(id: 'b', type: 'text', text: 'B', x: 200, y: 0, w: 100, h: 70),
    ],
  );

  String? compiled;
  Future<(String, Uint8List)?> printOn(
    WidgetTester tester,
    Size size, {
    String layout = 'board-print-pages',
    Object? error,
    Board? shown,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    (String, Uint8List)? shared;
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(
          board: shown ?? board,
          storage: shown == null ? storage : MemoryVault(),
          index: null,
          printFiles: () async => const {},
          printCompile:
              ({required source, required files, paper = 'a4'}) async {
                compiled = source;
                if (error != null) throw error;
                return Uint8List.fromList(
                  utf8.encode('%PDF-1.7 ${source.length}'),
                );
              },
          onSharePdf: (name, pdf) async => shared = (name, pdf),
        ),
      ),
    );
    // Phone: Print sits in More, so the board title keeps its room (N-005).
    if (size.width < 600) {
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(const ValueKey('board-print')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey(layout)));
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    return shared;
  }

  testWidgets('Print hands a %PDF to the share hook (desktop)', (tester) async {
    final shared = await printOn(tester, const Size(900, 700));
    expect(shared, isNotNull);
    expect(shared!.$1, 'Print me');
    expect(utf8.decode(shared.$2.sublist(0, 4)), '%PDF');
  });

  testWidgets('a picture that could not be read is told, and the PDF is made', (
    tester,
  ) async {
    final shared = await printOn(
      tester,
      const Size(900, 700),
      shown: const Board(
        id: 'b',
        title: 'Print me',
        layout: 'free',
        cards: [
          BoardCard(
            id: 'p',
            type: 'asset',
            ref: 'assets/boards/gone.png',
            x: 0,
            y: 0,
            w: 100,
            h: 100,
          ),
        ],
      ),
    );
    await tester.pump();
    expect(shared, isNotNull);
    expect(find.textContaining('shows only its name'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('a failed print says so on the screen, in plain words', (
    tester,
  ) async {
    final error = ArgumentError('Failed to load ${'/a/long/path ' * 200}');
    await printOn(
      tester,
      const Size(360, 780),
      layout: 'board-print-a4',
      error: error,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final message = find.textContaining('Could not print');
    expect(message, findsOneWidget);
    expect(find.textContaining('/a/long/path'), findsNothing);
    expect(tester.getRect(message).top, greaterThan(0));
    // Any other long message stays on the screen too.
    ScaffoldMessenger.of(
      tester.element(find.byType(AppBar)),
    ).removeCurrentSnackBar();
    showSnack(tester.element(find.byType(AppBar)), '$error');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getRect(find.textContaining('/a/long/path')).top, isPositive);
  });

  testWidgets('Print offers one page on A4, A3 or full size', (tester) async {
    for (final fit in ['a4', 'a3', 'poster']) {
      final shared = await printOn(
        tester,
        const Size(900, 700),
        layout: 'board-print-$fit',
      );
      expect(shared, isNotNull);
      expect(compiled, contains(', fit: "$fit")'));
    }
    await printOn(tester, const Size(900, 700));
    expect(compiled, isNot(contains('fit:')));
  });

  testWidgets(
    'phone toolbar keeps Add and More; Print, Paste, Delete in More',
    (tester) async {
      final shared = await printOn(tester, const Size(360, 800));
      expect(utf8.decode(shared!.$2.sublist(0, 4)), '%PDF');
      for (final tip in ['Paste', 'Add a frame', 'Draw a line between cards']) {
        expect(find.byTooltip(tip), findsNothing);
      }
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      for (final item in [
        'Add a frame',
        'Draw a line between cards',
        'Print or export PDF',
        'Paste',
        'Delete selected',
      ]) {
        expect(find.text(item), findsOneWidget);
      }
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets('board_print_sheet ${brightness.name} frame', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late BuildContext page;
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: Builder(
            builder: (context) {
              page = context;
              return const Scaffold();
            },
          ),
        ),
      );
      unawaited(
        showAppSheet<void>(page, builder: (_) => const BoardPrintSheet()),
      );
      await tester.pumpAndSettle();
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/board_print_sheet_${brightness.name}.json',
                    ).readAsStringSync(),
                  )
                  as Map)
              .cast<String, Object?>();
      final result = compareScreen(
        tester,
        frameDigest(spec),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
    });
  }
}
