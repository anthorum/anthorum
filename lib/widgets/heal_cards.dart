import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart' show HealRecord;

import 'constants.dart';

/// One review card: [before] and [after] are the span with context (`healPreview`).
class HealCard {
  const HealCard(this.record, this.before, this.after);
  final HealRecord record;
  final String before, after;
}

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
    required this.recent,
    required this.onAccept,
    required this.onDecline,
    required this.onLater,
    required this.onUndo,
    this.onOpen,
    this.titleOf,
  });
  final List<HealCard> cards;
  final List<HealRecord> recent; // auto-fixed lately, newest first
  final Future<void> Function(HealCard) onAccept, onDecline, onLater;
  final Future<void> Function(HealRecord) onUndo;

  /// Tap on the note title opens its path.
  final ValueChanged<String>? onOpen;

  /// Title lookup by path.
  final String Function(String path)? titleOf;

  @override
  State<HealCardsPanel> createState() => _HealCardsPanelState();
}

class _HealCardsPanelState extends State<HealCardsPanel> {
  var _shown = kHealCardsPage;
  var _shownRecent = kHealCardsPage;

  @override
  Widget build(BuildContext context) {
    final HealCardsPanel(
      :cards,
      :recent,
      :onAccept,
      :onDecline,
      :onLater,
      :onUndo,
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
    String cut(String value) =>
        value.length > 40 ? value.substring(0, 40) : value;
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
                    Text(s.why, style: text.bodySmall),
                    if (card.record.detector == 'create-page')
                      Text('New page starts with: ${card.after}')
                    else ...[
                      Text('Before: ${card.before}'),
                      Text('After: ${card.after}'),
                    ],
                    Text(card.before, style: text.bodySmall),
                    Text(card.after, style: text.bodySmall),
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
        if (recent.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: kSpace16,
              vertical: kSpace8,
            ),
            child: Text('Recently auto-fixed', style: text.titleSmall),
          ),
        for (final record in recent.take(_shownRecent))
          Builder(
            builder: (context) {
              final title = titleOf?.call(record.subject) ?? record.subject;
              final what = healSentence(record, title).what;
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: kSpace16),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('$what in $title', style: text.bodyMedium),
                          Text(
                            healDetectorLabel(record.detector),
                            style: text.bodySmall,
                          ),
                          if (record.edits.isNotEmpty)
                            Text(
                              '${cut(record.edits.first.before)} -> ${cut(record.edits.first.after)}',
                            ),
                        ],
                      ),
                    ),
                    action(
                      'undo',
                      record.id,
                      'Undo',
                      'Undo',
                      () => onUndo(record),
                    ),
                  ],
                ),
              );
            },
          ),
        if (recent.length > _shownRecent)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: kSpace8),
            child: TextButton(
              key: const Key('heal-more-recent'),
              onPressed: () => setState(() => _shownRecent += kHealCardsPage),
              child: Text('Show more (${recent.length - _shownRecent} left)'),
            ),
          ),
      ],
    );
  }
}
