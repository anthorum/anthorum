/// The OpenLabTwin extension: the bookings, loans and answers of a lab. What a
/// loan is and how `/loan` writes one is in anthorum_core (`loan.dart`).
library;

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/extension.dart';
import 'package:anthorum_ui/surfaces.dart';
import 'package:material_ui/material_ui.dart';

import 'src/iade_calendar_dialog.dart';
import 'src/lab_results.dart';
import 'src/loan_list.dart';
import 'src/olt_client.dart';
import 'src/olt_page.dart';
import 'src/olt_today.dart';

class OpenLabTwinExtension extends AppExtension {
  const OpenLabTwinExtension();

  @override
  String get id => 'olt';

  @override
  Widget get settings => const OltSection();

  @override
  Future<bool> get inUse async => await oltClient.session != null;

  @override
  ExtensionLife start() => OltToday();

  /// The loans of a piece of equipment.
  @override
  List<ExtensionLine> pageActions(VaultIndex index, NoteRef note) => [
    if (note.kind == 'equipment')
      ExtensionLine(
        Surface.entityLoans,
        'entity-loans',
        (host) => _showLoans(
          host,
          index,
          title: '${note.title}: loans',
          loans: loanHistoryFor(index, note.id),
          summary: _equipmentLoanSummary(index, note.id),
        ),
      ),
  ];

  /// What is out now.
  @override
  List<ExtensionLine> dayLines(VaultIndex index) {
    final loans = openLoanTasks(index);
    return [
      if (loans.isNotEmpty)
        ExtensionLine(
          Surface.todayOutNow,
          'loans-out-now',
          (host) => _showLoans(
            host,
            index,
            title: Surface.todayOutNow.label,
            loans: loans,
          ),
          count: loans.length,
        ),
    ];
  }

  /// What the lab answered to a loan.
  @override
  Widget? taskChip(
    TaskRef task,
    Widget Function(String id, String label, String tooltip) chip,
  ) => loanEquipmentIds(task).isEmpty
      ? null
      : ValueListenableBuilder(
          valueListenable: labResultsNotifier,
          builder: (context, results, _) {
            final result = results[task.id];
            if (result == null) return const SizedBox.shrink();
            final state = result.stateFor(task);
            final reason = result.reason;
            return chip(
              'lab',
              'OLT: $state',
              'OpenLabTwin: $state${state == 'refused' && reason != null ? ': $reason' : ''}',
            );
          },
        );

  @override
  Map<String, Future<List<Map<String, dynamic>>?> Function(BuildContext)>
  get calendars => {
    'IADE': (context) => showDialog<List<Map<String, dynamic>>>(
      context: context,
      builder: (_) => const IadeCalendarDialog(),
    ),
  };

  /// Lab places and equipment arrive as exported vault notes (ADR 0003).
  @override
  ExtensionTree get boardTree => ExtensionTree(
    label: 'Add from OpenLabTwin',
    none: 'No OpenLabTwin places or equipment in this vault yet',
    has: (note) => note.properties['source'] == 'openlabtwin',
  );
}

Future<void> _showLoans(
  ExtensionHost host,
  VaultIndex index, {
  required String title,
  required List<TaskRef> loans,
  String? summary,
}) => showLoanSheet(
  host.context,
  title: title,
  loans: loans,
  summary: summary,
  titleOf: (id) =>
      index.notesByPath.values
          .where((note) => note.id == id)
          .firstOrNull
          ?.title ??
      id,
  onOpen: (task) {
    Navigator.pop(host.context);
    host.openPath(task.notePath);
  },
);

String? _equipmentLoanSummary(VaultIndex index, String equipmentId) {
  final usage = equipmentUsage(index)[equipmentId];
  if (usage == null || usage.loans == 0) return null;
  final returned = usage.lastReturned;
  final date = returned == null ? '' : ' · last returned ${dayMonth(returned)}';
  return '${usage.loans} loans · ${usage.hoursOut.round()} h out$date';
}
