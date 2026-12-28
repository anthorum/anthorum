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

/// What, where and why for a repair, in words ([noteTitle] = title of the note named by `record.subject`).
({String what, String where, String why}) healSentence(
  HealRecord record,
  String noteTitle,
) {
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
      why: [
        if (title != null) ?message,
        if (isHealProtectedPath(record.subject))
          'Change it in the app that owns this folder',
      ].join('. '),
    );
  }
  return switch (record.detector) {
    'create-page' => (
      what: "Create page '$target'",
      where: 'linked from $noteTitle',
      why: 'the link points to a page that does not exist',
    ),
    'drop-link' || 'deleted-target' => (
      what: "Unlink '$target'",
      where: 'in $noteTitle',
      why: 'the page was deleted',
    ),
    'empty-target' => (
      what: 'Remove empty link',
      where: 'in $noteTitle',
      why: 'the link has no target',
    ),
    'journal-date' => (
      what: 'Fix date link',
      where: 'in $noteTitle',
      why: 'the date link does not match a daily page',
    ),
    'literal-code' => (
      what: 'Show text literally',
      where: 'in $noteTitle',
      why: 'the text was read as code',
    ),
    'case-only' => (
      what: 'Fix capitalisation of link',
      where: 'in $noteTitle',
      why: 'the link differs from the page name only in capitals',
    ),
    'md-path' => (
      what: 'Fix Markdown path link',
      where: 'in $noteTitle',
      why: 'the link uses a Markdown path',
    ),
    'anchor' => (
      what: 'Fix heading link',
      where: 'in $noteTitle',
      why: 'the heading the link points to changed',
    ),
    'redirect' => (
      what: 'Point link to moved page',
      where: 'in $noteTitle',
      why: 'the page was renamed or moved',
    ),
    'raw-ref' => (
      what: 'Fix link inside code',
      where: 'in $noteTitle',
      why: 'the link sits inside code',
    ),
    'same-name' => (
      what: 'Link to the page of the same name',
      where: 'in $noteTitle',
      why: 'a page with this name exists',
    ),
    'needs-import' => (
      what: 'Page needs import',
      where: 'in $noteTitle',
      why: 'the page lacks the Anthorum import line',
    ),
    'markdown-heading' => (
      what: 'Fix heading',
      where: where,
      why: 'a Markdown heading shows as text',
    ),
    'star-bullet' => (
      what: 'Fix bullet',
      where: where,
      why: 'a * at the start of a line opens bold text',
    ),
    'markdown-inline' => (
      what: 'Fix Markdown text',
      where: where,
      why: 'bold, a link or a line break shows as raw text',
    ),
    'glued-link' => (
      what: 'Add a missing space',
      where: where,
      why: 'a web address runs into the next item',
    ),
    'escaped-bullet' => (
      what: 'Make it a bullet',
      where: where,
      why: 'an escaped dash shows as text',
    ),
    'plus-bullet' => (
      what: 'Make them bullets',
      where: where,
      why: 'imported + bullets show as numbers',
    ),
    'markdown-task' => (
      what: 'Make it a task',
      where: where,
      why: 'an imported task shows as text',
    ),
    'markdown-table' => (
      what: 'Make it a table',
      where: where,
      why: 'a Markdown table shows as text',
    ),
    'wiki-link' => (
      what: 'Link the page',
      where: where,
      why: '[[name]] shows as raw text and a page has this name',
    ),
    'dangling-link' => (
      what: 'Link to the page that exists',
      where: where,
      why: 'the link points to a missing page',
    ),
    'model-fix' => (
      what: 'Fix a Typst error',
      where: where,
      why: 'the page did not compile',
    ),
    _ => (
      what: record.detector,
      where: 'in $noteTitle',
      why: 'the repair was detected automatically',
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
  });
  final List<HealCard> cards;
  final Future<void> Function(HealCard) onAccept, onDecline, onLater;

  /// Tap on the note title opens its path.
  final ValueChanged<String>? onOpen;

  /// Title lookup by path.
  final String Function(String path)? titleOf;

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
                    Text(
                      healDetectorLabel(card.record.detector),
                      style: text.bodySmall,
                    ),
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
                    if (s.why.isNotEmpty) Text(s.why, style: text.bodySmall),
                    if (card.record.detector == 'create-page')
                      Text('New page starts with: ${card.after}')
                    else if (card.record.edits.isNotEmpty) ...[
                      Text('Before: ${card.before}'),
                      Text('After: ${card.after}'),
                    ],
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
