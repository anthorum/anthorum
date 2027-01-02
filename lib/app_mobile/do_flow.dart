import 'dart:async';

import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/extension.dart';
import 'package:anthorum_ui/surfaces.dart';
import 'package:material_ui/material_ui.dart';

import '../extensions.dart';
import '../widgets/find_actions.dart';
import '../widgets/incoming/incoming_screen.dart' show IncomingPart;
import '../widgets/help_page.dart';
import '../widgets/primary_nav.dart';
import '../widgets/settings/extensions_page.dart';
import '../widgets/settings_sheet.dart' show kSettingsRoute;
import 'home_flow.dart';
import 'note_text.dart' show canDeletePage;

/// What [DoFlow] needs from the home screen besides [HomeHost].
abstract interface class DoHost implements HomeHost, ExtensionHost {
  String get mode;

  Future<void> selectDestination(int destination, {Surface? tab});

  Future<void> showMoreMenu();

  Future<void> showIncoming(IncomingPart part);

  Future<void> showToday();

  Future<bool> captureTimestamp();

  /// The entry of More or of the open page's menu that [surface] stands for.
  Future<void> runEntry(Surface surface);

  Future<void> showAddDevice();

  Future<void> newPage();

  Future<void> newEntry(Surface surface);

  void showSettingsPage([String? title]);

  Future<void> showPeople();

  Future<void> showModules({void Function()? onChosen});

  Future<void> showSemanticSearch();

  Future<void> importHighlights();

  Future<void> importBookFile();
}

/// Takes the person to what a row of Search or Help names.
class DoFlow extends HomeFlow<DoHost> {
  DoFlow(super.home);

  Future<void> help() async {
    final find = await Navigator.of(context).push<Find>(
      MaterialPageRoute(
        builder: (_) => HelpPage(enabled: workspace.enabledExtensions.value),
      ),
    );
    if (find != null && mounted) await open(find);
  }

  void _say(String? text) {
    if (text != null && mounted) showSnack(context, text);
  }

  Future<void> _library(Surface tab, [String? hint]) async {
    await home.selectDestination(kLibraryPlace, tab: tab);
    _say(hint);
  }

  Future<void> _today([String? hint]) async {
    await home.selectDestination(kJournalPlace);
    _say(hint);
  }

  /// Book highlights has no row in Settings > Extensions, so its own page opens.
  void _highlightsSwitch() => unawaited(
    Navigator.of(context).push<void>(
      // Surface: settingsExtensions
      MaterialPageRoute(
        settings: const RouteSettings(name: '$kSettingsRoute/extensions'),
        builder: (page) => ExtensionsPage(
          workspace: workspace,
          onImportHighlights: () {
            Navigator.pop(page);
            return home.importHighlights();
          },
          only: 'highlights',
        ),
      ),
    ),
  );

  Future<void> open(Find find) async {
    final surface = find.surface;
    // Off: the place that switches it on, said by name.
    if (find.needs(workspace.enabledExtensions.value) case final name?) {
      if (surface == .bookHighlights) {
        _highlightsSwitch();
      } else {
        home.showSettingsPage('Extensions');
      }
      _say('Switch on $name to use it.');
      return;
    }
    if (find.devices) {
      await home.showAddDevice();
      return;
    }
    switch (surface) {
      case .barJournal:
        await _today(find.hint);
      case .barLibrary:
        await home.selectDestination(kLibraryPlace);
      case .barSearch:
        await home.selectDestination(kSearchPlace);
      case .barMore:
        await home.showMoreMenu();
      case .libraryNotes ||
          .libraryArticles ||
          .libraryScreenshots ||
          .libraryTasks ||
          .libraryCalendar ||
          .libraryAudio ||
          .libraryBoards:
        await _library(surface, find.hint);
      case .moreShare:
        await home.runEntry(surface);
      case .moreHelp:
        await help();
      case .moreIncoming:
        await home.showIncoming(find.part);
      case .moreVaults:
        await home.runEntry(surface);
        _say(find.hint);
      case .moreGraph || .moreYear || .moreSettings:
        await home.runEntry(surface);
      case .moreDigitisation ||
          .moreNewsDesk ||
          .moreChannels ||
          .moreFamilyTree ||
          .moreFlashcards:
        for (final entry in appExtensions.expand((e) => e.more)) {
          if (entry.surface == surface) await entry.open(home);
        }
      case .pageFavorite ||
          .pageSharePdf ||
          .pageDocument ||
          .pageNamespace ||
          .pageVersions ||
          .pageDelete:
        // Only on a page that is in front: never on one that is out of sight.
        final path = note;
        final page = home.notes.where((n) => n.path == path).firstOrNull;
        if (home.mode == 'normal' &&
            path != null &&
            (surface != .pageDelete || page != null && canDeletePage(page))) {
          await home.runEntry(surface);
        } else {
          await _library(
            .libraryNotes,
            'Open a page first, then tap ⋮ at the top.',
          );
        }
      case .pageAddTime:
        await home.captureTimestamp();
      case .pageLinkedPages || .pageViews:
        await _library(
          .libraryNotes,
          'Open a page first, then tap ⋮ at the top.',
        );
      case .createPage:
        await home.newPage();
      case .createEntity || .createDocument:
        await home.newEntry(surface);
      case .createBook:
        await home.importBookFile();
      case .settingsGeneral ||
          .settingsCalendars ||
          .settingsAi ||
          .settingsSync ||
          .settingsExtensions ||
          .settingsMaintenance ||
          .settingsAbout:
        home.showSettingsPage(surface.label);
        _say(find.hint);
      case .shares:
        await home.showPeople();
      case .typingTogether:
        home.showSettingsPage('Sync');
      case .extensionPacks:
        await home.showModules();
      case .semanticSearch:
        await home.showSemanticSearch();
      case .bookHighlights:
        await home.importHighlights();
      case .maintenanceImport ||
          .maintenanceDisk ||
          .maintenanceIndex ||
          .maintenanceRelink ||
          .maintenanceKinds ||
          .maintenanceTitles:
        home.showSettingsPage('Maintenance');
      case .vaultsTutorial || .firstStart:
        await home.newEntry(.vaultsTutorial);
      case .vaultsGroupSpace:
        await home.newEntry(surface);
      case .entityTimeline ||
          .entityBoard ||
          .entityEditDetails ||
          .entityGoogleCalendar ||
          .entityKindIcon ||
          .entityLoans ||
          .entityFillInfo ||
          .entityOwnVault ||
          .entityFamilyTree:
        await _library(
          .libraryNotes,
          'Open a person, place or thing: ${surface.label} is at the top.',
        );
      case .boardTable || .boardGantt || .whiteboard || .boardGitHub:
        await _library(.libraryBoards, 'Open a whiteboard, or make one.');
      case .tables:
        await _today('${surface.label}: tap the plus while you write.');
      // The plus has neither, and the editor takes typed backticks as text.
      case .diagrams:
        await _today(
          'Diagram: in Read or edit > Source, write a line ```mermaid, the '
          'diagram, and a line ```.',
        );
      case .habits:
        await _today(
          'Habits: in Read or edit > Source, write a line ```habits and a '
          'line ``` on a page with repeating tasks.',
        );
      case .pdfReader:
        await _library(.libraryNotes, 'Tap a PDF on a page to read it.');
      case .lineHints ||
          .todayAgenda ||
          .todayLinkedReferences ||
          .todayContinueReading ||
          .todayIdeaHub ||
          .todayOutNow ||
          .todayLabRefusals ||
          .todayRepoMap ||
          .todayFactDecisions:
        await _today();
      case .shareSheet:
        _say('In the other app, tap Share and choose Anthorum.');
      case .webPages:
        _say('In your browser, tap Share and choose Anthorum.');
    }
  }
}
