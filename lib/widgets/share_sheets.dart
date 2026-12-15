import 'package:material_ui/material_ui.dart';
import 'package:tylog_core/tylog_core.dart' show ShareRecord, ShareSelect;

import '../share_spaces.dart' show SharePreview;
import 'constants.dart';
import 'ds/app_section.dart';
import 'ds/app_sheet.dart';
import 'ds/app_tile.dart';

/// Shares the vault keeps (docs/sharing.md): one row per share, then new ones.
class SharesSheet extends StatelessWidget {
  const SharesSheet({
    super.key,
    required this.shares,
    required this.onOpen,
    required this.onNew,
    this.onNewFamily,
  });

  final List<ShareRecord> shares;
  final ValueChanged<ShareRecord> onOpen;
  final VoidCallback onNew;

  /// Shown when the vault has a family tree.
  final VoidCallback? onNewFamily;

  static String subtitle(ShareRecord share) => [
    share.version == 0 ? 'Not sent yet' : 'Version ${share.version}',
    share.password ? 'passphrase' : 'no passphrase',
  ].join(' · ');

  @override
  Widget build(BuildContext context) => AppSheet(
    title: 'Shares',
    subtitle: 'Send notes to people who open them in TyLog',
    children: [
      for (final share in shares)
        AppTile(
          icon: Icons.share_outlined,
          title: share.name,
          subtitle: subtitle(share),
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
        subtitle: 'Notes with a tag, such as a class',
        onTap: () {
          Navigator.pop(context);
          onNew();
        },
      ),
    ],
  );
}

/// What the editor returns: save only, or save and send a file.
typedef ShareEditResult = ({ShareRecord record, bool send});

/// One share: name, which notes, passphrase and living-people switches, and
/// what would leave the vault, counted before anything is sent.
class ShareEditorSheet extends StatefulWidget {
  const ShareEditorSheet({
    super.key,
    required this.initial,
    required this.preview,
  });

  final ShareRecord initial;
  final Future<SharePreview> Function(ShareRecord record) preview;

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
  SharePreview? _preview;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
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
    });
  }

  Future<void> _refresh() async {
    final request = ++_request;
    final preview = await widget.preview(_record);
    if (mounted && request == _request) setState(() => _preview = preview);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final preview = _preview;
    return AppSheet(
      title: 'Share',
      // Both actions stay on the title row, above the fold on a phone.
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextButton(
            onPressed: () =>
                Navigator.pop(context, (record: _record, send: false)),
            child: const Text('Save'),
          ),
          const SizedBox(width: kSpace8),
          FilledButton(
            onPressed: preview == null || preview.plan.notes.isEmpty
                ? null
                : () => Navigator.pop(context, (record: _record, send: true)),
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
            labelText: 'Notes tagged',
            border: kFieldBorder,
          ),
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
        AppSection(
          title: 'What leaves',
          children: [
            if (preview == null)
              const Padding(
                padding: EdgeInsets.all(kSpace8),
                child: LinearProgressIndicator(),
              )
            else ...[
              _Line(preview.contents),
              for (final line in preview.changes) _Line(line),
              for (final line in preview.warnings)
                _Line(line, color: theme.colorScheme.error),
            ],
          ],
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
          'TyLog does not keep it.',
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
      FilledButton(onPressed: _open, child: const Text('Open')),
    ],
  );
}
