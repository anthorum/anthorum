import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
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
import '../../lab_results.dart';
import '../../workspace_controller.dart';

class CalendarsPage extends StatefulWidget {
  const CalendarsPage({super.key, required this.settings});
  final SettingsSheet settings;
  @override
  State<CalendarsPage> createState() => _CalendarsPageState();
}

class _CalendarsPageState extends State<CalendarsPage> {
  late final feeds = [
    for (final feed
        in (widget.settings.calendarSettings['feeds'] as List? ?? const []))
      if (feed is Map) Map<String, dynamic>.from(feed),
  ];
  bool _linkBusy = false;
  Future<void> _saving = Future.value();

  /// Changes the list and saves it at once: leaving with Back loses nothing.
  void _change(VoidCallback change) {
    setState(change);
    final list = [for (final feed in feeds) Map<String, dynamic>.from(feed)];
    final save = widget.settings.onConfigureCalendars;
    final messenger = ScaffoldMessenger.of(context);
    // One after the other, so the last change is the one that stays.
    _saving = _saving.then((_) async {
      if (save == null) return;
      try {
        await save({'feeds': list});
      } catch (error, stack) {
        showError(messenger, 'save the calendars', error, stack: stack);
      }
    });
    unawaited(_saving);
  }

  Map<String, dynamic> get cache =>
      (widget.settings.calendarSettings['cache'] as Map?)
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
      if (feeds.isEmpty) const ListTile(title: Text('No calendars configured')),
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
          const PopupMenuItem(value: 'google', child: Text('Google Calendar')),
          const PopupMenuItem(
            value: 'outlook',
            child: Text('Microsoft Outlook'),
          ),
          if (openLabTwinOn.value)
            const PopupMenuItem(value: 'iade', child: Text('IADE')),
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
          ListTile(
            leading: const Icon(AppIcons.link),
            title: const Text('Copy link'),
            subtitle: Text(
              '${link.ends == null ? '' : 'Your server ends it on ${link.ends}. '}'
              'Add it on a computer. Google: Other calendars > From URL. '
              'Outlook: Add calendar > Subscribe from web.',
            ),
            onTap: () async {
              await Clipboard.setData(ClipboardData(text: link.url));
              if (mounted) showSnack(context, 'Link copied');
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
    if (kind == 'iade') {
      final choices = await showDialog<List<Map<String, dynamic>>>(
        context: context,
        builder: (_) => const _IadeCalendarDialog(),
      );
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
    _change(() => feeds.removeAt(index));
    showUndoSnack(context, 'Removed ${feed['name'] ?? 'calendar'}', () {
      if (mounted) {
        _change(() => feeds.insert(index.clamp(0, feeds.length), feed));
      }
    });
  }

  Future<void> _edit(int index) async {
    final feed = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _CalendarEditor(feed: feeds[index]),
    );
    if (!mounted) return;
    if (feed != null) _change(() => feeds[index] = feed);
  }
}

const _linkNote =
    'Whoever has this link can read the calendar. It is kept as plain text in '
    'your vault and syncs with it; "This device only" keeps it here.';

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
                  : null,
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
            'kind': 'ics',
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

class _IadeCalendarDialog extends StatefulWidget {
  const _IadeCalendarDialog();
  @override
  State<_IadeCalendarDialog> createState() => _IadeCalendarDialogState();
}

class _IadeCalendarDialogState extends State<_IadeCalendarDialog> {
  bool classes = true, lab = true;
  final group = TextEditingController(),
      programme = TextEditingController(),
      degree = TextEditingController();
  @override
  void dispose() {
    group.dispose();
    programme.dispose();
    degree.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('IADE calendars'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CheckboxListTile(
            value: classes,
            onChanged: (v) => setState(() => classes = v ?? false),
            title: const Text('My classes'),
            contentPadding: EdgeInsets.zero,
          ),
          if (classes) ...[
            TextField(
              controller: group,
              decoration: const InputDecoration(
                border: kFieldBorder,
                labelText: 'Group',
              ),
            ),
            TextField(
              controller: programme,
              decoration: const InputDecoration(
                border: kFieldBorder,
                labelText: 'Programme (optional)',
              ),
            ),
            TextField(
              controller: degree,
              decoration: const InputDecoration(
                border: kFieldBorder,
                labelText: 'Degree (optional)',
              ),
            ),
          ],
          CheckboxListTile(
            value: lab,
            onChanged: (v) => setState(() => lab = v ?? false),
            title: const Text('Lab schedule'),
            contentPadding: EdgeInsets.zero,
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
        onPressed: () => Navigator.pop(context, [
          if (classes)
            {
              'id': 'classes-${DateTime.now().microsecondsSinceEpoch}',
              'kind': 'iade-timetable',
              'name': 'IADE classes',
              'url': 'https://berlogabob.github.io/iade-lab-schedule/all.json',
              'hours': 6,
              'group': group.text.trim(),
              'programme': programme.text.trim(),
              'degree': degree.text.trim(),
            },
          if (lab)
            {
              'id': 'lab-${DateTime.now().microsecondsSinceEpoch}',
              'kind': 'ics',
              'name': 'IADE lab schedule',
              'url':
                  'https://berlogabob.github.io/openlabtwin/calendar/lab.ics',
              'hours': 6,
            },
        ]),
        child: const Text('Save'),
      ),
    ],
  );
}
