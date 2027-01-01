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
// Frame: sync_conflict_deleted, sync_conflict_differences
/// Full-screen view of one sync conflict.
///
/// Two texts are two cards: which device, when, and how much differs. The
/// newer one is the main button, so one tap answers. The differences open only
/// when asked for, one row per place, and a tap takes the other side there.
/// When one side is deleted or the file is not text, the person picks a side.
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
    this.title,
  });

  /// The page's own title; else the file's name stands for it.
  final String? title;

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

  /// The other side is the newer one, or nobody knows which is.
  late final bool _remoteNewer =
      widget.localTime == null ||
      widget.remoteTime == null ||
      !widget.localTime!.isAfter(widget.remoteTime!);

  /// The blocks left out. At first all of the older side's, so the text to
  /// save is the newer copy as it is.
  late final _unticked = <int>{
    for (final (index, block) in _blocks.indexed)
      if (block.side ==
          (_remoteNewer ? ConflictSide.local : ConflictSide.remote))
        index,
  };
  late final List<ConflictPlace> _places = conflictPlaces(_blocks);

  /// The differences are open.
  bool _looking = false;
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
    final name = widget.title ?? conflictPageName(widget.path);
    final deleted = widget.localBytes == null || !widget.remoteExists;
    final count = _places.length;
    return Dialog.fullscreen(
      child: UnsavedGuard(
        unsaved: () => _editing && _edited.text != _merged,
        child: Scaffold(
          appBar: AppBar(
            title: BarTitle(
              deleted
                  ? '$name, keep or delete?'
                  : _looking
                  ? (count == 1 ? '1 difference' : '$count differences')
                  : _texts
                  ? name
                  : '$name, two versions',
            ),
            leading: _looking && !_editing
                ? BackButton(onPressed: () => setState(() => _looking = false))
                : IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.maybePop(context),
                    icon: const Icon(AppIcons.close),
                  ),
          ),
          body: !_texts
              ? _choiceBody(context, deleted)
              : _looking
              ? _textBody(context)
              : _cardsBody(context),
          bottomNavigationBar: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(kSpace12),
              child: !_texts
                  ? _choiceAction(context)
                  : _looking
                  ? _textAction(context)
                  : _cardsAction(context),
            ),
          ),
        ),
      ),
    );
  }

  // Two texts.

  /// The other side, as a card names it.
  String get _other => widget.remoteName.endsWith('.local')
      ? widget.remoteName.substring(0, widget.remoteName.length - 6)
      : widget.remoteName;

  /// [_other] as a card's title, which starts with a capital.
  String get _otherTitle =>
      _other.isEmpty ? _other : _other[0].toUpperCase() + _other.substring(1);

  Widget _cardsBody(BuildContext context) {
    final theme = Theme.of(context);
    final grey = theme.colorScheme.onSurfaceVariant;
    final count = _places.length;
    final differ = count == 1 ? '1 place differs' : '$count places differ';
    final first = _places.isEmpty ? null : _places.first;
    Widget card(bool remote) {
      final newer = remote == _remoteNewer;
      final marked =
          newer && widget.localTime != null && widget.remoteTime != null;
      // Where one text stands for the other, only what differs in it.
      final words = first?.local != null && first?.remote != null
          ? readableChange(_shown(first!.localText), _shown(first.remoteText))
          : null;
      final sample = words != null
          ? '${words.before}${remote ? words.fresh : words.old}${words.after}'
          : first == null
          ? ''
          : readableLine(_shown(remote ? first.remoteText : first.localText));
      final details = [
        ?_time(remote ? widget.remoteTime : widget.localTime),
        if (newer) differ,
      ].join(' · ');
      return Card(
        margin: const EdgeInsets.only(top: kSpace8),
        child: Padding(
          padding: const EdgeInsets.all(kSpace16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                [
                  remote ? _otherTitle : 'This device',
                  if (marked) 'newer',
                ].join(' · '),
                style: theme.textTheme.titleMedium,
              ),
              if (details.isNotEmpty)
                Text(
                  details,
                  style: theme.textTheme.bodySmall?.copyWith(color: grey),
                ),
              if (sample.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: kSpace8),
                  child: Text(
                    sample,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
            ],
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.all(kSpace16),
      children: [
        Text(
          count == 0
              ? 'Both copies are the same.'
              : 'This $_noun changed in two places. Which one do you want?',
          style: theme.textTheme.bodyMedium,
        ),
        card(_remoteNewer),
        card(!_remoteNewer),
        if (count > 0)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => setState(() => _looking = true),
              child: Text(
                count == 1
                    ? 'Show the difference'
                    : 'Show the $count differences',
              ),
            ),
          ),
      ],
    );
  }

  Widget _cardsAction(BuildContext context) {
    void keep(bool remote) => Navigator.pop<ConflictDecision>(context, (
      resolution: remote
          ? SyncConflictResolution.keepRemote
          : SyncConflictResolution.keepLocal,
      text: null,
    ));
    String label(bool remote) =>
        remote ? 'Keep the one from $_other' : 'Keep the one on this device';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: kSpace8),
          child: Text(
            'Nothing is lost: the other copy stays in Older versions.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        FilledButton(
          onPressed: () => keep(_remoteNewer),
          child: Text(label(_remoteNewer)),
        ),
        TextButton(
          onPressed: () => keep(!_remoteNewer),
          child: Text('${label(!_remoteNewer)} instead'),
        ),
      ],
    );
  }

  // The differences.

  Widget _textBody(BuildContext context) {
    final merged = _merged;
    if (_editing) {
      return ListView(
        padding: const EdgeInsets.all(kSpace16),
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: kSpace8),
            child: Text(
              'Only the text below is kept.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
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
              // Going back to the rows would drop what was typed.
              onPressed: _edited.text == merged
                  ? () => setState(() => _editing = false)
                  : null,
              child: const Text('Choose by place instead'),
            ),
          ),
        ],
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(kSpace16),
      itemCount: _places.length + 2,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: kSpace8),
            child: Text(
              'Tap a row to switch which version is kept there.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          );
        }
        if (index <= _places.length) return _place(context, _places[index - 1]);
        return Wrap(
          children: [
            if (_unticked.isNotEmpty)
              TextButton(
                onPressed: () => setState(() {
                  _unticked.clear();
                  _merged = _merge();
                }),
                child: const Text('Keep everything from both'),
              ),
            TextButton(
              onPressed: () => setState(() {
                _edited.text = merged;
                _editing = true;
              }),
              child: const Text('Edit the text myself'),
            ),
          ],
        );
      },
    );
  }

  Widget _place(BuildContext context, ConflictPlace place) {
    final theme = Theme.of(context);
    final grey = theme.colorScheme.onSurfaceVariant;
    final label = theme.textTheme.labelMedium?.copyWith(color: grey);
    final local = place.local, remote = place.remote;
    void change(void Function() how) => setState(() {
      how();
      _merged = _merge();
    });
    if (local != null && remote != null) {
      // One of the two is in and the other out, or both are in.
      final takesRemote = !_unticked.contains(remote);
      final both = takesRemote && !_unticked.contains(local);
      final words = readableChange(
        _shown(takesRemote ? place.localText : place.remoteText),
        _shown(takesRemote ? place.remoteText : place.localText),
      );
      return ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(
          both
              ? 'Both kept'
              : takesRemote
              ? 'From $_other · kept'
              : 'From this device · kept',
          style: label,
        ),
        subtitle: Text.rich(
          TextSpan(
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurface,
            ),
            children: [
              TextSpan(text: words.before),
              if (words.old.isNotEmpty)
                TextSpan(
                  text: words.old,
                  // Struck through only when it is left out.
                  style: both
                      ? const TextStyle(fontWeight: FontWeight.w700)
                      : TextStyle(
                          color: grey,
                          decoration: TextDecoration.lineThrough,
                        ),
                ),
              if (words.old.isNotEmpty && words.fresh.isNotEmpty)
                TextSpan(text: both ? ' and ' : ' '),
              TextSpan(
                text: words.fresh,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              TextSpan(text: words.after),
            ],
          ),
        ),
        onTap: () => change(() {
          // From both kept, the first tap takes the other side alone.
          _unticked
            ..remove(takesRemote && !both ? local : remote)
            ..add(takesRemote && !both ? remote : local);
        }),
      );
    }
    final index = (local ?? remote)!;
    final kept = !_unticked.contains(index);
    final text = _shown(_blocks[index].text);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(
        [
          local != null ? 'Only on this device' : 'Only from $_other',
          kept ? 'kept' : 'left out',
        ].join(' · '),
        style: label,
      ),
      subtitle: Text(
        text.trim().isEmpty ? 'Empty lines' : readableLine(text),
        style: theme.textTheme.bodyMedium?.copyWith(
          color: kept ? theme.colorScheme.onSurface : grey,
          decoration: kept ? null : TextDecoration.lineThrough,
        ),
      ),
      onTap: () =>
          change(() => kept ? _unticked.add(index) : _unticked.remove(index)),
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
          label: const Text('Save this version'),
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
