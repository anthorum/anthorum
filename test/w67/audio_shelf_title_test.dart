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
    await tester.pumpWidget(
      _shelf([_audio(aliases: ['Roume about FlowGroove'], ms: 65000)]),
    );
    final tile = tester.widget<ListTile>(find.byType(ListTile));
    expect((tile.title! as Text).data, 'Roume about FlowGroove');
    expect(
      (tile.subtitle! as Text).data,
      'Audio 4_5798459682167201959 · 01:05',
    );
  });

  testWidgets('an alias without duration still shows the raw name', (
    tester,
  ) async {
    await tester.pumpWidget(_shelf([_audio(aliases: ['Roume'])]));
    final tile = tester.widget<ListTile>(find.byType(ListTile));
    expect((tile.subtitle! as Text).data, 'Audio 4_5798459682167201959');
  });

  testWidgets('no alias: raw title is the title, subtitle is the duration', (
    tester,
  ) async {
    await tester.pumpWidget(_shelf([_audio(ms: 65000)]));
    final tile = tester.widget<ListTile>(find.byType(ListTile));
    expect((tile.title! as Text).data, 'Audio 4_5798459682167201959');
    expect((tile.subtitle! as Text).data, '01:05');
  });

  testWidgets('no alias and no duration: no subtitle', (tester) async {
    await tester.pumpWidget(_shelf([_audio()]));
    expect(tester.widget<ListTile>(find.byType(ListTile)).subtitle, isNull);
  });
}
