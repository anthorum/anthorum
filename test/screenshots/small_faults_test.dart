import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum/unused_pictures.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/widgets/picture_split.dart';
import 'package:anthorum/widgets/screenshot_strip.dart';
import 'package:anthorum/widgets/screenshot_view.dart';
import 'package:anthorum/widgets/screenshots_settings.dart';
import 'package:anthorum_ui/widgets/view_state_file.dart';
import 'package:anthorum_core/storage.dart';

import '../support/temp_dir.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

NoteRef _note(String id, {String kind = 'screenshot', String? path}) => NoteRef(
  id: id,
  path: path ?? 'screenshots/$id.typ',
  title: id,
  kind: kind,
  date: '2026-10-21',
  outgoingLinks: const [],
);

VaultIndex _index(List<NoteRef> notes) => VaultIndex(
  notesByPath: {for (final note in notes) note.path: note},
  backlinksByTarget: const {},
);

Future<Directory> _folder(String name) async {
  final folder = await Directory.systemTemp.createTemp(name);
  addTearDown(() => deleteTempDir(folder));
  return folder;
}

void main() {
  testWidgets('a picture that syncs after its page shows without reopening', (
    tester,
  ) async {
    Uint8List? synced;
    var reads = 0;
    Widget strip() => MaterialApp(
      home: Scaffold(
        body: ScreenshotStrip(
          index: _index([_note('shot-aaaaaaaaaaaaaaaa')]),
          day: '2026-10-21',
          onOpenPath: (_) {},
          imageResolver: (_) async {
            reads++;
            if (synced == null) throw const FileSystemException('not here');
            return synced;
          },
        ),
      ),
    );
    await tester.pumpWidget(strip());
    await tester.pump();
    expect(find.byIcon(AppIcons.screenshot), findsOneWidget);
    synced = _png;
    // The index update that follows a sync.
    await tester.pumpWidget(strip());
    await tester.pumpAndSettle();
    expect(find.byIcon(AppIcons.screenshot), findsNothing);
    expect(reads, 2);
  });

  testWidgets('a conflict opens its choices with a tap or a right click', (
    tester,
  ) async {
    final chosen = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ScreenshotStrip(
            index: _index(const []),
            day: '2026-10-21',
            onOpenPath: (_) {},
            incoming: true,
            external: [
              _note(
                'clash',
                kind: 'github-conflict',
                path: 'github-conflict:a/b',
              ),
            ],
            onDecide: (_, action) => chosen.add(action),
          ),
        ),
      ),
    );
    await tester.tap(find.text('clash'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep mine'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('clash'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Take theirs'));
    await tester.pumpAndSettle();
    expect(chosen, ['keep-mine', 'take-theirs']);
  });

  testWidgets('an open screenshot reads its page again only for a job', (
    tester,
  ) async {
    var pages = 0, looks = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ScreenshotTextView(
              source: '= A\n\n== Text\nbom dia\n',
              readSource: () async {
                pages++;
                return '= A\n\n== Text\nbom dia\n';
              },
              translationJob: (_) async {
                looks++;
                return null;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect((pages, looks), (1, 3));
    for (var i = 0; i < 16; i++) {
      await tester.pump(const Duration(seconds: 8));
    }
    // Three languages, 5 more looks in 128 seconds.
    expect((pages, looks), (1, 18));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a setting that fails is said in plain words', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ScreenshotsSettings(
              mode: 'watch',
              time: '03:00',
              editable: true,
              onConfigure: (_, _) async {},
              onProcessNow: () async {},
              readStatus: () async => '{}',
              sendOwn: false,
              onSendOwnChanged: (_) async =>
                  throw const FileSystemException('EROFS', '/x/y'),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.ensureVisible(find.text('Send my screenshots'));
    await tester.tap(find.text('Send my screenshots'));
    await tester.pump();
    await tester.pump();
    expect(
      find.textContaining('Could not change the sending of screenshots.'),
      findsOneWidget,
    );
    expect(find.textContaining('EROFS'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  test(
    'how a page looks may fail to be written, and is written later',
    () async {
      final folder = await _folder('view-state');
      // A folder is in the way of the file.
      final blocked = Directory('${folder.path}/state.json')..createSync();
      final kept = ViewStateFile(File(blocked.path));
      await kept.write([1]);
      expect(await kept.read(), isNull);
      blocked.deleteSync(recursive: true);
      await kept.write([2]);
      expect(await kept.read(), [2]);
      // One read failed; later changes are kept all the same.
      final moved = File(blocked.path).renameSync('${folder.path}/away');
      blocked.createSync();
      expect(await kept.read(), isNull);
      blocked.deleteSync();
      moved.renameSync(blocked.path);
      await kept.write([4]);
      expect(await kept.read(), [4]);
      // A half-written file is damaged, not one that may not be read.
      File(blocked.path).writeAsBytesSync([0x22, 0xff, 0xfe]);
      expect(await kept.read(), isNull);
      await kept.write([3]);
      expect(await kept.read(), [3]);

      final split = File('${folder.path}/split.json')
        ..writeAsStringSync('{bro');
      await PictureSplitLayout.load(split);
      expect(PictureSplitLayout.current.value.stacked, isFalse);
    },
  );

  test(
    'a vault folder of this device is searched for pictures in use',
    () async {
      final root = await _folder('vault');
      final storage = LocalVaultStorage(root);
      const shown = 'assets/screenshots/2026/10/shot-aaaaaaaaaaaaaaaa.webp';
      const shared = 'assets/screenshots/2026/10/shot-bbbbbbbbbbbbbbbb.webp';
      const unused = 'assets/screenshots/2026/10/shot-cccccccccccccccc.webp';
      for (final path in [shown, shared, unused]) {
        await storage.writeBytes(path, [1]);
      }
      await storage.writeText('notes/walk.typ', '#image("/$shown")\n');
      final mount = LocalVaultStorage(await _folder('mount'));
      await mount.writeText('notes/a.typ', '#image("/$shared")\n');
      final whole = CompositeVaultStorage(storage, {'team': mount});
      expect(await deleteUnusedPictures(whole, {shown, shared, unused}), [
        unused,
      ]);
      expect(await storage.exists(shown), isTrue);
      expect(await storage.exists(shared), isTrue);
    },
  );
}
