// Surface: pageDocument
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show DocumentChapter, DocumentInboxLine, TypstProject;

import 'package:anthorum_ui/ds/app_section.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/app_tile.dart';

/// What the Document sheet asks for: build the PDF, or open a page.
sealed class DocumentChoice {
  const DocumentChoice();
}

class BuildDocument extends DocumentChoice {
  const BuildDocument();
}

class OpenDocumentPage extends DocumentChoice {
  const OpenDocumentPage(this.path);
  final String path;
}

// Frame: document_sheet
/// More -> Document on a file of a Document (DV.4): words and days left at
/// the top, Build PDF, the chapters in the main file's order, and the Inbox:
/// daily lines tagged for the Document, newest day first.
class DocumentSheet extends StatelessWidget {
  const DocumentSheet({
    super.key,
    required this.project,
    required this.chapters,
    required this.inbox,
    this.daysLeft,
    this.inboxTag,
  });

  final TypstProject project;
  final List<DocumentChapter> chapters;
  final List<DocumentInboxLine> inbox;
  final int? daysLeft;

  /// The tag a daily line takes to land in the Inbox, for the empty hint.
  final String? inboxTag;

  static String words(int count) {
    final digits = count.toString();
    final grouped = digits.replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+$)'),
      (_) => ',',
    );
    return count == 1 ? '1 word' : '$grouped words';
  }

  static String days(int days) => switch (days) {
    0 => 'due today',
    1 => '1 day left',
    -1 => '1 day late',
    < 0 => '${-days} days late',
    _ => '$days days left',
  };

  /// `daily/2026/12/2026-12-15.typ` -> `2026-12-15`; other pages by name.
  static String day(String path) =>
      path.split('/').last.replaceFirst(RegExp(r'\.typ$'), '');

  String get summary => [
    if (project.deadline != null) 'Due ${project.deadline}',
    if (daysLeft != null) days(daysLeft!),
    words(chapters.fold(0, (sum, c) => sum + (c.included ? c.words : 0))),
  ].join(' · ');

  @override
  Widget build(BuildContext context) => AppSheet(
    title: project.displayName,
    subtitle: summary,
    children: [
      AppTile(
        icon: Icons.picture_as_pdf_outlined,
        title: 'Build PDF',
        subtitle: [
          'Draft or final',
          if (project.style != null) 'Citations: ${project.style}',
        ].join(' · '),
        onTap: () => Navigator.pop(context, const BuildDocument()),
      ),
      AppSection(
        title: 'Chapters',
        children: [
          for (final c in chapters)
            AppTile(
              icon: Icons.article_outlined,
              title: c.title,
              subtitle: c.included
                  ? words(c.words)
                  : '${words(c.words)} · not in the main file',
              onTap: () => Navigator.pop(context, OpenDocumentPage(c.path)),
            ),
          if (chapters.isEmpty)
            const AppTile(
              icon: Icons.info_outline,
              title: 'No chapters yet',
              subtitle: 'Include files in the main file, or add chapters/',
              enabled: false,
            ),
        ],
      ),
      AppSection(
        title: 'Inbox',
        children: [
          for (final line in inbox)
            AppTile(
              icon: Icons.inbox_outlined,
              title: line.text,
              subtitle: day(line.path),
              onTap: () => Navigator.pop(context, OpenDocumentPage(line.path)),
            ),
          if (inbox.isEmpty)
            AppTile(
              icon: Icons.info_outline,
              title: 'Nothing collected yet',
              subtitle: inboxTag == null
                  ? 'Tag a line on a daily page to collect it here'
                  : 'Tag a line on a daily page #$inboxTag to collect it here',
              enabled: false,
            ),
        ],
      ),
    ],
  );
}
