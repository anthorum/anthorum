import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/app_sheet.dart';

/// A note this link may mean: its id, title and path.
typedef LinkCandidate = ({String id, String title, String path});

// Frame: pick_link_target_sheet
/// Problems > a link that matches several notes (graph format GF.6): the
/// notes it may mean, one tap each. Pops the picked note's id; the caller
/// writes it into the link with Undo.
class PickLinkTargetSheet extends StatelessWidget {
  const PickLinkTargetSheet({
    super.key,
    required this.target,
    required this.notePath,
    required this.candidates,
  });

  /// The link as written.
  final String target;

  /// The note the link is in.
  final String notePath;
  final List<LinkCandidate> candidates;

  @override
  Widget build(BuildContext context) => AppSheet(
    title: 'Which “$target”?',
    subtitle: 'Linked from $notePath',
    children: [
      for (final c in candidates)
        ListTile(
          title: Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(c.path, maxLines: 1, overflow: TextOverflow.ellipsis),
          onTap: () => Navigator.pop(context, c.id),
        ),
    ],
  );
}
