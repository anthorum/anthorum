// frames: incoming_repairs
//
// The repair cards of "Asks you": the lines now and after, and one card for
// the same repair in many places. Made-up pages. With RENDER_DIR set it also
// saves PNGs with real fonts.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:anthorum/widgets/heal_cards.dart';
import 'package:anthorum/widgets/incoming/incoming_screen.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

final _renderDir = Platform.environment['RENDER_DIR'];
final _shot = GlobalKey();

HealCard _card(
  String detector,
  String page,
  String source,
  List<(String, String)> edits,
) {
  final record = HealRecord.proposed(
    detector: detector,
    tier: 2,
    at: '2026-12-04T12:00:00Z',
    device: 'phone-1',
    subject: page,
    edits: [
      for (final (before, after) in edits)
        HealEdit(
          path: page,
          start: source.indexOf(before),
          before: before,
          after: after,
        ),
    ],
  );
  return HealCard(record, '', '', examples: healExamples(source, record));
}

const _dead =
    '- #anthorum.ref-note("gone")[Ten boats that crossed the ocean]\n';
const _tea = '- #anthorum.ref-note("tea")[How tea came to the coast]\n';

final _cards = [
  _card(
    'drop-link',
    'Small boats, long trips',
    '- Why the wind turns\n$_dead- The old harbour\n',
    [(_dead, '')],
  ),
  _card('drop-link', 'A week at sea', '- Packing list\n$_tea', [(_tea, '')]),
  _card(
    'escaped-bullet',
    '2026-12-02',
    'Before the trip:\n\\- buy rope\n\\- call the harbour\n',
    [('\\- buy rope\n\\- call the harbour', '- buy rope\n- call the harbour')],
  ),
  for (final (day, words) in [
    ('2026-12-04', 'ask Ines about the map'),
    ('2026-12-05', 'paint the door'),
  ])
    _card('escaped-bullet', day, '\\- $words\n', [('\\- $words', '- $words')]),
];

void main() {
  setUpAll(() async {
    if (_renderDir == null) return;
    final fonts =
        '${File(Platform.resolvedExecutable).parent.parent.parent.path}/material_fonts';
    Future<ByteData> bytes(String name) async =>
        ByteData.sublistView(File('$fonts/$name').readAsBytesSync());
    await (FontLoader('Roboto')
          ..addFont(bytes('Roboto-Regular.ttf'))
          ..addFont(bytes('Roboto-Medium.ttf')))
        .load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(bytes('MaterialIcons-Regular.otf'))).load();
  });

  for (final brightness in Brightness.values) {
    testWidgets('incoming_repairs ${brightness.name} frame', (tester) async {
      tester.view.physicalSize = const Size(360, 1010);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final waiting = ValueNotifier(2);
      addTearDown(waiting.dispose);
      await tester.pumpWidget(
        RepaintBoundary(
          key: _shot,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: anthorumTheme(brightness),
            home: IncomingScreen(
              waiting: waiting,
              actions: (_, _) => const [],
              part: (_, _) => SliverToBoxAdapter(
                child: HealCardsPanel(
                  cards: _cards,
                  onAccept: (_) async {},
                  onDecline: (_) async {},
                  onLater: (_) async {},
                  onNever: (_) async {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (_renderDir case final dir?) {
        await tester.runAsync(() async {
          final boundary =
              _shot.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 2);
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          Directory(dir).createSync(recursive: true);
          File(
            '$dir/repairs-${brightness.name}.png',
          ).writeAsBytesSync(data!.buffer.asUint8List());
        });
        return;
      }
      final spec = File(
        'design/figcraft/specs/incoming_repairs_${brightness.name}.json',
      ).readAsStringSync();
      final result = compareScreen(
        tester,
        frameDigest((jsonDecode(spec) as Map).cast<String, Object?>()),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: '$result');
    });
  }
}
