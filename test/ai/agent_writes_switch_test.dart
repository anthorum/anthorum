import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/settings/agent_writes_switch.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  testWidgets('the switch keeps who may still write', (tester) async {
    await tester.runAsync(() async {
      final root = await Directory.systemTemp.createTemp('agent_switch_');
      addTearDown(() => root.delete(recursive: true));
      final storage = LocalVaultStorage(root);
      await writeAgentWrites(
        storage,
        const AgentWrites(direct: {'save_conversation', 'owner:bot'}),
      );
      Future<void> settle(bool wanted) async {
        for (var i = 0; i < 100; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump();
          final tile = tester.widget<SwitchListTile>(
            find.byType(SwitchListTile),
          );
          if (tile.onChanged != null && tile.value == wanted) return;
        }
        fail('the switch did not become $wanted');
      }

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: AgentWritesSwitch(storage: storage)),
        ),
      );
      await settle(false);
      await tester.tap(find.byType(Switch));
      await settle(true);
      final rule = await readAgentWrites(storage);
      expect(rule.propose, true);
      expect(rule.direct, {'save_conversation', 'owner:bot'});
    });
  });
}
