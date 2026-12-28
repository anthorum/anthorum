// Surface: moreIncoming
import 'dart:async';
import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart'
    show
        appendDecisions,
        Decision,
        enrichKey,
        findDuplicates,
        loadDecisions,
        NoteRef,
        VaultIndex,
        VaultStorage;
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/app_section.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/dialogs.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:material_ui/material_ui.dart';

import '../../workspace_controller.dart';

/// The pages that look the same, without the groups the owner said no to.
class DuplicateGroups extends ChangeNotifier {
  DuplicateGroups(this.workspace) {
    workspace.addListener(_changed);
    loaded = _loadHidden(workspace.vault?.storage);
  }

  final WorkspaceController workspace;
  final _hidden = <String>{};

  /// Done once the answers given before are known.
  late final Future<void> loaded;
  bool _loading = true;
  bool _disposed = false;

  /// All matches of the index as it was at [_foundAt].
  List<List<NoteRef>> _found = const [];
  Object? _foundAt;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    workspace.removeListener(_changed);
    super.dispose();
  }

  Future<void> _loadHidden(VaultStorage? storage) async {
    var rows = const <Decision>[];
    if (storage != null) {
      try {
        rows = await loadDecisions(storage, includeEnrichment: false);
      } catch (error, stack) {
        // Without the answers every pair shows, also one already answered.
        unawaited(AppLog.instance?.record('duplicates', error, stack));
      }
    }
    _loading = false;
    for (final row in rows) {
      if (row.source == 'duplicate-merge' && row.action == 'rejected') {
        _hidden.add(row.item);
      }
    }
    _changed();
  }

  List<List<NoteRef>> get groups {
    final index = workspace.index;
    if (_loading || index == null) return const [];
    final revision = (index, workspace.indexRevision);
    if (_foundAt != revision) {
      _foundAt = revision;
      _found = findDuplicates(index);
    }
    return [
      for (final group in _found)
        if (!_hidden.contains(keyOf(group))) group,
    ];
  }

  static String keyOf(List<NoteRef> group) =>
      jsonEncode(group.map((n) => n.path).toList()..sort());

  /// Remembers that the pages of [key] are not the same.
  Future<void> hide(String key) async {
    final storage = workspace.vault?.storage;
    if (storage == null) return;
    final device = workspace.deviceId ?? 'unknown';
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
    _changed();
  }
}

// Frame: duplicates
/// A card for each group of pages that look the same: which one to keep, then
/// Merge or Not duplicates.
class DuplicateCards extends StatefulWidget {
  const DuplicateCards({super.key, required this.duplicates});
  final DuplicateGroups duplicates;

  @override
  State<DuplicateCards> createState() => _DuplicateCardsState();
}

class _DuplicateCardsState extends State<DuplicateCards> {
  final Map<String, String> _selected = {};
  bool _busy = false;

  WorkspaceController get _workspace => widget.duplicates.workspace;

  Future<void> _hide(String key) async {
    setState(() => _busy = true);
    try {
      await widget.duplicates.hide(key);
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
        final preview = await _workspace.previewDuplicateMerge(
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
            : await _workspace.previewDuplicateMerge(survivor.path, loser.path);
        for (final entry in preview.before.entries) {
          if (expected[entry.key] != entry.value) {
            throw StateError('A page changed. Preview the merge again.');
          }
        }
        await _workspace.mergeDuplicate(preview);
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
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.duplicates,
    builder: (context, _) {
      final index = _workspace.index;
      final groups = widget.duplicates.groups;
      if (index == null || groups.isEmpty) {
        return const SliverToBoxAdapter(child: SizedBox.shrink());
      }
      return SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: kSpace12),
        sliver: SliverList.builder(
          itemCount: groups.length + 1,
          itemBuilder: (context, i) => i == 0
              ? const AppSectionHeader(title: 'Duplicates')
              : _card(index, groups[i - 1]),
        ),
      );
    },
  );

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
    final key = DuplicateGroups.keyOf(group);
    final selected = group.reduce((a, b) {
      if (_selected[key] == a.path) return a;
      if (_selected[key] == b.path) return b;
      if (links(a) != links(b)) return links(a) > links(b) ? a : b;
      return (a.modifiedMillis ?? 0) >= (b.modifiedMillis ?? 0) ? a : b;
    });
    final canHide = !_busy && _workspace.vault != null;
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
