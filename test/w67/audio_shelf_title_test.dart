import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/models.dart';
import 'package:anthorum/widgets/audio_shelf.dart';

Widget _shelf(List<NoteRef> notes) => MaterialApp(
  home: Scaffold(
    body: AudioShelf(
      notes: notes,
      onOpen: (_) {},
      onRecord: () {},
      onImport: () {},
    ),
  ),
);

Future<ListTile> _tile(WidgetTester tester, NoteRef note) async {
  await tester.pumpWidget(_shelf([note]));
  await tester.pumpAndSettle();
  return tester.widget<ListTile>(find.byType(ListTile));
}

String? _subtitle(ListTile tile) =>
    ((tile.subtitle! as Column).children.single as Text).data;

NoteRef _audio({List<String> aliases = const [], int? ms}) => NoteRef(
  id: 'audio-1',
  path: 'notes/Audio 4_5798459682167201959.typ',
  title: 'Audio 4_5798459682167201959',
  kind: 'audio',
  aliases: aliases,
  outgoingLinks: const [],
  properties: ms == null ? const {} : {'duration_ms': ms},
);

void main() {
  testWidgets('an alias is the title, the raw name and duration the subtitle', (
    tester,
  ) async {
    final tile = await _tile(
      tester,
      _audio(aliases: ['Roume about FlowGroove'], ms: 65000),
    );
    expect((tile.title! as Text).data, 'Roume about FlowGroove');
    expect(_subtitle(tile), 'Audio 4_5798459682167201959 · 01:05');
  });

  testWidgets('an alias without duration still shows the raw name', (
    tester,
  ) async {
    final tile = await _tile(tester, _audio(aliases: ['Roume']));
    expect(_subtitle(tile), 'Audio 4_5798459682167201959');
  });

  testWidgets('no alias: raw title is the title, subtitle is the duration', (
    tester,
  ) async {
    final tile = await _tile(tester, _audio(ms: 65000));
    expect((tile.title! as Text).data, 'Audio 4_5798459682167201959');
    expect(_subtitle(tile), '01:05');
  });

  testWidgets('no alias and no duration: no subtitle', (tester) async {
    expect((await _tile(tester, _audio())).subtitle, isNull);
  });
}
