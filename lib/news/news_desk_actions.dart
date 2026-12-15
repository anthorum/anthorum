import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:tylog_core/tylog_core.dart';

import '../widgets/app_icons.dart';
import '../widgets/constants.dart';
import '../widgets/ds/library_toolbar.dart';
import '../widgets/snack.dart';

/// News desk decisions in a record's peek (contract:
/// docs/plans/2026-12-14-news-desk/contract.md). The record belongs to the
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
  'skip': 'Skip',
  'duplicate': 'Duplicate',
  'error': 'Error',
};

const _actionIcons = {
  'publish': AppIcons.publish,
  'queue': AppIcons.queued,
  'skip': AppIcons.skip,
  'duplicate': AppIcons.duplicate,
  'error': AppIcons.reportError,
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
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final decisions = await readNewsDecisions(widget.storage, widget.owner);
    final mode = await newsPublishMode(widget.storage);
    var draft = '';
    if (widget.path case final path? when widget.kind == newsItemKind) {
      try {
        draft = newsDraftText(await widget.storage.readText(path));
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
    });
  }

  Future<void> _send(
    String action, [
    Map<String, Object> fields = const {},
    String? reason,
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
      );
      if (!mounted) return;
      setState(() => _decisions = [..._decisions, decision]);
      showSnack(context, 'Sent to ${widget.owner}');
    } on Object catch (error) {
      if (mounted) showSnack(context, 'Could not send: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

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
          if (_draft.isNotEmpty)
            SelectableText(
              _draft,
              key: const Key('news-draft'),
              style: theme.textTheme.bodyLarge,
            ),
          ...children,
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
      ];
    }
    if (status != 'pending') {
      final from = '${props['decided_from'] ?? 'telegram'}';
      return [
        Text(
          '${_capital(status)} · decided in ${from == 'tylog' ? 'TyLog' : 'Telegram'}',
          style: theme.textTheme.titleSmall,
        ),
        if (props['conflict'] is String)
          Text(
            'Conflict: ${props['conflict']}',
            style: theme.textTheme.bodySmall,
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
              OutlinedButton.icon(
                key: Key('news-$button'),
                onPressed: _busy ? null : () => _send(button),
                icon: Icon(_actionIcons[button]),
                label: Text(_actionLabels[button]!),
              ),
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
      if (pending.isNotEmpty)
        Text(
          'Waiting for the bot to apply your changes.',
          style: theme.textTheme.bodySmall,
        ),
    ];
  }
}
