import 'package:material_ui/material_ui.dart';

import '../ai_processing_settings.dart';
import '../settings_sheet.dart';
import 'about_page.dart';
import 'ai_page.dart';
import 'calendars_page.dart';
import 'general_page.dart';
import 'extensions_page.dart';
import 'maintenance_page.dart';
import 'online_access_page.dart';
import 'sync_storage_page.dart';

export '../settings_sheet.dart';

Widget _general(
  SettingsSheet settings, {
  ValueChanged<String>? onPaperChanged,
  ValueChanged<ThemeMode>? onThemeChanged,
}) => GeneralPage(
  settings: settings,
  onPaperChanged: onPaperChanged,
  onThemeChanged: onThemeChanged,
);

/// The single index used by Settings search and desktop's split view.
const settingsSearchEntries = <SettingsSearchEntry>[
  // Surface: settingsGeneral
  SettingsSearchEntry(
    title: 'General',
    keywords:
        'appearance dark theme formatting paper size reminders pdf battery power saver',
    path: 'General',
    routeName: '$kSettingsRoute/page',
    builder: _general,
  ),
  // Surface: settingsCalendars
  SettingsSearchEntry(
    title: 'Calendars',
    keywords: 'calendar feeds ics timetable',
    path: 'Calendars',
    routeName: '$kSettingsRoute/page',
    builder: _calendars,
  ),
  // Surface: settingsAi
  SettingsSearchEntry(
    title: 'AI',
    keywords: 'servers audio articles screenshots ocr semantic search',
    path: 'AI',
    routeName: '$kSettingsRoute/page',
    builder: _ai,
  ),
  // Surface: settingsSync
  SettingsSearchEntry(
    title: 'Sync',
    keywords:
        'sync devices people deleted nextcloud box vault folder storage password lock encrypted backup restore',
    path: 'Sync',
    routeName: '$kSettingsRoute/page',
    builder: _sync,
  ),
  // Surface: settingsExtensions
  SettingsSearchEntry(
    title: 'Extensions',
    keywords: 'packs courses browse install mounts folder github repositories',
    path: 'Extensions',
    routeName: '$kSettingsRoute/page',
    builder: _extensions,
  ),
  // Surface: settingsMaintenance
  SettingsSearchEntry(
    title: 'Maintenance',
    keywords:
        'import '
        'index relink disk space storage free trash cache size',
    path: 'Maintenance',
    routeName: '$kSettingsRoute/page',
    builder: _maintenance,
  ),
  // Surface: settingsAbout
  SettingsSearchEntry(
    title: 'About',
    keywords: 'version updates help typst github privacy policy',
    path: 'About',
    routeName: '$kSettingsRoute/page',
    builder: _about,
  ),
  // Surface: settingsExtensions
  SettingsSearchEntry(
    title: 'OpenLabTwin',
    keywords: 'olt lab booking places staff account login',
    path: 'Extensions › OpenLabTwin',
    routeName: '$kSettingsRoute/page',
    builder: _olt,
    extension: 'olt',
  ),
  // Surface: settingsExtensions
  SettingsSearchEntry(
    title: 'News desk',
    keywords: 'amadora bot box vault publish posts queue channels news',
    path: 'Extensions › News desk',
    routeName: '$kSettingsRoute/page',
    builder: _news,
    extension: 'news',
  ),
  // Surface: settingsExtensions
  SettingsSearchEntry(
    title: 'Developer',
    keywords: 'github sign in repositories sources folders mounts push',
    path: 'Extensions › Developer',
    routeName: '$kSettingsRoute/page',
    builder: _dev,
    extension: 'dev',
  ),
  // Surface: settingsExtensions
  SettingsSearchEntry(
    title: 'Books and PDFs',
    keywords: 'epub fb2 mobi azw3 pdf import convert reflow ebook',
    path: 'Extensions › Books and PDFs',
    routeName: '$kSettingsRoute/page',
    builder: _books,
    extension: 'books',
  ),
  // Surface: bookHighlights
  SettingsSearchEntry(
    title: 'Book highlights',
    keywords: 'kindle clippings koreader readwise import books quotes',
    path: 'Extensions › Book highlights',
    routeName: '$kSettingsRoute/page',
    builder: _highlights,
    extension: 'highlights',
  ),
  // Surface: settingsAi
  SettingsSearchEntry(
    title: 'Servers',
    keywords: 'connections worker status ai',
    path: 'AI › Servers',
    routeName: '$kSettingsRoute/ai',
    builder: _servers,
  ),
  // Surface: settingsAi
  SettingsSearchEntry(
    title: 'Audio',
    keywords: 'transcription translation languages processing ai',
    path: 'AI › Audio',
    routeName: '$kSettingsRoute/ai',
    builder: _audio,
  ),
  // Surface: settingsAi
  SettingsSearchEntry(
    title: 'Articles',
    keywords: 'article extraction server model ai',
    path: 'AI › Articles',
    routeName: '$kSettingsRoute/ai',
    builder: _articles,
  ),
  // Surface: settingsAi
  SettingsSearchEntry(
    title: 'Screenshots',
    keywords: 'ocr model schedule folder ai',
    path: 'AI › Screenshots',
    routeName: '$kSettingsRoute/ai',
    builder: _screenshots,
  ),
  // Surface: settingsAi
  SettingsSearchEntry(
    title: 'Online access',
    keywords: 'claude chatgpt web connector address key tailscale mcp ai',
    path: kOnlineAccessPath,
    routeName: '$kSettingsRoute/ai',
    builder: _online,
  ),
];

Widget _calendars(
  SettingsSheet s, {
  ValueChanged<String>? onPaperChanged,
  ValueChanged<ThemeMode>? onThemeChanged,
}) => CalendarsPage(settings: s);
Widget _ai(
  SettingsSheet s, {
  ValueChanged<String>? onPaperChanged,
  ValueChanged<ThemeMode>? onThemeChanged,
}) => AiPage(settings: s);
Widget _sync(
  SettingsSheet s, {
  ValueChanged<String>? onPaperChanged,
  ValueChanged<ThemeMode>? onThemeChanged,
}) => SyncStoragePage(settings: s);
Widget _maintenance(
  SettingsSheet s, {
  ValueChanged<String>? onPaperChanged,
  ValueChanged<ThemeMode>? onThemeChanged,
}) => MaintenancePage(settings: s);
Widget _extensions(
  SettingsSheet s, {
  ValueChanged<String>? onPaperChanged,
  ValueChanged<ThemeMode>? onThemeChanged,
}) => ExtensionsPage(
  workspace: s.workspace,
  onUpdateModule: s.onUpdateModule,
  onInstallPack: s.onInstallPack,
  onManagePacks: s.onInstallModule,
  onImportHighlights: s.onImportHighlights,
  onImportBook: s.onImportBook,
);
Widget _extensionPage(SettingsSheet s, String id) => ExtensionsPage(
  workspace: s.workspace,
  onUpdateModule: s.onUpdateModule,
  onInstallPack: s.onInstallPack,
  onImportHighlights: s.onImportHighlights,
  onImportBook: s.onImportBook,
  only: id,
);
Widget _olt(
  SettingsSheet s, {
  ValueChanged<String>? onPaperChanged,
  ValueChanged<ThemeMode>? onThemeChanged,
}) => _extensionPage(s, 'olt');
Widget _books(
  SettingsSheet s, {
  ValueChanged<String>? onPaperChanged,
  ValueChanged<ThemeMode>? onThemeChanged,
}) => _extensionPage(s, 'books');
Widget _highlights(
  SettingsSheet s, {
  ValueChanged<String>? onPaperChanged,
  ValueChanged<ThemeMode>? onThemeChanged,
}) => _extensionPage(s, 'highlights');
Widget _news(
  SettingsSheet s, {
  ValueChanged<String>? onPaperChanged,
  ValueChanged<ThemeMode>? onThemeChanged,
}) => _extensionPage(s, 'news');
Widget _dev(
  SettingsSheet s, {
  ValueChanged<String>? onPaperChanged,
  ValueChanged<ThemeMode>? onThemeChanged,
}) => _extensionPage(s, 'dev');
Widget _about(
  SettingsSheet s, {
  ValueChanged<String>? onPaperChanged,
  ValueChanged<ThemeMode>? onThemeChanged,
}) => AboutPage(settings: s);
Widget _servers(
  SettingsSheet s, {
  ValueChanged<String>? onPaperChanged,
  ValueChanged<ThemeMode>? onThemeChanged,
}) => aiSectionPage(s, 'Servers', AiSettingsSection.servers);
Widget _audio(
  SettingsSheet s, {
  ValueChanged<String>? onPaperChanged,
  ValueChanged<ThemeMode>? onThemeChanged,
}) => aiSectionPage(s, 'Audio', AiSettingsSection.audio);
Widget _articles(
  SettingsSheet s, {
  ValueChanged<String>? onPaperChanged,
  ValueChanged<ThemeMode>? onThemeChanged,
}) => aiSectionPage(s, 'Articles', AiSettingsSection.articles);
Widget _screenshots(
  SettingsSheet s, {
  ValueChanged<String>? onPaperChanged,
  ValueChanged<ThemeMode>? onThemeChanged,
}) => screenshotsPage(s);
Widget _online(
  SettingsSheet s, {
  ValueChanged<String>? onPaperChanged,
  ValueChanged<ThemeMode>? onThemeChanged,
}) => OnlineAccessPage(online: s.onlineAccess!);
