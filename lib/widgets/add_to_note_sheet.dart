// Surface: editor
import 'package:material_ui/material_ui.dart';

import '../controlled_editor.dart';
import '../rich_editor.dart';
import 'package:anthorum_ui/ds/ds.dart';

/// Width of "Add to note" next to its button on a large window: four columns.
const kAddToNoteWidth = 680.0;

/// What "Add to page" shows at once, in this order.
const kEverydayActions = [
  MagicAction.photo,
  MagicAction.attachment,
  MagicAction.task,
  MagicAction.noteLink,
  MagicAction.table,
  MagicAction.heading,
  MagicAction.list,
];

/// The rest, each with a line that says what it does.
const Map<MagicAction, String> kMoreForWriting = {
  MagicAction.mention: 'Name someone or somewhere in a line',
  MagicAction.tag: 'A word to find this page by',
  MagicAction.date: 'A day, linked to your calendar',
  MagicAction.time: 'The time it is now',
  MagicAction.project: 'Put this page in a trip or project',
  MagicAction.audio: 'Record your voice or add a sound file',
  MagicAction.bold: 'Thicker letters',
  MagicAction.italic: 'Slanted letters',
  MagicAction.underline: 'A line under the words',
  MagicAction.strike: 'A line through the words',
  MagicAction.highlight: 'Mark words with a colour',
  MagicAction.mono: 'Every letter the same width',
  MagicAction.citation: 'The book or paper it comes from',
  MagicAction.equation: 'Write maths',
  MagicAction.block: 'Boxes, code and other ready parts',
  MagicAction.report: 'A PDF made from your pages',
  MagicAction.articles: 'Keep the pages behind your links to read',
  MagicAction.draft: 'Words for you that are not printed',
};

// Frame: add_to_note_sheet, add_to_note_popover
/// "Add to note": everything that can go into a note, all in sight at once.
/// A phone gets small tiles, four in a row; a large window gets a list in four
/// columns with a search field. Pops the chosen [MagicAction].
class AddToNoteSheet extends StatefulWidget {
  const AddToNoteSheet({super.key, this.canDraft = false});

  /// Draft notes need the project template's `draft`.
  final bool canDraft;

  @override
  State<AddToNoteSheet> createState() => _AddToNoteSheetState();
}

class _AddToNoteSheetState extends State<AddToNoteSheet> {
  String _query = '';
  bool _more = false;

  List<MagicAction> get _moreActions => [
    for (final action in kMoreForWriting.keys)
      if (action != MagicAction.draft || widget.canDraft) action,
  ];

  List<MagicAction> get _matches => [
    for (final action in [...kEverydayActions, ..._moreActions])
      if (magicActionMatches(action, _query.trim())) action,
  ];

  void _pick(MagicAction action) => Navigator.pop(context, action);

  @override
  Widget build(BuildContext context) => PopoverScope.of(context)
      ? _columns(context)
      : AppSheet(
          title: 'Add to page',
          children: [
            _tiles(context, kEverydayActions),
            ListTile(
              key: const Key('add-to-page-more'),
              contentPadding: EdgeInsets.zero,
              minTileHeight: kMinTapTarget,
              title: const Text('More for writing'),
              trailing: Icon(_more ? Icons.expand_less : Icons.expand_more),
              onTap: () => setState(() => _more = !_more),
            ),
            if (_more) _list(context, _moreActions),
          ],
        );

  Widget _heading(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(top: kSpace8, bottom: kSpace4),
    child: Text(
      text,
      style: Theme.of(context).textTheme.labelMedium?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );

  Widget _icon(BuildContext context, MagicAction action) =>
      action == MagicAction.heading
      ? Text('H1', style: Theme.of(context).textTheme.titleMedium)
      : Icon(kMagicActionDisplay[action]!.$1);

  Widget _tiles(BuildContext context, List<MagicAction> actions) => GridView(
    shrinkWrap: true,
    primary: false,
    padding: EdgeInsets.zero,
    physics: const NeverScrollableScrollPhysics(),
    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: 4,
      // An icon and two lines of label.
      mainAxisExtent:
          kIcon +
          kSpace12 +
          MediaQuery.textScalerOf(
            context,
          ).scale(2 * _lineHeight(Theme.of(context).textTheme.bodySmall!)),
    ),
    children: [
      for (final action in actions)
        _Choice(
          label: kMagicActionDisplay[action]!.$2,
          onTap: () => _pick(action),
          child: Padding(
            padding: const EdgeInsets.only(top: kSpace4),
            child: Column(
              spacing: kSpace4,
              children: [
                SizedBox(
                  height: kIcon,
                  child: Center(child: _icon(context, action)),
                ),
                Text(
                  kMagicActionDisplay[action]!.$2,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
    ],
  );

  static double _lineHeight(TextStyle style) =>
      style.fontSize! * (style.height ?? 1.4);

  Widget _columns(BuildContext context) {
    final searching = _query.trim().isNotEmpty;
    final matches = searching ? _matches : const <MagicAction>[];
    final more = _moreActions;
    final half = (more.length / 2).ceil();
    return AppSheet(
      title: 'Add to page',
      children: [
        AppSearchField(
          hintText: 'Search all ${kEverydayActions.length + more.length}',
          autofocus: true,
          onChanged: (text) => setState(() => _query = text),
          onSubmitted: (_) {
            if (matches.isNotEmpty) _pick(matches.first);
          },
        ),
        if (searching && matches.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: kSpace16),
            child: Text('Nothing with that name'),
          )
        else if (searching)
          Padding(
            padding: const EdgeInsets.only(top: kSpace8),
            child: _list(context, matches),
          )
        else
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: kSpace8,
            children: [
              for (final (flex, title, actions) in [
                (2, 'Add', kEverydayActions),
                (3, 'More for writing', more.take(half).toList()),
                (3, '', more.skip(half).toList()),
              ])
                Expanded(
                  flex: flex,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _heading(context, title),
                      _list(context, actions),
                    ],
                  ),
                ),
            ],
          ),
      ],
    );
  }

  Widget _list(BuildContext context, List<MagicAction> actions) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final action in actions)
        _Choice(
          label: [
            kMagicActionDisplay[action]!.$2,
            ?kMoreForWriting[action],
          ].join(', '),
          onTap: () => _pick(action),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: kMinTapTarget),
            child: Row(
              spacing: kSpace12,
              children: [
                SizedBox(
                  width: kIcon,
                  child: Center(child: _icon(context, action)),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        kMagicActionDisplay[action]!.$2,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      if (kMoreForWriting[action] case final line?)
                        Text(
                          line,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
    ],
  );
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.onTap,
    required this.child,
  });

  final String label;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(kRadiusSmall),
    onTap: onTap,
    // The tile's own text would be read a second time after the label (AU.5).
    child: Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: child,
    ),
  );
}
