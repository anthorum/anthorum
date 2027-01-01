import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show Annotation, AnnotationKind;

import '../review/review_store.dart' show DocumentReview;

import 'package:anthorum_ui/ds/app_section.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/app_tile.dart';

/// Called when a reader resolves or reopens [annotation]; [from] is the
/// reviewer folder it came from, null for the reader's own.
typedef ReviewResolve = void Function(
  Annotation annotation,
  String? from,
  bool resolved,
);

// Frame: review_sheet
/// The review of one document (RT.4): the reader's own marks, then each
/// reviewer's, with Resolve on every row (docs/sharing.md, Review back).
class ReviewSheet extends StatefulWidget {
  const ReviewSheet({
    super.key,
    required this.review,
    required this.onResolve,
    this.onMakeTask,
  });

  final DocumentReview review;
  final ReviewResolve onResolve;

  /// Turns a mark into a task on today's page (RT.4b); hidden when null.
  final ValueChanged<Annotation>? onMakeTask;

  /// "3 open · 1 resolved".
  static String summary(Iterable<Annotation> all) {
    final resolved = all.where((a) => a.resolved).length;
    return '${all.length - resolved} open · $resolved resolved';
  }

  static IconData icon(AnnotationKind kind) => switch (kind) {
    AnnotationKind.highlight => Icons.border_color_outlined,
    AnnotationKind.comment => Icons.comment_outlined,
    AnnotationKind.tag => Icons.sell_outlined,
    AnnotationKind.entity => Icons.person_outline,
  };

  /// The row's second line: the comment, tag or linked entity.
  static String detail(Annotation a) {
    final what = switch (a.kind) {
      AnnotationKind.highlight => 'Highlight',
      AnnotationKind.comment => a.comment ?? 'Comment',
      AnnotationKind.tag => '#${a.tag ?? ''}',
      AnnotationKind.entity => 'Linked to ${a.entity ?? 'a person or place'}',
    };
    return a.resolved ? 'Resolved · $what' : what;
  }

  @override
  State<ReviewSheet> createState() => _ReviewSheetState();
}

class _ReviewSheetState extends State<ReviewSheet> {
  late List<Annotation> own = [...widget.review.own];
  late Map<String, List<Annotation>> received = {
    for (final e in widget.review.received.entries) e.key: [...e.value],
  };

  void _toggle(List<Annotation> list, int i, String? from) {
    final next = list[i].copyWith(resolved: !list[i].resolved);
    setState(() => list[i] = next);
    widget.onResolve(next, from, next.resolved);
  }

  List<Widget> _rows(List<Annotation> list, String? from) => [
    for (var i = 0; i < list.length; i++)
      AppTile(
        icon: ReviewSheet.icon(list[i].kind),
        title: '“${list[i].quote}”',
        subtitle: ReviewSheet.detail(list[i]),
        enabled: !list[i].resolved,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.onMakeTask != null && !list[i].resolved)
              IconButton(
                icon: const Icon(Icons.add_task),
                tooltip: 'Make task',
                onPressed: () => widget.onMakeTask!(list[i]),
              ),
            if (from == null || !widget.review.ownOnly)
              IconButton(
                icon: Icon(list[i].resolved ? Icons.undo : Icons.check),
                tooltip: list[i].resolved ? 'Reopen' : 'Resolve',
                onPressed: () => _toggle(list, i, from),
              ),
          ],
        ),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final all = [...own, for (final list in received.values) ...list];
    return AppSheet(
      title: 'Review',
      subtitle: ReviewSheet.summary(all),
      children: [
        for (final e in received.entries)
          AppSection(
            title: 'From ${_reviewer(e.key, e.value)}',
            children: _rows(e.value, e.key),
          ),
        if (own.isNotEmpty)
          AppSection(title: 'Yours', children: _rows(own, null)),
      ],
    );
  }

  /// The reviewer's name from their marks, else from the folder name.
  static String _reviewer(String folder, List<Annotation> list) {
    for (final a in list) {
      if (a.author.isNotEmpty) return a.author;
    }
    return folder.replaceFirst('from-', '');
  }
}

/// The text of a task made from [a] on the document titled [title].
String reviewTaskText(Annotation a, String title) {
  final comment = a.comment?.trim() ?? '';
  return comment.isEmpty
      ? 'Review “${a.quote}” ($title)'
      : '$comment (“${a.quote}”, $title)';
}
