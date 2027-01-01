import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import '../../diagnostics/error_reports.dart';
import '../../platform_file_actions.dart' show openExternalUrl;
import '../../app_version.dart';
import 'package:anthorum_ui/anthorum_home.dart' show appSupportDirectory;
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum_ui/ds/snack.dart';
import '../settings_sheet.dart';
import 'settings_page.dart';

// Frame: settings_about
class AboutPage extends StatefulWidget {
  const AboutPage({super.key, required this.settings});
  final SettingsSheet settings;
  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  bool? autoUpdate;

  String _reportsState(ErrorReports reports) {
    if (!reports.on) return 'Off';
    final sent = reports.lastSent;
    if (sent == null) return 'Nothing sent yet';
    return 'Last sent ${DateFormat('d MMM, HH:mm').format(sent.toLocal())}';
  }

  Future<void> _copyCode(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (mounted) showSnack(context, 'Code copied');
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: ErrorReports.instance,
    builder: (context, _) => _page(context, ErrorReports.instance),
  );

  Widget _page(BuildContext context, ErrorReports reports) => SettingsPage(
    title: 'About',
    children: [
      FutureBuilder<String>(
        future: appVersion(),
        builder: (_, version) => FutureBuilder<DateTime>(
          future: version.hasData
              ? appSupportDirectory().then(
                  (dir) => installedDay(dir, version.data!),
                )
              : null,
          builder: (_, day) => ListTile(
            title: const Text('App version'),
            subtitle: Text(
              [
                version.data ?? '...',
                if (day.data case final day?)
                  'installed ${DateFormat('d MMM y').format(day)}',
              ].join(' · '),
            ),
          ),
        ),
      ),
      if (widget.settings.onAutoUpdateChanged case final onChanged?)
        // Surface: settingsAbout
        SwitchListTile(
          key: const ValueKey('about-auto-update'),
          secondary: const Icon(Icons.new_releases_outlined, size: kIcon),
          contentPadding: const EdgeInsets.symmetric(horizontal: kSpace8),
          title: const Text('Update automatically'),
          subtitle: const Text('Look for a new version once a day'),
          value: autoUpdate ?? widget.settings.autoUpdate?.call() ?? true,
          onChanged: (value) {
            setState(() => autoUpdate = value);
            onChanged(value);
          },
        ),
      if (widget.settings.onCheckForUpdates case final onTap?)
        // Surface: settingsAbout
        AppTile(
          icon: Icons.system_update,
          title: 'Check for updates',
          subtitle: 'Download the latest release from GitHub',
          onTap: onTap,
        ),
      if (reports.available) ...[
        // Surface: settingsAbout
        SwitchListTile(
          key: const ValueKey('about-error-reports'),
          secondary: const Icon(Icons.bug_report_outlined, size: kIcon),
          contentPadding: const EdgeInsets.symmetric(horizontal: kSpace8),
          title: const Text('Send error reports'),
          subtitle: Text(_reportsState(reports)),
          value: reports.on,
          onChanged: reports.answer,
        ),
        // Also while off: what was sent is deleted by this code.
        if (reports.code.isNotEmpty)
          // Surface: settingsAbout
          AppTile(
            key: const ValueKey('about-tester-code'),
            icon: Icons.badge_outlined,
            title: 'Tester code ${reports.code}',
            subtitle: 'Tell us this code when you write to us',
            onTap: () => _copyCode(reports.code),
          ),
      ],
      if (widget.settings.onHelp case final onTap?)
        // Surface: settingsAbout
        AppTile(
          icon: Icons.help_outline,
          title: 'Help',
          subtitle: 'How do I… and where everything is',
          onTap: onTap,
        ),
      // Surface: settingsAbout
      AppTile(
        icon: Icons.privacy_tip_outlined,
        title: 'Privacy policy',
        onTap: () => openExternalUrl(context, 'https://anthorum.org/privacy/'),
      ),
      // Surface: settingsAbout
      AppTile(
        icon: Icons.description_outlined,
        title: 'Licences',
        subtitle: 'Of the app, its libraries and fonts',
        onTap: () => showLicensePage(
          context: context,
          applicationName: 'Anthorum',
          applicationLegalese: 'AGPL-3.0',
        ),
      ),
    ],
  );
}
