import 'package:anthorum_core/storage.dart';
import 'package:anthorum_ui/error_text.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/open_page.dart';

/// A vault of a newer version is refused with the reason (AUD.45.24).
void main() {
  testWidgets('the banner says that the app must be updated', (tester) async {
    final home = await openPage(tester, title: 'Page');
    home.workspace.status = failedLine('Open failed', NewerVaultFormat(9));
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.textContaining('A newer version of Anthorum'), findsOneWidget);
    expect(find.textContaining('Update Anthorum on this device'), findsOne);
    expect(find.textContaining('Could not open this vault'), findsNothing);
  });
}
