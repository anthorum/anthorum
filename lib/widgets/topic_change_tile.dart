import 'package:material_ui/material_ui.dart';

import '../review_queue.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';

/// One graph-topic change in Incoming, in two short lines: the topics
/// (`chat + thesis`), then what happens and sample tags, with accept and
/// reject as icons.
class TopicChangeTile extends StatelessWidget {
  const TopicChangeTile({
    super.key,
    required this.change,
    required this.snapshot,
    required this.onAccept,
    required this.onReject,
  });

  final Map<dynamic, dynamic> change;
  final Map<String, List<String>>? snapshot;
  final VoidCallback onAccept;
  final VoidCallback onReject;

  @override
  Widget build(BuildContext context) => ListTile(
    dense: true,
    visualDensity: VisualDensity.compact,
    contentPadding: const EdgeInsets.only(left: kSpace16, right: kSpace4),
    title: Text(clusterChangeTitle(change)),
    subtitle: Text(
      clusterChangeSubtitle(change, snapshot),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Accept topic change',
          icon: const Icon(AppIcons.accept),
          onPressed: onAccept,
        ),
        IconButton(
          tooltip: 'Reject topic change',
          icon: const Icon(AppIcons.close),
          onPressed: onReject,
        ),
      ],
    ),
  );
}
