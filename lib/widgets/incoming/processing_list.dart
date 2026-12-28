// Surface: moreIncoming
import 'package:material_ui/material_ui.dart';

import '../../processing_jobs.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/ds/app_empty_state.dart';

void showProcessingQueued(BuildContext context, VoidCallback? onOpen) =>
    showSnack(
      context,
      'Queued — see Incoming',
      action: onOpen == null
          ? null
          : SnackBarAction(label: 'Incoming', onPressed: onOpen),
    );

class ProcessingBadge extends StatelessWidget {
  const ProcessingBadge({super.key, required this.jobs, required this.onOpen});

  final ProcessingJobs jobs;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: jobs,
    builder: (context, _) => jobs.activeCount == 0
        ? const SizedBox.shrink()
        : IconButton(
            tooltip: 'Processing · ${jobs.activeCount}',
            icon: Badge(
              label: Text('${jobs.activeCount}'),
              child: const Icon(Icons.hourglass_top),
            ),
            onPressed: onOpen,
          ),
  );
}

const _oldAge = Duration(days: 3);

/// The jobs by what they ask for: a recent [failed] one waits for a Retry, the
/// other [recent] ones only tell, and what ended days ago is [older].
({
  List<ProcessingJob> failed,
  List<ProcessingJob> recent,
  List<ProcessingJob> older,
})
sortedJobs(ProcessingJobs jobs) {
  final cutoff = DateTime.now().subtract(_oldAge);
  final failed = <ProcessingJob>[];
  final recent = <ProcessingJob>[];
  final older = <ProcessingJob>[];
  for (final job in jobs.jobs) {
    final at = job.activityAt;
    final finished = job.status == 'done' || job.failed;
    (finished && at != null && at.isBefore(cutoff)
            ? older
            : job.failed
            ? failed
            : recent)
        .add(job);
  }
  return (failed: failed, recent: recent, older: older);
}

/// What the computer works on or has finished, and why it could not be read.
class ProcessingList extends StatefulWidget {
  const ProcessingList({super.key, required this.jobs, required this.job});

  final ProcessingJobs jobs;

  /// Draws one job.
  final Widget Function(ProcessingJob job) job;

  @override
  State<ProcessingList> createState() => _ProcessingListState();
}

class _ProcessingListState extends State<ProcessingList> {
  bool _olderOpen = false;

  @override
  Widget build(BuildContext context) {
    final jobs = widget.jobs;
    if (jobs.error != null) {
      return SliverToBoxAdapter(
        child: AppEmptyState.error(
          title: 'Could not read jobs',
          hint:
              'The processing queue in this vault could not be opened. '
              'Check that the vault folder is available, then retry.',
          details: '${jobs.error}',
          primaryAction: FilledButton(
            onPressed: () => jobs.refresh(jobs.storage),
            child: const Text('Retry'),
          ),
        ),
      );
    }
    final (failed: _, :recent, :older) = sortedJobs(jobs);
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: kSpace12),
      sliver: SliverList.list(
        children: [
          for (final job in recent) widget.job(job),
          if (older.isNotEmpty)
            Card(
              child: ListTile(
                key: const ValueKey('older-jobs'),
                title: Text('Older (${older.length})'),
                trailing: Icon(
                  _olderOpen ? Icons.expand_less : Icons.expand_more,
                ),
                onTap: () => setState(() => _olderOpen = !_olderOpen),
              ),
            ),
          if (_olderOpen)
            for (final job in older) widget.job(job),
        ],
      ),
    );
  }
}

/// One job, with Retry and Details when it failed.
class ProcessingJobCard extends StatefulWidget {
  ProcessingJobCard({
    required this.job,
    required this.jobs,
    required this.onQueued,
    required this.titleForPath,
  }) : super(key: ValueKey(job.path));

  final ProcessingJob job;
  final ProcessingJobs jobs;
  final ValueChanged<String> onQueued;
  final String? Function(String path) titleForPath;

  @override
  State<ProcessingJobCard> createState() => _ProcessingJobCardState();
}

class _ProcessingJobCardState extends State<ProcessingJobCard> {
  bool _retrying = false;

  Future<void> _retry() async {
    // The card moves to the other part once the job is queued again.
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _retrying = true);
    try {
      final queued = await widget.jobs.retry(widget.job);
      if (queued) widget.onQueued(widget.job.path);
      await widget.jobs.refresh(widget.jobs.storage);
      if (queued) showSnackOn(messenger, 'Queued again');
    } catch (error, stack) {
      showError(messenger, 'start it again', error, stack: stack);
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final job = widget.job;
    final scheme = Theme.of(context).colorScheme;
    final kind = switch (job.kind) {
      'articles' => 'Article',
      'transcripts' => 'Transcription',
      'translations' => 'Translation',
      _ => job.kind,
    };
    final status = switch (job.status) {
      'queued' => 'Queued',
      'processing' => 'Processing',
      'done' => 'Done',
      _ => 'Failed',
    };
    final notePath = job.notePath;
    final title =
        job.text('title') ??
        (notePath == null ? null : widget.titleForPath(notePath)) ??
        job.title;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(kSpace16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: kSpace4),
            Text(
              [
                kind,
                if (job.text('target') case final target?) target.toUpperCase(),
                status,
              ].join(' · '),
            ),
            if (notePath != null && notePath != title) Text(notePath),
            if (job.text('url') case final url? when url != title) Text(url),
            for (final (key, label) in const [
              ('shared_at', 'Added'),
              ('requested_at', 'Requested'),
              ('processing_at', 'Started'),
              ('started_at', 'Started'),
              ('finished_at', 'Finished'),
            ])
              if (job.text(key) case final time?)
                Text('$label: ${shortStamp(time)}'),
            if (job.failed)
              if (job.failureReason case final error?)
                Text(error, style: TextStyle(color: scheme.error)),
            if (job.failed)
              Wrap(
                children: [
                  TextButton.icon(
                    onPressed: _retrying ? null : _retry,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Retry'),
                  ),
                  if (job.failureDetails case final details?)
                    TextButton(
                      onPressed: () =>
                          showErrorDetails(context, title, details),
                      child: const Text('Details'),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
