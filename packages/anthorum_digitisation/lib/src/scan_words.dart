import 'package:anthorum_core/anthorum_core.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/date_format.dart' show isoDay;
import 'package:anthorum_ui/ds/app_empty_state.dart';
import 'scan_lists.dart' show scanStage;

String scanCountsLine(Map<String, int> counts) {
  final total = counts.values.fold(0, (a, b) => a + b);
  if (total == 0) return 'No scans yet';
  const order = ['new', 'read', 'reviewed', 'sent', 'skip'];
  const names = {'skip': 'skipped'};
  return [
    '$total ${total == 1 ? 'scan' : 'scans'}',
    for (final key in order)
      if ((counts[key] ?? 0) > 0) '${counts[key]} ${names[key] ?? key}',
  ].join(' · ');
}

/// 'items' for `lines`, as the forms name it.
String _fieldName(String key) =>
    loanFormFields
        .where((field) => field.key == key)
        .firstOrNull
        ?.label
        .toLowerCase() ??
    key;

/// The reader's accuracy over reviewed scans, or null before any review.
String? scanAccuracyLine(ScanAccuracy accuracy) {
  final share = accuracy.share;
  if (share == null) return null;
  final fixed = accuracy.byField.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  return [
    'Reader right on ${(share * 100).round()}% of fields '
        '(${accuracy.scans} checked)',
    '${accuracy.perfect} with no fix',
    if (fixed.isNotEmpty) 'most fixed: ${_fieldName(fixed.first.key)}',
  ].join(' · ');
}

String scanTitle(ScanRecord record) {
  final name = record.fields['name'];
  if (name is String && name.trim().isNotEmpty) return name.trim();
  if (record.source case final source?) return source;
  return 'Scan ${scanTakenLine(record)}';
}

/// When the photo was taken (or imported): `2026-12-14 18:30`.
String scanTakenLine(ScanRecord record) =>
    '${isoDay(record.created)} ${DateFormat('HH:mm').format(record.created)}';

/// The list line under a scan: its state and, unless the title already
/// is the time, when the photo was taken.
String scanListLine(ScanRecord record) {
  final taken = scanTakenLine(record);
  // The chip's word: the longer one leaves no room for the time on a phone.
  final status = record.skip == null && record.status == ScanStatus.read
      ? scanStage(record)
      : scanStatusLine(record);
  return scanTitle(record).endsWith(taken) ? status : '$status · $taken';
}

String scanStatusLine(ScanRecord record) => switch (record) {
  ScanRecord(skip: final reason?) => 'Skipped: $reason',
  ScanRecord(status: ScanStatus.fresh) => 'Waiting for the reader',
  ScanRecord(status: ScanStatus.read) => 'Read, check it',
  ScanRecord(status: ScanStatus.reviewed) => 'Reviewed',
  ScanRecord(status: ScanStatus.sent) => 'Sent to the lab archive',
};

/// The scans could not be read: says so instead of a spinner without end.
class ScanReadError extends StatelessWidget {
  const ScanReadError({super.key, required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => AppEmptyState.error(
    title: 'Could not read the scans',
    hint: 'The folder may be busy or not reachable now.',
    details: '$error',
    primaryAction: FilledButton(onPressed: onRetry, child: const Text('Retry')),
  );
}
