// dart run button_walk newcomer add <out-dir>; a plain `flutter test` skips it.
import 'dart:io';

import 'package:button_walk/button_walk.dart';
import 'package:button_walk/newcomer_phone.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:song_list/main.dart';

void main() {
  final folder = walkFolder();
  testWidgets(
    'newcomer',
    (tester) async {
      tester.view
        ..devicePixelRatio = 3
        ..physicalSize = const Size(1080, 2340);
      addTearDown(tester.view.reset);
      debugPrint('${await newcomerIn(folder!, tester, _Phone(folder))}');
    },
    skip: folder == null,
    timeout: Timeout.none,
  );
}

/// The app on a made-up phone, for a job that begins inside the app.
class _Phone extends NewcomerApp {
  _Phone(Directory box)
    : phone = NewcomerPhone(
        // An app that takes files reads its real AndroidManifest.xml here.
        manifest: '',
        downloads: [],
        sent: PhoneFile(File('${box.path}/Setlist.pdf'), 'application/pdf'),
        give: (_) async {},
        appName: 'Song List',
        appIcon: Icons.music_note,
      )..place = PhonePlace.app;

  final NewcomerPhone phone;
  final songs = ['First Song'];
  late final WidgetTester tester;

  @override
  Future<void> start(WidgetTester tester, String job) async {
    this.tester = tester;
    await tester.pumpWidget(
      NewcomerPhoneView(
        phone: phone,
        app: MaterialApp(
          key: const ValueKey('app'),
          home: SongsScreen(songs: songs),
        ),
      ),
    );
  }

  @override
  Future<void> back() async {
    if (phone.back()) return;
    final pages = tester.state<NavigatorState>(
      find
          .descendant(
            of: find.byKey(const ValueKey('app')),
            matching: find.byType(Navigator),
          )
          .first,
    );
    if (!await pages.maybePop()) await home();
  }

  @override
  Future<void> home() async => phone.go(PhonePlace.home);

  // Read from the app's data: what the player says does not count.
  @override
  Future<bool> reached(String job, Iterable<String> seen) async =>
      songs.any((song) => song.toLowerCase().contains('harbour lights'));
}
