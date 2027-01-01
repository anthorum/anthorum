// Feature: vaults
import 'dart:async';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';

import 'group_spaces.dart';
import 'share_spaces.dart' show sharedSpaces;
import 'vault_facts.dart';
import 'vault_registry.dart';

/// Where every box is and who has it. What can't be read of one box leaves
/// that box without its people, not the list without that box.
Future<List<VaultFacts>> boxFacts(List<VaultEntry> entries) async {
  final shared = await sharedSpaces(entries);
  final groups = await groupSpaces(entries);
  final boxes = <VaultFacts>[];
  for (final entry in entries) {
    String? me;
    try {
      if (groups.containsKey(entry.id)) me = await readGroupMe(entry.storage);
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('look who you are', error, stack));
    }
    boxes.add(
      VaultFacts(
        entry,
        group: groups[entry.id],
        me: me,
        share: shared[entry.id],
      ),
    );
  }
  return boxes;
}

/// When the last file of changes came from each person, by box id.
Future<Map<String, Map<String, DateTime>>> boxSeen(
  List<VaultFacts> boxes,
) async {
  final seen = <String, Map<String, DateTime>>{};
  for (final box in boxes) {
    if (box.group == null) continue;
    try {
      seen[box.entry.id] = await groupSeen(box.entry.storage);
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('look who was seen', error, stack));
    }
  }
  return seen;
}
