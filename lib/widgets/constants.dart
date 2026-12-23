import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart' show Ontology, kCoreOntology;
import 'app_icons.dart';
import '../kind_registry.dart';

/// Note kinds that represent the app's own structural taxonomy (daily
/// journal, pages, projects, …) rather than a user-defined entity. Defined in
/// anthorum_core next to the validation vocabulary so the two can't drift.
export 'package:anthorum_core/models.dart'
    show structuralNoteKinds, entityNoteKinds, standardNoteKinds;

part 'tokens.g.dart';

// ---------------------------------------------------------------------------
// Design tokens
//
// Single source of truth for values the UI used to decide per-widget. Before
// this file the brand seed appeared in three places, seven different corner
// radii were in use, and "warning" was a raw `Colors.amber` that failed WCAG
// non-text contrast at 1.56:1. Anything visual and repeated belongs here so a
// change lands everywhere at once — `test/design_tokens_test.dart` and
// `test/contrast_test.dart` keep it that way.
//
// Naming: every token starts with `k`. Scales that are picked by value are
// named by value (`kSpace16`); scales picked by role are named by role
// (`kRadiusSmall`, `kIconDense`, `kMotionDock`). Brightness-dependent values
// are functions of the scheme (`warningColor`). Components built from these
// tokens live in `ds/` and are documented in `docs/design-system.md`.
// ---------------------------------------------------------------------------

/// The one brand seed both color schemes are derived from.
const kSeedColor = Color(0xFF0B2F44);

/// Light-theme surface overrides. Kept explicit (rather than the tone M3
/// picks) because the paper-white reading surface is a deliberate choice;
/// `onSurfaceVariant`/hint are darkened from the generated tones to clear 4.5:1.
const kLightSurface = Color(0xFFF8FAFC);
const kLightOnSurfaceVariant = Color(0xFF3F414A);
const kLightHint = Color(0xFF5F616A);

/// The app's color scheme for [brightness]. Reading mode's night theme uses the
/// dark variant of this rather than re-seeding its own scheme, so a brand change
/// cannot leave one surface behind.
ColorScheme anthorumColorScheme(Brightness brightness) =>
    brightness == Brightness.light
    ? applyTokenPalette(
        ColorScheme.fromSeed(
          seedColor: kSeedColor,
          brightness: Brightness.light,
          surface: kLightSurface,
          onSurfaceVariant: kLightOnSurfaceVariant,
        ),
      )
    : applyTokenPalette(
        ColorScheme.fromSeed(
          seedColor: kSeedColor,
          brightness: Brightness.dark,
        ),
      );

/// App component defaults; unspecified properties retain Material 3 defaults.
ThemeData anthorumTheme(Brightness brightness) {
  final scheme = anthorumColorScheme(brightness);
  const smallShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(kRadiusSmall)),
  );
  const mediumShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(kRadiusMedium)),
  );
  // Material 3 shape roles: menus extra-small, chips small, cards medium,
  // dialogs and sheets extra-large, buttons full (stadium).
  const extraSmallShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(kRadiusExtraSmall)),
  );
  const extraLargeShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(kRadiusExtraLarge)),
  );
  const buttonStyle = ButtonStyle(
    shape: WidgetStatePropertyAll(StadiumBorder()),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    hintColor: brightness == Brightness.light
        ? kLightHint
        : scheme.onSurfaceVariant,
    cardTheme: const CardThemeData(shape: mediumShape),
    dialogTheme: const DialogThemeData(shape: extraLargeShape),
    chipTheme: const ChipThemeData(shape: smallShape),
    popupMenuTheme: const PopupMenuThemeData(shape: extraSmallShape),
    menuTheme: const MenuThemeData(
      style: MenuStyle(shape: WidgetStatePropertyAll(extraSmallShape)),
    ),
    filledButtonTheme: const FilledButtonThemeData(style: buttonStyle),
    outlinedButtonTheme: const OutlinedButtonThemeData(style: buttonStyle),
    textButtonTheme: const TextButtonThemeData(style: buttonStyle),
    appBarTheme: const AppBarThemeData(surfaceTintColor: Colors.transparent),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    bottomSheetTheme: const BottomSheetThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(kRadiusExtraLarge),
        ),
      ),
    ),
    // The app was borderless before D6; fields that want a border set their own.
    inputDecorationTheme: const InputDecorationThemeData(
      border: InputBorder.none,
    ),
    listTileTheme: const ListTileThemeData(
      contentPadding: EdgeInsets.symmetric(horizontal: kSpace16),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant,
      space: kSpace16,
      thickness: 1,
    ),
  );
}

/// Colours for content drawn over an image. Scrims are black and the ink on
/// them is white regardless of app brightness, because the image underneath
/// does not follow the theme.
const kImageGradientScrim = Color(0x99000000);
const kImageControlScrim = Color(0x66000000);
const kOnImage = Color(0xFFFFFFFF);

/// Brief highlight on the text a search result opened at (amber, 55%).
const kSearchRevealFill = Color(0x8CFFC107);

/// Alpha factor of a graph node (and an edge between two of them) that does
/// not match the atlas search.
const kGraphDimAlpha = 0.15;

// Corner-radius scale. Small = chips/inline chips, medium = list tiles, cards
// and popovers, large = settings-style container cards.

/// Corner radius shared by rounded [ListTile]s (links panel, [AppTile]).
const kRadiusListTile = BorderRadius.all(Radius.circular(kRadiusMedium));

/// Border of every outlined text field (dialogs, forms, search). The theme
/// leaves fields borderless for the editor, so a dialog field sets this.
const kFieldBorder = OutlineInputBorder(borderRadius: kRadiusListTile);

// Icon sizes. Inline = glyphs inside chips and badges, dense = leading icons
// of dense rows, small = compact controls, default = standard tile icons,
// large = the focal icon of an empty or error state.

// Minimum interactive size (Material/WCAG target-size guidance). Controls that
// draw smaller than this must still *hit* at least this big.

/// Bottom space a list under an extended floating button (Library's New, the
/// database screen's New) keeps free, so the button never covers its last row.
const kFabClearance = kSpace16 + kMinTapTarget + kSpace16 + kSpace8;

/// Bottom space the bar of a running timer takes: the page and its floating
/// button end above it.
const kTimerBarRoom = kSpace8 + kMinTapTarget + kSpace8 + kSpace4;

/// Bottom margin that floats a snack above an extended button (the database
/// screen's New) instead of over it.
const kSnackAboveFab = kFabClearance;

/// A database screen at least this wide opens a record in a side panel of
/// [kSidePeekWidth] instead of a bottom sheet.
const kSidePeekMinWidth = 840.0;
const kSidePeekWidth = 360.0;

/// The widest a list of rows gets: on a wide window its rows, its chips and
/// the row with the kind's name end here. Tables, boards and picture cards
/// use the whole width.
const kListMaxWidth = 840.0;

/// The end padding of a scrolling list [width] wide that keeps its rows within
/// [kListMaxWidth], while the whole width still scrolls.
double listEndInset(double width) =>
    width > kListMaxWidth ? width - kListMaxWidth : 0;

/// A Board column of a database: every column is this wide.
const kBoardColumnWidth = 260.0;

/// Tilt of a dragged Board card, in radians (counter-clockwise).
const kBoardDragTilt = 0.03;

/// Shadow elevation of a dragged Board card.
const kBoardDragElevation = kElevation4;

/// Opacity of the card left behind in its column while it is dragged.
const kBoardGhostOpacity = 0.4;

/// Width of the strip at each side of the Board where a held card scrolls it.
const kBoardEdgeZone = 48.0;

/// How fast the Board scrolls (points a second) while a card is held at an edge.
const kBoardEdgeSpeed = 600.0;

/// Window width from which the app bar says the sync and save state in
/// words beside the sync icon, and the widest that label may grow.
const kSyncLabelMinWidth = 1100.0;
const kSyncLabelMaxWidth = 240.0;

/// The note picker as a popover at a cell: a fixed width, a capped height.
const kPickerPopoverWidth = 320.0;
const kPickerPopoverMaxHeight = 360.0;

// Space tokens: 4, 8, 12, 16, 24. [kEditorInset] is the one named exception:
// the side inset of writing surfaces.

/// Height of a collapsed image's visible strip.
const kImageFoldHeight = 64.0;

/// Monospace stack: `monospace` is an Android alias; desktop needs real names.
const kMonoFontFamily = 'monospace';
const kMonoFontFallback = ['Menlo', 'Consolas', 'Courier New', 'Roboto Mono'];

/// Motion tokens: 150ms, 200ms, 260ms
const kMotionDock = kDurationShort3;
const kMotionStatus = kDurationShort4;
const kMotionGraphZoom = kDurationMedium1;

/// Semantic "warning" color: Material 3 has no warning role, and the previous
/// `Colors.amber` scored 1.56:1 on the light surface — below even the 3:1
/// non-text minimum. These two clear 3:1 on their own theme's surfaces
/// (light 4.05:1, dark 10.48:1) while staying recognisably amber.
Color warningColor(ColorScheme scheme) =>
    scheme.brightness == Brightness.dark ? kWarningDark : kWarningLight;

/// Stable names persisted in the vault's kind registry.
const kindIconPalette = <String, IconData>{
  'person': Icons.person_outline,
  'place': Icons.location_on_outlined,
  'business': Icons.business_outlined,
  'work': Icons.work_outline,
  'science': Icons.science_outlined,
  'school': Icons.school_outlined,
  'groups': Icons.groups_outlined,
  'account_tree': Icons.account_tree_outlined,
  'hub': Icons.hub_outlined,
  'inventory': Icons.inventory_outlined,
  'warehouse': Icons.warehouse_outlined,
  'build': Icons.build_outlined,
  'event': Icons.event_outlined,
  'language': Icons.language_outlined,
  'folder': Icons.folder_outlined,
  'flag': Icons.flag_outlined,
  'star': Icons.star_outline,
  'bookmark': Icons.bookmark_outline,
  'lightbulb': Icons.lightbulb_outline,
  'memory': Icons.memory_outlined,
  'palette': Icons.palette_outlined,
  'music_note': Icons.music_note_outlined,
  'sports_esports': Icons.sports_esports_outlined,
  'menu_book': Icons.menu_book_outlined,
  'apartment': Icons.apartment_outlined,
  'computer': Icons.computer_outlined,
  'camera': Icons.camera_outlined,
  'local_library': Icons.local_library_outlined,
  'biotech': Icons.biotech_outlined,
  'category': Icons.category_outlined,
};

/// The active vault's registry. HomeScreen listens for changes to repaint icons.
final kindRegistry = ValueNotifier<KindRegistry>(const {});

/// The active vault's ontology documents (without the core), `user.json` last,
/// as `loadOntology` returns them in `domains`.
final ontologyDomains = ValueNotifier<List<Object?>>(const []);

/// The icon representing a note of the given [kind] — person/place/org entities
/// and structural kinds. Used by inline reference chips and entity lists so
/// person, place, project, etc. reads at a glance.
///
/// This is the *only* place a note kind becomes an icon: routing every list
/// through it is what stops "note" being `Icons.notes` on one screen and
/// `Icons.description_outlined` on the next.
KindRegistry? _kindOntologyFor;
List<Object?>? _kindOntologyDomains;
Ontology _kindOntology = Ontology.core;

/// The core ontology, the vault's documents and the kind registry; rebuilt
/// when either notifier holds a different instance.
Ontology get kindOntology {
  if (!identical(_kindOntologyFor, kindRegistry.value) ||
      !identical(_kindOntologyDomains, ontologyDomains.value)) {
    _kindOntologyFor = kindRegistry.value;
    _kindOntologyDomains = ontologyDomains.value;
    _kindOntology = Ontology([
      kCoreOntology,
      ...ontologyDomains.value,
      {'classes': kindRegistry.value},
    ]);
  }
  return _kindOntology;
}

IconData iconForKind(String? kind, {KindRegistry? registry}) {
  final entry = (registry ?? kindRegistry.value)[kind];
  final icon = entry is Map ? kindIconPalette[entry['icon']] : null;
  return icon ??
      switch (kind) {
        'fixit' => Icons.bug_report_outlined,
        'task' => Icons.task_alt,
        'file' => Icons.attach_file,
        'person' => Icons.person_outline,
        'place' => Icons.location_on_outlined, // map pin / locator
        'org' || 'organization' || 'company' => Icons.business_outlined,
        'project' => Icons.work_outline,
        'idea' => Icons.lightbulb_outline,
        'article' => Icons.article_outlined,
        'paper' => Icons.picture_as_pdf_outlined,
        'chapter' => Icons.menu_book_outlined,
        'screenshot' => AppIcons.screenshot,
        'news-item' => AppIcons.newsDesk,
        'channel' => AppIcons.channels,
        'daily' => AppIcons.daily,
        _ => Icons.description_outlined, // generic note reference
      };
}

/// Human labels for search result kinds, including user-defined entities.
String labelForKind(String kind, {KindRegistry? registry}) {
  final entry = (registry ?? kindRegistry.value)[kind];
  final label = entry is Map ? entry['label'] : null;
  if (label is String && label.trim().isNotEmpty) return label;
  return switch (kind) {
    'note' => 'Note',
    'daily' => 'Journal',
    'article' => 'Article',
    'audio' => 'Audio',
    'task' => 'Task',
    'file' => 'File',
    'project' => 'Project',
    'research' => 'Research',
    'idea' => 'Idea',
    'screenshot' => 'Screenshot',
    'person' => 'Person',
    'org' || 'organization' || 'company' => 'Organization',
    'place' => 'Place',
    'website' => 'Website',
    'event' => 'Event',
    'paper' => 'Paper',
    'chapter' => 'Chapter',
    'typst-file' => 'Typst file',
    _ => 'Entity',
  };
}

/// The name of a kind's database and of chips that count its notes:
/// `People`, `Organizations`. The registry entry's `plural` wins; a built-in
/// kind whose label the registry does not change has a built-in plural; any
/// other kind keeps [labelForKind].
String pluralLabelForKind(String kind, {KindRegistry? registry}) {
  final entry = (registry ?? kindRegistry.value)[kind];
  final plural = entry is Map ? entry['plural'] : null;
  if (plural is String && plural.trim().isNotEmpty) return plural;
  final label = entry is Map ? entry['label'] : null;
  final own = label is String ? label.trim().toLowerCase() : '';
  // A label that only repeats the key or the built-in name keeps the plural.
  if (own.isNotEmpty &&
      own != kind.toLowerCase() &&
      own != labelForKind(kind, registry: const {}).toLowerCase()) {
    return label as String;
  }
  return switch (kind) {
    'note' => 'Notes',
    'article' => 'Articles',
    'task' => 'Tasks',
    'file' => 'Files',
    'project' => 'Projects',
    'idea' => 'Ideas',
    'screenshot' => 'Screenshots',
    'person' => 'People',
    'org' || 'organization' || 'company' => 'Organizations',
    'place' => 'Places',
    'website' => 'Websites',
    'event' => 'Events',
    'paper' => 'Papers',
    'chapter' => 'Chapters',
    'typst-file' => 'Typst files',
    'news-item' => 'News items',
    'channel' => 'Channels',
    _ => labelForKind(kind, registry: registry),
  };
}
