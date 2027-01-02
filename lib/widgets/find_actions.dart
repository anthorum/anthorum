import 'package:anthorum_core/anthorum_core.dart'
    show optionalBuiltInExtensions;
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/surfaces.dart';
import 'package:material_ui/material_ui.dart';

import '../play_build.dart';
import 'incoming/incoming_screen.dart' show IncomingPart;

/// Something the app can do or a setting it has, as Search and Help offer it.
/// Every entry of [Surface] is one; a few more say a job in a person's words.
class Find {
  const Find(
    this.surface,
    this.title, {
    this.keys = '',
    this.words = '',
    this.hint,
    this.devices = false,
    this.part = IncomingPart.asks,
  });

  /// Where it leads.
  final Surface surface;
  final String title;

  /// Words that mean exactly this: they put it first.
  final String keys;

  /// Other words people use for it.
  final String words;

  /// Said on arrival, when the place alone is not the thing.
  final String? hint;

  /// Opens "Add device" rather than the place of [surface].
  final bool devices;

  /// The part to show when [surface] is Incoming.
  final IncomingPart part;

  bool get setting =>
      surface.place == SurfacePlace.settingsGroup ||
      surface.place == SurfacePlace.settingsRow ||
      surface.place == SurfacePlace.maintenance;

  /// The extension that has to be switched on first, or null.
  String? needs(Set<String> enabled) => surface.shownWith(enabled)
      ? null
      : optionalBuiltInExtensions[surface.owner];

  IconData get icon => setting
      ? AppIcons.settings
      : switch (surface.place) {
          SurfacePlace.create => Icons.add,
          SurfacePlace.libraryTab => AppIcons.folder,
          _ => Icons.arrow_forward,
        };
}

const _deleteThing = Find(
  Surface.libraryNotes,
  'Delete a trip, project or book',
  keys: 'delete trip',
  words: 'remove travel erase',
  hint: 'Hold its row, or tap its menu, then choose Delete.',
);

const _writeTask = Find(
  Surface.libraryTasks,
  'Write a task',
  keys: 'task',
  words: 'to do todo reminder new add',
  hint: 'Tap New task.',
);

const _secondPhone = Find(
  Surface.shares,
  'Connect a second phone',
  words: 'device pair computer my other devices sync',
  devices: true,
);

/// The names and words that differ from the entry's own label.
const _named = <Surface, Find>{
  Surface.moreShare: Find(
    Surface.moreShare,
    'Share with someone',
    keys: 'share send',
    words: 'trip travel send invite invitation together family',
  ),
  Surface.moreIncoming: Find(
    Surface.moreIncoming,
    'Incoming',
    keys: 'incoming review',
    words: 'questions suggestions answer accept reject',
  ),
  Surface.pageSharePdf: Find(
    Surface.pageSharePdf,
    'Send this page as PDF',
    keys: 'share pdf',
    words: 'send export print',
  ),
  Surface.shares: Find(
    Surface.shares,
    'About this box › Send some pages',
    keys: 'share',
    words: 'invite send other people family class',
  ),
  Surface.vaultsScan: Find(
    Surface.vaultsScan,
    'Scan a code',
    keys: 'scan qr',
    words: 'join add box invitation camera',
  ),
  Surface.createBook: Find(
    Surface.createBook,
    'Book or PDF',
    keys: 'book pdf ebook',
    words: 'e-book epub open add file read import',
  ),
  Surface.libraryTasks: Find(
    Surface.libraryTasks,
    'Tasks',
    keys: 'task',
    words: 'to do todo list',
  ),
  Surface.libraryCalendar: Find(
    Surface.libraryCalendar,
    'Calendar',
    keys: 'calendar',
    words: 'month date event',
  ),
  Surface.moreHelp: Find(
    Surface.moreHelp,
    'Help',
    keys: 'help',
    words: 'how do I where is manual guide question',
  ),
  Surface.settingsSync: Find(
    Surface.settingsSync,
    'Sync',
    keys: 'sync',
    words: 'backup devices phone computer cloud nextcloud',
  ),
  Surface.moreGraph: Find(
    Surface.moreGraph,
    'Graph',
    keys: 'graph',
    words: 'map links network',
  ),
  Surface.settingsGeneral: Find(
    Surface.settingsGeneral,
    'General',
    words: 'appearance paper size reminders battery formatting',
  ),
  Surface.pageDelete: Find(
    Surface.pageDelete,
    'Delete page…',
    keys: 'delete',
    words: 'remove erase',
  ),
  Surface.vaultsTutorial: Find(
    Surface.vaultsTutorial,
    'Open the tutorial',
    words: 'help learn lessons example',
  ),
};

/// What had an entry of its own before Incoming held it: people still look for
/// it by that name.
const incomingFinds = <Find>[
  Find(
    Surface.moreIncoming,
    'Problems',
    words: 'broken links errors missing pages triage fix',
  ),
  Find(
    Surface.moreIncoming,
    'Duplicates',
    words: 'same double merge pages twice',
  ),
  Find(
    Surface.moreIncoming,
    'Clean up imported pages',
    words: 'logseq import empty',
  ),
  Find(
    Surface.moreIncoming,
    'Repairs',
    words: 'repair healing automatic undo fixed',
    part: IncomingPart.did,
  ),
  Find(
    Surface.moreIncoming,
    'Processing',
    words: 'jobs queue waiting transcription import failed',
    part: IncomingPart.did,
  ),
  Find(
    Surface.moreIncoming,
    'What Anthorum learned',
    words: 'remembers forget names answers decisions',
    part: IncomingPart.remembers,
  ),
];

/// The rows that are no entry of their own.
const _more = <Find>[
  ...incomingFinds,
  _writeTask,
  _deleteThing,
  Find(
    Surface.moreVaults,
    'Delete a box',
    keys: 'delete',
    words: 'remove erase space',
    hint: 'Open the menu beside a box, then choose Delete.',
  ),
  Find(
    Surface.settingsGeneral,
    'Dark or light theme',
    keys: 'dark',
    words: 'night mode colour color appearance',
  ),
  _secondPhone,
];

/// Every [Find] this build offers: one for each entry of [Surface], in its
/// order, then the rows that are a job.
final allFinds = <Find>[..._entries, ..._more];

final _entries = [
  for (final s in Surface.values)
    if (s.owner == null || extensionOffered(s.owner!))
      _named[s] ?? Find(s, s.label),
];

/// How many of [allFinds] stand for an entry of [Surface].
final listed = _entries.length;

/// The "How do I…" rows of Help: what newcomers failed on.
const howDoI = <(String, Find)>[
  ('Open a PDF or a book', Find(Surface.createBook, 'Book or PDF')),
  ('Share a trip', Find(Surface.moreShare, 'Share with someone')),
  ('Delete a trip', _deleteThing),
  ('Write a task', _writeTask),
  ('Find the calendar', Find(Surface.libraryCalendar, 'Calendar')),
  ('Connect a second phone', _secondPhone),
];

List<String> _split(String text) => [
  for (final word in text.toLowerCase().split(RegExp(r'[^a-z0-9]+')))
    if (word.isNotEmpty) word,
];

/// What [query] means, best first. Every word of it has to start a word of the
/// entry's name or words; under two letters nothing matches.
List<Find> findActions(String query) {
  final asked = _split(query);
  final typed = query.trim().toLowerCase();
  if (typed.length < 2 || asked.isEmpty) return const [];
  bool all(List<String> words) =>
      asked.every((a) => words.any((w) => w.startsWith(a)));
  final ranked = <(int, int, Find)>[];
  for (final (i, find) in allFinds.indexed) {
    final title = find.title.toLowerCase();
    final label = find.surface.label.toLowerCase();
    final named = _split('${find.title} ${find.surface.label}');
    final int rank;
    if (title == typed || label == typed) {
      rank = 0;
    } else if (_split(find.keys).contains(typed)) {
      rank = 1;
    } else if (title.startsWith(typed)) {
      rank = 2;
    } else if (all(named)) {
      rank = 3;
    } else if (all([...named, ..._split('${find.keys} ${find.words}')])) {
      rank = 4;
    } else {
      continue;
    }
    ranked.add((rank, i, find));
  }
  ranked.sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
  return [for (final r in ranked) r.$3];
}
