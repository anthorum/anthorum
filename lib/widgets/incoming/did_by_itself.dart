// Surface: moreIncoming
import 'dart:async';

import 'package:anthorum_core/anthorum_core.dart'
    show enrichTagEntity, healRunLine, loadEnrichLessons, readHealerClaim;
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/app_empty_state.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/app_section.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum_ui/ds/loading.dart';
import 'package:material_ui/material_ui.dart';

import '../../enrich_support.dart' show enrichDayLabel;
import '../../nextcloud_sync/conflict_choice.dart';
import '../../processing_jobs.dart';
import '../../settled_pages.dart';
import '../../workspace_controller.dart';
import '../settings/repairs_page.dart';
import 'learned_list.dart';
import 'processing_list.dart';

/// What more the app did by itself, asked each time Incoming opens. A part of
/// the app that changes something without asking adds a callback here; its rows
/// show with the repairs. [remoteName] names the other side of a sync,
/// [rejectTag] takes a tag off a page for good, [restoreTag] undoes that.
List<DidByItself> didByItself(
  WorkspaceController workspace,
  String Function(String? peerId) remoteName,
  Future<bool> Function(String path, String tag) rejectTag,
  Future<bool> Function(String path, String tag) restoreTag,
) => [
  () => _settledBySync(workspace, remoteName),
  () => _tagged(workspace, rejectTag, restoreTag),
];

/// The tags put on pages without a question in the last 30 days, a row for
/// each tag.
Future<List<LearnedRow>> _tagged(
  WorkspaceController workspace,
  Future<bool> Function(String path, String tag) rejectTag,
  Future<bool> Function(String path, String tag) restoreTag,
) async {
  final vault = workspace.vault;
  final index = workspace.index;
  if (vault == null || index == null) return const [];
  final from = DateTime.now().subtract(const Duration(days: 30));
  final prefix = enrichTagEntity('');
  final pages = <String, Set<String>>{};
  final last = <String, String>{};
  for (final row in await loadEnrichLessons(vault.storage)) {
    if (!row.accepted ||
        row.proposedBy != 'auto' ||
        !row.entity.startsWith(prefix) ||
        !(DateTime.tryParse(row.at)?.isAfter(from) ?? false)) {
      continue;
    }
    final tag = row.entity.substring(prefix.length);
    // Taken off since, by hand or here.
    if (!(index.notesByPath[row.note]?.tags.contains(tag) ?? false)) continue;
    (pages[tag] ??= {}).add(row.note);
    if (row.at.compareTo(last[tag] ?? '') > 0) last[tag] = row.at;
  }
  return [
    for (final tag
        in pages.keys.toList()..sort((a, b) => last[b]!.compareTo(last[a]!)))
      LearnedRow(
        LearnedGroup.tagged,
        'tag-$tag',
        icon: Icons.tag,
        title: 'Tag “$tag”',
        subtitle:
            'Added to ${pages[tag]!.length == 1 ? enrichDayLabel(pages[tag]!.single) : '${pages[tag]!.length} pages'}'
            ' · ${learnedDay(last[tag]!)}',
        path: pages[tag]!.length == 1 ? pages[tag]!.single : null,
        undone: 'Tag removed. It will not be added by itself again',
        takeBack: () async {
          if (!identical(workspace.vault, vault)) {
            return 'Another vault is open now';
          }
          var left = 0;
          for (final path in pages[tag]!) {
            if (!identical(workspace.vault, vault)) {
              return 'Another vault is open now';
            }
            if (!await rejectTag(path, tag)) left++;
          }
          unawaited(workspace.refreshIndex(always: true));
          return left == 0
              ? null
              : 'Could not take it off $left ${left == 1 ? 'page' : 'pages'}. '
                    'Try again';
        },
        restore: () async {
          if (!identical(workspace.vault, vault)) {
            throw StateError('Another vault is open now');
          }
          var left = 0;
          for (final path in pages[tag]!) {
            if (!identical(workspace.vault, vault)) {
              throw StateError('Another vault is open now');
            }
            if (!await restoreTag(path, tag)) left++;
          }
          unawaited(workspace.refreshIndex(always: true));
          if (left > 0) throw StateError('$left pages were not written');
        },
      ),
  ];
}

/// The pages where sync kept one of two copies without a question.
Future<List<LearnedRow>> _settledBySync(
  WorkspaceController workspace,
  String Function(String? peerId) remoteName,
) async {
  final vault = workspace.vault;
  if (vault == null) return const [];
  return [
    for (final page in await listSettledPages(vault.storage))
      if (!page.undone)
        LearnedRow(
          LearnedGroup.synced,
          page.copyPath,
          icon: AppIcons.sync,
          title:
              workspace.index?.notesByPath[page.path]?.title ??
              conflictPageName(page.path),
          subtitle:
              '${page.keptHere ? 'Kept the copy on this device, not the one from' : 'Took the copy from'} '
              '${remoteName(page.peerId)} · '
              '${learnedDay(page.at.toIso8601String())}',
          path: page.path,
          undone: 'The other copy is back',
          takeBack: () async {
            if (!identical(workspace.vault, vault)) {
              return 'Another vault is open now';
            }
            final back = await undoSettledPage(
              vault.storage,
              page,
              mutate: workspace.mutateNote,
            );
            if (!back) {
              return 'The page changed since, so it was left as it is. '
                  'The other copy is in Older versions.';
            }
            workspace.queueCloudSync();
            return null;
          },
        ),
  ];
}

// Frame: incoming_did
/// The part "Did by itself" of Incoming: repairs with Undo, the work of the
/// computer, and the way to switch the repairs off.
class DidPart extends StatefulWidget {
  const DidPart({
    super.key,
    required this.workspace,
    required this.learned,
    required this.jobs,
    required this.job,
    this.onOpenPath,
  });

  final WorkspaceController workspace;
  final Learned learned;
  final ProcessingJobs jobs;
  final Widget Function(ProcessingJob job) job;
  final ValueChanged<String>? onOpenPath;

  @override
  State<DidPart> createState() => _DidPartState();
}

class _DidPartState extends State<DidPart> {
  /// Null while it is read, or when it could not be.
  ({bool on, String? line})? _repairs;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final storage = widget.workspace.vault?.storage;
    if (storage == null) return;
    try {
      final claim = await readHealerClaim(storage);
      final line = await healRunLine(storage);
      if (mounted) {
        setState(() => _repairs = (on: !(claim?.off ?? false), line: line));
      }
    } on Object catch (error, stack) {
      unawaited(AppLog.instance?.record('repairs row', error, stack));
    }
  }

  Future<void> _openRepairs() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RepairsPage(workspace: widget.workspace),
      ),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.learned, widget.jobs]),
    builder: (context, _) => _part(),
  );

  Widget _part() {
    final learned = widget.learned;
    final jobs = widget.jobs;
    final done = [
      for (final row in learned.rows ?? const <LearnedRow>[])
        if (row.group.done) row,
    ];
    final (failed: _, :recent, :older) = sortedJobs(jobs);
    final hasJobs = recent.isNotEmpty || older.isNotEmpty || jobs.error != null;
    final reading =
        learned.rows == null &&
            learned.error == null &&
            (widget.workspace.index != null ||
                widget.workspace.awaitingIndex) ||
        jobs.loading && jobs.jobs.isEmpty;
    final line = _repairs?.line;
    return SliverMainAxisGroup(
      slivers: [
        if (learned.error != null)
          LearnedError(learned: learned)
        else
          LearnedRows(
            learned: learned,
            rows: done,
            onOpenPath: widget.onOpenPath,
          ),
        if (hasJobs) ...[
          const SliverToBoxAdapter(
            child: AppSectionHeader(title: 'Processing'),
          ),
          ProcessingList(jobs: jobs, job: widget.job),
        ],
        if (done.isEmpty && !hasJobs && learned.error == null)
          SliverToBoxAdapter(
            child: reading
                ? const Center(child: LoadingIndicator())
                : const AppEmptyState(
                    icon: Icons.healing,
                    title: 'Anthorum changed nothing by itself',
                    hint:
                        'Imports and transcriptions waiting for your computer '
                        'appear here.',
                  ),
          ),
        SliverToBoxAdapter(
          child: Column(
            children: [
              const Divider(),
              AppTile(
                key: const Key('incoming-repairs'),
                flat: true,
                icon: Icons.healing,
                title: 'Repair pages automatically',
                subtitle: 'Which device fixes pages, and which checks run',
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_repairs case final repairs?)
                      Text(repairs.on ? 'On' : 'Off'),
                    const Icon(Icons.chevron_right),
                  ],
                ),
                onTap: widget.workspace.vault == null
                    ? null
                    : () => unawaited(_openRepairs()),
              ),
              if (line != null)
                AppTile(
                  flat: true,
                  icon: Icons.history,
                  title: 'Last repair run',
                  subtitle: line.replaceFirst('Last repair run: ', ''),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
