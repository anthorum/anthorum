import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show HealRecord, articlesOffPath, isHealProtectedPath, problemTitles;

import '../heal_card.dart';
import 'package:anthorum_ui/ds/constants.dart';

export '../heal_card.dart';

/// Short plain label of a detector name, e.g. 'journal-date' -> 'Journal date'; an unknown name is returned as is.
String healDetectorLabel(String detector) => switch (detector) {
  'empty-target' => 'Empty link',
  'journal-date' => 'Journal date',
  'literal-code' => 'Literal text',
  'case-only' => 'Capitalisation',
  'md-path' => 'Markdown path',
  'anchor' => 'Heading link',
  'redirect' => 'Moved page',
  'raw-ref' => 'Link in code',
  'same-name' => 'Same page',
  'create-page' => 'Missing page',
  'needs-import' => 'Needs import',
  'drop-link' => 'Dead link',
  'deleted-target' => 'Deleted page',
  'markdown-heading' => 'Markdown heading',
  'star-bullet' => 'Star bullet',
  'markdown-inline' => 'Markdown text',
  'glued-link' => 'Link without a space',
  'escaped-bullet' => 'Escaped bullet',
  'plus-bullet' => 'Numbered bullets',
  'markdown-task' => 'Markdown task',
  'markdown-table' => 'Markdown table',
  'wiki-link' => 'Double brackets',
  'dangling-link' => 'Link to a missing page',
  'model-fix' => 'Typst error',
  'missing-note-header' => 'Page header',
  'plaintext-secret' => 'Written password',
  'auto-entities' => 'Old generated block',
  'merge-residue' => 'Old merge',
  'unreadable' => 'Unreadable page',
  'duplicate-note-id' => 'Shared page id',
  'typst-compile-error' => 'Typst error',
  'articles-off' => 'Articles',
  _ => detector,
};

/// [markup] as a person reads it on the page, in one line and cut when long.
String healWords(String markup) {
  final rows = [
    for (final line in markup.split('\n'))
      // The line under the head of a Markdown table has no words.
      if (!RegExp(r'^\s*\|[\s:|-]+\|?\s*$').hasMatch(line))
        line.trim().startsWith('|')
            ? line
                  .split('|')
                  .map((cell) => cell.trim())
                  .where((cell) => cell.isNotEmpty)
                  .join(', ')
            : line,
  ];
  final words = rows
      .join('\n')
      .replaceAllMapped(
        RegExp(
          r'#(?:tylog|anthorum)\.[\w-]+\((?:"(?:\\.|[^"\\])*"|[^")])*\)'
          r'(?:\[((?:\\.|[^\]\\])*)\])?',
        ),
        (m) => m[1] ?? '',
      )
      .replaceAllMapped(RegExp(r'\[\[(?:[^\]|]*\|)?([^\]]*)\]\]'), (m) => m[1]!)
      // A Markdown or Typst link keeps its label.
      .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)\s]*\)'), (m) => m[1]!)
      .replaceAllMapped(RegExp(r'#link\("[^"]*"\)\[([^\]]*)\]'), (m) => m[1]!)
      .replaceAll(
        RegExp(
          r'^\s*(?:(?:\\?[-+*]|#+|=+)\s+)?(?:\[[ xX]\]\s+)?',
          multiLine: true,
        ),
        '',
      )
      .replaceAll(RegExp(r'\*\*|__'), '')
      .replaceAllMapped(RegExp(r'\\([^\w\s])'), (m) => m[1]!)
      .replaceAll(RegExp(r'\\(?=\s|$)'), '')
      .trim()
      .replaceAll(RegExp(r'\s*\n\s*'), '; ')
      .replaceAll(RegExp(r'\s+'), ' ');
  return words.length > 60 ? '${words.substring(0, 60).trimRight()}…' : words;
}

/// The page or day that the link in [markup] opens.
String? _linkTarget(String markup) => RegExp(
  r'\.(?:ref-note|date-ref)\(\s*"((?:\\.|[^"\\])*)"',
).firstMatch(markup)?[1]?.replaceAllMapped(RegExp(r'\\(.)'), (m) => m[1]!);

/// A repair in plain words: what to do, where, and what will change on the
/// page ([noteTitle] = title of the note named by `record.subject`).
/// [titleOfTarget] names the page a repaired link opens.
({String what, String where, String change}) healSentence(
  HealRecord record,
  String noteTitle, {
  String? Function(String target)? titleOfTarget,
}) {
  final target = record.evidence['target'] as String? ?? '';
  final where = record.edits.length > 1
      ? 'in $noteTitle, ${record.edits.length} places'
      : 'in $noteTitle';
  // Only a person can mend it: the card opens the page (`openPageCards`).
  final title = problemTitles[record.detector];
  final message = record.evidence['message'] as String?;
  if (record.edits.isEmpty && (title != null || message != null)) {
    final line = record.evidence['line'];
    return (
      what: title ?? message!,
      where: record.subject == articlesOffPath
          ? ''
          : 'in $noteTitle${line == null ? '' : ', line $line'}',
      change: [
        if (title != null) ?message,
        if (isHealProtectedPath(record.subject))
          'Change it in the app that owns this folder',
      ].join('. '),
    );
  }
  final edit = record.edits.firstOrNull;
  final words = healWords(edit?.before ?? '');
  final named = words.isEmpty ? 'The text' : '“$words”';
  final link = words.isEmpty ? 'The link' : '“$words”';
  final to = _linkTarget(edit?.after ?? '');
  final page = to == null ? null : titleOfTarget?.call(to);
  final opens = page == null
      ? '$link will open the right page again.'
      : '$link will open the page “$page”.';
  const same = 'Only the look changes, your words stay.';
  return switch (record.detector) {
    'create-page' => (
      what: 'Make a page called “$target”',
      where: 'linked from $noteTitle',
      change:
          'A link leads to this page, but there is no such page yet. '
          'You get an empty page with this name.',
    ),
    'drop-link' || 'deleted-target' => (
      what: 'Remove a dead link',
      where: where,
      change: (edit?.after ?? '').isEmpty
          ? '$link leads to a page that is gone. The line with this link '
                'goes away.'
          : '$link leads to a page that is gone. The words stay, only the '
                'link goes.',
    ),
    'empty-target' => (
      what: 'Remove a dead link',
      where: where,
      change: '$link leads nowhere. The words stay, only the link goes.',
    ),
    'journal-date' => (
      what: 'Repair a link to a day',
      where: where,
      change: '$link will open the day ${to ?? 'it names'}.',
    ),
    'literal-code' => (
      what: 'Show it as text',
      where: where,
      change: '$named is no link. It will show as you typed it.',
    ),
    'raw-ref' => (
      what: 'Repair a link',
      where: where,
      change: '$link shows as code now. It will be a link you can tap.',
    ),
    'case-only' ||
    'md-path' ||
    'redirect' ||
    'same-name' ||
    'dangling-link' => (
      what: 'Repair a link',
      where: where,
      change: '$link leads nowhere now. $opens',
    ),
    'anchor' => (
      what: 'Repair a link',
      where: where,
      change:
          'The heading behind this link has another name now. '
          '$opens',
    ),
    'needs-import' => (
      what: 'Something on this page can’t show',
      where: where,
      change:
          'The page uses a part of an older app that Anthorum does not '
          'have. Anthorum can’t repair it by itself.',
    ),
    'markdown-heading' => (
      what: 'Make it a heading',
      where: where,
      change: '$named will show as a heading. $same',
    ),
    'star-bullet' || 'escaped-bullet' || 'plus-bullet' => (
      what: 'Make it a list',
      where: where,
      change: '$named will show as a point in a list. $same',
    ),
    'markdown-inline' => (
      what: 'Tidy up signs in the text',
      where: where,
      change:
          '$named will show properly, without signs such as ** or [ ]. '
          '$same',
    ),
    'glued-link' => (
      what: 'Add a missing space',
      where: where,
      change: 'A space after the web address, so that the address opens.',
    ),
    'markdown-task' => (
      what: 'Make it a task',
      where: where,
      change: '$named will be a task you can tick off. Your words stay.',
    ),
    'markdown-table' => (
      what: 'Make it a table',
      where: where,
      change: '$named will show as a table with rows and columns. $same',
    ),
    'wiki-link' => (
      what: 'Make it a link',
      where: where,
      change: opens.replaceFirst(' again', ''),
    ),
    'model-fix' => (
      what: 'Repair a page that can’t show',
      where: where,
      change:
          'A mistake in its code stops this page. An AI model suggests a '
          'repair; it can be wrong.',
    ),
    _ => (
      what: 'Repair this page',
      where: where,
      change: 'Anthorum found something here that it can repair.',
    ),
  };
}

/// Cards shown at first and added per "Show more": a vault with thousands of
/// broken links built every card at once (FR recheck on the P30).
const kHealCardsPage = 20;

class HealCardsPanel extends StatefulWidget {
  const HealCardsPanel({
    super.key,
    required this.cards,
    required this.onAccept,
    required this.onDecline,
    required this.onLater,
    this.onOpen,
    this.titleOf,
    this.titleOfTarget,
  });
  final List<HealCard> cards;
  final Future<void> Function(HealCard) onAccept, onDecline, onLater;

  /// Tap on the note title opens its path.
  final ValueChanged<String>? onOpen;

  /// Title lookup by path.
  final String Function(String path)? titleOf;

  /// Title lookup by what a link names: an id or a path.
  final String? Function(String target)? titleOfTarget;

  @override
  State<HealCardsPanel> createState() => _HealCardsPanelState();
}

class _HealCardsPanelState extends State<HealCardsPanel> {
  var _shown = kHealCardsPage;

  @override
  Widget build(BuildContext context) {
    final HealCardsPanel(
      :cards,
      :onAccept,
      :onDecline,
      :onLater,
      :onOpen,
      :titleOf,
      :titleOfTarget,
    ) = widget;
    final text = Theme.of(context).textTheme;
    final left = cards.length - _shown;
    Widget action(
      String name,
      String id,
      String tip,
      String label,
      VoidCallback onTap,
    ) => Tooltip(
      message: tip,
      child: TextButton(
        key: Key('heal-$name-$id'),
        style: TextButton.styleFrom(
          minimumSize: const Size(kMinTapTarget, kMinTapTarget),
        ),
        onPressed: onTap,
        child: Text(label),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final card in cards.take(_shown))
          Builder(
            builder: (context) {
              final s = healSentence(
                card.record,
                titleOf?.call(card.record.subject) ?? card.record.subject,
                titleOfTarget: titleOfTarget,
              );
              return Padding(
                key: Key('heal-card-${card.record.id}'),
                padding: const EdgeInsets.symmetric(
                  horizontal: kSpace16,
                  vertical: kSpace8,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.what, style: text.titleSmall),
                    if (s.where.isNotEmpty)
                      InkWell(
                        onTap: onOpen == null
                            ? null
                            : () => onOpen(card.record.subject),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            minHeight: kMinTapTarget,
                          ),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(s.where, style: text.bodySmall),
                          ),
                        ),
                      ),
                    if (s.change.isNotEmpty) Text(s.change),
                    if (card.record.edits.isNotEmpty)
                      Text(
                        'You can undo it later under Did by itself.',
                        style: text.bodySmall,
                      ),
                    // Nobody can judge a model's repair without seeing it.
                    if (card.record.detector == 'model-fix')
                      ExpansionTile(
                        key: Key('heal-code-${card.record.id}'),
                        tilePadding: EdgeInsets.zero,
                        title: Text('Show the code', style: text.bodyMedium),
                        expandedCrossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Before: ${card.before}'),
                          Text('After: ${card.after}'),
                        ],
                      ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (card.record.edits.isNotEmpty)
                          action(
                            'accept',
                            card.record.id,
                            'Accept',
                            'Apply',
                            () => onAccept(card),
                          ),
                        action(
                          'decline',
                          card.record.id,
                          'Decline',
                          'Reject',
                          () => onDecline(card),
                        ),
                        action(
                          'later',
                          card.record.id,
                          'Later',
                          'Later',
                          () => onLater(card),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        if (left > 0)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: kSpace8),
            child: TextButton(
              key: const Key('heal-more'),
              onPressed: () => setState(() => _shown += kHealCardsPage),
              child: Text('Show more ($left left)'),
            ),
          ),
      ],
    );
  }
}
