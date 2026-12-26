import 'package:material_ui/material_ui.dart';

import '../controlled_editor.dart';
import '../rich_editor.dart';
import 'package:anthorum_ui/ds/ds.dart';

/// Width of "Add to note" next to its button on a large window: four columns.
const kAddToNoteWidth = 680.0;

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

  Map<String, List<MagicAction>> get _groups => {
    for (final MapEntry(:key, :value) in kMagicActionGroups.entries)
      key: [
        for (final action in value)
          if (action != MagicAction.draft || widget.canDraft) action,
      ],
  };

  List<MagicAction> get _matches {
    final query = _query.trim().toLowerCase();
    return [
      for (final action in _groups.values.expand((actions) => actions))
        if (kMagicActionDisplay[action]!.$2.toLowerCase().contains(query))
          action,
    ];
  }

  void _pick(MagicAction action) => Navigator.pop(context, action);

  @override
  Widget build(BuildContext context) => PopoverScope.of(context)
      ? _columns(context)
      : AppSheet(
          title: 'Add to page',
          children: [
            for (final MapEntry(:key, :value) in _groups.entries) ...[
              _heading(context, key),
              _tiles(context, value),
            ],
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
    final groups = _groups;
    final insert = groups['Insert']!;
    final half = (insert.length / 2).ceil();
    final searching = _query.trim().isNotEmpty;
    final matches = searching ? _matches : const <MagicAction>[];
    return AppSheet(
      title: 'Add to page',
      children: [
        AppSearchField(
          hintText: 'Search all ${groups.values.expand((g) => g).length}',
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
              for (final (title, actions) in [
                ('Insert', insert.take(half).toList()),
                ('', insert.skip(half).toList()),
                for (final MapEntry(:key, :value) in groups.entries)
                  if (key != 'Insert') (key, value),
              ])
                Expanded(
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
          label: kMagicActionDisplay[action]!.$2,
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
                  child: Text(
                    kMagicActionDisplay[action]!.$2,
                    style: Theme.of(context).textTheme.bodyMedium,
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
