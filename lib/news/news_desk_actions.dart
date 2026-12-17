import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../widgets/app_icons.dart';
import '../widgets/constants.dart';
import '../widgets/ds/library_toolbar.dart';
import '../widgets/snack.dart';

/// News desk decisions in a record's peek (contract:
/// docs/modules/workers/news-desk.md). The record belongs to the
/// bot named in its `owner`; a decision is a new outbox file, and the peek
/// shows it as waiting until the bot writes the record again.
class NewsDeskActions extends StatefulWidget {
  const NewsDeskActions({
    super.key,
    required this.storage,
    required this.record,
    this.path,
    required this.kind,
    required this.owner,
    required this.properties,
  });

  final VaultStorage storage;
  final String record;

  /// The record's file: its draft text is shown above the buttons.
  final String? path;
  final String kind;
  final String owner;
  final Map<String, Object?> properties;

  @override
  State<NewsDeskActions> createState() => _NewsDeskActionsState();
}

const _actionLabels = {
  'publish': 'Publish',
  'queue': 'Queue',
  // Remove = the bot's skip: it never posts the story and Reopen brings it back.
  'skip': 'Remove',
  'duplicate': 'Duplicate',
  'error': 'Error',
  'edit': 'Edit',
  'reopen': 'Reopen',
};

const _actionIcons = {
  'publish': AppIcons.publish,
  'queue': AppIcons.queued,
  'skip': AppIcons.skip,
  'duplicate': AppIcons.duplicate,
  'error': AppIcons.reportError,
  'edit': AppIcons.edit,
  'reopen': Icons.undo,
};

const _errorLabels = {
  'typo': 'Typo',
  'location': 'Wrong place',
  'other': 'Other',
};

String _capital(String s) =>
    s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

class _NewsDeskActionsState extends State<NewsDeskActions> {
  List<NewsDecision> _decisions = const [];
  String _publishMode = 'queue';
  String _draft = '';
  String _draftBody = '';
  bool _busy = false;

  /// The correction being typed; null when not editing.
  TextEditingController? _editing;

  @override
  void dispose() {
    _editing?.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final decisions = await readNewsDecisions(widget.storage, widget.owner);
    final mode = await newsPublishMode(widget.storage);
    var draft = '', body = '';
    if (widget.path case final path? when widget.kind == newsItemKind) {
      try {
        final source = await widget.storage.readText(path);
        draft = newsDraftText(source);
        body = newsDraftBody(source);
      } on Object {
        // The decision still works without the text; Open page shows the error.
      }
    }
    if (!mounted) return;
    setState(() {
      // Keep a decision sent while the outbox was still being read.
      final read = {for (final d in decisions) d.id};
      _decisions = [
        ...decisions,
        ..._decisions.where((d) => !read.contains(d.id)),
      ];
      _publishMode = mode;
      _draft = draft;
      _draftBody = body;
    });
  }

  Future<void> _send(
    String action, [
    Map<String, Object> fields = const {},
    String? reason,
    String? text,
    String? then,
  ]) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final decision = await writeNewsDecision(
        widget.storage,
        owner: widget.owner,
        record: widget.record,
        kind: widget.kind,
        action: action,
        fields: fields,
        reason: reason,
        text: text,
        then: then,
      );
      if (!mounted) return;
      setState(() {
        _decisions = [..._decisions, decision];
        if (text != null) {
          // Show the corrected text while the bot applies it.
          _draft = text;
          _stopEditing();
        }
      });
      showSnack(context, 'Sent to ${widget.owner}');
    } on Object catch (error) {
      if (mounted) showSnack(context, 'Could not send: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _stopEditing() {
    final done = _editing;
    _editing = null;
    // The field still listens until this frame is drawn.
    WidgetsBinding.instance.addPostFrameCallback((_) => done?.dispose());
  }

  void _sendEdit([String? then]) => _send(
    'edit',
    const {},
    null,
    _editing!.text.trim(),
    then == null ? null : newsOutboxAction(then, _publishMode),
  );

  Widget _editor(ThemeData theme) => ListenableBuilder(
    listenable: _editing!,
    builder: (context, _) {
      final text = _editing!.text.trim();
      final ok = !_busy && text.length >= 10;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: kSpace8,
        children: [
          TextField(
            key: const Key('news-edit-text'),
            controller: _editing,
            maxLines: null,
            maxLength: newsDraftMaxLength,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Draft text',
              border: kFieldBorder,
              counterText: '',
            ),
          ),
          Wrap(
            spacing: kSpace8,
            runSpacing: kSpace8,
            children: [
              FilledButton.icon(
                key: const Key('news-edit-publish'),
                onPressed: ok ? () => _sendEdit('publish') : null,
                icon: const Icon(AppIcons.publish),
                label: const Text('Save and publish'),
              ),
              OutlinedButton(
                key: const Key('news-edit-save'),
                onPressed: ok ? _sendEdit : null,
                child: const Text('Save'),
              ),
              TextButton(
                key: const Key('news-edit-cancel'),
                onPressed: _busy ? null : () => setState(_stopEditing),
                child: const Text('Cancel'),
              ),
            ],
          ),
          Text(
            'The bot keeps the source link. It remembers corrected names for '
            'the next drafts.',
            style: theme.textTheme.bodySmall,
          ),
        ],
      );
    },
  );

  Widget _button(String action, VoidCallback onPressed) => OutlinedButton.icon(
    key: Key('news-$action'),
    onPressed: _busy ? null : onPressed,
    icon: Icon(_actionIcons[action]),
    label: Text(_actionLabels[action]!),
  );

  /// Undo after a removal inside the peek sheet, where a snackbar would be
  /// hidden under the sheet (docs/design-system.md → Removing).
  Widget _undo(VoidCallback onPressed) => TextButton.icon(
    key: const Key('news-undo'),
    onPressed: _busy ? null : onPressed,
    icon: const Icon(Icons.undo),
    label: const Text('Undo'),
  );

  void _startEditing() =>
      setState(() => _editing = TextEditingController(text: _draftBody));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final children = widget.kind == channelKind
        ? _channel(theme)
        : _newsItem(theme);
    return Padding(
      padding: const EdgeInsets.only(bottom: kSpace12),
      child: Column(
        key: const Key('news-desk-actions'),
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: kSpace8,
        children: [
          if (_editing != null)
            _editor(theme)
          else if (_draft.isNotEmpty)
            SelectableText(
              _draft,
              key: const Key('news-draft'),
              style: theme.textTheme.bodyLarge,
            ),
          if (_editing == null) ...children,
        ],
      ),
    );
  }

  List<Widget> _newsItem(ThemeData theme) {
    final props = widget.properties;
    final waiting = waitingNewsDecisions(_decisions, {
      widget.record: props,
    })[widget.record];
    final status = '${props['status'] ?? ''}';
    if (waiting != null) {
      return [
        Text(
          'Waiting for the bot: ${_actionLabels[waiting.action] ?? waiting.action}',
          style: theme.textTheme.titleSmall,
        ),
        Text(
          'The bot applies it within a few minutes.',
          style: theme.textTheme.bodySmall,
        ),
        // A snackbar would sit under this sheet: Undo stays in it (Removing).
        if (waiting.action == 'skip') _undo(() => _send('reopen')),
      ];
    }
    if (status != 'pending') {
      final from = '${props['decided_from'] ?? 'telegram'}';
      return [
        Text(
          '${_capital(status)} · decided in ${from == 'tylog' ? 'Anthorum' : 'Telegram'}',
          style: theme.textTheme.titleSmall,
        ),
        if (props['conflict'] is String)
          Text(
            'Conflict: ${props['conflict']}',
            style: theme.textTheme.bodySmall,
          ),
        // The bot drops the text of an old skip; without it there is nothing
        // to bring back.
        if (const {'queued', 'skipped'}.contains(status) &&
            _draftBody.isNotEmpty)
          Wrap(
            spacing: kSpace8,
            runSpacing: kSpace8,
            children: [
              if (status == 'skipped') _button('reopen', () => _send('reopen')),
              _button('edit', _startEditing),
            ],
          ),
      ];
    }
    return [
      Wrap(
        spacing: kSpace8,
        runSpacing: kSpace8,
        children: [
          for (final button in newsItemActions)
            if (button == 'publish')
              FilledButton.icon(
                key: const Key('news-publish'),
                onPressed: _busy
                    ? null
                    : () => _send(newsOutboxAction(button, _publishMode)),
                icon: Icon(_actionIcons[button]),
                label: Text(_actionLabels[button]!),
              )
            else if (button == 'error')
              MenuAnchor(
                menuChildren: [
                  for (final reason in newsErrorReasons)
                    MenuItemButton(
                      key: Key('news-error-$reason'),
                      onPressed: () => _send('error', const {}, reason),
                      child: Text(_errorLabels[reason]!),
                    ),
                ],
                builder: (context, menu, _) => OutlinedButton.icon(
                  key: const Key('news-error'),
                  onPressed: _busy
                      ? null
                      : () => menu.isOpen ? menu.close() : menu.open(),
                  icon: Icon(_actionIcons[button]),
                  label: Text(_actionLabels[button]!),
                ),
              )
            else
              _button(button, () => _send(button)),
          if (_draftBody.isNotEmpty) _button('edit', _startEditing),
        ],
      ),
      Text(
        _publishMode == 'now'
            ? 'Publish posts at once.'
            : 'Publish puts it in the queue; the bot posts at the next slot.',
        style: theme.textTheme.bodySmall,
      ),
    ];
  }

  List<Widget> _channel(ThemeData theme) {
    final pending = pendingChannelFields(
      _decisions,
      widget.record,
      widget.properties,
    );
    Object? value(String key) => pending[key] ?? widget.properties[key];
    return [
      Text('Status', style: theme.textTheme.titleSmall),
      Wrap(
        spacing: kSpace8,
        runSpacing: kSpace8,
        children: [
          for (final status in channelStatuses)
            LibraryFilterChip(
              key: Key('channel-status-$status'),
              label: _capital(status),
              selected: value('status') == status,
              onSelected: (_) => value('status') == status
                  ? null
                  : _send('set', {'status': status}),
            ),
        ],
      ),
      Text('Use it as', style: theme.textTheme.titleSmall),
      Wrap(
        spacing: kSpace8,
        runSpacing: kSpace8,
        children: [
          for (final role in channelRoles)
            LibraryFilterChip(
              key: Key('channel-role-$role'),
              label: _capital(role),
              selected: '${value(role)}' == 'true',
              onSelected: (on) => _send('set', {role: on ? 'true' : 'false'}),
            ),
        ],
      ),
      if (value('status') != 'rejected')
        OutlinedButton.icon(
          key: const Key('channel-remove'),
          onPressed: _busy ? null : () => _send('set', {'status': 'rejected'}),
          icon: const Icon(AppIcons.delete),
          label: const Text('Remove channel'),
        ),
      if (pending.isNotEmpty)
        Text(
          'Waiting for the bot to apply your changes.',
          style: theme.textTheme.bodySmall,
        ),
      if (pending['status'] == 'rejected' &&
          widget.properties['status'] != 'rejected')
        _undo(() => _send('set', {'status': '${widget.properties['status']}'})),
    ];
  }
}
