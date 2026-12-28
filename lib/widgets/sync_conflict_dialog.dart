// Surface: settingsSync
import 'dart:async';

import 'package:anthorum_core/anthorum_core.dart' show sizeInWords;
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:material_ui/material_ui.dart';

import '../nextcloud_sync.dart';
import '../nextcloud_sync/conflict_choice.dart';
import '../nextcloud_sync/conflict_merge.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/ds/page_header.dart';
import 'package:anthorum_ui/ds/unsaved_guard.dart';

/// What the person decided. [text] is set only for
/// [SyncConflictResolution.merge].
typedef ConflictDecision = ({SyncConflictResolution resolution, String? text});

// Frame: sync_conflict_resolve, sync_conflict_resolve_peer
// Frame: sync_conflict_deleted
/// Full-screen view of one sync conflict.
///
/// Two texts are shown as one page: the lines both copies have, and between
/// them the lines only one copy has, each kept unless it is unticked. When one
/// side is deleted or the file is not text, the person picks a side.
///
/// Pops a [ConflictDecision], or null when closed without saving.
class SyncConflictDialog extends StatefulWidget {
  const SyncConflictDialog({
    super.key,
    required this.path,
    required this.localText,
    required this.remoteText,
    required this.localBytes,
    required this.remoteBytes,
    required this.remoteExists,
    required this.readsAsPage,
    this.localTime,
    this.remoteTime,
    this.remoteName = 'Nextcloud',
  });

  final String path;

  /// Null when that side is deleted or not text.
  final String? localText;
  final String? remoteText;

  /// Byte length of each side, or null when that side is deleted.
  final int? localBytes;
  final int? remoteBytes;
  final bool remoteExists;

  /// Whether Typst can read a text as this page. Asked before a joined or
  /// edited `.typ` text is saved.
  final Future<bool> Function(String text) readsAsPage;

  /// When each side was last changed, when known.
  final DateTime? localTime;
  final DateTime? remoteTime;

  /// The other side: Nextcloud, or a paired device's name.
  final String remoteName;

  @override
  State<SyncConflictDialog> createState() => _SyncConflictDialogState();
}

class _SyncConflictDialogState extends State<SyncConflictDialog> {
  late final bool _texts =
      widget.localText != null && widget.remoteText != null;
  late final List<ConflictBlock> _blocks = _texts
      ? conflictBlocks(widget.localText!, widget.remoteText!)
      : const [];
  final _unticked = <int>{};
  final _opened = <int>{};
  final _edited = TextEditingController();
  bool _editing = false;

  /// What the ticked blocks give.
  late String _merged = _merge();

  /// While the text to save is being checked.
  bool _checking = false;

  /// The text that turned out not to be a readable page.
  String? _refused;

  /// The text that could not be checked. It can be tried again.
  String? _unchecked;

  /// The side picked when the copies can't be shown line by line. Nothing is
  /// picked beforehand: a choice here can lose something.
  SyncConflictResolution? _picked;

  bool get _isPage => widget.path.endsWith('.typ');

  String get _noun => _isPage ? 'page' : 'file';

  String _merge() => mergeConflictBlocks(
    _blocks,
    unticked: _unticked,
    remoteName: _isPage ? widget.remoteName : null,
  );

  /// Null when it could not be checked.
  Future<bool?> _reads(String text) async {
    try {
      return await widget.readsAsPage(text);
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('check a merged page', error, stack));
      return null;
    }
  }

  Future<void> _save(SyncConflictResolution resolution, String text) async {
    final merging = resolution == SyncConflictResolution.merge;
    if (merging && _isPage) {
      setState(() => _checking = true);
      // A page that was unreadable before may stay so.
      final started = _merged == widget.remoteText
          ? widget.remoteText!
          : widget.localText!;
      // Not checked is not safe.
      final reads = await _reads(text);
      final before = reads == false ? await _reads(started) : null;
      final fine = reads == true || before == false;
      if (!mounted) return;
      setState(() {
        _checking = false;
        _unchecked = reads == null || reads == false && before == null
            ? text
            : null;
        if (!fine && _unchecked == null) _refused = text;
      });
      // Closed, or changed again, while it was checked.
      if (!fine ||
          ModalRoute.of(context)?.isCurrent == false ||
          text != (_editing ? _edited.text : _merged)) {
        return;
      }
    }
    Navigator.pop<ConflictDecision>(context, (
      resolution: resolution,
      text: merging ? text : null,
    ));
  }

  @override
  void dispose() {
    _edited.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final name = conflictPageName(widget.path);
    final deleted = widget.localBytes == null || !widget.remoteExists;
    return Dialog.fullscreen(
      child: UnsavedGuard(
        unsaved: () => _editing && _edited.text != _merged,
        child: Scaffold(
          appBar: AppBar(
            title: BarTitle(
              deleted ? '$name, keep or delete?' : '$name, two versions',
            ),
            leading: IconButton(
              tooltip: 'Close',
              onPressed: () => Navigator.maybePop(context),
              icon: const Icon(AppIcons.close),
            ),
          ),
          body: _texts ? _textBody(context) : _choiceBody(context, deleted),
          bottomNavigationBar: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(kSpace12),
              child: _texts ? _textAction(context) : _choiceAction(context),
            ),
          ),
        ),
      ),
    );
  }

  // Two texts.

  Widget _textBody(BuildContext context) {
    final merged = _merged;
    final changed = _blocks.any((block) => block.side != ConflictSide.both);
    final intro = Padding(
      padding: const EdgeInsets.only(bottom: kSpace8),
      child: Text(
        changed
            ? 'This $_noun changed here and on ${widget.remoteName}. '
                  '${_editing ? 'Only the text below is kept.' : 'Everything is kept unless you untick it.'}'
            : 'Both copies are the same.',
        style: Theme.of(context).textTheme.bodyMedium,
      ),
    );
    if (_editing) {
      return ListView(
        padding: const EdgeInsets.all(kSpace16),
        children: [
          intro,
          TextField(
            controller: _edited,
            minLines: 12,
            maxLines: null,
            style: const TextStyle(
              fontFamily: kMonoFontFamily,
              fontFamilyFallback: kMonoFontFallback,
            ),
            decoration: const InputDecoration(
              border: kFieldBorder,
              labelText: 'Text to keep',
              alignLabelWithHint: true,
            ),
            onChanged: (_) => setState(() {}),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              // Going back to the ticks would drop what was typed.
              onPressed: _edited.text == merged
                  ? () => setState(() => _editing = false)
                  : null,
              child: const Text('Choose lines instead'),
            ),
          ),
        ],
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(kSpace16),
      itemCount: _blocks.length + 2,
      itemBuilder: (context, index) {
        if (index == 0) return intro;
        if (index <= _blocks.length) return _block(context, index - 1);
        return Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => setState(() {
              _edited.text = merged;
              _editing = true;
            }),
            child: const Text('Edit the text myself'),
          ),
        );
      },
    );
  }

  Widget _block(BuildContext context, int index) {
    final theme = Theme.of(context);
    final grey = theme.colorScheme.onSurfaceVariant;
    final greyBody = theme.textTheme.bodyMedium?.copyWith(color: grey);
    final block = _blocks[index];
    final text = _shown(block.text);
    final count = block.lineCount;
    if (block.side == ConflictSide.both) {
      final open = _opened.contains(index);
      return ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(
          count == 1 ? '1 line the same' : '$count lines the same',
          style: greyBody,
        ),
        subtitle: open ? Text(text, style: greyBody) : null,
        trailing: Icon(open ? AppIcons.collapse : AppIcons.expand),
        onTap: () =>
            setState(() => open ? _opened.remove(index) : _opened.add(index)),
      );
    }
    final local = block.side == ConflictSide.local;
    return CheckboxListTile(
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      isThreeLine: true,
      value: !_unticked.contains(index),
      onChanged: (keep) => setState(() {
        keep! ? _unticked.remove(index) : _unticked.add(index);
        _merged = _merge();
      }),
      title: Text(
        [
          local ? 'Only on this device' : 'Only from ${widget.remoteName}',
          ?_time(local ? widget.localTime : widget.remoteTime),
        ].join(' · '),
        style: theme.textTheme.labelMedium?.copyWith(color: grey),
      ),
      subtitle: Text(
        text.trim().isNotEmpty
            ? text
            : count == 1
            ? 'An empty line'
            : '$count empty lines',
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurface,
        ),
      ),
    );
  }

  Widget _textAction(BuildContext context) {
    final local = widget.localText!, remote = widget.remoteText!;
    final merged = _merged;
    final text = _editing ? _edited.text : merged;
    final resolution = resolutionForText(text, local: local, remote: remote);
    final merging = resolution == SyncConflictResolution.merge;
    final problem = !merging
        ? null
        // The sync refuses to write an empty merge.
        : text.trim().isEmpty
        ? 'Nothing is left to save.'
        : mergeBreaksJson(widget.path, text, local: local, remote: remote)
        ? 'The two versions do not work together in this file. '
              'Keep only one side.'
        : text == _refused
        ? "These two versions can't be joined safely. Nothing was changed. "
              'Keep one side, or edit the text yourself.'
        : null;
    final notice =
        problem ??
        (merging && text == _unchecked
            ? 'The page could not be checked, so nothing was saved. '
                  'Try again, or keep one side.'
            : null);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (notice != null)
          Padding(
            padding: const EdgeInsets.only(bottom: kSpace8),
            child: Text(
              notice,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        FilledButton.icon(
          onPressed: problem != null || _checking
              ? null
              : () => _save(resolution, text),
          icon: const Icon(AppIcons.accept),
          label: Text(
            _unticked.isEmpty && text == merged
                ? 'Keep both'
                : 'Save this version',
          ),
        ),
      ],
    );
  }

  // One side is deleted, or the file is not text.

  Widget _choiceBody(BuildContext context, bool deleted) {
    final here = widget.localBytes != null;
    final there = widget.remoteExists;
    final remote = widget.remoteName;
    final hereDetails = _details(widget.localBytes, widget.localTime);
    final thereDetails = _details(widget.remoteBytes, widget.remoteTime);
    Widget option(
      SyncConflictResolution value,
      String title,
      String effect,
      String details,
    ) => RadioListTile<SyncConflictResolution>(
      contentPadding: EdgeInsets.zero,
      value: value,
      title: Text(title),
      subtitle: Text(details.isEmpty ? effect : '$effect\n$details'),
    );
    return ListView(
      padding: const EdgeInsets.all(kSpace16),
      children: [
        Text(
          !deleted
              ? 'This $_noun changed here and on $remote. '
                    'Only one version can be kept.'
              : here
              ? 'This $_noun was deleted on $remote and changed here.'
              : 'This $_noun was deleted here and changed on $remote.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: kSpace8),
        RadioGroup<SyncConflictResolution>(
          groupValue: _picked,
          onChanged: (next) => setState(() => _picked = next),
          child: Column(
            children: [
              here
                  ? option(
                      SyncConflictResolution.keepLocal,
                      "Keep this device's $_noun",
                      there
                          ? 'The version on $remote is lost'
                          : 'It goes back to $remote',
                      hereDetails,
                    )
                  : option(
                      SyncConflictResolution.keepLocal,
                      'Delete the $_noun on $remote too',
                      'What was changed there is lost',
                      thereDetails,
                    ),
              there
                  ? option(
                      SyncConflictResolution.keepRemote,
                      'Keep the $_noun from $remote',
                      here
                          ? 'The version on this device is lost'
                          : 'It comes back to this device',
                      thereDetails,
                    )
                  : option(
                      SyncConflictResolution.keepRemote,
                      'Delete the $_noun here too',
                      'What was changed here is lost',
                      hereDetails,
                    ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _choiceAction(BuildContext context) {
    final picked = _picked;
    final deletes = switch (picked) {
      SyncConflictResolution.keepLocal => widget.localBytes == null,
      SyncConflictResolution.keepRemote => !widget.remoteExists,
      _ => false,
    };
    final colors = Theme.of(context).colorScheme;
    return FilledButton.icon(
      style: deletes
          ? FilledButton.styleFrom(
              backgroundColor: colors.error,
              foregroundColor: colors.onError,
            )
          : null,
      onPressed: picked == null
          ? null
          : () => Navigator.pop<ConflictDecision>(context, (
              resolution: picked,
              text: null,
            )),
      icon: Icon(deletes ? AppIcons.delete : AppIcons.accept),
      label: Text(
        picked == null
            ? 'Choose what to keep'
            : deletes
            ? 'Delete the $_noun'
            : 'Save this version',
      ),
    );
  }

  /// "12 KB · 10 Dec 10:12", as far as it is known.
  static String _details(int? bytes, DateTime? time) =>
      [if (bytes != null) sizeInWords(bytes), ?_time(time)].join(' · ');

  static String? _time(DateTime? time) =>
      time == null ? null : shortStamp(time.toIso8601String());

  /// A block without its last line ending, which would show as an empty line.
  static String _shown(String text) {
    final lines = text.replaceAll('\r\n', '\n');
    return lines.endsWith('\n') ? lines.substring(0, lines.length - 1) : lines;
  }
}
