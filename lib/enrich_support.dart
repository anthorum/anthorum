import 'dart:async';
import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter/foundation.dart';

import 'diagnostics/app_log.dart';
import 'vault.dart';

/// `Thu 22 Oct` for a day page, else the file's name.
String enrichDayLabel(String path) {
  final name = path.split('/').last.replaceFirst(RegExp(r'\.typ$'), '');
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(name);
  if (match == null) return name;
  final year = int.parse(match[1]!);
  final month = int.parse(match[2]!);
  final day = int.parse(match[3]!);
  final date = DateTime(year, month, day);
  if (date.year != year || date.month != month || date.day != day) return name;
  const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${weekdays[date.weekday - 1]} $day ${months[month - 1]}';
}

// One argument each, so that `compute` can run them off the UI isolate.

EnrichMemory buildEnrichMemory(
  (VaultIndex, List<EnrichFeedback>, Ontology) input,
) => EnrichMemory.build(input.$1, input.$2, input.$3);

EnrichDayResolution enrichDayWork(
  (EnrichMentions, NoteRef, EnrichMemory, VaultIndex, String) input,
) => resolveEnrichDay(input.$1, input.$2, input.$3, input.$4, input.$5);

typedef EnrichPageWork = ({
  String path,
  NoteRef ref,
  String source,
  EnrichMentions mentions,
});

List<EnrichDayResolution> resolveEnrichPage(
  (List<EnrichPageWork>, EnrichMemory, VaultIndex) input,
) => [
  for (final work in input.$1)
    resolveEnrichDay(work.mentions, work.ref, input.$2, input.$3, work.source),
];

/// The origin of a suggestion made from the note at [path].
Future<String> mentionOrigin(
  Vault vault,
  String path,
  EnrichMentions? mentions,
) => proposalOrigin(
  vault.storage,
  path,
  madeOn: mentions?.host,
  host: mentions?.host == null ? null : healHost(),
);

final _signalsAt = Expando<DateTime>();

/// Once a day for each open vault: what the user said without answering, for
/// the feedback ledger. Nothing when it is not due or the vault can't be read.
Future<List<EnrichFeedback>> dueEnrichSignals(
  Vault vault,
  VaultIndex index,
  String device,
) async {
  final now = DateTime.now();
  final last = _signalsAt[vault];
  if (last != null && now.difference(last) < const Duration(days: 1)) return [];
  _signalsAt[vault] = now;
  try {
    return await findEnrichSignals(
      vault.storage,
      index,
      device: device,
      now: now,
    );
  } catch (error) {
    // Advisory, like the suggestions: it never stops opening a note.
    debugPrint('Could not look for ignored suggestions: $error');
    return [];
  }
}

/// Asks the worker for new suggestions; false when the request was not saved.
Future<bool> requestSuggestions(VaultStorage storage) async {
  try {
    await storage.writeText(
      '_system/enrich/run-request.json',
      '${jsonEncode({'requested_at': DateTime.now().toUtc().toIso8601String()})}\n',
    );
    return true;
  } catch (error, stack) {
    AppLog.instance?.record('ask for suggestions', error, stack);
    return false;
  }
}

/// Writes the answers in Incoming one at a time: a second tap while the first
/// is still writing recorded the same accept twice.
class OneAnswerAtATime {
  Completer<void>? _writing;

  /// Runs [action], or calls [onBusy] when another answer is being written.
  /// Without [onBusy] the action takes its turn.
  Future<void> run(
    Future<void> Function() action, {
    void Function()? onBusy,
  }) async {
    while (_writing != null) {
      if (onBusy != null) return onBusy();
      await _writing!.future;
    }
    final writing = _writing = Completer<void>();
    try {
      await action();
    } finally {
      _writing = null;
      writing.complete();
    }
  }
}
