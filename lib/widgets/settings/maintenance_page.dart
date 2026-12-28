import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show compute;
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        appendDecisions,
        Decision,
        enrichKey,
        healRunLine,
        findDuplicates,
        loadDecisions,
        NoteRef,
        problemTitle,
        VaultIndex,
        VaultStorage;
import 'package:anthorum_ui/diagnostics/app_log.dart';
import '../../workspace_controller.dart';
import 'package:anthorum_ui/surfaces.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/app_section.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import '../settings_sheet.dart';
import 'learned_page.dart';
import 'repairs_page.dart';
import 'settings_page.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/date_format.dart';
import '../disk_space_page.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/ds/app_empty_state.dart';
import 'package:anthorum_ui/ds/dialogs.dart';
import 'package:anthorum_ui/ds/loading.dart';

/// Whether any page came in by an import, which marks each one it writes.
bool hasImportedPages(Iterable<NoteRef> notes) =>
    notes.any((note) => note.properties.containsKey('import_sha256'));

// Frame: settings_maintenance
class MaintenancePage extends StatelessWidget {
  const MaintenancePage({super.key, required this.settings});
  final SettingsSheet settings;
  @override
  Widget build(BuildContext context) {
    // Count the same list the Problems screen shows: the validation report
    // when there is one (Maintenance said 4 while Problems listed 229, AU.5).
    final workspace = settings.workspace;
    final problems =
        (workspace?.validation?.problems ?? workspace?.index?.problems)
            ?.where((p) => !p.code.startsWith('sync-'))
            .length;
    return SettingsPage(
      title: 'Maintenance',
      children: [
        AppTile(
          icon: AppIcons.warning,
          title: Surface.maintenanceProblems.label,
          // A count draws the eye when something is wrong (#45).
          count: problems == null || problems == 0 ? null : problems,
          onTap: settings.onProblems,
        ),
        AppTile(
          icon: Icons.healing,
          title: Surface.maintenanceRepairs.label,
          subtitle: 'Which device fixes pages, and which checks run',
          onTap: settings.workspace?.vault == null
              ? null
              : () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    settings: const RouteSettings(
                      name: '$kSettingsRoute/repairs',
                    ),
                    builder: (_) => RepairsPage(workspace: settings.workspace!),
                  ),
                ),
        ),
        AppTile(
          key: const Key('maintenance-learned'),
          icon: Icons.school_outlined,
          title: Surface.maintenanceLearned.label,
          subtitle: 'Names, answers and repairs. Forget or undo any of them',
          onTap: settings.workspace?.vault == null
              ? null
              : () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    settings: const RouteSettings(
                      name: '$kSettingsRoute/learned',
                    ),
                    builder: (_) => LearnedPage(
                      workspace: settings.workspace!,
                      onOpenPath: settings.onOpenPath,
                    ),
                  ),
                ),
        ),
        AppTile(
          icon: Icons.content_copy,
          title: Surface.maintenanceDuplicates.label,
          onTap: settings.workspace == null
              ? null
              : () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        _DuplicatesPage(workspace: settings.workspace!),
                  ),
                ),
        ),
        // Bringing notes in (persona audit F-014: grouped by what they do).
        AppSection(
          title: 'Import',
          children: [
            AppTile(
              icon: Icons.drive_folder_upload_outlined,
              title: Surface.maintenanceImport.label,
              subtitle: 'Convert a whole vault folder into Anthorum pages',
              onTap: () => unawaited(settings.onImportVault()),
            ),
            // Only an import leaves what it cleans up.
            if (hasImportedPages(workspace?.index?.notes.toList() ?? const []))
              AppTile(
                icon: Icons.cleaning_services_outlined,
                title: Surface.maintenanceCleanImport.label,
                subtitle: 'Remove empty Logseq drawers and trailing blanks',
                onTap: () => unawaited(settings.onStripImportNoise()),
              ),
          ],
        ),
        // Tools most people never need: only with Developer on (FZ.6).
        if (workspace?.shows(Surface.maintenanceIndex) ?? false)
          AppSection(
            title: 'Developer',
            children: [
              if (settings.storage != null)
                _LatestHealthReportTile(
                  storage: settings.storage!,
                  onOpenPath: settings.onOpenPath,
                ),
              AppTile(
                icon: Icons.donut_large_outlined,
                title: Surface.maintenanceDisk.label,
                subtitle:
                    'What fills a folder, with trash and caches highlighted',
                onTap: settings.storage == null
                    ? null
                    : () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          settings: const RouteSettings(
                            name: '$kSettingsRoute/disk',
                          ),
                          builder: (_) =>
                              DiskSpacePage(storage: settings.storage!),
                        ),
                      ),
              ),
              AppTile(
                icon: Icons.refresh,
                title: Surface.maintenanceIndex.label,
                subtitle: 'Read every page again when search misses one',
                onTap: settings.onRebuildIndex,
              ),
              AppTile(
                icon: Icons.auto_fix_high,
                title: Surface.maintenanceRelink.label,
                subtitle: 'Repair links after files were moved',
                onTap: settings.onRelinkVault,
              ),
              AppTile(
                icon: Icons.build_outlined,
                title: Surface.maintenanceKinds.label,
                subtitle: 'Update older pages to the current format',
                onTap: () => unawaited(settings.onMigrateEntityTypes()),
              ),
              AppTile(
                icon: Icons.account_tree_outlined,
                title: Surface.maintenanceTitles.label,
                subtitle: '"A/B" becomes page B, a part of page A',
                onTap: settings.onMigrateNamespaces == null
                    ? null
                    : () => unawaited(settings.onMigrateNamespaces!()),
              ),
            ],
          ),
      ],
    );
  }
}

class _LatestHealthReportTile extends StatefulWidget {
  const _LatestHealthReportTile({required this.storage, this.onOpenPath});
  final VaultStorage storage;
  final ValueChanged<String>? onOpenPath;

  @override
  State<_LatestHealthReportTile> createState() =>
      _LatestHealthReportTileState();
}

class _LatestHealthReportTileState extends State<_LatestHealthReportTile> {
  late final Future<String?> _report = _latestHealthReport(widget.storage);

  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
    future: _report,
    builder: (context, snapshot) {
      final path = snapshot.data;
      if (path == null) return const SizedBox.shrink();
      return AppTile(
        icon: Icons.health_and_safety_outlined,
        title: Surface.maintenanceHealth.label,
        subtitle: path.split('/').last.split('.').first,
        // The report is JSON that can list thousands of findings: opening it
        // in the editor froze the app for 35-80 s and showed raw JSON behind
        // Settings (AU.2). It opens as a readable page inside Settings.
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            settings: const RouteSettings(name: '$kSettingsRoute/health'),
            builder: (_) => HealthReportPage(
              storage: widget.storage,
              path: path,
              onOpenPath: widget.onOpenPath,
            ),
          ),
        ),
      );
    },
  );
}

Future<String?> _latestHealthReport(VaultStorage storage) async {
  const root = '_system/health';
  if (!await storage.exists(root)) return null;
  final reports =
      (await storage.list(path: root))
          .where(
            (entry) =>
                !entry.isDirectory &&
                RegExp(
                  r'^_system/health/\d{4}-\d{2}-\d{2}\.json$',
                ).hasMatch(entry.path),
          )
          .map((entry) => entry.path)
          .toList()
        ..sort();
  return reports.isEmpty ? null : reports.last;
}

/// One finding of a health report (`_system/health/<date>.json`).
@visibleForTesting
typedef HealthIssue = ({String code, String path, int? line, String? message});

/// The parsed parts of a health report the page shows.
@visibleForTesting
typedef HealthReportSummary = ({
  String date,
  int? scanned,
  int? typstChecked,
  Map<String, List<HealthIssue>> byCode,
});

/// Parses a health report; tolerant of missing or odd fields.
@visibleForTesting
HealthReportSummary parseHealthReport(String text) {
  final data = jsonDecode(text);
  final map = data is Map ? data : const {};
  final byCode = <String, List<HealthIssue>>{};
  for (final issue
      in map['issues'] is List ? map['issues'] as List : const []) {
    if (issue is! Map) continue;
    final code = issue['code'];
    final path = issue['path'];
    if (code is! String || path is! String) continue;
    byCode.putIfAbsent(code, () => []).add((
      code: code,
      path: path,
      line: issue['line'] is int ? issue['line'] as int : null,
      message: issue['message'] is String ? issue['message'] as String : null,
    ));
  }
  final typst = map['typstCompile'];
  return (
    date: map['date'] is String ? map['date'] as String : '',
    scanned: map['scanned'] is int ? map['scanned'] as int : null,
    typstChecked: typst is Map && typst['checked'] is int
        ? typst['checked'] as int
        : null,
    byCode: Map.fromEntries(
      byCode.entries.toList()
        ..sort((a, b) => b.value.length.compareTo(a.value.length)),
    ),
  );
}

// Surface: maintenanceHealth
/// A health report as a readable list: findings grouped by kind, each
/// group collapsed, each row opens its note.
class HealthReportPage extends StatefulWidget {
  const HealthReportPage({
    super.key,
    required this.storage,
    required this.path,
    this.onOpenPath,
  });
  final VaultStorage storage;
  final String path;
  final ValueChanged<String>? onOpenPath;

  @override
  State<HealthReportPage> createState() => _HealthReportPageState();
}

class _HealthReportPageState extends State<HealthReportPage> {
  // Read now, not from the report: the report can be a day old.
  late final Future<String?> _repair = healRunLine(widget.storage);

  late final Future<HealthReportSummary> _summary = widget.storage
      .readText(widget.path)
      // Large reports parse off the UI thread so the page never freezes.
      .then(
        (text) => text.length < 100000
            ? parseHealthReport(text)
            : compute(parseHealthReport, text),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        'Health report ${widget.path.split('/').last.split('.').first}',
      ),
    ),
    body: FutureBuilder<HealthReportSummary>(
      future: _summary,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return AppEmptyState.error(
            title: 'Could not read the report',
            hint: 'The file may be damaged. Run the vault health check again.',
            details: '${snapshot.error}',
          );
        }
        final report = snapshot.data;
        if (report == null) {
          return const AppEmptyState(
            icon: Icons.health_and_safety_outlined,
            title: 'Reading report…',
            hint: '',
            loading: true,
          );
        }
        final total = report.byCode.values.fold<int>(
          0,
          (sum, list) => sum + list.length,
        );
        return ListView(
          padding: const EdgeInsets.symmetric(vertical: kSpace8),
          children: [
            FutureBuilder<String?>(
              future: _repair,
              builder: (context, repair) => repair.data == null
                  ? const SizedBox.shrink()
                  : ListTile(
                      leading: const Icon(Icons.healing),
                      title: Text(repair.data!),
                    ),
            ),
            ListTile(
              title: Text(
                total == 0
                    ? 'No findings'
                    : '$total finding${total == 1 ? '' : 's'}',
              ),
              subtitle: Text(
                [
                  if (report.scanned != null) '${report.scanned} pages scanned',
                  if (report.typstChecked != null)
                    '${report.typstChecked} compiled with Typst',
                ].join(' · '),
              ),
            ),
            for (final entry in report.byCode.entries)
              ExpansionTile(
                title: Text(problemTitle(entry.key)),
                trailing: Text('${entry.value.length}'),
                children: [
                  for (final issue in entry.value.take(_maxRowsPerKind))
                    ListTile(
                      dense: true,
                      title: Text(issue.path),
                      subtitle: issue.message == null && issue.line == null
                          ? null
                          : Text(
                              [
                                if (issue.line != null) 'line ${issue.line}',
                                ?issue.message,
                              ].join(': '),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                      onTap: widget.onOpenPath == null
                          ? null
                          : () => widget.onOpenPath!(issue.path),
                    ),
                  if (entry.value.length > _maxRowsPerKind)
                    ListTile(
                      dense: true,
                      title: Text(
                        '${entry.value.length - _maxRowsPerKind} more not shown',
                      ),
                    ),
                ],
              ),
          ],
        );
      },
    ),
  );
}

const _maxRowsPerKind = 200;

// Surface: maintenanceDuplicates
// Frame: duplicates
class _DuplicatesPage extends StatefulWidget {
  const _DuplicatesPage({required this.workspace});
  final WorkspaceController workspace;

  @override
  State<_DuplicatesPage> createState() => _DuplicatesPageState();
}

class _DuplicatesPageState extends State<_DuplicatesPage> {
  final Map<String, String> _selected = {};
  final _hidden = <String>{};

  /// All matches of the index as it was at [_foundAt].
  List<List<NoteRef>> _found = const [];
  Object? _foundAt;
  bool _busy = false;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    final storage = widget.workspace.vault?.storage;
    if (storage != null) {
      _loading = true;
      unawaited(_loadHidden(storage));
    }
  }

  Future<void> _loadHidden(VaultStorage storage) async {
    var rows = const <Decision>[];
    try {
      rows = await loadDecisions(storage, includeEnrichment: false);
    } catch (error, stack) {
      // Without the answers every pair shows, also one already answered.
      unawaited(AppLog.instance?.record('duplicates', error, stack));
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      for (final row in rows) {
        if (row.source == 'duplicate-merge' && row.action == 'rejected') {
          _hidden.add(row.item);
        }
      }
    });
  }

  String _key(List<NoteRef> group) =>
      jsonEncode(group.map((n) => n.path).toList()..sort());

  Future<void> _hide(String key) async {
    final workspace = widget.workspace;
    final storage = workspace.vault?.storage;
    if (storage == null) return;
    final device = workspace.deviceId ?? 'unknown';
    setState(() => _busy = true);
    try {
      await appendDecisions(storage, device, [
        Decision(
          at: DateTime.now().toIso8601String(),
          device: device,
          item: key,
          source: 'duplicate-merge',
          action: 'rejected',
        ),
      ]);
      _hidden.add(key);
    } catch (_) {
      if (mounted) showSnack(context, 'Could not save this choice. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> merge(List<NoteRef> group, NoteRef survivor) async {
    setState(() => _busy = true);
    final losers = group.where((n) => n.path != survivor.path).toList();
    String describe(NoteRef n) => '${n.title} · ${n.path}';
    final merged = <String>[];
    var current = losers.first;
    var confirmed = false;
    try {
      DuplicateMergePreview? first;
      final expected = <String, String>{};
      for (final loser in losers) {
        current = loser;
        final preview = await widget.workspace.previewDuplicateMerge(
          survivor.path,
          loser.path,
        );
        first ??= preview;
        expected.addAll(preview.before);
      }
      if (!mounted) return;
      final files = expected.keys.toList()..sort();
      confirmed = await showConfirmDialog(
        context,
        title: 'Merge into “${survivor.title}”?',
        contentBuilder: (context) => SingleChildScrollView(
          child: Text(
            'Keep: ${survivor.path}\n'
            'Remove:\n${losers.map(describe).join('\n')}\n\n'
            'Only indexed #anthorum.ref-note links are updated. '
            'Check other link forms before merging.\n\n'
            'Files to change:\n${files.join('\n')}',
          ),
        ),
        confirmLabel: 'Merge',
        destructive: true,
      );
      if (!confirmed) return;
      for (final loser in losers) {
        current = loser;
        // Rebase later steps on our own edits, never on unreviewed changes.
        final preview = merged.isEmpty
            ? first!
            : await widget.workspace.previewDuplicateMerge(
                survivor.path,
                loser.path,
              );
        for (final entry in preview.before.entries) {
          if (expected[entry.key] != entry.value) {
            throw StateError('A page changed. Preview the merge again.');
          }
        }
        await widget.workspace.mergeDuplicate(preview);
        expected.addAll(preview.after);
        merged.add(describe(loser));
      }
    } catch (error) {
      if (!mounted) return;
      final done = merged.isEmpty ? '' : 'Merged: ${merged.join(', ')}. ';
      final reason = error is StateError
          ? error.message
          : 'Check the files and try again.';
      final action = confirmed ? 'Could not merge' : 'Could not preview';
      showSnack(context, '$done$action ${describe(current)}. $reason');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.workspace,
    builder: (context, _) {
      final index = widget.workspace.index;
      final failed = widget.workspace.status.startsWith(
        'Index refresh failed:',
      );
      return Scaffold(
        appBar: AppBar(title: const Text('Duplicates')),
        body: index == null
            ? Center(
                child: failed
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('Index could not be loaded'),
                          const SizedBox(height: kSpace8),
                          TextButton(
                            onPressed: () => widget.workspace.rebuildIndex(),
                            child: const Text('Retry'),
                          ),
                        ],
                      )
                    : widget.workspace.awaitingIndex
                    ? const LoadingIndicator()
                    : const Text('No index available'),
              )
            : _duplicateList(index),
      );
    },
  );

  Widget _duplicateList(VaultIndex index) {
    if (_loading) return const Center(child: LoadingIndicator());
    final revision = (index, widget.workspace.indexRevision);
    if (_foundAt != revision) {
      _foundAt = revision;
      _found = findDuplicates(index);
    }
    final groups = _found
        .where((group) => !_hidden.contains(_key(group)))
        .toList();
    if (groups.isEmpty) {
      return const AppEmptyState(
        icon: Icons.check_circle_outline,
        title: 'No duplicates found',
        hint: 'There are no more matches to review.',
      );
    }
    return ListView.builder(
      itemCount: groups.length,
      itemBuilder: (context, i) => _card(index, groups[i]),
    );
  }

  String _sharedName(List<NoteRef> group) {
    final names = [group.first.title, ...group.first.aliases];
    return names.firstWhere((name) {
      final key = enrichKey(name);
      return key.isNotEmpty &&
          group.every(
            (n) => [n.title, ...n.aliases].any((s) => enrichKey(s) == key),
          );
    });
  }

  Widget _card(VaultIndex index, List<NoteRef> group) {
    int links(NoteRef n) => index.backlinksByTarget[n.path]?.length ?? 0;
    final key = _key(group);
    final selected = group.reduce((a, b) {
      if (_selected[key] == a.path) return a;
      if (_selected[key] == b.path) return b;
      if (links(a) != links(b)) return links(a) > links(b) ? a : b;
      return (a.modifiedMillis ?? 0) >= (b.modifiedMillis ?? 0) ? a : b;
    });
    final canHide = !_busy && widget.workspace.vault != null;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(kSpace16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${_sharedName(group)} · ${group.length} pages',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                RadioGroup<String>(
                  groupValue: selected.path,
                  onChanged: (value) {
                    if (_busy || value == null) return;
                    setState(() => _selected[key] = value);
                  },
                  child: Column(
                    children: [
                      for (final note in group)
                        _row(note, links(note), note == selected),
                    ],
                  ),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: kSpace8,
                    children: [
                      TextButton(
                        onPressed: canHide ? () => _hide(key) : null,
                        child: const Text('Not duplicates'),
                      ),
                      FilledButton(
                        onPressed: _busy ? null : () => merge(group, selected),
                        child: Text('Merge ${group.length} pages'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(NoteRef note, int links, bool keep) {
    final count = links == 1 ? '1 page links here' : '$links pages link here';
    final millis = note.modifiedMillis;
    final changed = millis == null
        ? 'change date unknown'
        : 'changed ${dayMonth(DateTime.fromMillisecondsSinceEpoch(millis))}';
    return RadioListTile<String>(
      value: note.path,
      enabled: !_busy,
      controlAffinity: ListTileControlAffinity.leading,
      contentPadding: EdgeInsets.zero,
      title: Text(note.title),
      subtitle: Text('$count · $changed\n${note.path}'),
      secondary: SizedBox(
        width: 88,
        child: Text(
          keep ? 'Keep' : 'Merged, then removed',
          textAlign: TextAlign.end,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
    );
  }
}
