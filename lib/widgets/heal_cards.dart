import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        HealExample,
        HealRecord,
        articlesOffPath,
        formatDetectorTier,
        isHealProtectedPath,
        problemTitles;

import '../heal_card.dart';
import 'heal_look.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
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

/// The page or day that the link in [markup] opens.
String? _linkTarget(String markup) => RegExp(
  r'\.(?:ref-note|date-ref)\(\s*"((?:\\.|[^"\\])*)"',
).firstMatch(markup)?[1]?.replaceAllMapped(RegExp(r'\\(.)'), (m) => m[1]!);

/// Whether [record] takes whole lines away: a line that is only a dead link.
bool healTakesLines(HealRecord record) =>
    record.edits.isNotEmpty &&
    record.edits.first.before.isNotEmpty &&
    record.edits.first.after.isEmpty;

/// A repair in plain words: what to do, where, and what will change on the
/// page ([noteTitle] = title of the note named by `record.subject`). The words
/// themselves are in the card's examples.
({String what, String where, String change}) healSentence(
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
      change: [
        if (title != null) ?message,
        if (isHealProtectedPath(record.subject))
          'Change it in the app that owns this folder',
      ].join('. '),
    );
  }
  const gone = 'The link leads to a page that is gone.';
  const stay = 'Your words stay.';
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
      change: healTakesLines(record)
          ? '$gone The crossed-out line goes away.'
          : '$gone The words stay, only the link goes.',
    ),
    'empty-target' => (
      what: 'Remove a dead link',
      where: where,
      change: 'The link leads nowhere. The words stay, only the link goes.',
    ),
    'journal-date' => (
      what: 'Repair a link to a day',
      where: where,
      change: 'The link will open the day it names.',
    ),
    'literal-code' => (
      what: 'Show it as text',
      where: where,
      change: 'This is no link. It will show as you typed it.',
    ),
    'raw-ref' => (
      what: 'Repair a link',
      where: where,
      change: 'The link shows as code now. It will be a link you can tap.',
    ),
    'case-only' ||
    'md-path' ||
    'redirect' ||
    'same-name' ||
    'dangling-link' => (
      what: 'Repair a link',
      where: where,
      change: 'The link will open the right page again.',
    ),
    'anchor' => (
      what: 'Repair a link',
      where: where,
      change:
          'The heading behind this link has another name now. '
          'The link will open it again.',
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
      change: 'The line will show as a heading. $stay',
    ),
    'star-bullet' || 'escaped-bullet' || 'plus-bullet' => (
      what: 'Make it a list',
      where: where,
      change: 'Each line will show as a point in a list. $stay',
    ),
    'markdown-inline' => (
      what: 'Tidy up signs in the text',
      where: where,
      change:
          'The text will show properly, without signs such as ** or [ ]. '
          '$stay',
    ),
    'glued-link' => (
      what: 'Add a missing space',
      where: where,
      change: 'A space after the web address, so that the address opens.',
    ),
    'markdown-task' => (
      what: 'Make it a task',
      where: where,
      change: 'The line will be a task you can tick off. $stay',
    ),
    'markdown-table' => (
      what: 'Make it a table',
      where: where,
      change: 'The lines will show as a table with rows and columns. $stay',
    ),
    'wiki-link' => (
      what: 'Make it a link',
      where: where,
      change: 'The name in brackets will be a link you can tap.',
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

/// Cards that ask the same question: the first one stands for all of them.
/// Looks and dead links have one right repair each, so one answer does for
/// all; where Anthorum guesses the page of a link, only the same link counts.
List<List<HealCard>> healGroups(List<HealCard> cards) {
  final groups = <String, List<HealCard>>{};
  for (final card in cards) {
    final record = card.record;
    final what = healSentence(record, '').what;
    final edit = record.edits.firstOrNull;
    final key = switch (record.detector) {
      _ when edit == null => record.id,
      'create-page' || 'model-fix' => record.id,
      'drop-link' ||
      'deleted-target' ||
      'empty-target' => '$what ${healTakesLines(record)}',
      'same-name' ||
      'wiki-link' ||
      'dangling-link' => '$what\n${edit.before}\n${edit.after}',
      final d when formatDetectorTier.containsKey(d) => what,
      'journal-date' || 'raw-ref' || 'literal-code' => what,
      'case-only' || 'md-path' || 'redirect' || 'anchor' => '$what, sure',
      _ => record.id,
    };
    (groups[key] ??= []).add(card);
  }
  return groups.values.toList();
}

/// Places of a card, and cards of one kind, added per "Show more": a vault with
/// thousands of broken links built every card at once (FR recheck on the P30).
const kHealCardsPage = 20;

/// Cards of one kind shown before "and N more", so one kind can't flood.
const kHealCardsOfKind = 5;

/// The repairs that need an answer. The same repair in many places is one
/// card; "Show all" lists its places, each with its own answer.
class HealCardsPanel extends StatefulWidget {
  const HealCardsPanel({
    super.key,
    required this.cards,
    required this.onAccept,
    required this.onDecline,
    required this.onLater,
    required this.onNever,
    this.onOpen,
    this.titleOf,
    this.titleOfTarget,
  });
  final List<HealCard> cards;
  final Future<void> Function(List<HealCard>) onAccept, onDecline, onLater;

  /// "Never ask this here" for one kind, named by its detector.
  final Future<void> Function(String detector) onNever;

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
  /// The kinds opened past [kHealCardsOfKind], with how many cards they show.
  final _kinds = <String, int>{};

  /// The open groups, by the first card, with how many places they show.
  final _open = <String, int>{};

  String _title(HealCard card) =>
      widget.titleOf?.call(card.record.subject) ?? card.record.subject;

  @override
  Widget build(BuildContext context) {
    final kinds = <String, List<List<HealCard>>>{};
    for (final group in healGroups(widget.cards)) {
      (kinds[group.first.record.detector] ??= []).add(group);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final MapEntry(key: kind, value: groups) in kinds.entries) ...[
          for (final group in groups.take(_kinds[kind] ?? kHealCardsOfKind))
            _group(context, group),
          if (groups.length > (_kinds[kind] ?? kHealCardsOfKind))
            _more(
              Key('heal-more-$kind'),
              'and ${groups.length - (_kinds[kind] ?? kHealCardsOfKind)} more',
              () => setState(
                () => _kinds[kind] =
                    (_kinds[kind] ?? kHealCardsOfKind) + kHealCardsPage,
              ),
            ),
        ],
      ],
    );
  }

  Widget _more(Key key, String label, VoidCallback onPressed) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: kSpace8),
    child: TextButton(key: key, onPressed: onPressed, child: Text(label)),
  );

  Widget _group(BuildContext context, List<HealCard> group) {
    final text = Theme.of(context).textTheme;
    final first = group.first;
    final id = first.record.id;
    final s = healSentence(first.record, _title(first));
    final open = _open[id];
    final pages = {for (final card in group) card.record.subject}.length;
    final places = group.fold(0, (n, card) => n + card.record.edits.length);
    return Padding(
      key: Key('heal-card-$id'),
      padding: const EdgeInsets.symmetric(vertical: kSpace8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: kSpace16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(s.what, style: text.titleSmall)),
                    PopupMenuButton<String>(
                      key: Key('heal-kind-$id'),
                      tooltip: 'About this kind of question',
                      icon: const Icon(AppIcons.overflow),
                      onSelected: widget.onNever,
                      itemBuilder: (_) => [
                        // Surface: moreIncoming
                        PopupMenuItem(
                          value: first.record.detector,
                          child: const Text('Never ask this here'),
                        ),
                      ],
                    ),
                  ],
                ),
                if (group.length > 1)
                  Text(
                    pages == 1
                        ? '$places places in ${_title(first)}'
                        : '$places places on $pages pages',
                    style: text.bodySmall,
                  )
                else if (s.where.isNotEmpty)
                  _where(context, first, s.where),
                if (s.change.isNotEmpty) Text(s.change),
                // One example; the open list shows it with the others.
                if (open == null)
                  _examples(
                    context,
                    first,
                    limit: group.length > 1 ? 1 : 2,
                    where: group.length > 1,
                  ),
                // Nobody can judge a model's repair without seeing it.
                if (first.record.detector == 'model-fix')
                  ExpansionTile(
                    key: Key('heal-code-$id'),
                    tilePadding: EdgeInsets.zero,
                    title: Text('Show the code', style: text.bodyMedium),
                    expandedCrossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Before: ${first.before}'),
                      Text('After: ${first.after}'),
                    ],
                  ),
                // A page that was made is not listed there.
                if (first.record.edits.isNotEmpty &&
                    first.record.detector != 'create-page')
                  Text(
                    'You can undo it later under Did by itself.',
                    style: text.bodySmall,
                  ),
                _answers(group),
              ],
            ),
          ),
          if (group.length > 1) ...[
            _more(
              Key('heal-all-$id'),
              open == null ? 'Show all ${group.length}' : 'Show less',
              () => setState(
                () => open == null
                    ? _open[id] = kHealCardsPage
                    : _open.remove(id),
              ),
            ),
            for (final card in group.take(open ?? 0))
              Padding(
                key: Key('heal-place-${card.record.id}'),
                padding: const EdgeInsetsDirectional.only(
                  start: kSpace24,
                  end: kSpace16,
                  bottom: kSpace8,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _examples(context, card, where: true),
                    _answers([card], place: true),
                  ],
                ),
              ),
            if (open != null && group.length > open)
              _more(
                Key('heal-all-more-$id'),
                'Show more (${group.length - open} left)',
                () => setState(() => _open[id] = open + kHealCardsPage),
              ),
          ],
        ],
      ),
    );
  }

  Widget _where(BuildContext context, HealCard card, String where) => InkWell(
    onTap: widget.onOpen == null
        ? null
        : () => widget.onOpen!(card.record.subject),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: kMinTapTarget),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(where, style: Theme.of(context).textTheme.bodySmall),
      ),
    ),
  );

  /// The answers to [cards]; of one [place] of a group when it is open.
  Widget _answers(List<HealCard> cards, {bool place = false}) {
    final id = '${place ? 'place-' : ''}${cards.first.record.id}';
    final all = cards.length > 1 ? ' all' : '';
    Widget action(
      String name,
      String tip,
      String label,
      Future<void> Function(List<HealCard>) onTap,
    ) => Tooltip(
      message: tip,
      child: TextButton(
        key: Key('heal-$name-$id'),
        style: TextButton.styleFrom(
          minimumSize: const Size(kMinTapTarget, kMinTapTarget),
        ),
        onPressed: () => onTap(cards),
        child: Text(label),
      ),
    );
    return Align(
      alignment: Alignment.centerRight,
      child: Wrap(
        alignment: WrapAlignment.end,
        children: [
          if (cards.first.record.edits.isNotEmpty)
            action('accept', 'Accept', 'Apply$all', widget.onAccept),
          action('decline', 'Decline', 'Reject$all', widget.onDecline),
          action('later', 'Later', 'Later', widget.onLater),
        ],
      ),
    );
  }

  /// The lines now and after, as the page shows them.
  Widget _examples(
    BuildContext context,
    HealCard card, {
    int limit = 2,
    bool where = false,
  }) {
    final record = card.record;
    // A new page has no lines yet, and a model's repair is code.
    if (record.edits.isEmpty ||
        const {'create-page', 'model-fix'}.contains(record.detector)) {
      return const SizedBox.shrink();
    }
    final examples = card.examples.isEmpty
        ? [HealExample(record.edits.first.before, record.edits.first.after)]
        : card.examples;
    final text = Theme.of(context).textTheme;
    final more = record.edits.length - limit;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (where) _where(context, card, 'in ${_title(card)}'),
        for (final example in examples.take(limit))
          _example(context, card, example),
        if (more > 0)
          Text(
            more == 1
                ? 'and 1 more place on this page'
                : 'and $more more places on this page',
            style: text.bodySmall,
          ),
      ],
    );
  }

  Widget _example(BuildContext context, HealCard card, HealExample example) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    final detector = card.record.detector;
    final gone = example.after.trim().isEmpty;
    final target = _linkTarget(card.record.edits.first.after);
    final page = target == null ? null : widget.titleOfTarget?.call(target);
    // The words of a repaired link stay the same: say what it opens.
    final (String? opensNow, String? opensAfter) = switch (detector) {
      'drop-link' ||
      'deleted-target' ||
      'empty-target' => ('The link opens nothing', gone ? null : 'No link'),
      'raw-ref' => ('Shows as code', null),
      'case-only' ||
      'md-path' ||
      'redirect' ||
      'same-name' ||
      'dangling-link' => (
        'The link opens nothing',
        page == null ? 'The link opens the page' : 'The link opens “$page”',
      ),
      'journal-date' => (
        'The link opens nothing',
        'The link opens the day${target == null ? '' : ' $target'}',
      ),
      'wiki-link' => (null, page == null ? null : 'The link opens “$page”'),
      _ => (null, null),
    };
    Widget side(String label, String? opens, {required bool after}) => Padding(
      padding: const EdgeInsets.all(kSpace8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: kSpace4,
        children: [
          Text(label, style: theme.textTheme.labelMedium),
          if (example.above.isNotEmpty) HealLook(example.above, quiet: true),
          HealLook(
            after && !gone ? example.after : example.before,
            gone: after && gone,
          ),
          if (example.below.isNotEmpty) HealLook(example.below, quiet: true),
          if (opens != null) Text(opens, style: small),
        ],
      ),
    );
    return Container(
      margin: const EdgeInsets.symmetric(vertical: kSpace8),
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(kRadiusMedium),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          side('Now', opensNow, after: false),
          Divider(height: 1, color: theme.colorScheme.outlineVariant),
          side('After', opensAfter, after: true),
        ],
      ),
    );
  }
}
