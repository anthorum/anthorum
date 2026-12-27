import 'package:anthorum_ui/ds/guarded.dart';
import 'dart:async';
import 'dart:io';

import 'package:anthorum_core/helper_name.dart';
import 'package:anthorum_core/validation.dart';
import 'package:anthorum_core/values.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' show PdfDocument;

import '../database/anthorum_database.dart';
import 'package:anthorum_core/models.dart';
import '../pdf/paper_link.dart';
import '../pdf/pdf_reader_screen.dart';
import '../platform_file_actions.dart';
import '../scanner.dart';
import '../table/csv_row_counts.dart';
import '../table/table_entry.dart';
import '../vault_registry.dart';
import '../widgets/audio_note_screen.dart' show AudioTab;
import '../widgets/audio_sheets.dart';
import 'home_flow.dart';

/// What [AttachmentFlow] needs from the home screen besides [HomeHost].
abstract interface class AttachmentHost implements HomeHost {
  Map<String, Future<void>> get attachTasks;

  bool get bookImportOn;

  Future<bool> convertPdfFile(
    NoteRef paper,
    PdfDocument document, {
    required void Function() closeReader,
  });

  CsvRowCounts get csvRowCounts;

  Future<AnthorumDatabase?> databaseForVault(VaultEntry entry);

  Directory? get localVaultDirectory;

  Future<void> openAudioAsset(
    String assetPath, {
    AudioTab? tab,
    bool open,
    bool shared,
    String? sourceApp,
  });
}

/// Opens an attachment in the reader or the app that fits it.
class AttachmentFlow extends HomeFlow<AttachmentHost> {
  AttachmentFlow(super.home);

  /// Opens a vault file. A PDF opens with its paper page, so highlights
  /// save there; [asPaper] false (a built project PDF) opens it read-only.
  Future<void> openAttachment(
    String path, {
    Passage? initialPassage,
    bool asPaper = true,
    bool createPaper = false,
  }) async {
    final v = vault;
    if (v == null || !isSafeVaultPath(path)) return;
    try {
      await home.attachTasks[path];
      if (path.toLowerCase().endsWith('.csv')) {
        if (!context.mounted || vault != v) return;
        if (await openTableForAttachment(
          context,
          v.storage,
          path,
          onClosed: () => home.csvRowCounts.refresh(path),
        )) {
          return;
        }
      }
      if (path.toLowerCase().endsWith('.pdf')) {
        final entry = workspace.entry;
        final bytes = await v.storage.readBytes(path);
        final db = entry == null ? null : await home.databaseForVault(entry);
        if (!context.mounted || vault != v) return;
        Future<void> readOnly() => Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) =>
                PdfReaderScreen(bytes: bytes, path: path, database: null),
          ),
        );
        if (!asPaper) return await readOnly();
        var paperPages = paperPagesForPdf(
          index ?? const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
          path,
        );
        NoteRef? paper;
        if (paperPages.isEmpty) {
          final create = createPaper
              ? true
              : await showDialog<bool>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text('Create a paper page for this PDF?'),
                    content: Text(
                      path
                          .split('/')
                          .last
                          .replaceFirst(RegExp(r'\.[^.]*$'), ''),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('Just read'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('Create'),
                      ),
                    ],
                  ),
                );
          if (!context.mounted || create == null || vault != v) return;
          if (!create) return await readOnly();
          final title = path
              .split('/')
              .last
              .replaceFirst(RegExp(r'\.[^.]*$'), '');
          final paperPath = await workspace.createPage(
            title,
            kind: 'paper',
            exclusive: true,
          );
          final attached = await workspace.mutateNote(
            paperPath,
            (source) =>
                '${source.trimRight()}\n\n#$helperName.attachment(${typstString('/$path')}, kind: "file")[PDF]\n',
          );
          if (!attached) {
            throw StateError('Could not attach PDF to its paper page');
          }
          final source = await v.storage.readText(paperPath);
          paper = scanNote(paperPath, source);
        } else if (paperPages.length == 1) {
          paper = paperPages.single;
        } else {
          paper = await showDialog<NoteRef>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Choose a paper page'),
              content: SizedBox(
                width: double.maxFinite,
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final candidate in paperPages)
                      ListTile(
                        title: Text(candidate.title),
                        onTap: () => Navigator.pop(context, candidate),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
              ],
            ),
          );
          if (!context.mounted || paper == null || vault != v) return;
          final primaryPath = path.replaceFirst(RegExp(r'^/+'), '');
          if (!await workspace.mutateNote(
            paper.path,
            (source) => replaceNoteProperty(source, 'pdf-primary', primaryPath),
          )) {
            throw StateError('Could not choose the primary paper page');
          }
        }
        final selectedPaper = paper;
        final paperSource = await v.storage.readText(selectedPaper.path);
        final passages = parsePassages(paperSource);
        late final MaterialPageRoute<void> readerRoute;
        Future<void> createNoteFromPassage(Passage passage) async {
          final title = passageNoteTitle(
            selectedPaper.properties['citekey'] as String? ??
                selectedPaper.title,
            passage,
          );
          late final String notePath;
          if (!await guarded(
                context,
                'create the page $title',
                () async => notePath = await workspace.createPage(title),
              ) ||
              !context.mounted) {
            return;
          }
          final ref =
              '#$helperName.ref-note(${typstString(selectedPaper.id)})[${escapeMarkup(selectedPaper.title)}, p. ${passage.page}]';
          final body = '$ref\n\n#quote[${escapeMarkup(passage.quote)}]';
          if (!context.mounted ||
              !await guarded(
                context,
                'add the passage to $title',
                () => workspace.mutateNote(
                  notePath,
                  (source) => '${source.trimRight()}\n\n$body\n',
                ),
              ) ||
              !context.mounted) {
            return;
          }
          // Close the reader so the new note is what the reader sees next.
          if (readerRoute.isActive) {
            Navigator.of(context).removeRoute(readerRoute);
          }
          await openPath(notePath);
        }

        if (!context.mounted) return;
        readerRoute = MaterialPageRoute(
          builder: (_) => PdfReaderScreen(
            bytes: bytes,
            path: path,
            database: db,
            passages: passages,
            passageIdStem:
                selectedPaper.properties['citekey'] as String? ??
                selectedPaper.path
                    .split('/')
                    .last
                    .replaceFirst(RegExp(r'\.typ$'), ''),
            initialPassage: initialPassage,
            onSavePassage: (passage) => workspace.mutateNote(
              selectedPaper.path,
              (source) => appendPassage(source, passage),
            ),
            onCommentPassage: (id, comment) => workspace.mutateNote(
              selectedPaper.path,
              (source) => setPassageComment(source, id, comment),
            ),
            onNewNoteFromPassage: (passage) => createNoteFromPassage(passage),
            // Pages of this PDF are listed on the paper page already.
            onConvert:
                !home.bookImportOn ||
                    paperSource.contains(typstString('${selectedPaper.id}-001'))
                ? null
                : (document) => home.convertPdfFile(
                    selectedPaper,
                    document,
                    closeReader: () {
                      if (readerRoute.isActive) {
                        Navigator.of(context).removeRoute(readerRoute);
                      }
                    },
                  ),
            convertDeclined: selectedPaper.properties['convert'] == 'no',
            onDeclineConvert: () => unawaited(
              workspace.mutateNote(
                selectedPaper.path,
                (source) => replaceNoteProperty(source, 'convert', 'no'),
              ),
            ),
          ),
        );
        await Navigator.of(context).push<void>(readerRoute);
      } else if (isAudioPath(path)) {
        await home.openAudioAsset(path);
      } else {
        await openPlatformFile(
          v.storage,
          path,
          localRoot: home.localVaultDirectory,
        );
      }
    } catch (error, stack) {
      failed('open the file', error, stack);
    }
  }
}
