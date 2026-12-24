/// Every menu entry, Library tab, Settings group, page and entity action and
/// Today block a person sees, with its owner: core (`null`) or a first-party
/// extension id from `optionalBuiltInExtensions` (CX.1, decision 0057,
/// docs/plans/2026-12-15-core-extensions-plan.md).
///
/// UI code asks [Surface.shownWith] before drawing an entry, and
/// `test/surfaces_test.dart` keeps the core inside [coreBudget], so the
/// first glance cannot quietly grow back. A new entry must be added here.
library;

enum SurfacePlace {
  libraryTab,
  more,
  page,
  create,
  settingsGroup,
  entityAction,
  today,
}

/// How many core entries each place may hold. Raising a number is a design
/// decision: say why in the commit.
const coreBudget = {
  SurfacePlace.libraryTab: 6,
  SurfacePlace.more: 3,
  // Undo and Redo of long pages: on a phone they left the title no room.
  SurfacePlace.page: 7,
  SurfacePlace.create: 2,
  SurfacePlace.settingsGroup: 6,
  SurfacePlace.entityAction: 5,
  SurfacePlace.today: 2,
};

enum Surface {
  // Library tabs.
  libraryNotes(SurfacePlace.libraryTab, 'Notes'),
  libraryArticles(SurfacePlace.libraryTab, 'Articles', 'research'),
  libraryScreenshots(SurfacePlace.libraryTab, 'Screenshots'),
  libraryTasks(SurfacePlace.libraryTab, 'Tasks'),
  libraryCalendar(SurfacePlace.libraryTab, 'Calendar'),
  libraryAudio(SurfacePlace.libraryTab, 'Audio'),
  libraryBoards(SurfacePlace.libraryTab, 'Boards'),

  // More sheet.
  moreGraph(SurfacePlace.more, 'Graph'),
  // Suggestions and OCR or transcription jobs come from AI helpers.
  moreReview(SurfacePlace.more, 'Review', 'ai'),
  moreProcessing(SurfacePlace.more, 'Processing', 'ai'),
  moreDigitisation(SurfacePlace.more, 'Digitisation', 'scan'),
  moreNewsDesk(SurfacePlace.more, 'News desk', 'news'),
  moreChannels(SurfacePlace.more, 'Channels', 'news'),
  moreFamilyTree(SurfacePlace.more, 'Family tree', 'family'),
  moreVaults(SurfacePlace.more, 'Vaults'),
  moreSettings(SurfacePlace.more, 'Settings'),

  // App bar of the open page: the star and the ⋮ menu.
  pageUndo(SurfacePlace.page, 'Undo'),
  pageRedo(SurfacePlace.page, 'Redo'),
  pageFavorite(SurfacePlace.page, 'Add to favorites'),
  pageLinkedPages(SurfacePlace.page, 'Linked pages'),
  pageSharePdf(SurfacePlace.page, 'Share as PDF'),
  pageDocument(SurfacePlace.page, 'Document', 'research'),
  pageNamespace(SurfacePlace.page, 'Convert namespace'),
  pageDelete(SurfacePlace.page, 'Delete page…'),

  // New in the Library.
  createPage(SurfacePlace.create, 'New page'),
  createEntity(SurfacePlace.create, 'New person or place'),
  createDocument(SurfacePlace.create, 'New document', 'research'),

  // Settings groups.
  settingsGeneral(SurfacePlace.settingsGroup, 'General'),
  settingsCalendars(SurfacePlace.settingsGroup, 'Calendars'),
  settingsAi(SurfacePlace.settingsGroup, 'AI', 'ai'),
  settingsSync(SurfacePlace.settingsGroup, 'Devices and backup'),
  settingsExtensions(SurfacePlace.settingsGroup, 'Extensions'),
  settingsMaintenance(SurfacePlace.settingsGroup, 'Maintenance'),
  settingsAbout(SurfacePlace.settingsGroup, 'About'),

  // Entity page header actions.
  entityTimeline(SurfacePlace.entityAction, 'Timeline'),
  entityBoard(SurfacePlace.entityAction, 'Board'),
  entityEditDetails(SurfacePlace.entityAction, 'Edit details'),
  entityGoogleCalendar(SurfacePlace.entityAction, 'Add to Google Calendar'),
  entityKindIcon(SurfacePlace.entityAction, 'Change kind icon'),
  entityLoans(SurfacePlace.entityAction, 'Loans', 'olt'),
  entityFillInfo(SurfacePlace.entityAction, 'Fill info', 'ai'),
  entityFamilyTree(SurfacePlace.entityAction, 'Family tree', 'family'),

  // Today and the daily page.
  todayAgenda(SurfacePlace.today, 'Agenda'),
  todayLinkedReferences(SurfacePlace.today, 'Linked references'),
  todayContinueReading(SurfacePlace.today, 'Continue reading', 'research'),
  todayIdeaHub(SurfacePlace.today, 'Idea hub', 'research'),
  todayOutNow(SurfacePlace.today, 'Out now', 'olt'),
  todayLabRefusals(SurfacePlace.today, 'Lab refusals', 'olt'),
  todayRepoMap(SurfacePlace.today, 'Repo map strip', 'dev'),
  todayFactDecisions(SurfacePlace.today, 'Fact decisions', 'dev');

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
