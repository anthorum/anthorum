// Feature: mcp
// Surface: settingsAi
import 'dart:async';

import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/dialogs.dart';
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:material_ui/material_ui.dart';

import '../../online_access.dart';
import '../../platform_file_actions.dart' show openExternalUrl;
import '../../vault_registry.dart' show VaultEntry;
import 'settings_page.dart';

// Frame: settings_online_access, settings_online_access_open
class OnlineAccessPage extends StatefulWidget {
  const OnlineAccessPage({super.key, required this.online});
  final OnlineAccess online;

  @override
  State<OnlineAccessPage> createState() => _OnlineAccessPageState();
}

class _OnlineAccessPageState extends State<OnlineAccessPage> {
  /// The key made on this page and its box. It is gone with the page.
  ({String box, String key})? _made;

  OnlineAccess get online => widget.online;

  void _show(VaultEntry box, String key) {
    if (mounted) setState(() => _made = (box: box.id, key: key));
  }

  void _switch(VaultEntry box, bool on) => unawaited(
    guarded(
      context,
      on ? 'turn on online access' : 'turn off online access',
      () =>
          on ? online.turnOn(box, (key) => _show(box, key)) : online.turnOff(),
    ),
  );

  Future<void> _newKey(VaultEntry box) async {
    if (online.hasKey(box) &&
        !await showConfirmDialog(
          context,
          title: 'Make a new key?',
          message:
              'The old key stops working. Every chat has to sign in again.',
          confirmLabel: 'Make a new key',
        )) {
      return;
    }
    if (!mounted) return;
    await guarded(
      context,
      'make a new key',
      () => online.newKey(box, (key) => _show(box, key)),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: online,
    builder: (context, _) {
      final box = online.active;
      final on = online.box;
      final mine = box != null && box.id == on?.id;
      final state = mine ? online.state : OnlineState.off;
      final (said, hint) = _said(state);
      final made = _made?.box == box?.id ? _made?.key : null;
      final free = box != null && !online.busy;
      return SettingsPage(
        title: 'Online access',
        children: [
          SwitchListTile(
            title: const Text('Online access'),
            subtitle: Text(
              on == null || mine
                  ? 'Claude and ChatGPT on the web can read this box and '
                        'suggest changes'
                  : 'On for ${on.name}',
            ),
            value: mine,
            onChanged: free ? (value) => _switch(box, value) : null,
          ),
          ListTile(
            title: Text(said),
            subtitle: hint == null ? null : Text(hint),
          ),
          if ((state, online.url) case (OnlineState.allow, final url?))
            // Surface: settingsAi
            ListTile(
              title: const Text('Allow it in Tailscale'),
              subtitle: const Text('Opens your browser'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => unawaited(openExternalUrl(context, url)),
            ),
          if ((state, online.url) case (OnlineState.open, final url?))
            ListTile(
              title: const Text('Address'),
              subtitle: Text(url),
              trailing: IconButton(
                tooltip: 'Copy address',
                icon: const Icon(AppIcons.duplicate),
                onPressed: () =>
                    unawaited(copyText(context, url, said: 'Address copied')),
              ),
            ),
          if (made != null)
            ListTile(
              title: const Text('Key'),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(made),
                  const Text('Shown only now. Keep it like a password.'),
                ],
              ),
              trailing: IconButton(
                tooltip: 'Copy key',
                icon: const Icon(AppIcons.duplicate),
                onPressed: () =>
                    unawaited(copyText(context, made, said: 'Key copied')),
              ),
            ),
          const ListTile(
            title: Text('Claude'),
            subtitle: Text(
              'Settings > Connectors > Add custom connector. Paste the '
              'address, then type the key on the page that opens.',
            ),
          ),
          const ListTile(
            title: Text('ChatGPT'),
            subtitle: Text('The same in its settings, with developer mode on.'),
          ),
          // Surface: settingsAi
          ListTile(
            title: const Text('Make a new key'),
            subtitle: const Text('Every chat has to sign in again'),
            enabled: free,
            onTap: free ? () => unawaited(_newKey(box)) : null,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: kSpace16,
              vertical: kSpace8,
            ),
            child: Text(
              'Pages with the tag private stay closed. Every change waits for '
              'you in Incoming.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      );
    },
  );

  /// The state in plain words, and what to do about it.
  (String, String?) _said(OnlineState state) => switch (state) {
    OnlineState.off => ('Off', null),
    OnlineState.starting => ('Starting', null),
    OnlineState.allow => (
      'Waiting for Tailscale',
      'Allow Funnel there once. It goes on by itself.',
    ),
    OnlineState.open => ('Open while Anthorum runs on this computer', null),
    OnlineState.error => (
      'Not open',
      switch (online.problem) {
        OnlineProblem.noTailscale =>
          'Install Tailscale and sign in. Anthorum tries again by itself.',
        OnlineProblem.tailscaleOff =>
          'Open Tailscale and connect. Anthorum tries again by itself.',
        OnlineProblem.noKey => 'This box has no key. Make a new key below.',
        OnlineProblem.busy =>
          'Another program on this computer uses the connection. Close it. '
              'Anthorum tries again by itself.',
        OnlineProblem.failed ||
        null => 'The connection stopped. Anthorum tries again by itself.',
      },
    ),
  };
}
