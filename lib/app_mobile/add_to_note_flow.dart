import 'dart:async';
import 'dart:io';

import 'package:anthorum_core/safe_file_name.dart' show exportFileStem;
import 'package:anthorum_core/search_index.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../bibliography.dart';
import '../controlled_editor.dart';

import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/ds/app_search_field.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_core/models.dart';

import '../platform_file_actions.dart';
import '../report.dart';
import '../thesis/project_bibliography.dart';
import '../vault.dart';
import '../widgets/add_to_note_sheet.dart';
import '../widgets/audio_sheets.dart';
import '../widgets/editor_panel.dart';
import '../widgets/share_sheets.dart';
import 'audio_flow.dart' show AudioFlow;
import 'home_flow.dart';

/// What [AddToNoteFlow] needs from the home screen besides [HomeHost].
abstract interface class AddToNoteHost implements HomeHost {
  void applyMagic(MagicRequest request);

  AudioFlow get audio;

  Future<String?> askText(String title, {String? initialValue});

  Future<NoteRef?> chooseNote({String? kind, bool create, String? heading});

  void magicFeedback(String message);

  String get mode;

  Map<String, File> get pendingAttach;

  ({Map<String, Uint8List> files, String mainRel, String path, String rel})?
  get projectPreview;

  Future<void> runMagic(MagicAction action);

  Future<void> sharePdfBytes(String name, Uint8List pdf);

  GlobalKey<EditorState> get sourceEditorKey;
}

/// What Add to page puts into the open page: a file, a citation, a report.
class AddToNoteFlow extends HomeFlow<AddToNoteHost> {
  AddToNoteFlow(super.home);

  /// Every bibliography entry the vault has, read fresh.
  Future<List<HayagrivaEntry>> bibEntries() async {
    final v = vault;
    if (v == null) return const [];
    final entries = <HayagrivaEntry>[];
    if (await v.storage.exists(Vault.bibliographyPath)) {
      final bib = await v.storage.readText(Vault.bibliographyPath);
      workspace.bibliographySource = bib;
      entries.addAll(parseHayagrivaBibliography(bib));
    }
    if (await v.storage.exists(Vault.zoteroBibPath)) {
      final bib = await v.storage.readText(Vault.zoteroBibPath);
      workspace.zoteroBibSource = bib;
      entries.addAll(parseBibtexBibliography(bib));
    }
    final projects = await loadProjectBibliographies(
      v.storage,
      onUnread: () =>
          home.magicFeedback('The references of a project can’t be read'),
    );
    workspace.projectBibSources = projects;
    for (final bib in projects.values) {
      entries.addAll(parseBibtexBibliography(bib, origin: 'project'));
    }
    return entries;
  }

  Future<String?> chooseCitation() async {
    final entries = await bibEntries();
    if (entries.isEmpty) {
      home.magicFeedback('No bibliography entries');
      return null;
    }
    if (!context.mounted) return null;
    return showAppSheet<String>(
      context,
      isScrollControlled: true,
      builder: (context) {
        var query = '';
        return AppSheet.body(
          title: 'Citations',
          child: StatefulBuilder(
            builder: (context, setSheetState) {
              final needles = queryNeedles(query);
              final filtered = needles.isEmpty
                  ? entries
                  : entries
                        .where(
                          (entry) =>
                              containsAnyNeedle(entry.title, needles) ||
                              containsAnyNeedle(entry.key, needles) ||
                              containsAnyNeedle(entry.author ?? '', needles),
                        )
                        .toList();
              return Padding(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.of(context).viewInsets.bottom,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(bottom: kSpace8),
                      child: AppSearchField(
                        fieldKey: const Key('citation-search'),
                        autofocus: entries.length > 8,
                        hintText: 'Search citations',
                        onChanged: (value) =>
                            setSheetState(() => query = value),
                      ),
                    ),
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          if (filtered.isEmpty)
                            const ListTile(
                              title: Text('No bibliography entries'),
                            ),
                          for (final entry in filtered)
                            ListTile(
                              leading: const Icon(Icons.format_quote),
                              title: Text(entry.title),
                              subtitle: Text(
                                '${entry.key} · '
                                '${entry.author ?? entry.type}'
                                '${entry.year == null ? '' : ' ${entry.year}'}'
                                '${entry.source == 'zotero' ? ' · Zotero' : ''}',
                              ),
                              onTap: () => Navigator.pop(context, entry.key),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  Future<void> insertAttachment({bool photo = false}) async {
    if (vault == null) return;
    final picked = await FilePicker.pickFiles(
      type: photo ? FileType.image : FileType.any,
    );
    final sourcePath = picked.isEmpty ? null : picked.single.path;
    if (sourcePath == null) return;
    await attachFile(File(sourcePath));
  }

  /// The path of [source] in the vault, linked from the open page. Throws when
  /// another page or vault was opened meanwhile: nothing is attached then.
  Future<String?> attachFile(File source) async {
    final v = vault;
    if (v == null) return null;
    final page = note;
    final base = source.path.split(Platform.pathSeparator).last;
    var target = 'assets/$base';
    var suffix = 2;
    var kept = false;
    while (home.pendingAttach.containsKey(target) ||
        await v.storage.existsNow(target) ||
        // Taken by another file while this one looked.
        home.pendingAttach.containsKey(target)) {
      // The same file again stays one file, but one that waits for its copy into
      // another vault is not here.
      if (!home.audio.waitsElsewhere(target) &&
          await _holds(v, target, source)) {
        kept = true;
        break;
      }
      final dot = base.lastIndexOf('.');
      final stem = dot < 0 ? base : base.substring(0, dot);
      final extension = dot < 0 ? '' : base.substring(dot);
      target = 'assets/$stem-${suffix++}$extension';
    }
    // The link would land there, and the file here.
    if (vault != v) throw StateError('Another vault was opened meanwhile');
    if (note != page) throw StateError('Another page was opened meanwhile');
    const imageExtensions = {'.png', '.jpg', '.jpeg', '.gif', '.svg', '.webp'};
    final lower = target.toLowerCase();
    final image = imageExtensions.any(lower.endsWith);
    // Where the chip lands, in the words of the message.
    final today =
        note?.endsWith('/${isoDay(DateTime.now())}.typ') == true &&
        note!.startsWith('daily/');
    // Chip first, copy after: the SAF write can queue behind the index for
    // minutes, and the user must see the attachment land at once.
    if (!kept) home.pendingAttach[target] = source;
    home.applyMagic(
      MagicRequest(
        action: MagicAction.attachment,
        value: '/$target',
        kind: image
            ? 'image'
            : isAudioPath(lower)
            ? 'audio'
            : 'file',
      ),
    );
    final where = today ? 'today\'s page' : 'this page';
    if (kept) {
      // A copy still under way says it itself, and one that failed starts again.
      if (home.pendingAttach.containsKey(target)) {
        home.audio.saveUnsaved(openVault: true);
      } else if (context.mounted) {
        showSnack(context, 'Saved $base to $where');
      }
      return target;
    }
    // Tried again while another vault is open, it still belongs here.
    final owner = workspace.entry?.id;
    void copy() => home.audio.trackSave(
      base,
      target,
      importPlatformFile(v.storage, target, source),
      retry: copy,
      vaultId: owner,
      done: 'Saved $base to $where',
    );
    copy();
    return target;
  }

  Future<bool> _holds(Vault v, String path, File source) async {
    try {
      final pending = home.pendingAttach[path];
      final there = pending == null
          ? await v.storage.readBytes(path)
          : await pending.readAsBytes();
      return listEquals(there, await source.readAsBytes());
    } catch (error, stack) {
      // A file that cannot be read is another file: this one gets its own name.
      unawaited(AppLog.instance?.record('compare the file', error, stack));
      return false;
    }
  }

  Future<void> createReport() async {
    final v = vault;
    final ix = index;
    if (v == null || ix == null) return;
    final title = await home.askText('Report title');
    if (title == null || title.isEmpty) return;
    final project = await home.chooseNote(
      kind: 'project',
      heading: 'Project filter (optional)',
    );
    if (!context.mounted) return;
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(1900),
      lastDate: DateTime(2200),
      helpText: 'Date range (optional)',
    );
    final report = await writeReportStorage(
      v.storage,
      title,
      ix,
      includeZotero: await v.storage.exists(Vault.zoteroBibPath),
      ReportFilter(
        project: project?.id,
        from: range == null ? null : isoDay(range.start),
        to: range == null ? null : isoDay(range.end),
      ),
    );
    final export = await exportReportPdfStorage(
      v.storage,
      report,
      paper: vaultRegistry?.pdfPaper ?? 'a4',
    );
    if (context.mounted) {
      home.magicFeedback('Created report and PDF');
      queueCloudSync();
      // The PDF is already in outputs/; the share sheet is the natural
      // completion of "create a report", and dismissing it costs nothing.
      final name = exportFileStem(
        title,
        fallback: export.path.split('/').last.replaceFirst('.pdf', ''),
      );
      await home.sharePdfBytes(name, export.bytes);
    }
  }

  Future<void> showMagicMenu() async {
    try {
      final action = await showAppSheet<MagicAction>(
        context,
        isScrollControlled: true,
        popover: true,
        popoverWidth: kAddToNoteWidth,
        builder: (_) =>
            AddToNoteSheet(canDraft: home.projectPreview?.path == note),
      );
      if (action != null) {
        try {
          await home.runMagic(action);
        } catch (error) {
          if (context.mounted) showShareError(context, 'do that', error);
        }
      }
    } finally {
      if (context.mounted && (home.mode == 'source' || home.mode == 'split')) {
        home.sourceEditorKey.currentState?.requestFocus();
      }
    }
  }
}
