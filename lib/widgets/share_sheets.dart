// Surface: shares
import 'dart:async';
import 'dart:convert';

import 'package:anthorum_ui/ds/guarded.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        ShareRecord,
        ShareSelect,
        ShareSpaceRecord,
        shareAiHelpKey,
        shareReadsScreenshots;

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/error_text.dart';
import '../share_spaces.dart' show SharePreview, sharedSpaceSubtitle;
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_section.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum_ui/ds/remove_asks.dart';
import 'package:anthorum_ui/ds/snack.dart';

/// Says why [doing] failed. A [StateError] of the sharing code carries a
/// reason written for the reader ("A newer version is already installed").
void showShareError(
  BuildContext context,
  String doing,
  Object error, {
  VoidCallback? retry,
}) => error is StateError
    ? showSnack(context, error.message)
    : showError(ScaffoldMessenger.of(context), doing, error, retry: retry);

/// What came of sending [total] files to [name]'s device.
String screenshotsSentText(int sent, int total, String name) => sent == 0
    ? 'Nothing sent: only pictures and recordings up to 20 MB'
    : sent < total
    ? 'Sent $sent of $total: only pictures and recordings up to 20 MB go'
    : 'Sent $sent to $name; pages arrive with Check for updates';

// Frame: shares_sheet, shares_sheet_space
/// Shares the vault keeps (docs/sharing.md): one row per share, then new ones.
class SharesSheet extends StatelessWidget {
  const SharesSheet({
    super.key,
    required this.shares,
    required this.onOpen,
    required this.onNew,
    this.onNewFamily,
    this.space,
    this.liveSource,
    this.onLive,
    this.onSendScreenshots,
    this.sendNewScreenshots = false,
    this.onSendNewScreenshotsChanged,
    this.liveDevices = const {},
    this.reviewNotes = 0,
    this.onSendReview,
  });

  final List<ShareRecord> shares;
  final ValueChanged<ShareRecord> onOpen;
  final VoidCallback onNew;

  /// Shown when the vault has a family tree.
  final VoidCallback? onNewFamily;

  /// Set when the open vault is a shared space: the sheet then offers only
  /// its live updates, joined from [liveSource] (the owner's device) or not.
  final ShareSpaceRecord? space;
  final String? liveSource;
  final VoidCallback? onLive;

  /// Shared space on live updates: sends screenshots to the owner's AI
  /// (decision 0059). Hidden until live updates are joined.
  final VoidCallback? onSendScreenshots;

  /// Android: new screenshots go to the owner's AI by themselves, on Wi-Fi,
  /// whenever the space checks for updates (AIP.7b).
  final bool sendNewScreenshots;

  /// Returns the value that stuck (false when photo access was refused).
  final Future<bool> Function(bool)? onSendNewScreenshotsChanged;

  /// Devices on live updates, by share id.
  final Map<String, int> liveDevices;

  /// Shared space only: notes the reader reviewed, and the action that
  /// sends them back to the owner as a `.anthorumreview` (RT.4).
  final int reviewNotes;
  final VoidCallback? onSendReview;

  static String subtitle(ShareRecord share, {int live = 0}) => [
    share.version == 0 ? 'Not sent yet' : 'Version ${share.version}',
    share.password ? 'passphrase' : 'no passphrase',
    if (live > 0) 'live on $live ${live == 1 ? 'device' : 'devices'}',
  ].join(' · ');

  @override
  Widget build(BuildContext context) {
    final space = this.space;
    if (space != null) {
      final owner = space.owner.isEmpty ? 'the sender' : space.owner;
      final source = liveSource;
      return AppSheet(
        title: space.name,
        subtitle: sharedSpaceSubtitle(space),
        children: [
          AppTile(
            icon: source == null ? Icons.cell_tower : Icons.refresh,
            title: source == null ? 'Get live updates' : 'Check for updates',
            subtitle: source == null
                ? 'Type the code from $owner\'s device'
                : 'From $source',
            onTap: () {
              Navigator.pop(context);
              onLive?.call();
            },
          ),
          if (source != null && onSendScreenshots != null)
            AppTile(
              icon: Icons.add_photo_alternate_outlined,
              title: 'Send pictures or recordings',
              subtitle:
                  '$owner can see them. Their AI writes pages that come back here',
              onTap: () {
                Navigator.pop(context);
                onSendScreenshots?.call();
              },
            ),
          if (source != null && onSendNewScreenshotsChanged != null)
            _SendNewSwitch(
              value: sendNewScreenshots,
              onChanged: onSendNewScreenshotsChanged!,
            ),
          if (onSendReview != null && reviewNotes > 0)
            AppTile(
              icon: Icons.rate_review_outlined,
              title: 'Send review back',
              subtitle:
                  '$reviewNotes reviewed ${reviewNotes == 1 ? 'page' : 'pages'}, as a file for $owner',
              onTap: () {
                Navigator.pop(context);
                onSendReview!();
              },
            ),
        ],
      );
    }
    return _owner(context);
  }

  Widget _owner(BuildContext context) => AppSheet(
    title: 'Shares',
    subtitle: 'Send pages to people who open them in Anthorum',
    children: [
      for (final share in shares)
        AppTile(
          icon: Icons.share_outlined,
          title: share.name,
          subtitle: subtitle(share, live: liveDevices[share.id] ?? 0),
          onTap: () {
            Navigator.pop(context);
            onOpen(share);
          },
        ),
      if (onNewFamily != null)
        AppTile(
          icon: Icons.family_restroom,
          title: 'Share the family tree',
          subtitle: 'Everyone tagged family-tree, with the tree',
          onTap: () {
            Navigator.pop(context);
            onNewFamily!();
          },
        ),
      AppTile(
        icon: Icons.add,
        title: 'New share',
        subtitle: 'Pages with a tag, such as a class',
        onTap: () {
          Navigator.pop(context);
          onNew();
        },
      ),
    ],
  );
}

enum ShareEditAction { save, send, invite, remove }

/// What the editor returns: save only, save and send a file, or save and
/// invite a device to live updates.
typedef ShareEditResult = ({ShareRecord record, ShareEditAction action});

// Frame: share_editor
/// One share: name, which notes, passphrase and living-people switches, and
/// what would leave the vault, counted before anything is sent.
class ShareEditorSheet extends StatefulWidget {
  const ShareEditorSheet({
    super.key,
    required this.initial,
    required this.preview,
    this.devices = const [],
    this.onRemoveDevice,
    this.canRemove = false,
  });

  final ShareRecord initial;
  final Future<SharePreview> Function(ShareRecord record) preview;

  /// Devices on this share's live updates, and what takes one off.
  final List<({String id, String name})> devices;
  final Future<void> Function(String id)? onRemoveDevice;

  /// A saved share offers Remove share (a new one has nothing to remove).
  final bool canRemove;

  @override
  State<ShareEditorSheet> createState() => _ShareEditorSheetState();
}

class _ShareEditorSheetState extends State<ShareEditorSheet> {
  late final _name = TextEditingController(text: widget.initial.name);
  late final _from = TextEditingController(text: widget.initial.from);
  late final _tags = TextEditingController(
    text: widget.initial.select.tags.join(', '),
  );
  late bool _password = widget.initial.password;
  late bool _livingFull = !widget.initial.limitsLiving;
  late bool _readsScreenshots = shareReadsScreenshots(widget.initial.extra);
  late final _devices = [...widget.devices];
  SharePreview? _preview;

  /// The choices [_preview] was made for. Nothing leaves while they differ
  /// from what the sheet shows now.
  String? _previewOf;
  Timer? _typing;
  int _request = 0;

  /// Send file makes the preview once more before anything leaves.
  bool _checking = false;
  bool _listChanged = false;

  /// Why the last preview could not be made.
  String? _failed;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _typing?.cancel();
    _name.dispose();
    _from.dispose();
    _tags.dispose();
    super.dispose();
  }

  ShareRecord get _record {
    final json = widget.initial.toJson();
    final select = widget.initial.select;
    return ShareRecord.fromJson({
      ...json,
      'name': _name.text.trim().isEmpty
          ? widget.initial.name
          : _name.text.trim(),
      'from': _from.text.trim(),
      'select': ShareSelect(
        tags: [
          for (final t in _tags.text.split(','))
            if (t.trim().isNotEmpty) t.trim().replaceFirst('#', ''),
        ],
        kinds: select.kinds,
        idPrefixes: select.idPrefixes,
        paths: select.paths,
      ).toJson(),
      'password': _password,
      'living': _livingFull ? 'full' : 'limited',
      shareAiHelpKey: [
        for (final help
            in (json[shareAiHelpKey] as List?)?.whereType<String>() ??
                const <String>[])
          if (help != 'screenshots') help,
        if (_readsScreenshots) 'screenshots',
      ],
    });
  }

  /// The choices that decide what leaves; the names do not.
  static String _choices(ShareRecord record) =>
      jsonEncode([record.select.toJson(), record.living, record.password]);

  Future<void> _refresh() async {
    _typing?.cancel();
    final record = _record;
    final request = ++_request;
    SharePreview? preview;
    String? failed;
    try {
      preview = await widget.preview(record);
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('share preview', error, stack));
      failed = errorText(error, doing: 'work out what leaves');
    }
    if (mounted && request == _request) {
      setState(() {
        if (_previewOf != _choices(record)) _listChanged = false;
        _preview = preview;
        _failed = failed;
        _previewOf = _choices(record);
      });
    }
  }

  /// Sends only when the list made now is the one [shown].
  Future<void> _send(SharePreview shown) async {
    setState(() {
      _checking = true;
      _listChanged = false;
    });
    final request = _request + 1;
    await _refresh();
    if (!mounted) return;
    setState(() => _checking = false);
    final now = _previewOf == _choices(_record) ? _preview : null;
    // Closed meanwhile, or the choices changed: nothing is sent.
    if (now == null ||
        request != _request ||
        !(ModalRoute.of(context)?.isCurrent ?? false)) {
      return;
    }
    if (now.fingerprint != shown.fingerprint) {
      setState(() => _listChanged = true);
      return;
    }
    Navigator.pop(context, (record: _record, action: ShareEditAction.send));
  }

  void _tagsChanged(String _) {
    setState(() {});
    _typing?.cancel();
    _typing = Timer(const Duration(milliseconds: 400), _refresh);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final current = _previewOf == _choices(_record);
    final preview = current ? _preview : null;
    final failed = current ? _failed : null;
    return AppSheet(
      title: 'Share',
      // Both actions stay on the title row, above the fold on a phone.
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextButton(
            // Devices on live updates get what is saved.
            onPressed: preview == null && _devices.isNotEmpty
                ? null
                : () => Navigator.pop(context, (
                    record: _record,
                    action: ShareEditAction.save,
                  )),
            child: const Text('Save'),
          ),
          const SizedBox(width: kSpace8),
          FilledButton(
            onPressed:
                preview == null || preview.plan.notes.isEmpty || _checking
                ? null
                : () => _send(preview),
            child: const Text('Send file'),
          ),
        ],
      ),
      children: [
        TextField(
          controller: _name,
          decoration: const InputDecoration(
            labelText: 'Name',
            border: kFieldBorder,
          ),
        ),
        const SizedBox(height: kSpace16),
        TextField(
          controller: _from,
          decoration: const InputDecoration(
            labelText: 'From',
            hintText: 'Your name, as they see it',
            border: kFieldBorder,
          ),
        ),
        const SizedBox(height: kSpace16),
        TextField(
          controller: _tags,
          decoration: const InputDecoration(
            labelText: 'Pages tagged',
            border: kFieldBorder,
          ),
          onChanged: _tagsChanged,
          onSubmitted: (_) => _refresh(),
          onEditingComplete: _refresh,
        ),
        const SizedBox(height: kSpace8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Passphrase'),
          subtitle: const Text('People type a passphrase you tell them'),
          value: _password,
          onChanged: (value) {
            setState(() => _password = value);
            _refresh();
          },
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Living people in full'),
          subtitle: const Text('Off: name and birth year only'),
          value: _livingFull,
          onChanged: (value) {
            setState(() => _livingFull = value);
            _refresh();
          },
        ),
        AppTile(
          icon: Icons.cell_tower,
          title: 'Live updates',
          subtitle: switch (_devices.length) {
            0 => 'Invite a device with a code',
            1 => '1 device · invite another with a code',
            final n => '$n devices · invite another with a code',
          },
          enabled: preview != null && preview.plan.notes.isNotEmpty,
          onTap: () => Navigator.pop(context, (
            record: _record,
            action: ShareEditAction.invite,
          )),
        ),
        if (widget.onRemoveDevice case final remove?)
          for (final device in _devices)
            AppTile(
              icon: Icons.smartphone,
              title: device.name,
              subtitle: 'Tap to remove it from this share',
              onTap: () async {
                if (!await confirmRemoveShareDevice(context, device.name)) {
                  return;
                }
                if (!context.mounted) return;
                final gone = await guarded(
                  context,
                  'remove the device',
                  () async {
                    await remove(device.id);
                    return true;
                  },
                );
                if (gone && mounted) setState(() => _devices.remove(device));
              },
            ),
        // Family AI (decision 0059): what live recipients send is read
        // by this vault's AI and comes back to them as notes.
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Read their pictures and recordings'),
          subtitle: const Text('With your AI; pages go back to them'),
          value: _readsScreenshots,
          onChanged: (value) => setState(() => _readsScreenshots = value),
        ),
        AppSection(
          title: 'What leaves',
          children: [
            if (failed != null) ...[
              _Line(failed, color: theme.colorScheme.error),
              AppTile(
                icon: Icons.refresh,
                title: 'Try again',
                onTap: () {
                  setState(() => _previewOf = null);
                  _refresh();
                },
              ),
            ] else if (preview == null)
              const Padding(
                padding: EdgeInsets.all(kSpace8),
                child: LinearProgressIndicator(),
              )
            else ...[
              if (_listChanged)
                _Line(
                  'The list has changed. Check it, then send.',
                  color: theme.colorScheme.error,
                ),
              _Line(preview.contents),
              for (final line in preview.changes) _Line(line),
              for (final line in preview.warnings)
                _Line(line, color: theme.colorScheme.error),
            ],
          ],
        ),
        if (widget.canRemove)
          AppTile(
            icon: AppIcons.delete,
            title: 'Remove share',
            subtitle: 'Stops it for every device on live updates',
            onTap: () => Navigator.pop(context, (
              record: widget.initial,
              action: ShareEditAction.remove,
            )),
          ),
      ],
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.text, {this.color});
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: kSpace8, vertical: kSpace4),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: color),
    ),
  );
}

// Frame: share_passphrase
/// Shows a new passphrase once, after a locked file was made.
class SharePassphraseDialog extends StatelessWidget {
  const SharePassphraseDialog({
    super.key,
    required this.name,
    required this.passphrase,
    required this.onCopy,
  });

  final String name;
  final String passphrase;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Passphrase'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Tell it to the people you send $name to, by phone or in person. '
          'Anthorum does not keep it.',
        ),
        const SizedBox(height: kSpace16),
        SelectableText(
          passphrase,
          style: Theme.of(context).textTheme.titleMedium,
        ),
      ],
    ),
    actions: [
      TextButton(onPressed: onCopy, child: const Text('Copy')),
      FilledButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Done'),
      ),
    ],
  );
}

// Frame: share_open_passphrase
/// Asks for the passphrase of a locked share file.
class OpenSharePassphraseDialog extends StatefulWidget {
  const OpenSharePassphraseDialog({super.key, this.wrong = false});

  /// The last try did not open the file.
  final bool wrong;

  @override
  State<OpenSharePassphraseDialog> createState() =>
      _OpenSharePassphraseDialogState();
}

class _OpenSharePassphraseDialogState extends State<OpenSharePassphraseDialog> {
  final _phrase = TextEditingController();

  @override
  void dispose() {
    _phrase.dispose();
    super.dispose();
  }

  void _open() {
    final phrase = _phrase.text.trim();
    if (phrase.isNotEmpty) Navigator.pop(context, phrase);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Locked share'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Type the passphrase the sender gave you.'),
        const SizedBox(height: kSpace16),
        TextField(
          controller: _phrase,
          autofocus: true,
          decoration: InputDecoration(
            labelText: 'Passphrase',
            border: kFieldBorder,
            errorText: widget.wrong ? 'That passphrase does not open it' : null,
            errorMaxLines: 3,
          ),
          onSubmitted: (_) => _open(),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      ValueListenableBuilder(
        valueListenable: _phrase,
        builder: (_, value, _) => FilledButton(
          onPressed: value.text.trim().isEmpty ? null : _open,
          child: const Text('Open'),
        ),
      ),
    ],
  );
}

// Frame: share_invite
/// The owner's device shows a one-time code that invites a device to a
/// share's live updates.
class ShareInviteDialog extends StatelessWidget {
  const ShareInviteDialog({
    super.key,
    required this.name,
    required this.code,
    required this.onCopy,
  });

  final String name;
  final String code;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Live updates'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Send it to one person, for example in the chat where you sent '
          'the file. On their device: open $name, then Shares, Get live '
          'updates. It works once, within 10 minutes.',
        ),
        const SizedBox(height: kSpace16),
        SelectableText(code, style: Theme.of(context).textTheme.titleMedium),
      ],
    ),
    actions: [
      TextButton(onPressed: onCopy, child: const Text('Copy')),
      FilledButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Done'),
      ),
    ],
  );
}

// Frame: share_join
/// Asks a shared space's reader for the code the owner's device showed.
class JoinShareDialog extends StatefulWidget {
  const JoinShareDialog({super.key, required this.owner, this.wrong = false});

  final String owner;

  /// The last code did not work.
  final bool wrong;

  @override
  State<JoinShareDialog> createState() => _JoinShareDialogState();
}

class _JoinShareDialogState extends State<JoinShareDialog> {
  final _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _join() {
    final code = _code.text.trim();
    if (code.isNotEmpty) Navigator.pop(context, code);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Get live updates'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Paste the code ${widget.owner} sent you.'),
        const SizedBox(height: kSpace16),
        TextField(
          controller: _code,
          autofocus: true,
          decoration: InputDecoration(
            labelText: 'Code',
            border: kFieldBorder,
            errorText: widget.wrong ? 'That code did not work' : null,
          ),
          onSubmitted: (_) => _join(),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      ValueListenableBuilder(
        valueListenable: _code,
        builder: (_, value, _) => FilledButton(
          onPressed: value.text.trim().isEmpty ? null : _join,
          child: const Text('Join'),
        ),
      ),
    ],
  );
}

/// Keeps its own state so the switch moves at once; the caller saves it.
class _SendNewSwitch extends StatefulWidget {
  const _SendNewSwitch({required this.value, required this.onChanged});
  final bool value;
  final Future<bool> Function(bool) onChanged;

  @override
  State<_SendNewSwitch> createState() => _SendNewSwitchState();
}

class _SendNewSwitchState extends State<_SendNewSwitch> {
  late bool _on = widget.value;

  /// One choice at a time: Off, saved while On still waits for the photo
  /// permission, would be followed by that On.
  var _saving = false;

  @override
  Widget build(BuildContext context) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    title: const Text('Send new screenshots'),
    subtitle: const Text('By themselves, on Wi-Fi, when this space opens'),
    value: _on,
    onChanged: _saving ? null : _choose,
  );

  Future<void> _choose(bool value) async {
    setState(() {
      _on = value;
      _saving = true;
    });
    final messenger = ScaffoldMessenger.of(context);
    var kept = !value;
    try {
      kept = await widget.onChanged(value);
    } catch (error, stack) {
      showError(messenger, 'save this choice', error, stack: stack);
    }
    if (mounted) {
      setState(() {
        _on = kept;
        _saving = false;
      });
    }
  }
}
