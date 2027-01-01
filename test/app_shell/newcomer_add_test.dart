// ignore_for_file: depend_on_referenced_packages
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/main_places.dart';
import '../support/notifications.dart';
import '../support/open_page.dart';
import 'support/mobile_home.dart';

/// A newcomer adds a task and shares a page (NU.14).
void main() {
  FlutterLocalNotificationsPlatform.instance = NoNotifications();

  setUp(
    () => TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => null,
        ),
  );

  testWidgets('New offers Task, and so does the empty Tasks screen', (
    tester,
  ) async {
    await mountToday(tester, const Size(360, 800));
    tester
        .widget<NavigationBar>(find.byType(NavigationBar))
        .onDestinationSelected!(barIndex(2));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('library-new')));
    await tester.pumpAndSettle();
    expect(find.text('Something to do that you can tick off'), findsOneWidget);
    await tester.tap(find.text('Task'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('library-add-text')), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await selectLibraryTab(tester, 'Tasks');
    expect(find.text('No tasks yet'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'New task'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('library-add-text')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a written line becomes a task with one named press', (
    tester,
  ) async {
    await mountToday(tester, const Size(360, 800));
    const offer = 'Make this a task';
    await tester.tap(find.byKey(const Key('rich-journal-editor')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('rich-journal-editor')),
      'Call the dentist',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(offer));
    await tester.pumpAndSettle();
    expect(find.text('Task added. Find it in Library, Tasks.'), findsOneWidget);
    expect(find.text(offer), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('on a computer the page is saved as PDF, not sent', (
    tester,
  ) async {
    final home = await openPage(
      tester,
      title: 'Plan',
      onSharePdf: (_, _) async {},
    );
    home.workspace.typstPackagesReady = true;
    await home.sharePdfForTesting();
    await tester.pumpAndSettle();
    expect(find.textContaining('Saved this one page as PDF'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('a page sent as PDF says it was one page', (tester) async {
    final home = await openPage(
      tester,
      title: 'Plan',
      onSharePdf: (_, _) async {},
    );
    home.workspace.typstPackagesReady = true;
    await home.sharePdfForTesting();
    await tester.pumpAndSettle();
    expect(find.textContaining('Sent this one page as PDF'), findsOneWidget);
    expect(
      find.widgetWithText(SnackBarAction, 'Share with someone'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });
}
