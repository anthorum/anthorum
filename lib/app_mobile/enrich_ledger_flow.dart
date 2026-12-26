import 'dart:async';
import 'dart:convert';

import 'package:anthorum_core/enrich.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/snack.dart';
import '../enrich_ledger_retry.dart';
import '../vault.dart';
import 'home_flow.dart';

/// What [EnrichLedgerFlow] needs from the home screen besides [HomeHost].
abstract interface class EnrichLedgerHost implements HomeHost {
  void forgetEnrichMemory({bool pages});
}

/// Writes answers and what was on the screen to the enrich ledger, in order.
class EnrichLedgerFlow extends HomeFlow<EnrichLedgerHost> {
  EnrichLedgerFlow(super.home);

  Future<void> enrichLedgerWrite = Future.value();

  final _enrichRetry = EnrichLedgerRetry();

  Future<void> appendEnrichLedger(
    Vault v,
    String directory,
    String device,
    List<EnrichFeedback> events,
  ) {
    final id = vault == v ? workspace.entry?.id : null;
    // Keep ledger events in their original order.
    return enrichLedgerWrite = enrichLedgerWrite.then((_) async {
      var wrote = false;
      try {
        final ledger = '$directory/$device.jsonl';
        final error = await _enrichRetry.append(
          ledger,
          events,
          (row) async {
            await v.storage.createDirectory(directory);
            await v.storage.appendBytes(ledger, utf8.encode('$row\n'));
            wrote = true;
          },
          owner: _answerOwner(v, id),
          keep: id != null,
        );
        if (error != null) throw error;
      } catch (error, stack) {
        // Without new events nobody has just answered: only the log.
        if (events.isNotEmpty && context.mounted && vault == v) {
          showError(
            ScaffoldMessenger.of(context),
            'save your answer',
            error,
            stack: stack,
          );
        } else {
          AppLog.instance?.record('save your answer', error, stack);
        }
      }
      if (events.isEmpty && wrote) {
        home.forgetEnrichMemory(pages: true);
      }
    });
  }

  String _answerOwner(Vault v, String? id) => id ?? '${identityHashCode(v)}';

  /// Whether an answer about [v] still waits to be written.
  bool answersWait(Vault v) => _enrichRetry.waiting(
    _answerOwner(v, workspace.entry?.id),
    enrichFeedbackDir,
  );

  /// Answers that an earlier try, or an earlier start, could not write.
  Future<void> writeWaitingAnswers(Vault v, String device) async {
    for (final directory in [enrichFeedbackDir, enrichShownDir]) {
      await appendEnrichLedger(v, directory, device, const []);
    }
  }
}
