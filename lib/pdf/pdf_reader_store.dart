import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';

import '../database/anthorum_database.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'pdf_extraction.dart';
import 'pdf_extraction_rows.dart';

const _extractorVersion = 'pdf-reader-v1';

Future<PdfExtraction> persistPdfReaderExtraction({
  required AnthorumDatabase database,
  required String path,
  required List<int> bytes,
  required List<String?> pageTexts,
}) async {
  validateVaultPath(path);
  final sourceId = 'pdf-source-${sha256.convert(utf8.encode(path))}';
  final extracted = await readPdfText(bytes: bytes, pageTexts: pageTexts);
  return database.transaction(() async {
    final source =
        await (database.select(database.sources)
              ..where(
                (row) => row.kind.equals('pdf') & row.locator.equals(path),
              )
              ..limit(1))
            .getSingleOrNull();
    if (source == null) {
      final now = DateTime.now().millisecondsSinceEpoch;
      await database
          .into(database.sources)
          .insert(
            SourcesCompanion.insert(
              id: sourceId,
              kind: 'pdf',
              locator: Value(path),
              createdAtMs: now,
              updatedAtMs: now,
            ),
          );
    }
    final sourceKey = source?.id ?? sourceId;
    // Search shows no PDF text: earlier versions queued it for nothing.
    await database.customUpdate(
      'DELETE FROM chunks WHERE source_version_id IN '
      '(SELECT id FROM source_versions WHERE source_id = ?)',
      variables: [Variable.withString(sourceKey)],
      updates: {database.chunks},
    );
    var versionId = '$sourceKey:${extracted.sha256}:$_extractorVersion';
    Future<SourceVersionData?> stored() =>
        (database.select(database.sourceVersions)
              ..where((row) => row.id.equals(versionId))
              ..limit(1))
            .getSingleOrNull();
    var existing = await stored();
    if (existing != null && !_samePages(existing, extracted.pages)) {
      // The same file, read differently by a newer PDF library: a version of
      // its own, so saved highlights are looked up in the new text.
      final text = sha256.convert(utf8.encode(extracted.text));
      versionId = '$versionId:$text';
      existing = await stored();
    }
    final extraction = PdfExtraction(
      sourceVersionId: versionId,
      sha256: extracted.sha256,
      status: extracted.status,
      pages: extracted.pages,
      reason: extracted.reason,
    );
    if (existing == null) {
      await database.savePdfExtraction(
        sourceId: sourceKey,
        extraction: extraction,
        createdAtMs: DateTime.now().millisecondsSinceEpoch,
      );
    }
    return extraction;
  });
}

bool _samePages(SourceVersionData stored, List<PdfTextPage> pages) {
  final saved = jsonDecode(stored.pagesJson) as List;
  if (saved.length != pages.length) return false;
  for (var i = 0; i < pages.length; i++) {
    final page = saved[i] as Map;
    if (page['text'] != pages[i].text ||
        page['start'] != pages[i].start ||
        page['end'] != pages[i].end) {
      return false;
    }
  }
  return true;
}

Future<void> savePdfReaderSelection({
  required AnthorumDatabase database,
  required PdfExtraction extraction,
  required int page,
  required int localStart,
  required int localEnd,
}) async {
  final values = _selectionValues(extraction, page, localStart, localEnd);
  final id = '${extraction.sourceVersionId}:$page:$localStart:$localEnd';
  final existing =
      await (database.select(database.annotations)
            ..where((row) => row.id.equals(id))
            ..limit(1))
          .getSingleOrNull();
  if (existing != null) return;
  final now = DateTime.now().millisecondsSinceEpoch;
  await _commitAnnotation(
    database,
    AnnotationData(
      id: id,
      sourceVersionId: extraction.sourceVersionId,
      page: page,
      startOffset: values.startOffset,
      endOffset: values.endOffset,
      quote: values.quote,
      context: values.context,
      createdAtMs: now,
      updatedAtMs: now,
    ),
  );
}

Future<void> reassignPdfReaderSelection({
  required AnthorumDatabase database,
  required String annotationId,
  required PdfExtraction extraction,
  required int page,
  required int localStart,
  required int localEnd,
}) async {
  final values = _selectionValues(extraction, page, localStart, localEnd);
  final existing = await (database.select(
    database.annotations,
  )..where((row) => row.id.equals(annotationId))).getSingleOrNull();
  if (existing == null) throw StateError('annotation does not exist');
  await _commitAnnotation(
    database,
    existing.copyWith(
      sourceVersionId: extraction.sourceVersionId,
      page: page,
      startOffset: values.startOffset,
      endOffset: values.endOffset,
      quote: values.quote,
      context: values.context,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    ),
  );
}

Future<void> _commitAnnotation(
  AnthorumDatabase database,
  AnnotationData annotation,
) async {
  final parent =
      await (database.select(database.revisions)
            ..where(
              (row) =>
                  row.entityKind.equals('annotation') &
                  row.entityId.equals(annotation.id),
            )
            ..orderBy([
              (row) => OrderingTerm.desc(row.createdAtMs),
              (row) => OrderingTerm.desc(row.id),
            ])
            ..limit(1))
          .getSingleOrNull();
  final payload = jsonEncode(annotation.toJson());
  final seed = '${annotation.id}|${parent?.id ?? ''}|$payload';
  final revision = RevisionData(
    id: 'annotation-${sha256.convert(utf8.encode(seed))}',
    entityKind: 'annotation',
    entityId: annotation.id,
    parentRevisionId: parent?.id,
    payloadJson: payload,
    // Always after its parent: the newest one counts, and a mark can be made
    // again in the same millisecond.
    createdAtMs: math.max(
      annotation.updatedAtMs,
      (parent?.createdAtMs ?? 0) + 1,
    ),
  );
  await database.commitAnnotationEdit(
    annotation: annotation,
    revision: revision,
  );
}

({String quote, String context, int startOffset, int endOffset})
_selectionValues(
  PdfExtraction extraction,
  int page,
  int localStart,
  int localEnd,
) {
  if (extraction.status != PdfExtractionStatus.extracted ||
      page < 0 ||
      page >= extraction.pages.length) {
    throw ArgumentError('selection page is not extracted');
  }
  final selectedPage = extraction.pages[page];
  if (selectedPage.text.isEmpty ||
      localStart < 0 ||
      localEnd <= localStart ||
      localEnd > selectedPage.text.length) {
    throw ArgumentError('selection range is outside the page text');
  }
  return (
    quote: selectedPage.text.substring(localStart, localEnd),
    context: selectedPage.text.substring(
      localStart - 40 < 0 ? 0 : localStart - 40,
      localEnd + 40 > selectedPage.text.length
          ? selectedPage.text.length
          : localEnd + 40,
    ),
    startOffset: selectedPage.start + localStart,
    endOffset: selectedPage.start + localEnd,
  );
}
