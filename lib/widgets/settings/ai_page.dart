import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:anthorum_ui/ds/constants.dart';
import '../ai_processing_settings.dart';
import '../screenshots_settings.dart';
import '../settings_sheet.dart';
import 'agent_writes_switch.dart';
import 'online_access_page.dart';
import 'settings_page.dart';
import 'device_only_switch.dart';
import '../../ai/ai_settings.dart';
import 'package:anthorum_ui/surfaces.dart';
import '../../audio/processing_policy.dart';

// Frame: settings_ai
class AiPage extends StatefulWidget {
  const AiPage({super.key, required this.settings});
  final SettingsSheet settings;

  @override
  State<AiPage> createState() => _AiPageState();
}

class _AiPageState extends State<AiPage> {
  late Future<({String device, String? name, DateTime at})?>? _writer;

  SettingsSheet get settings => widget.settings;

  @override
  void initState() {
    super.initState();
    _loadWriter();
  }

  @override
  void didUpdateWidget(AiPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settings.storage != settings.storage) _loadWriter();
  }

  void _loadWriter() {
    final storage = settings.storage;
    _writer = storage == null ? null : readAiSettingsWriter(storage);
  }

  void _refreshWriter() {
    if (mounted) setState(_loadWriter);
  }

  @override
  Widget build(BuildContext context) => SettingsPage(
    title: 'AI',
    children: [
      if (settings.storage != null)
        FutureBuilder(
          future: _writer,
          builder: (context, snapshot) {
            final writer = snapshot.data;
            if (writer == null) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: kSpace16),
              child: Text(
                'Last saved by ${writer.name ?? 'device ${writer.device.substring(0, writer.device.length < 4 ? writer.device.length : 4)}'} · ${DateFormat('dd MMM HH:mm').format(writer.at.toLocal())}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            );
          },
        ),
      if (settings.storage case final storage?)
        DeviceOnlySwitch(storage: storage, sharedPath: aiSettingsPath),
      _row(
        context,
        'Servers',
        'Connections and worker status',
        AiSettingsSection.servers,
      ),
      _row(
        context,
        'Audio',
        'Transcription, translation, and languages',
        AiSettingsSection.audio,
      ),
      _row(
        context,
        'Articles',
        'Article extraction server and model',
        AiSettingsSection.articles,
      ),
      _row(
        context,
        'Links',
        'People, places and topics found in your day log',
        AiSettingsSection.enrich,
      ),
      // Surface: settingsAi
      ListTile(
        title: const Text('Screenshots'),
        subtitle: const Text('OCR model, schedule, and folder'),
        trailing: const Icon(Icons.chevron_right),
        enabled: settings.readScreenshotsStatus != null,
        onTap: settings.readScreenshotsStatus == null
            ? null
            : () => Navigator.push<void>(
                context,
                // Surface: settingsAi
                MaterialPageRoute(
                  settings: const RouteSettings(name: '$kSettingsRoute/ai'),
                  builder: (_) => screenshotsPage(settings),
                ),
              ).then((_) => _refreshWriter()),
      ),
      ListTile(
        title: Text(Surface.semanticSearch.label),
        subtitle: const Text('Find pages by meaning'),
        trailing: const Icon(Icons.chevron_right),
        enabled: settings.onSemanticSearch != null,
        onTap: settings.onSemanticSearch,
      ),
      if (settings.storage case final storage?)
        AgentWritesSwitch(storage: storage),
      if (settings.onlineAccess case final online?)
        // Surface: settingsAi
        ListTile(
          title: const Text('Online access'),
          subtitle: const Text('Claude and ChatGPT on the web read this box'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push<void>(
            context,
            // Surface: settingsAi
            MaterialPageRoute(
              settings: const RouteSettings(name: '$kSettingsRoute/ai'),
              builder: (_) => OnlineAccessPage(online: online),
            ),
          ),
        ),
      if (settings.onShareAiSetup case final share?)
        // Surface: settingsAi
        ListTile(
          title: const Text('Share as setup'),
          subtitle: const Text('Servers and task choices as a pack, no keys'),
          trailing: const Icon(Icons.chevron_right),
          onTap: share,
        ),
    ],
  );

  ListTile _row(
    BuildContext context,
    String title,
    String subtitle,
    AiSettingsSection section,
  ) => ListTile(
    title: Text(title),
    subtitle: Text(subtitle),
    trailing: const Icon(Icons.chevron_right),
    enabled: settings.audioPolicyRead != null,
    onTap: settings.audioPolicyRead == null
        ? null
        : () => Navigator.push<void>(
            context,
            // Surface: settingsAi
            MaterialPageRoute(
              settings: const RouteSettings(name: '$kSettingsRoute/ai'),
              builder: (_) => aiSectionPage(settings, title, section),
            ),
          ).then((_) => _refreshWriter()),
  );
}

Widget aiSectionPage(
  SettingsSheet settings,
  String title,
  AiSettingsSection section,
) => SettingsPage(
  title: title,
  children: [
    if (section == AiSettingsSection.audio && settings.storage != null)
      DeviceOnlySwitch(
        storage: settings.storage!,
        sharedPath: processingSettingsPath,
      ),
    AiProcessingSettings(
      section: section,
      read: settings.audioPolicyRead!,
      write: settings.audioPolicyWrite!,
      processNow: settings.onProcessAudio!,
      onOpenProcessing: settings.onOpenProcessing,
      readAi: settings.readAi,
      writeAi: settings.writeAi,
      readWorkers: settings.readWorkers,
      onOpenServers: (context) => _openServers(context, settings),
    ),
  ],
);

Future<void> _openServers(BuildContext context, SettingsSheet settings) =>
    Navigator.push<void>(
      context,
      // Surface: settingsAi
      MaterialPageRoute(
        settings: const RouteSettings(name: '$kSettingsRoute/ai'),
        builder: (_) =>
            aiSectionPage(settings, 'Servers', AiSettingsSection.servers),
      ),
    );

Widget screenshotsPage(SettingsSheet settings) => SettingsPage(
  title: 'Screenshots',
  children: [
    if (settings.audioPolicyRead != null)
      AiProcessingSettings(
        section: AiSettingsSection.screenshots,
        read: settings.audioPolicyRead!,
        write: settings.audioPolicyWrite!,
        processNow: settings.onProcessAudio!,
        onOpenProcessing: settings.onOpenProcessing,
        readAi: settings.readAi,
        writeAi: settings.writeAi,
        readWorkers: settings.readWorkers,
        onOpenServers: (context) => _openServers(context, settings),
      ),
    ScreenshotsSettings(
      mode: settings.screenshotsMode,
      time: settings.screenshotsTime,
      onConfigure: settings.onConfigureScreenshots!,
      onProcessNow: settings.onProcessScreenshots!,
      readStatus: settings.readScreenshotsStatus!,
      folder: settings.screenshotsFolder?.call(),
      onFolderChanged: settings.onScreenshotsFolderChanged,
      readWanted: settings.readScreenshotsWanted,
      sendOwn: settings.sendScreenshots?.call(),
      onSendOwnChanged: settings.onSendScreenshotsChanged,
      editable: true,
    ),
  ],
);
