/// Every menu entry, Library tab, Settings group, page and entity action and
/// Today block a person sees, with its owner: core (`null`) or a first-party
/// extension id from `optionalBuiltInExtensions` (CX.1, decision 0057,
/// docs/plans/2026-12-15-core-extensions-plan.md).
///
/// UI code asks [Surface.shownWith] before drawing an entry, and
/// `test/app_shell/surfaces_test.dart` keeps the core inside [coreBudget], so the
/// first glance cannot quietly grow back. A new entry must be added here.
library;

enum SurfacePlace {
  bar('The bar with the main pages'),
  libraryTab('Library'),
  more('More'),
  page('The top of an open page and its ⋮ menu'),
  create('New in Library'),
  settingsGroup('Settings'),
  settingsRow('Inside the groups of Settings'),
  maintenance('Settings > Maintenance'),
  vaults('More > Vaults'),
  entityAction('The page of a person, place or thing'),
  boardView('Boards'),
  inPage('In a page'),
  today('Journal, on today'),
  outside('From outside the app');

  const SurfacePlace(this.title);

  /// The place as the handbook and the Help page say it.
  final String title;
}

/// How many core entries each place may hold. Raising a number is a design
/// decision: say why in the commit.
const coreBudget = {
  SurfacePlace.bar: 4,
  SurfacePlace.libraryTab: 6,
  SurfacePlace.more:
      6, // Share with someone and Help: the doors newcomers missed (NU.13)
  SurfacePlace.page: 8, // Older versions: text is lost on every page (RC.33)
  SurfacePlace.create: 3, // Book or PDF: an ability shows when needed (NU.10)
  SurfacePlace.settingsGroup: 6,
  SurfacePlace.settingsRow: 3,
  SurfacePlace.maintenance: 6,
  SurfacePlace.vaults: 2,
  SurfacePlace.entityAction: 5,
  SurfacePlace.boardView: 3,
  SurfacePlace.inPage: 5,
  SurfacePlace.today: 2,
  SurfacePlace.outside: 2,
};

enum Surface {
  // The bar at the bottom of a phone, the rail of a wide window.
  barJournal(SurfacePlace.bar, 'Journal'),
  barLibrary(SurfacePlace.bar, 'Library'),
  barSearch(SurfacePlace.bar, 'Search'),
  barMore(SurfacePlace.bar, 'More'),

  // Library tabs.
  libraryNotes(SurfacePlace.libraryTab, 'Pages'),
  libraryArticles(SurfacePlace.libraryTab, 'Articles', 'research'),
  libraryScreenshots(SurfacePlace.libraryTab, 'Screenshots'),
  libraryTasks(SurfacePlace.libraryTab, 'Tasks'),
  libraryCalendar(SurfacePlace.libraryTab, 'Calendar'),
  libraryAudio(SurfacePlace.libraryTab, 'Audio'),
  libraryBoards(SurfacePlace.libraryTab, 'Boards'),

  // More sheet.
  moreShare(SurfacePlace.more, 'Share with someone'),
  moreHelp(SurfacePlace.more, 'Help'),
  moreGraph(SurfacePlace.more, 'Graph'),
  // Suggestions and OCR or transcription jobs come from AI helpers.
  moreReview(SurfacePlace.more, 'Review', 'ai'),
  moreProcessing(SurfacePlace.more, 'Processing', 'ai'),
  moreDigitisation(SurfacePlace.more, 'Digitisation', 'scan'),
  moreNewsDesk(SurfacePlace.more, 'News desk', 'news'),
  moreChannels(SurfacePlace.more, 'Channels', 'news'),
  moreFamilyTree(SurfacePlace.more, 'Family tree', 'family'),
  moreFlashcards(SurfacePlace.more, 'Flashcards', 'flashcards'),
  moreYear(SurfacePlace.more, 'Your year'),
  moreVaults(SurfacePlace.more, 'Vaults'),
  moreSettings(SurfacePlace.more, 'Settings'),

  // App bar of the open page: the star and the ⋮ menu.
  pageFavorite(SurfacePlace.page, 'Add to favorites'),
  pageLinkedPages(SurfacePlace.page, 'Linked pages'),
  pageSharePdf(SurfacePlace.page, 'Send this page as PDF'),
  pageDocument(SurfacePlace.page, 'Document', 'research'),
  pageAddTime(SurfacePlace.page, 'Add a line with the time'),
  pageViews(SurfacePlace.page, 'Read or edit'),
  pageNamespace(SurfacePlace.page, 'Convert namespace'),
  pageVersions(SurfacePlace.page, 'Older versions'),
  pageDelete(SurfacePlace.page, 'Delete page…'),

  // New in the Library.
  createPage(SurfacePlace.create, 'New page'),
  createEntity(SurfacePlace.create, 'New person or place'),
  createDocument(SurfacePlace.create, 'New document', 'research'),
  createBook(SurfacePlace.create, 'Book or PDF'),

  // Settings groups.
  settingsGeneral(SurfacePlace.settingsGroup, 'General'),
  settingsCalendars(SurfacePlace.settingsGroup, 'Calendars'),
  settingsAi(SurfacePlace.settingsGroup, 'AI', 'ai'),
  settingsSync(SurfacePlace.settingsGroup, 'Sync'),
  settingsExtensions(SurfacePlace.settingsGroup, 'Extensions'),
  settingsMaintenance(SurfacePlace.settingsGroup, 'Maintenance'),
  settingsAbout(SurfacePlace.settingsGroup, 'About'),

  // Rows inside a settings group that are a feature of their own.
  shares(SurfacePlace.settingsRow, 'Other people'),
  typingTogether(SurfacePlace.settingsRow, 'Typing together'),
  extensionPacks(SurfacePlace.settingsRow, 'Extension packs'),
  semanticSearch(SurfacePlace.settingsRow, 'Semantic search', 'ai'),
  bookHighlights(SurfacePlace.settingsRow, 'Import highlights', 'highlights'),

  // Settings > Maintenance. The tools below Import are for a developer.
  maintenanceProblems(SurfacePlace.maintenance, 'Problems'),
  maintenanceRepairs(SurfacePlace.maintenance, 'Repairs'),
  maintenanceLearned(SurfacePlace.maintenance, 'What Anthorum learned'),
  maintenanceDuplicates(SurfacePlace.maintenance, 'Duplicates'),
  maintenanceImport(SurfacePlace.maintenance, 'Import vault'),
  maintenanceCleanImport(SurfacePlace.maintenance, 'Clean up imported pages'),
  maintenanceHealth(SurfacePlace.maintenance, 'Latest health report', 'dev'),
  maintenanceDisk(SurfacePlace.maintenance, 'Disk space', 'dev'),
  maintenanceIndex(SurfacePlace.maintenance, 'Rebuild index', 'dev'),
  maintenanceRelink(SurfacePlace.maintenance, 'Relink vault', 'dev'),
  maintenanceKinds(SurfacePlace.maintenance, 'Update old kinds', 'dev'),
  maintenanceTitles(
    SurfacePlace.maintenance,
    'Turn titles like A/B into parts of a page',
    'dev',
  ),

  // More > Vaults.
  vaultsTutorial(SurfacePlace.vaults, 'Open the tutorial'),
  vaultsGroupSpace(SurfacePlace.vaults, 'New shared vault'),

  // Entity page header actions.
  entityTimeline(SurfacePlace.entityAction, 'Timeline'),
  entityBoard(SurfacePlace.entityAction, 'Board'),
  entityEditDetails(SurfacePlace.entityAction, 'Edit details'),
  entityGoogleCalendar(SurfacePlace.entityAction, 'Add to Google Calendar'),
  entityKindIcon(SurfacePlace.entityAction, 'Change kind icon'),
  entityLoans(SurfacePlace.entityAction, 'Loans', 'olt'),
  entityFillInfo(SurfacePlace.entityAction, 'Fill info', 'ai'),
  entityFamilyTree(SurfacePlace.entityAction, 'Family tree', 'family'),

  // The views of a board.
  boardTable(SurfacePlace.boardView, 'Table'),
  boardGantt(SurfacePlace.boardView, 'Gantt'),
  whiteboard(SurfacePlace.boardView, 'Whiteboard'),
  boardGitHub(SurfacePlace.boardView, 'New GitHub project board', 'dev'),

  // What a page can show or hold.
  lineHints(SurfacePlace.inPage, 'Lines above a page'),
  tables(SurfacePlace.inPage, 'Tables'),
  diagrams(SurfacePlace.inPage, 'Diagram'),
  habits(SurfacePlace.inPage, 'Habits'),
  pdfReader(SurfacePlace.inPage, 'PDF reader'),

  // Today and the daily page.
  todayAgenda(SurfacePlace.today, 'Schedule'),
  todayLinkedReferences(SurfacePlace.today, 'Pages that link here'),
  todayContinueReading(SurfacePlace.today, 'Continue reading', 'research'),
  todayIdeaHub(SurfacePlace.today, 'Idea hub', 'research'),
  todayOutNow(SurfacePlace.today, 'Out now', 'olt'),
  todayLabRefusals(SurfacePlace.today, 'Lab refusals', 'olt'),
  todayRepoMap(SurfacePlace.today, 'Repo map strip', 'dev'),
  todayFactDecisions(SurfacePlace.today, 'Fact decisions', 'dev'),

  // Ways in from outside the app's own pages.
  firstStart(SurfacePlace.outside, 'First start'),
  shareSheet(SurfacePlace.outside, 'Share from another app'),
  webPages(SurfacePlace.outside, 'Save from the web', 'web');

  const Surface(this.place, this.label, [this.owner]);

  final SurfacePlace place;
  final String label;

  /// Extension id, or null for core.
  final String? owner;

  bool get isCore => owner == null;

  /// Whether this entry shows in a vault with [enabled] extensions.
  bool shownWith(Set<String> enabled) =>
      owner == null || enabled.contains(owner);
}
