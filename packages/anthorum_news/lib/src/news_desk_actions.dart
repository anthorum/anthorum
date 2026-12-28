// Surface: moreNewsDesk
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart';

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/table/record_peek.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/library_toolbar.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/error_text.dart';

/// News desk decisions in a record's peek (contract:
/// docs/modules/workers/news-desk.md). The record belongs to the
/// bot named in its `owner`; a decision is a new outbox file, and the peek
/// shows it as waiting until the bot writes the record again.
class NewsDeskActions extends StatefulWidget implements RecordActionsTakeover {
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

  /// A story's source and status are told here, not in rows of their own.
  @override
  Set<String> get shownColumns =>
      kind == newsItemKind ? const {'source', 'status'} : const {};

  @override
  bool get offersOpenPage => kind == newsItemKind;

  @override
  State<NewsDeskActions> createState() => _NewsDeskActionsState();
}

// The words the person sees; the stored actions and statuses are the bot's.
const _actionLabels = {
  'publish': 'Publish',
  'queue': 'Put in the queue',
  // The bot's skip: it never posts the story and Reopen brings it back.
  'skip': 'Skip this story',
  'duplicate': 'Already posted',
  'error': 'Report a mistake',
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
  bool _unread = false;
  int _loads = 0;

  /// The correction being typed; null when not editing.
  TextEditingController? _editing;

  /// The text the correction started from.
  String _editedFrom = '';

  /// Why the last decision was not sent, shown here: a snack is under the sheet.
  String? _notSent;

  /// The peek's list of what is typed and not saved.
  Set<bool Function()>? _unsaved;

  bool _typed() => _editing != null && _editing!.text != _editedFrom;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _unsaved = RecordPeekScope.unsavedOf(context)?..add(_typed);
  }

  /// Corrections whose screen went away without a question, by record: they
  /// are there again when it is opened, until the app or the vault closes.
  static final _leftIn =
      Expando<Map<(String, String), ({String from, String text})>>();

  Map<(String, String), ({String from, String text})> get _left =>
      _leftIn[widget.storage] ??= {};

  @override
  void dispose() {
    if ((_unsaved?.remove(_typed) ?? false) && _typed()) {
      _left[(widget.owner, widget.record)] = (
        from: _editedFrom,
        text: _editing!.text,
      );
    }
    _editing?.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    if (_left.remove((widget.owner, widget.record)) case final left?) {
      _editedFrom = left.from;
      _editing = TextEditingController(text: left.text);
    }
    unawaited(_load());
  }

  /// The bot wrote the record again: its new draft takes the old one's place.
  /// A correction being typed stays.
  @override
  void didUpdateWidget(NewsDeskActions old) {
    super.didUpdateWidget(old);
    if (!identical(old.properties, widget.properties)) unawaited(_load());
  }

  Future<void> _load() async {
    final load = ++_loads;
    var decisions = const <NewsDecision>[];
    var mode = _publishMode, unread = false;
    try {
      decisions = await readNewsDecisions(widget.storage, widget.owner);
      mode = await newsPublishMode(widget.storage);
    } on Object catch (error, stack) {
      AppLog.instance?.record('read the news outbox', error, stack);
      unread = true;
    }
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
    if (!mounted || load != _loads) return;
    setState(() {
      _unread = unread;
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
    setState(() {
      _busy = true;
      _notSent = null;
    });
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
    } on Object catch (error, stack) {
      AppLog.instance?.record('send this', error, stack);
      if (mounted) {
        setState(() => _notSent = errorText(error, doing: 'send this'));
      }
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

  void _startEditing() => setState(() {
    _editedFrom = _draftBody;
    _editing = TextEditingController(text: _draftBody);
  });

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
          if (widget.kind == newsItemKind && _origin(context).isNotEmpty)
            Text(
              _origin(context),
              key: const Key('news-origin'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          if (_editing != null)
            _editor(theme)
          else if (_draft.isNotEmpty)
            SelectableText(
              _draft,
              key: const Key('news-draft'),
              style: theme.textTheme.bodyLarge,
            ),
          if (_unread)
            Row(
              children: [
                const Expanded(
                  child: Text('Could not read what was sent to the bot.'),
                ),
                TextButton(
                  key: const Key('news-reload'),
                  onPressed: () => unawaited(_load()),
                  child: const Text('Try again'),
                ),
              ],
            ),
          if (_notSent case final line?) Text(line),
          if (_editing == null) ...children,
        ],
      ),
    );
  }

  /// Where the story comes from and when the bot drafted it.
  String _origin(BuildContext context) {
    final source = '${widget.properties['source'] ?? ''}';
    final drafted = '${widget.properties['drafted_at'] ?? ''}';
    final date = DateTime.tryParse(drafted);
    return [
      source,
      date == null
          ? drafted
          : MaterialLocalizations.of(
              context,
            ).formatShortDate(date.isUtc ? date.toLocal() : date),
    ].where((part) => part.isNotEmpty).join(' · ');
  }

  /// For a story with no ⋮ menu: the decided and the waiting ones.
  Widget? _openPageButton() {
    final open = RecordPeekScope.openPageOf(context);
    return open == null
        ? null
        : OutlinedButton.icon(
            key: const Key('peek-open-page'),
            onPressed: open,
            icon: const Icon(Icons.open_in_new),
            label: const Text('Open page'),
          );
  }

  Widget _menuItem(String action, VoidCallback onPressed) => MenuItemButton(
    key: Key('news-$action'),
    leadingIcon: Icon(_actionIcons[action]),
    onPressed: onPressed,
    child: Text(_actionLabels[action]!),
  );

  Widget _more() {
    final open = RecordPeekScope.openPageOf(context);
    return MenuAnchor(
      menuChildren: [
        _menuItem('duplicate', () => _send('duplicate')),
        SubmenuButton(
          key: const Key('news-error'),
          leadingIcon: Icon(_actionIcons['error']),
          menuChildren: [
            for (final reason in newsErrorReasons)
              MenuItemButton(
                key: Key('news-error-$reason'),
                onPressed: () => _send('error', const {}, reason),
                child: Text(_errorLabels[reason]!),
              ),
          ],
          child: Text('${_actionLabels['error']}…'),
        ),
        _menuItem('skip', () => _send('skip')),
        // With "post at once" off, Publish already does this.
        if (_publishMode == 'now') _menuItem('queue', () => _send('queue')),
        if (open != null)
          MenuItemButton(
            key: const Key('peek-open-page'),
            leadingIcon: const Icon(Icons.open_in_new),
            onPressed: open,
            child: const Text('Open page'),
          ),
      ],
      builder: (context, menu, _) => IconButton(
        key: const Key('news-more'),
        tooltip: 'More actions',
        onPressed: _busy
            ? null
            : () => menu.isOpen ? menu.close() : menu.open(),
        icon: const Icon(AppIcons.overflowVertical),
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
        Wrap(
          spacing: kSpace8,
          runSpacing: kSpace8,
          children: [
            // A snackbar would sit under this sheet: Undo stays in it (Removing).
            if (waiting.action == 'skip') _undo(() => _send('reopen')),
            ?_openPageButton(),
          ],
        ),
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
            // The bot writes "tylog skip lost to telegram publish".
            'Conflict: ${'${props['conflict']}'.replaceAll('tylog', 'Anthorum').replaceAll('telegram', 'Telegram')}',
            style: theme.textTheme.bodySmall,
          ),
        Wrap(
          spacing: kSpace8,
          runSpacing: kSpace8,
          children: [
            // The bot drops the text of an old skip; without it there is
            // nothing to bring back.
            if (const {'queued', 'skipped'}.contains(status) &&
                _draftBody.isNotEmpty) ...[
              if (status == 'skipped') _button('reopen', () => _send('reopen')),
              _button('edit', _startEditing),
            ],
            ?_openPageButton(),
          ],
        ),
      ];
    }
    return [
      Row(
        spacing: kSpace8,
        children: [
          Expanded(
            child: FilledButton.icon(
              key: const Key('news-publish'),
              onPressed: _busy
                  ? null
                  : () => _send(newsOutboxAction('publish', _publishMode)),
              icon: Icon(_actionIcons['publish']),
              label: Text(_actionLabels['publish']!),
            ),
          ),
          if (_draftBody.isNotEmpty) _button('edit', _startEditing),
          _more(),
        ],
      ),
      Text(
        _publishMode == 'now'
            ? 'Goes out right away.'
            : "Goes out at the bot's next slot.",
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
              onSelected: _busy
                  ? null
                  : (_) => value('status') == status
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
              onSelected: _busy
                  ? null
                  : (on) => _send('set', {role: on ? 'true' : 'false'}),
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
