import 'dart:convert';

import 'package:anthorum/app_mobile/add_to_note_flow.dart';
import 'package:anthorum/vault.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/flow_host.dart';
import '../support/memory_vault.dart';

class _Host extends FlowHost implements AddToNoteHost {
  _Host(super.context, super.workspace);
}

void main() {
  testWidgets('a citation search without a hit does not say there are none', (
    tester,
  ) async {
    final vault = MemoryVault();
    vault.files[Vault.zoteroBibPath] = utf8.encode(
      '@book{tea2020, title = {Tea at home}, author = {Example, Ann}, '
      'year = {2020}}',
    );
    final workspace = StillWorkspace(vault);
    addTearDown(workspace.dispose);
    final host = _Host((await flowHost(tester, workspace)).context, workspace);
    final picked = AddToNoteFlow(host).chooseCitation();
    await tester.pumpAndSettle();
    expect(find.text('Tea at home'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('citation-search')), 'zebra');
    await tester.pumpAndSettle();
    expect(find.text('No matches'), findsOneWidget);
    expect(find.text('No bibliography entries'), findsNothing);

    await tester.enterText(find.byKey(const Key('citation-search')), 'tea');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tea at home'));
    await tester.pumpAndSettle();
    expect(await picked, 'tea2020');
  });
}
