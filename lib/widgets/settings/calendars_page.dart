import 'dart:async';
import 'dart:io' show FileSystemException;

import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import '../../calendar_feeds.dart' show isValidFeedUrl;
import '../../calendar_link.dart';
import 'package:anthorum_ui/date_format.dart' show shortStamp;
import 'package:anthorum_ui/ds/dialogs.dart';
import '../settings_sheet.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'settings_page.dart';
import 'device_only_switch.dart';
import 'package:anthorum_ui/extension.dart';
import '../../workspace_controller.dart';

// Frame: settings_calendars
class CalendarsPage extends StatefulWidget {
  const CalendarsPage({super.key, required this.settings});
  final SettingsSheet settings;
  @override
  State<CalendarsPage> createState() => _CalendarsPageState();
}

class _CalendarsPageState extends State<CalendarsPage> {
  late var feeds = _read(widget.settings);

  /// The page as it is open now: an Undo from an earlier one goes there.
  static _CalendarsPageState? _open;

  static List<Map<String, dynamic>> _read(SettingsSheet settings) => [
    for (final feed
        in (settings.calendarSettings()['feeds'] as List? ?? const []))
      if (feed is Map) Map<String, dynamic>.from(feed),
  ];

  /// The list was not read yet: nothing is saved over it.
  late bool _unread = widget.settings.calendarSettings()['unread'] == true;

  @override
  void initState() {
    super.initState();
    _open = this;
    widget.settings.workspace?.addListener(_listChanged);
    if (_unread) unawaited(_readAgain());
  }

  @override
  void dispose() {
    if (identical(_open, this)) _open = null;
    widget.settings.workspace?.removeListener(_listChanged);
    super.dispose();
  }

  /// A sync can bring another device's calendars while this page is open.
  void _listChanged() {
    if (!mounted) return;
    setState(() {
      feeds = _read(widget.settings);
      _unread = widget.settings.calendarSettings()['unread'] == true;
    });
  }

  Future<void> _readAgain() async {
    try {
      await widget.settings.onConfigureCalendars?.call({'unread': true});
    } on FileSystemException catch (_) {
      // It says that nothing was saved; the list may be there now.
    }
    if (!mounted) return;
    setState(() {
      feeds = _read(widget.settings);
      _unread = widget.settings.calendarSettings()['unread'] == true;
    });
  }

  bool _linkBusy = false;

  /// Changes the list and saves it at once: leaving with Back loses nothing.
  void _change(VoidCallback change) {
    List<Map<String, dynamic>> copy() => [
      for (final feed in feeds) Map<String, dynamic>.from(feed),
    ];
    final before = copy();
    setState(change);
    final list = copy();
    final save = widget.settings.onConfigureCalendars;
    final messenger = ScaffoldMessenger.of(context);
    if (save == null) return;
    // Not queued here: the workspace must know the list at once, also when
    // this page is left and opened again while a save is running.
    unawaited(
      save({
        'feeds': list,
        'before': before,
        if (_unread) 'unread': true,
      }).onError<Object>((error, stack) {
        showError(messenger, 'save the calendars', error, stack: stack);
        // The list as it is, without the change that was not saved.
        if (mounted) setState(() => feeds = _read(widget.settings));
      }),
    );
  }

  Map<String, dynamic> get cache =>
      (widget.settings.calendarSettings()['cache'] as Map?)
          ?.cast<String, dynamic>() ??
      const {};

  @override
  Widget build(BuildContext context) => SettingsPage(
    title: 'Calendars',
    children: [
      if (widget.settings.storage case final storage?)
        DeviceOnlySwitch(
          storage: storage,
          sharedPath: WorkspaceController.calendarsSyncPath,
        ),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Done'),
        ),
      ),
      if (_unread)
        const ListTile(
          title: Text('The calendars are not read yet'),
          subtitle: Text('Close this page and open it again in a moment.'),
        )
      else if (feeds.isEmpty)
        const ListTile(title: Text('No calendars configured')),
      for (final (index, feed) in feeds.indexed)
        ListTile(
          leading: const Icon(AppIcons.calendars),
          title: Text(feed['name']?.toString() ?? ''),
          subtitle: Text(_status(feed)),
          trailing: IconButton(
            tooltip: 'Remove calendar',
            icon: const Icon(AppIcons.delete),
            onPressed: () => _remove(index),
          ),
          onTap: () => _edit(index),
        ),
      PopupMenuButton<String>(
        tooltip: 'Add calendar',
        onSelected: _add,
        itemBuilder: (_) => [
          // Surface: settingsCalendars
          const PopupMenuItem(value: 'google', child: Text('Google Calendar')),
          // Surface: settingsCalendars
          const PopupMenuItem(
            value: 'outlook',
            child: Text('Microsoft Outlook'),
          ),
          for (final name in activeExtensions.expand((e) => e.calendars.keys))
            PopupMenuItem(value: name, child: Text(name)),
          // Surface: settingsCalendars
          const PopupMenuItem(value: 'other', child: Text('Other (ICS link)')),
        ],
        child: const Chip(avatar: Icon(Icons.add), label: Text('Add calendar')),
      ),
      if (widget.settings.workspace case final workspace?)
        ListenableBuilder(
          listenable: workspace,
          builder: (context, _) => _secretLink(workspace),
        ),
      if (widget.settings.onExportCalendar case final export?)
        // Surface: settingsCalendars
        ListTile(
          leading: const Icon(AppIcons.calendarOut),
          title: const Text('Save events and tasks as a file'),
          subtitle: const Text(
            'For Google Calendar and Outlook. Titles, dates and places only.',
          ),
          onTap: () => unawaited(export()),
        ),
    ],
  );

  Widget _secretLink(WorkspaceController workspace) {
    final link = workspace.calendarLink;
    final ready = CalendarLinkServer.canUse(workspace.cloud);
    return Column(
      children: [
        // Surface: settingsCalendars
        SwitchListTile(
          title: const Text('Secret link for Google and Outlook'),
          subtitle: Text(
            link != null && workspace.calendarLinkError != null
                ? 'Not up to date: ${workspace.calendarLinkError}'
                : link == null && !ready
                ? 'Needs Nextcloud. Connect it in Settings > Sync.'
                : 'They update by themselves, often hours late. Anyone with '
                      'the link can read titles, dates and places.',
          ),
          value: link != null,
          onChanged: _linkBusy || (link == null && !ready)
              ? null
              : (on) => _setLink(workspace, on),
        ),
        if (link != null)
          // Surface: settingsCalendars
          ListTile(
            leading: const Icon(AppIcons.link),
            title: const Text('Copy link'),
            subtitle: Text(
              '${link.ends == null ? '' : 'Your server ends it on ${link.ends}. '}'
              'Add it on a computer. Google: Other calendars > From URL. '
              'Outlook: Add calendar > Subscribe from web.',
            ),
            onTap: () async {
              await copyText(context, link.url, said: 'Link copied');
            },
          ),
      ],
    );
  }

  Future<void> _setLink(WorkspaceController workspace, bool on) async {
    final link = workspace.calendarLink;
    final cloud = workspace.cloud;
    final forget =
        !on &&
        link != null &&
        !(CalendarLinkServer.canUse(cloud) &&
            CalendarLinkServer(cloud!).owns(link));
    if (forget &&
        !await showConfirmDialog(
          context,
          title: 'Forget this link?',
          message:
              'It was made with the Nextcloud account ${link.account}, which '
              'is not connected here. The link goes on working until you '
              'delete the file "${link.path}" there. To end it from here, '
              'connect that account first.',
          confirmLabel: 'Forget link',
          destructive: true,
        )) {
      return;
    }
    if (!mounted) return;
    setState(() => _linkBusy = true);
    try {
      final clean = await workspace.setCalendarLink(on, forget: forget);
      if (mounted && !on) {
        showSnack(
          context,
          forget
              ? 'Link forgotten on this device'
              : clean
              ? 'The link no longer works'
              : 'The link no longer works. Its file is still on your '
                    'Nextcloud: ${link?.path}',
        );
      }
    } catch (error) {
      if (mounted) {
        showSnack(
          context,
          '${on ? 'No link made' : 'The link is still on'}: '
          '${calendarLinkReason(error)}',
        );
      }
    } finally {
      if (mounted) setState(() => _linkBusy = false);
    }
  }

  String _status(Map<String, dynamic> feed) {
    if ('${feed['url'] ?? ''}'.trim().isEmpty) {
      return 'Off: it has no link. Tap to add one.';
    }
    final value = cache[feed['id']];
    if (value is Map && value['error'] != null) {
      return 'Error: ${value['error']}';
    }
    final fetched = value is Map ? value['fetched'] : null;
    return '${feed['kind'] == 'iade-timetable' ? 'IADE timetable' : 'ICS'} · ${fetched == null ? 'Not refreshed' : 'Refreshed ${shortStamp('$fetched')}'}';
  }

  Future<void> _add(String kind) async {
    final own = activeExtensions
        .map((e) => e.calendars[kind])
        .nonNulls
        .firstOrNull;
    if (own != null) {
      final choices = await own(context);
      if (!mounted) return;
      if (choices != null) {
        _change(() => feeds.addAll(choices));
      }
      return;
    }
    final feed = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _CalendarEditor(preset: kind),
    );
    if (!mounted) return;
    if (feed != null) _change(() => feeds.add(feed));
  }

  /// Removes at once and offers Undo.
  void _remove(int index) {
    final feed = feeds[index];
    final settings = widget.settings;
    final messenger = ScaffoldMessenger.of(context);
    final opened = settings.workspace?.vault;
    _change(() => feeds.removeAt(index));
    showUndoSnack(context, 'Removed ${feed['name'] ?? 'calendar'}', () {
      // The settings are those of the vault open now: a private link must not
      // get into another one.
      if (settings.workspace?.vault != opened) {
        showSnackOn(messenger, 'Not put back: another box was opened.');
        return;
      }
      if (mounted ? this : _open case final page?) {
        // There already when the removal could not be saved.
        if (page.feeds.any((there) => there['id'] == feed['id'])) return;
        page._change(
          () => page.feeds.insert(index.clamp(0, page.feeds.length), feed),
        );
        return;
      }
      // The page is closed, the message still stands.
      final now = _read(settings);
      if (now.any((there) => there['id'] == feed['id'])) return;
      unawaited(
        settings.onConfigureCalendars
            ?.call({
              'before': [...now],
              'feeds': now..insert(index.clamp(0, now.length), feed),
            })
            .onError<Object>((error, stack) {
              showError(messenger, 'save the calendars', error, stack: stack);
            }),
      );
    });
  }

  Future<void> _edit(int index) async {
    final feed = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _CalendarEditor(feed: feeds[index]),
    );
    if (!mounted || feed == null) return;
    // The list can be another one by now.
    final at = feeds.indexWhere((there) => there['id'] == feed['id']);
    _change(() => at < 0 ? feeds.add(feed) : feeds[at] = feed);
  }
}

const _linkNote =
    'Whoever has this link can read the calendar. It is kept as plain text in '
    'your box and syncs with it; "This device only" keeps it here.';

// Frame: calendar_editor
class _CalendarEditor extends StatefulWidget {
  const _CalendarEditor({this.feed, this.preset = 'other'});
  final Map<String, dynamic>? feed;
  final String preset;
  @override
  State<_CalendarEditor> createState() => _CalendarEditorState();
}

class _CalendarEditorState extends State<_CalendarEditor> {
  late final name = TextEditingController(
    text: widget.feed?['name']?.toString() ?? '',
  );
  late final url = TextEditingController(
    text: widget.feed?['url']?.toString() ?? '',
  );
  late final hours = TextEditingController(
    text: '${widget.feed?['hours'] ?? 6}',
  );
  String? _nameError, _urlError, _hoursError;

  @override
  void initState() {
    super.initState();
    if (widget.preset == 'google') name.text = 'Google Calendar';
    if (widget.preset == 'outlook') name.text = 'Microsoft Outlook';
  }

  @override
  void dispose() {
    name.dispose();
    url.dispose();
    hours.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.feed == null ? 'Add calendar' : 'Edit calendar'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: name,
            decoration: InputDecoration(
              border: kFieldBorder,
              labelText: 'Name',
              errorText: _nameError,
            ),
          ),
          TextField(
            controller: url,
            decoration: InputDecoration(
              border: kFieldBorder,
              labelText: 'ICS URL',
              errorText: _urlError,
              helperMaxLines: 9,
              helperText: widget.preset == 'google'
                  ? 'Google Calendar > Settings > your calendar > Integrate calendar > Secret address in iCal format. $_linkNote'
                  : widget.preset == 'outlook'
                  ? 'Outlook on the web > Settings > Calendar > Shared calendars > Publish a calendar > ICS link. $_linkNote'
                  : _linkNote,
            ),
          ),
          const SizedBox(height: kSpace8),
          TextField(
            controller: hours,
            decoration: InputDecoration(
              border: kFieldBorder,
              labelText: 'Refresh hours',
              errorText: _hoursError,
            ),
            keyboardType: TextInputType.number,
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          final refreshHours = int.tryParse(hours.text.trim()) ?? 0;
          final link = url.text.trim();
          setState(() {
            _nameError = name.text.trim().isEmpty ? 'Give it a name' : null;
            _urlError = link.isEmpty || !isValidFeedUrl(link)
                ? 'Paste the link. It starts with https://'
                : null;
            _hoursError = refreshHours < 1 ? 'A number, 1 or more' : null;
          });
          if (_nameError != null || _urlError != null || _hoursError != null) {
            return;
          }
          Navigator.pop(context, {
            ...?widget.feed,
            'id':
                widget.feed?['id'] ??
                'calendar-${DateTime.now().microsecondsSinceEpoch}',
            'kind': widget.feed?['kind'] ?? 'ics',
            'name': name.text.trim(),
            'url': link,
            'hours': refreshHours,
          });
        },
        child: const Text('Save'),
      ),
    ],
  );
}
