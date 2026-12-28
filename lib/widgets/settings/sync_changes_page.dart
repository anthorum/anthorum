import 'dart:async';
import 'dart:convert';

import 'package:anthorum_core/table.dart';
import 'package:material_ui/material_ui.dart';

import '../../p2p/sync_history.dart';
import 'package:anthorum_ui/table/content_list.dart';
import 'package:anthorum_ui/table/filter_ops.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/ds/app_empty_state.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'sync_parts.dart' show shortDeviceId;

/// One line of the history: what happened, in which vault, and the note's
/// title when it is known.
class SyncChangeEntry {
  const SyncChangeEntry({
    required this.vaultId,
    required this.change,
    this.title,
  });

  final String vaultId;
  final SyncChange change;
  final String? title;
}

/// What a change did, as seen from this device.
String syncChangeLabel(SyncChange change) => switch (change.kind) {
  SyncChangeKind.changed => change.incoming ? 'Received' : 'Sent',
  SyncChangeKind.deleted => change.incoming ? 'Deleted here' : 'Deleted there',
  SyncChangeKind.renamed => 'Renamed',
  SyncChangeKind.conflict => 'Conflict',
};

IconData _changeIcon(SyncChange change) => switch (change.kind) {
  SyncChangeKind.changed =>
    change.incoming ? Icons.arrow_downward : Icons.arrow_upward,
  SyncChangeKind.deleted => AppIcons.delete,
  SyncChangeKind.renamed => Icons.drive_file_rename_outline,
  SyncChangeKind.conflict => Icons.call_split,
};

// Surface: settingsSync
// Frame: sync_changes_page
/// The files sync exchanged in every vault, newest first.
class SyncChangesPage extends StatefulWidget {
  const SyncChangesPage({
    super.key,
    required this.load,
    required this.deviceNames,
    required this.vaultNames,
    required this.onOpen,
    this.nodeId,
    this.vaultId,
  });

  final Future<List<SyncChangeEntry>> Function() load;

  /// By node id.
  final Map<String, String> deviceNames;

  /// By vault id.
  final Map<String, String> vaultNames;

  /// Opens the file; else the line that says why not, such as which vault to
  /// open.
  final Future<String?> Function(SyncChangeEntry entry) onOpen;

  /// The list starts filtered to this device or vault; the filter's chip
  /// removes it.
  final String? nodeId;
  final String? vaultId;

  @override
  State<SyncChangesPage> createState() => _SyncChangesPageState();
}

class _SyncChangesPageState extends State<SyncChangesPage> {
  List<SyncChangeEntry> _entries = const [];
  bool _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    var entries = const <SyncChangeEntry>[];
    Object? failed;
    try {
      entries = [...await widget.load()]
        ..sort((a, b) => b.change.at.compareTo(a.change.at));
    } catch (error) {
      failed = error;
    }
    if (!mounted) return;
    setState(() {
      _entries = entries;
      _error = failed;
      _loading = false;
    });
  }

  String _name(SyncChangeEntry entry) =>
      entry.title ?? entry.change.path.split('/').last;

  /// Two devices with one name also show the start of their ID.
  String _device(String? nodeId) {
    if (nodeId == null) return 'Nextcloud';
    final name = widget.deviceNames[nodeId];
    if (name == null) return 'Unknown device';
    final twin = widget.deviceNames.values.where((n) => n == name).length > 1;
    return twin ? '$name (${shortDeviceId(nodeId)})' : name;
  }

  String _vault(SyncChangeEntry entry) =>
      widget.vaultNames[entry.vaultId] ?? 'Unknown vault';

  static String _time(SyncChangeEntry entry) =>
      shortStamp(entry.change.at.toIso8601String());

  Future<void> _open(SyncChangeEntry entry) async {
    final problem = await widget.onOpen(entry);
    if (problem != null && mounted) showSnack(context, problem);
  }

  /// The view the list starts with. "All" stays unfiltered.
  Map<String, String> _startPrefs() {
    final filter = filterFrom([
      if (widget.nodeId case final nodeId?)
        FilterCondition('device', FilterOp.anyOf, [_device(nodeId)]),
      if (widget.vaultId case final vaultId?)
        FilterCondition('vault', FilterOp.anyOf, [
          widget.vaultNames[vaultId] ?? 'Unknown vault',
        ]),
    ]);
    if (filter == null) return const {};
    final view = DatabaseView(id: 'all', name: 'All', filter: filter);
    return {listViewPref('sync-changes'): jsonEncode(view.toJson())};
  }

  TableColumn _select(String name, String label, Iterable<String> options) =>
      TableColumn(
        name,
        ColumnType.select,
        label: label,
        readOnly: true,
        options: {...options}.toList()..sort(),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Activity')),
    body: _error != null
        ? AppEmptyState.error(
            title: 'Could not read the activity',
            hint: 'It may still be there. Try again.',
            details: '$_error',
            primaryAction: FilledButton(
              onPressed: () => unawaited(_load()),
              child: const Text('Retry'),
            ),
          )
        : ContentList<SyncChangeEntry>(
            name: 'sync-changes',
            title: 'Activity',
            icon: Icons.history,
            items: _entries,
            fields: [
              ContentField(
                const TableColumn(
                  'name',
                  ColumnType.text,
                  label: 'Name',
                  readOnly: true,
                ),
                _name,
              ),
              ContentField(
                _select('device', 'Device', [
                  for (final entry in _entries) _device(entry.change.remote),
                ]),
                (entry) => _device(entry.change.remote),
              ),
              ContentField(
                _select('vault', 'Vault', _entries.map(_vault)),
                _vault,
              ),
              ContentField(
                _select('what', 'What', [
                  for (final entry in _entries) syncChangeLabel(entry.change),
                ]),
                (entry) => syncChangeLabel(entry.change),
              ),
              ContentField(
                const TableColumn(
                  'time',
                  ColumnType.text,
                  label: 'Time',
                  readOnly: true,
                ),
                _time,
              ),
            ],
            pathOf: (entry) =>
                '${entry.vaultId}/${identityHashCode(entry)}/${entry.change.path}',
            modifiedOf: (entry) => entry.change.at.millisecondsSinceEpoch,
            onOpen: (entry) => unawaited(_open(entry)),
            chipFields: const ['device', 'what'],
            prefs: _startPrefs(),
            cardOf: (context, entry) => AppTile(
              icon: _changeIcon(entry.change),
              title: _name(entry),
              subtitle: [
                syncChangeLabel(entry.change),
                _device(entry.change.remote),
                _vault(entry),
                _time(entry),
              ].join(' · '),
              onTap: () => unawaited(_open(entry)),
            ),
            emptyTitle: 'No changes yet',
            emptyHint: 'History starts with this version of the app.',
            loading: _loading,
          ),
  );
}
