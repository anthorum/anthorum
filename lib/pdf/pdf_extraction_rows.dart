import 'dart:convert';

import '../database/anthorum_database.dart';
import 'pdf_extraction.dart';

/// Stores the text of a PDF version, which the database itself knows nothing of.
extension PdfExtractionRows on AnthorumDatabase {
  Future<void> savePdfExtraction({
    required String sourceId,
    required PdfExtraction extraction,
    required int createdAtMs,
  }) async {
    await into(sourceVersions).insertOnConflictUpdate(
      SourceVersionsCompanion.insert(
        id: extraction.sourceVersionId,
        sourceId: sourceId,
        sha256: extraction.sha256,
        status: extraction.status.name,
        pagesJson: jsonEncode([
          for (final page in extraction.pages)
            {
              'page': page.page,
              'text': page.text,
              'start': page.start,
              'end': page.end,
            },
        ]),
        createdAtMs: createdAtMs,
      ),
    );
  }
}
