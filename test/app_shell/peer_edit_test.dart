// ignore_for_file: depend_on_referenced_packages
import 'package:anthorum/widgets/virtual_plain_editor.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/notifications.dart';
import '../support/open_page.dart';

/// Another device changed the page that is open here.
void main() {
  FlutterLocalNotificationsPlatform.instance = NoNotifications();

  testWidgets('the open page shows the new text, the cursor stays', (
    tester,
  ) async {
    final home = await openPage(tester, title: 'Plans', source: 'Buy milk\n');
    home.richController.selection = const TextSelection.collapsed(offset: 3);
    home.workspace.source = 'Buy milk\n\nCall Ann\n';
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    expect(home.richController.text, contains('Call Ann'));
    expect(home.richController.selection.extentOffset, 3);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('so does a long page', (tester) async {
    final long = List.generate(
      300,
      (i) => 'line $i of a long page',
    ).join('\n\n');
    final home = await openPage(tester, title: 'Plans', source: long);
    expect(find.byType(VirtualPlainEditor), findsOneWidget);
    TextEditingController line() => tester
        .widgetList<EditableText>(find.byType(EditableText))
        .map((field) => field.controller)
        .firstWhere((c) => c.text == 'line 1 of a long page');
    final field = line()..selection = const TextSelection.collapsed(offset: 4);
    await tester.pumpAndSettle();
    home.workspace.source = '$long\n\nCall Ann\n';
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    expect(home.richController.text, contains('Call Ann'));
    expect(line(), same(field));
    expect(field.selection.extentOffset, 4);
    await tester.pumpWidget(const SizedBox());
  });
}
