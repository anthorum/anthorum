import 'package:material_ui/material_ui.dart';

import '../audio_processing_settings.dart';
import '../settings_sheet.dart';
import 'about_page.dart';
import 'ai_page.dart';
import 'calendars_page.dart';
import 'general_page.dart';
import 'extensions_page.dart';
import 'maintenance_page.dart';
import 'sync_storage_page.dart';

typedef SettingsPageBuilder =
    Widget Function(
      SettingsSheet settings, {
      ValueChanged<String>? onPaperChanged,
      ValueChanged<ThemeMode>? onThemeChanged,
    });

class SettingsSearchEntry {
  const SettingsSearchEntry({
    required this.title,
    required this.keywords,
    required this.path,
    required this.routeName,
    required this.builder,
    this.extension,
  });

  /// The extension whose page this is: search lists it only while that
  /// extension is on, so main Settings never shows lab or bot items in a
  /// vault that does not use them.
  final String? extension;

  final String title;
  final String keywords;
  final String path;
  final String routeName;
  final SettingsPageBuilder builder;

  bool matches(String query) =>
      '$title $keywords'.toLowerCase().contains(query.toLowerCase());
}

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
  SettingsSearchEntry(
    title: 'General',
    keywords: 'appearance theme paper size reminders pdf battery power saver',
    path: 'General',
    routeName: '$kSettingsRoute/page',
    builder: _general,
  ),
  SettingsSearchEntry(
    title: 'Calendars',
    keywords: 'calendar feeds ics timetable',
    path: 'Calendars',
    routeName: '$kSettingsRoute/page',
    builder: _calendars,
  ),
  SettingsSearchEntry(
    title: 'AI',
    keywords: 'servers audio articles screenshots ocr',
    path: 'AI',
    routeName: '$kSettingsRoute/page',
    builder: _ai,
  ),
  SettingsSearchEntry(
    title: 'Devices and backup',
    keywords:
        'sync nextcloud vault folder storage password lock encrypted backup restore',
    path: 'Devices and backup',
    routeName: '$kSettingsRoute/page',
    builder: _sync,
  ),
  SettingsSearchEntry(
    title: 'Extensions',
    keywords: 'packs browse install mounts folder github repositories',
    path: 'Extensions',
    routeName: '$kSettingsRoute/page',
    builder: _extensions,
  ),
  SettingsSearchEntry(
    title: 'Maintenance',
    keywords:
        'problems repairs healing learned forget undo duplicates index import relink modules semantic search '
        'disk space storage free trash cache size',
    path: 'Maintenance',
    routeName: '$kSettingsRoute/page',
    builder: _maintenance,
  ),
  SettingsSearchEntry(
    title: 'About',
    keywords: 'version updates help typst github privacy policy',
    path: 'About',
    routeName: '$kSettingsRoute/page',
    builder: _about,
  ),
  SettingsSearchEntry(
    title: 'OpenLabTwin',
    keywords: 'olt lab booking places staff account login',
    path: 'Extensions › OpenLabTwin',
    routeName: '$kSettingsRoute/page',
    builder: _olt,
    extension: 'olt',
  ),
  SettingsSearchEntry(
    title: 'News desk',
    keywords: 'amadora bot vault publish posts queue channels news',
    path: 'Extensions › News desk',
    routeName: '$kSettingsRoute/page',
    builder: _news,
    extension: 'news',
  ),
  SettingsSearchEntry(
    title: 'Developer',
    keywords: 'github sign in repositories sources folders mounts push',
    path: 'Extensions › Developer',
    routeName: '$kSettingsRoute/page',
    builder: _dev,
    extension: 'dev',
  ),
  SettingsSearchEntry(
    title: 'Books and PDFs',
    keywords: 'epub fb2 mobi azw3 pdf import convert reflow ebook',
    path: 'Extensions › Books and PDFs',
    routeName: '$kSettingsRoute/page',
    builder: _books,
    extension: 'books',
  ),
  SettingsSearchEntry(
    title: 'Book highlights',
    keywords: 'kindle clippings koreader readwise import books quotes',
    path: 'Extensions › Book highlights',
    routeName: '$kSettingsRoute/page',
    builder: _highlights,
    extension: 'highlights',
  ),
  SettingsSearchEntry(
    title: 'Servers',
    keywords: 'connections worker status ai',
    path: 'AI › Servers',
    routeName: '$kSettingsRoute/ai',
    builder: _servers,
  ),
  SettingsSearchEntry(
    title: 'Audio',
    keywords: 'transcription translation languages processing ai',
    path: 'AI › Audio',
    routeName: '$kSettingsRoute/ai',
    builder: _audio,
  ),
  SettingsSearchEntry(
    title: 'Articles',
    keywords: 'article extraction server model ai',
    path: 'AI › Articles',
    routeName: '$kSettingsRoute/ai',
    builder: _articles,
  ),
  SettingsSearchEntry(
    title: 'Screenshots',
    keywords: 'ocr model schedule folder ai',
    path: 'AI › Screenshots',
    routeName: '$kSettingsRoute/ai',
    builder: _screenshots,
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
