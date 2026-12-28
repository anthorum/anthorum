import 'package:material_ui/material_ui.dart';
import '../../platform_file_actions.dart' show openExternalUrl;
import '../../app_version.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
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
  @override
  Widget build(BuildContext context) => SettingsPage(
    title: 'About',
    children: [
      FutureBuilder<String>(
        future: appVersion(),
        builder: (_, snapshot) => ListTile(
          title: const Text('App version'),
          subtitle: Text(snapshot.data ?? '...'),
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
