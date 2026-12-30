// Feature: books
import 'dart:async';

import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:material_ui/material_ui.dart';

import '../book_progress.dart';

/// Over a book's page: how far it is read, and one button that goes on.
class BookStrip extends StatelessWidget {
  const BookStrip({super.key, required this.progress, required this.onRead});

  final BookProgress progress;

  /// Opens the chapter with this path for reading.
  final ValueChanged<String> onRead;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: kSpace16),
    child: Row(
      children: [
        Expanded(
          child: InkWell(
            key: const Key('book-chapters'),
            onTap: () => unawaited(_showChapters(context)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: kMinTapTarget),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    progress.line,
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  const SizedBox(height: kSpace4),
                  LinearProgressIndicator(
                    value: progress.fraction,
                    semanticsLabel: 'Read so far',
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: kSpace16),
        FilledButton(
          key: const Key('book-continue'),
          onPressed: () =>
              onRead((progress.next ?? progress.chapters.first).path),
          child: Text(
            progress.done
                ? 'Read again'
                : progress.started
                ? 'Continue'
                : 'Start reading',
          ),
        ),
      ],
    ),
  );

  Future<void> _showChapters(BuildContext context) async {
    final path = await showAppSheet<String>(
      context,
      builder: (context) => BookChaptersSheet(progress: progress),
    );
    if (path != null) onRead(path);
  }
}

// Frame: book_chapters_sheet
/// The chapters with a tick on each finished one. Pops with a chapter's path.
class BookChaptersSheet extends StatelessWidget {
  const BookChaptersSheet({super.key, required this.progress});

  final BookProgress progress;

  @override
  Widget build(BuildContext context) => AppSheet.body(
    title: 'Chapters',
    subtitle: progress.line,
    child: ListView.builder(
      shrinkWrap: true,
      itemCount: progress.chapters.length,
      itemBuilder: (context, i) {
        final note = progress.chapters[i];
        final place = (progress.placeIn(i) * 100).round();
        return ListTile(
          key: ValueKey('chapter-${note.path}'),
          selected: note.path == progress.next?.path,
          title: Text(note.title, maxLines: 2, overflow: TextOverflow.ellipsis),
          trailing: progress.isFinished(i)
              ? const Icon(
                  Icons.check,
                  size: kIconSmall,
                  semanticLabel: 'Finished',
                )
              : place > 0
              ? Text('$place%')
              : null,
          onTap: () => Navigator.pop(context, note.path),
        );
      },
    ),
  );
}
