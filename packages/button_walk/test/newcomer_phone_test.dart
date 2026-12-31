import 'dart:io';

import 'package:button_walk/newcomer_phone.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

String _manifest(String action, String mime) =>
    '<intent-filter>'
    '<action android:name="android.intent.action.$action"/>'
    '<data android:mimeType="$mime"/>'
    '</intent-filter>';

void main() {
  final pdf = PhoneFile(File('Leaflet.pdf'), 'application/pdf');
  final given = <PhoneFile>[];
  setUp(given.clear);

  Future<NewcomerPhone> start(WidgetTester tester, String manifest) async {
    final phone = NewcomerPhone(
      manifest: manifest,
      downloads: [],
      sent: pdf,
      give: (file) async => given.add(file),
      appName: 'Seed Box',
    );
    await tester.pumpWidget(
      NewcomerPhoneView(phone: phone, app: const SizedBox()),
    );
    return phone;
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  for (final (action, mime, open, share) in [
    ('VIEW', 'application/pdf', true, false),
    ('SEND', 'application/*', false, true),
    ('VIEW', 'image/*', false, false),
  ]) {
    testWidgets('a manifest with $action $mime offers the app as it says', (
      tester,
    ) async {
      final phone = await start(tester, _manifest(action, mime));
      final app = find.text('Seed Box');
      expect(app, findsOneWidget, reason: 'on the home screen');

      phone.open('open', pdf);
      await tester.pumpAndSettle();
      expect(app, open ? findsOneWidget : findsNothing);

      phone.open('share', pdf);
      await tester.pumpAndSettle();
      expect(app, share ? findsOneWidget : findsNothing);
    });
  }

  testWidgets('back goes viewer, chat, chats, home', (tester) async {
    final phone = await start(tester, '');
    await tap(tester, 'Chat');
    await tap(tester, 'Nora');
    await tap(tester, 'Leaflet.pdf');
    await tap(tester, 'PDF viewer');
    expect(phone.place, PhonePlace.viewer);

    for (final place in [PhonePlace.chat, PhonePlace.chats, PhonePlace.home]) {
      expect(phone.back(), isTrue);
      await tester.pumpAndSettle();
      expect(phone.place, place);
    }
  });

  testWidgets('a file given to the app reaches give', (tester) async {
    final phone = await start(tester, _manifest('VIEW', '*/*'));
    phone.open('open', pdf);
    await tester.pumpAndSettle();
    await tap(tester, 'Seed Box');
    expect(given, [pdf]);
    expect(phone.place, PhonePlace.app);
  });
}
