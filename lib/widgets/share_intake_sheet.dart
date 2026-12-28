import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';

/// What to do with something another app shared.
enum ShareIntake { audio, attach, article, today }

/// Asks what to do with a shared file ([isFile]) or text called [title]. [why]
/// is said below it: a book that could not be opened for reading.
Future<ShareIntake?> askShareIntake(
  BuildContext context, {
  required String title,
  String? why,
  required String mime,
  required bool isFile,
  required bool isRecording,
  required bool isArticle,
}) => showAppSheet<ShareIntake>(
  context,
  builder: (context) {
    void pick(ShareIntake choice) => Navigator.pop(context, choice);
    return AppSheet(
      title: 'Share',
      children: [
        ListTile(
          title: Text(title, maxLines: 3, overflow: TextOverflow.ellipsis),
          subtitle: why == null ? null : Text(why),
        ),
        if (isRecording)
          // Surface: shareSheet
          ListTile(
            leading: const Icon(Icons.audiotrack),
            title: const Text('Save as recording'),
            onTap: () => pick(ShareIntake.audio),
          ),
        if (isFile)
          // Surface: shareSheet
          ListTile(
            leading: Icon(
              mime.startsWith('image/')
                  ? Icons.image_outlined
                  : mime.startsWith('audio/') && !isRecording
                  ? Icons.audiotrack
                  : Icons.attach_file,
            ),
            title: const Text('Attach to today'),
            onTap: () => pick(ShareIntake.attach),
          ),
        if (!isFile && isArticle)
          // Surface: webPages
          ListTile(
            leading: const Icon(Icons.article_outlined),
            title: const Text('Save as article'),
            subtitle: const Text('Fetch and convert the page to text'),
            onTap: () => pick(ShareIntake.article),
          ),
        if (!isFile)
          // Surface: shareSheet
          ListTile(
            leading: const Icon(AppIcons.today),
            title: Text(isArticle ? 'Add link to today' : 'Add to today'),
            onTap: () => pick(ShareIntake.today),
          ),
      ],
    );
  },
);
