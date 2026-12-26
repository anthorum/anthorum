import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum/widgets/share_from_sheet.dart';

class _Support extends Fake
    with MockPlatformInterfaceMixin
    implements PathProviderPlatform {
  _Support(this.dir);
  final String dir;
  @override
  Future<String?> getApplicationSupportPath() async => dir;
}

NoteRef _p(String id) => NoteRef(
  id: id,
  path: 'notes/$id.typ',
  title: 'Person $id',
  kind: 'person',
  outgoingLinks: const [],
);

void main() {
  testWidgets('the last sender is one tap; recents stay listed (Telegram)', (
    tester,
  ) async {
    NoteRef? picked;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async =>
                  picked = await showModalBottomSheet<NoteRef>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => ShareFromSheet(
                      notes: [_p('a'), _p('b'), _p('c')],
                      recent: const ['b', 'a', 'c'],
                      app: 'Telegram',
                    ),
                  ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('From whom? (Telegram)'), findsOneWidget);
    expect(find.text('From Person b'), findsOneWidget);
    for (final id in ['a', 'b', 'c']) {
      expect(find.text('Person $id'), findsOneWidget);
    }
    await tester.tap(find.byKey(const Key('share-from-last')));
    await tester.pumpAndSettle();
    expect(picked?.id, 'b');
  });

  test('recents are kept per app, newest first, any-app after', () async {
    final dir = await Directory.systemTemp.createTemp('share-recents');
    addTearDown(() => dir.delete(recursive: true));
    PathProviderPlatform.instance = _Support(dir.path);
    // Pre-0.36 file: a plain list, read as the any-app entry.
    await File(
      '${dir.path}/share-from-recent.json',
    ).writeAsString(jsonEncode(['old']));
    expect(await readShareRecents(app: 'Telegram'), ['old']);
    await rememberSharePerson('mom', app: 'Telegram');
    await rememberSharePerson('boss', app: 'WhatsApp');
    expect(await readShareRecents(app: 'Telegram'), ['mom', 'boss', 'old']);
    expect(await readShareRecents(app: 'WhatsApp'), ['boss', 'mom', 'old']);
    for (var i = 0; i < 7; i++) {
      await rememberSharePerson('p$i', app: 'Telegram');
    }
    expect((await readShareRecents(app: 'Telegram')).length, 5);
    expect((await readShareRecents(app: 'Telegram')).first, 'p6');
  });
}
