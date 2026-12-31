// Feature: nextcloud
import 'dart:async';
import 'dart:math' as math;

import 'package:anthorum_core/table.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/table/content_list.dart';
import 'package:material_ui/material_ui.dart';

import '../../sync_review.dart';

/// Deletions come first, in the list and in the summary.
const _order = [
  SyncReviewAction.delete,
  SyncReviewAction.change,
  SyncReviewAction.add,
  SyncReviewAction.move,
];

String _what(SyncReviewAction action) => switch (action) {
  SyncReviewAction.add => 'Added',
  SyncReviewAction.change => 'Changed',
  SyncReviewAction.move => 'Moved',
  SyncReviewAction.delete => 'Deleted',
};

IconData _icon(SyncReviewAction action) => switch (action) {
  SyncReviewAction.add => Icons.note_add_outlined,
  SyncReviewAction.change => AppIcons.edit,
  SyncReviewAction.move => Icons.drive_file_rename_outline,
  SyncReviewAction.delete => AppIcons.delete,
};

String _files(int count) => count == 1 ? '1 file' : '$count files';

// Surface: settingsSync
// Frame: sync_review_page, sync_review_changes
/// What a big sync would do, before it moves a file, for the person to answer.
class SyncReviewPage extends StatefulWidget {
  const SyncReviewPage({
    super.key,
    required this.review,
    required this.remoteName,
    required this.titleOf,
    required this.onAnswer,
  });

  final SyncReview review;

  /// The other side, such as `Nextcloud` or a device's name.
  final String remoteName;
  final String Function(String path) titleOf;

  /// False when another list took this one's place.
  final Future<bool> Function(SyncReviewAnswer answer) onAnswer;

  @override
  State<SyncReviewPage> createState() => _SyncReviewPageState();
}

class _SyncReviewPageState extends State<SyncReviewPage> {
  bool _busy = false;

  late final List<SyncReviewItem> _items = [
    for (final action in _order)
      ...widget.review.items.where((item) => item.action == action),
  ];

  String _where(SyncReviewItem item) =>
      item.here ? 'This device' : widget.remoteName;

  /// One line for each kind that occurs, the other side first.
  List<String> get _summary => [
    for (final action in _order)
      for (final here in const [false, true])
        if (_items.where((i) => i.action == action && i.here == here).length
            case final count when count > 0)
          '${_files(count)} would be ${_what(action).toLowerCase()} on '
              '${here ? 'this device' : widget.remoteName}',
  ];

  Future<void> _answer(SyncReviewAnswer answer) async {
    if (_busy) return;
    setState(() => _busy = true);
    var same = false;
    // A false answer is no failure, so guarded does not see it.
    final done = await guarded(context, 'answer the sync', () async {
      same = await widget.onAnswer(answer);
      return null;
    });
    if (!mounted) return;
    if (!done) {
      setState(() => _busy = false);
      return;
    }
    if (!same) showSnack(context, 'The list has changed. Look again.');
    Navigator.pop(context, same);
  }

  VoidCallback? _press(SyncReviewAnswer answer) =>
      _busy ? null : () => unawaited(_answer(answer));

  /// As wide as the list between them, and at the same edge.
  Widget _aligned(Widget child) => Align(
    alignment: AlignmentDirectional.topStart,
    heightFactor: 1,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: kListMaxWidth),
      child: SizedBox(width: double.infinity, child: child),
    ),
  );

  Widget _top(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(kSpace16, 0, kSpace16, kSpace8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final line in _summary)
          Text(line, style: Theme.of(context).textTheme.bodyMedium),
        const SizedBox(height: kSpace8),
        Text(
          'Nothing in this list has happened yet.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ),
  );

  Widget _bottom(BuildContext context) {
    final deleted = widget.review.count(SyncReviewAction.delete);
    final scheme = Theme.of(context).colorScheme;
    final later = TextButton(
      onPressed: _busy ? null : () => Navigator.pop(context),
      child: const Text('Decide later'),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(kSpace16, kSpace8, kSpace16, kSpace8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (deleted > 0) ...[
            FilledButton(
              onPressed: _press(SyncReviewAnswer.keepDeleted),
              child: Text(
                deleted == 1 ? 'Keep the file' : 'Keep the ${_files(deleted)}',
                textAlign: TextAlign.center,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: kSpace4),
              child: Text(
                deleted == 1
                    ? 'It is put back where it is missing. The rest syncs.'
                    : 'They are put back where they are missing. '
                          'The rest syncs.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: kSpace8,
            children: [
              later,
              deleted > 0
                  ? OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: scheme.error,
                        side: BorderSide(color: scheme.error),
                      ),
                      onPressed: _press(SyncReviewAnswer.sync),
                      child: Text('Delete ${_files(deleted)}'),
                    )
                  : FilledButton(
                      onPressed: _press(SyncReviewAnswer.sync),
                      child: const Text('Sync now'),
                    ),
            ],
          ),
        ],
      ),
    );
  }

  TableColumn _column(String name, String label) =>
      TableColumn(name, ColumnType.text, label: label, readOnly: true);

  TableColumn _select(String name, String label, Iterable<String> options) =>
      TableColumn(
        name,
        ColumnType.select,
        label: label,
        readOnly: true,
        options: {...options}.toList(),
      );

  Widget _list() => ContentList<SyncReviewItem>(
    name: 'sync-review',
    title: 'Files',
    icon: AppIcons.sync,
    items: _items,
    fields: [
      ContentField(
        _column('name', 'Name'),
        (item) => widget.titleOf(item.path),
      ),
      ContentField(
        _select('what', 'What', _items.map((item) => _what(item.action))),
        (item) => _what(item.action),
      ),
      ContentField(_select('where', 'Where', _items.map(_where)), _where),
    ],
    pathOf: (item) => item.key,
    onOpen: (_) {},
    chipFields: const ['what', 'where'],
    cardOf: (context, item) => AppTile(
      icon: _icon(item.action),
      title: widget.titleOf(item.path),
      subtitle: [
        _what(item.action),
        _where(item),
        if (item.from case final from?) 'was $from',
      ].join(' · '),
    ),
    emptyTitle: 'Nothing to change',
    emptyHint: 'The next sync has no files to move.',
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Check this sync')),
    body: SafeArea(
      top: false,
      // With large text the summary and the buttons scroll in their share,
      // so the list keeps some room.
      child: LayoutBuilder(
        builder: (context, box) => Column(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: box.maxHeight * 0.25),
              child: SingleChildScrollView(child: _aligned(_top(context))),
            ),
            Expanded(child: _list()),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: math.max(box.maxHeight * 0.55, kMinTapTarget),
              ),
              child: SingleChildScrollView(child: _aligned(_bottom(context))),
            ),
          ],
        ),
      ),
    ),
  );
}
