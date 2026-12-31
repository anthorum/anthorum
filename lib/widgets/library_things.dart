// What the Library adds around its list: the place's name over it, the chip
// that picks a trip or project, "Trip or project", and deleting a whole thing.

import 'dart:async';

import 'package:anthorum_core/anthorum_core.dart' show replaceNoteProperty;
import 'package:anthorum_core/table.dart' show entityLinkText;
import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/progress_dialog.dart';
import 'package:anthorum_ui/ds/remove_asks.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/table/list_shell.dart'
    show ListAction, showListActions;
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/diagnostics/app_log.dart';
import '../group_spaces.dart';
import '../share_spaces.dart';
import '../thing_delete.dart';
import '../vault_bin.dart' show deletedKeptDays;
import '../things.dart';
import '../vault.dart';
import '../vault_registry.dart';
import '../workspace_controller.dart';

/// "Trip ▾": picks the trip or project whose pages the list shows.
class ThingChip extends StatelessWidget {
  const ThingChip({
    super.key,
    required this.things,
    required this.chosen,
    required this.onChosen,
  });

  /// The trips and projects.
  final List<NoteRef> things;
  final NoteRef? chosen;
  final ValueChanged<NoteRef?> onChosen;

  String get _word {
    final kinds = {for (final thing in things) thing.kind};
    return kinds.length > 1
        ? 'Trip or project'
        : kinds.single == tripKind
        ? 'Trip'
        : 'Project';
  }

  @override
  Widget build(BuildContext context) => MenuAnchor(
    menuChildren: [
      for (final thing in things)
        MenuItemButton(
          key: ValueKey('thing-${thing.path}'),
          leadingIcon: Icon(iconForKind(thing.kind), size: kIcon),
          trailingIcon: thing.id == chosen?.id
              ? const Icon(Icons.check, size: kIconSmall)
              : null,
          // A second tap takes the choice away, as a tick does.
          onPressed: () => onChosen(thing.id == chosen?.id ? null : thing),
          child: Text(thing.title),
        ),
    ],
    builder: (context, menu, _) => ChoiceChip(
      key: const Key('thing-chip'),
      showCheckmark: false,
      selected: chosen != null,
      labelPadding: const EdgeInsets.only(left: kSpace4),
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 200),
              child: Text(
                chosen?.title ?? _word,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          // The chosen name needs the arrow's room in a narrow row.
          if (chosen == null)
            const Icon(Icons.arrow_drop_down, size: kIconDense),
        ],
      ),
      onSelected: (_) => menu.isOpen ? menu.close() : menu.open(),
    ),
  );
}

/// Who else has the place [entry], in a few words; '' for nobody.
Future<String> sharedWith(VaultEntry entry) async {
  final one = [entry];
  try {
    final shared = (await sharedSpaces(one))[entry.id];
    if (shared != null) return sharedSpaceSubtitle(shared);
    final group = (await groupSpaces(one))[entry.id];
    if (group != null && group.people.length > 1) {
      final others = group.people.length - 1;
      return 'Shared with $others ${others == 1 ? 'person' : 'people'}';
    }
  } catch (error, stack) {
    unawaited(AppLog.instance?.record('library-title', error, stack));
  }
  final devices = {
    for (final peer in [...entry.peers, ...entry.shareRecipients])
      peer.nodeId: peer.name,
  };
  return switch (devices.length) {
    0 => '',
    1 => 'Shared with ${devices.values.single}',
    final count => 'Shared with $count devices',
  };
}

/// The Library's title: the open place's name and who it is shared with. A tap
/// opens [actions]: the other places, Share and Delete.
class LibraryTitle extends StatefulWidget {
  const LibraryTitle({super.key, required this.entry, required this.actions});

  final VaultEntry? entry;
  final List<ListAction> Function() actions;

  @override
  State<LibraryTitle> createState() => _LibraryTitleState();
}

class _LibraryTitleState extends State<LibraryTitle> {
  Future<String>? _line;
  Object? _of;

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    if (entry == null) return const Text('Library');
    final of = (entry.id, entry.peers.length, entry.shareRecipients.length);
    if (of != _of) {
      _of = of;
      _line = sharedWith(entry);
    }
    final theme = Theme.of(context);
    return InkWell(
      key: const Key('library-place'),
      borderRadius: BorderRadius.circular(kRadiusSmall),
      onTap: () => unawaited(
        showListActions(context, title: entry.name, actions: widget.actions()),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kMinTapTarget),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    entry.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const Icon(Icons.arrow_drop_down, size: kIcon),
              ],
            ),
            FutureBuilder<String>(
              future: _line,
              builder: (context, line) => (line.data ?? '').isEmpty
                  ? const SizedBox.shrink()
                  : Text(
                      line.data!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

// Frame: library_new_thing_dialog
class NewThingDialog extends StatefulWidget {
  const NewThingDialog({super.key, this.within});

  /// The trip or project a new page goes into; null asks for a new one.
  final String? within;

  @override
  State<NewThingDialog> createState() => _NewThingDialogState();
}

class _NewThingDialogState extends State<NewThingDialog> {
  final _title = TextEditingController();
  var _kind = tripKind;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  void _create() {
    final title = _title.text.trim();
    if (title.isEmpty) return;
    Navigator.pop(context, (
      title: title,
      kind: widget.within == null ? _kind : 'note',
    ));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.within == null
          ? 'New trip or project'
          : 'New page in ${widget.within}',
    ),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          key: const Key('new-thing-title'),
          controller: _title,
          autofocus: true,
          decoration: InputDecoration(
            labelText: widget.within == null ? 'Name' : 'Title',
            border: kFieldBorder,
          ),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _create(),
        ),
        if (widget.within == null) ...[
          const SizedBox(height: kSpace16),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: tripKind, label: Text('Trip')),
              ButtonSegment(value: projectKind, label: Text('Project')),
            ],
            selected: {_kind},
            onSelectionChanged: (pick) => setState(() => _kind = pick.single),
          ),
        ],
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _title.text.trim().isEmpty ? null : _create,
        child: const Text('Create'),
      ),
    ],
  );
}

/// New trip or project, or a new page in [within]: makes the page and opens it.
Future<void> newThingPage(
  BuildContext context,
  WorkspaceController workspace, {
  required ValueChanged<String> open,
  NoteRef? within,
}) async {
  final opened = workspace.vault;
  if (opened == null) return;
  final messenger = ScaffoldMessenger.of(context);
  final asked = await showDialog<({String title, String kind})>(
    context: context,
    builder: (_) => NewThingDialog(within: within?.title),
  );
  if (asked == null || workspace.vault != opened) return;
  try {
    final result = await workspace.openOrCreatePage(
      asked.title,
      kind: asked.kind,
    );
    if (within != null && !result.existed) {
      final saved = await workspace.mutateNote(
        result.path,
        (source) => replaceNoteProperty(source, 'part_of', [
          entityLinkText(within.id, within.title),
        ]),
      );
      if (!saved) throw StateError('${asked.title} could not be saved');
    }
    await workspace.refreshIndex(updateStatus: false, always: true);
    open(result.path);
    if (result.existed) {
      final page = workspace.index?.notesByPath[result.path];
      final added =
          within == null || (page?.partOf.contains(within.id) ?? false);
      showSnackOn(
        messenger,
        'Opened existing page ${page?.title ?? asked.title}'
        '${added ? '' : '. It was not added to ${within.title}.'}',
      );
    }
  } catch (error, stack) {
    showError(messenger, 'make ${asked.title}', error, stack: stack);
  }
}

/// Deletes [thing] whole after one question, with Undo. [leave] moves the
/// editor off a page that is about to go and answers whether it could.
Future<void> deleteThing(
  BuildContext context,
  WorkspaceController workspace,
  NoteRef thing, {
  required String place,
  required String device,
  required Future<bool> Function(Set<String> doomed) leave,
}) async {
  final Vault? opened = workspace.vault;
  final index = workspace.index;
  if (opened == null || index == null) return;
  final messenger = ScaffoldMessenger.of(context);

  final ThingPlan plan;
  try {
    plan = await withProgress(
      context,
      'Counting',
      (_) => planThingDelete(opened, index.notes, thing),
    );
    if (!context.mounted || workspace.vault != opened) return;
    final yes = await confirmDeleteThing(
      context,
      thing.title,
      place: place,
      pages: plan.pages.length,
      pictures: plan.pictures,
      files: plan.files.length - plan.pictures,
      stay: plan.stay,
      linking: index.backlinksByTarget[thing.path]?.length ?? 0,
    );
    if (!yes || !context.mounted || workspace.vault != opened) return;
    if (!await leave(plan.pages.toSet())) {
      if (context.mounted) showSnack(context, 'Could not save the open page.');
      return;
    }
  } catch (error, stack) {
    showError(messenger, 'delete ${thing.title}', error, stack: stack);
    return;
  }
  if (!context.mounted) return;
  await _deleteWithUndo(context, workspace, opened, plan, device: device);
}

/// Deletes the one page [page], already asked about, with Undo. False when it
/// no longer reads [seen] or could not be deleted; the person is told why.
Future<bool> deletePageWithUndo(
  BuildContext context,
  WorkspaceController workspace,
  NoteRef page, {
  required String seen,
  required String device,
}) async {
  final Vault? opened = workspace.vault;
  if (opened == null) return false;
  return _deleteWithUndo(
    context,
    workspace,
    opened,
    ThingPlan(page, [page.path], const [], 0),
    device: device,
    seen: seen,
  );
}

/// Deletes what [plan] says and offers Undo. With [seen] only when its page
/// still reads that.
Future<bool> _deleteWithUndo(
  BuildContext context,
  WorkspaceController workspace,
  Vault opened,
  ThingPlan plan, {
  required String device,
  String? seen,
}) async {
  if (workspace.vault != opened) return false;
  final messenger = ScaffoldMessenger.of(context);
  final title = plan.thing.title;
  final paths = plan.pages.length + plan.files.length;

  Future<void> changed() async {
    if (workspace.vault != opened) return;
    await workspace.refreshIndex(updateStatus: false, always: true);
    workspace.queueCloudSync();
  }

  Future<void> undo(RemovedThing removed, [List<String>? only]) async {
    final failed = await removed.restore(only: only);
    await changed();
    if (failed.isEmpty || !messenger.mounted) return;
    showError(
      messenger,
      'put back ${failed.length} of the files of $title',
      StateError(failed.join('\n')),
      retry: () => unawaited(undo(removed, failed)),
    );
  }

  try {
    final removed = await withProgress(
      context,
      'Deleting',
      (_) => deleteThingFiles(
        opened,
        plan,
        device: device,
        deletePage: (path, now) async =>
            (seen == null || now == seen) &&
            await workspace.deleteNote(path, over: now),
      ),
    );
    // One page left the lists already, and is synced as any change.
    if (paths > 1) await changed();
    if (!context.mounted) return true;
    showUndoSnack(
      context,
      'Deleted $title · it stays in Recently deleted for '
      '$deletedKeptDays days',
      () => unawaited(undo(removed)),
      duration: const Duration(seconds: 10),
    );
    return true;
  } on ThingNotDeleted catch (error, stack) {
    await changed();
    if (error.lost.isEmpty) {
      showError(messenger, 'delete $title', error.cause, stack: stack);
    } else {
      showError(
        messenger,
        'delete $title',
        error.cause,
        stack: stack,
        retry: () => unawaited(undo(error.removed, error.lost)),
      );
    }
  } catch (error, stack) {
    showError(messenger, 'delete $title', error, stack: stack);
  }
  return false;
}
