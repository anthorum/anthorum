import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart'
    show
        createDocumentFromTemplate,
        daysToDeadline,
        documentChapters,
        DocumentInboxLine,
        documentInboxLines,
        documentInboxTags,
        DocumentTemplate,
        listDocumentTemplates;
import 'package:anthorum_core/safe_file_name.dart' show exportFileStem;
import 'package:anthorum_core/search_index.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../atlas.dart';
import '../bibliography.dart';
import '../controlled_editor.dart';
import '../date_format.dart';
import '../desktop.dart';
import '../diagnostics/app_log.dart';
import '../ds/app_search_field.dart';
import '../ds/app_sheet.dart';
import '../ds/constants.dart';
import '../ds/snack.dart';
import '../graph.dart';
import '../graph_export.dart';
import '../models.dart';
import '../platform_file_actions.dart';
import '../report.dart';
import '../scanner.dart';
import '../thesis/project_bibliography.dart';
import '../thesis/project_build.dart';
import '../vault.dart';
import '../vault_storage.dart';
import '../widgets/add_to_note_sheet.dart';
import '../widgets/audio_sheets.dart';
import '../widgets/document_sheet.dart';
import '../widgets/editor_panel.dart';
import '../widgets/new_document_sheet.dart';
import '../widgets/share_sheets.dart';
import 'home_flow.dart';

final _toldDamagedDocuments = Expando<bool>();

/// What [ShareFlow] needs from the home screen besides [HomeHost].
abstract interface class ShareHost implements HomeHost {
  void applyMagic(MagicRequest request);

  Future<String?> askText(String title, {String? initialValue});

  Future<void>? get assetLoadFuture;

  int get assetRevision;

  AtlasState get atlas;

  Future<NoteRef?> chooseNote({String? kind, bool create, String? heading});

  Future<Uint8List> compilePdf({
    required String source,
    required Map<String, Uint8List> files,
    String paper,
  });

  Future<void> handOutPdf(String name, Uint8List pdf);

  void magicFeedback(String message);

  String get mode;

  Future<void> openAttachment(
    String path, {
    Passage? initialPassage,
    bool asPaper,
    bool createPaper,
  });

  Future<bool> openNote(
    String path, {
    String? heading,
    String? passage,
    int? generation,
    bool rememberView,
    String? searchQuery,
    int? searchOffset,
  });

  Map<String, File> get pendingAttach;

  String previewSource();

  ({Map<String, Uint8List> files, String mainRel, String path, String rel})?
  get projectPreview;

  Future<void> refreshNoteAssets(String source, {bool force});

  Future<void> runMagic(MagicAction action);

  Future<void> showTypstHelp({String? error});

  GlobalKey<EditorState> get sourceEditorKey;

  void trackSave(
    String label,
    String path,
    Future<void> work, {
    void Function()? retry,
  });

  Map<String, Uint8List> typstFiles();
}

/// What leaves a page or comes into one: PDF, files, citations, reports, a document.
class ShareFlow extends HomeFlow<ShareHost> {
  ShareFlow(super.home);

  /// Compiles the open note to PDF and hands it to the platform share sheet.
  ///
  /// Shares bytes rather than a path on purpose: on Android the vault lives
  /// behind SAF, so the note has no filesystem path to give anyone, and the
  /// exported PDF should not have to be written into the vault just to leave the
  /// app — reports already do that and land in `outputs/`, where a SAF user
  /// cannot easily reach them.
  ///
  /// Compiles the *preview* source and file map, so what gets shared is exactly
  /// what Preview renders, bibliography and all.
  Future<void> sharePdf() async {
    final exportVault = vault;
    final exportPath = note;
    if (exportVault == null || exportPath == null) {
      home.magicFeedback('Open a page first');
      return;
    }
    if (!workspace.typstPackagesReady) {
      home.magicFeedback('Loading packages…');
      return;
    }
    // A dirty buffer would otherwise share the last-saved bytes.
    if (dirty && !await save(syncAfter: false)) return;
    if (!context.mounted || vault != exportVault || note != exportPath) return;
    final exportSource = home.previewSource();
    final exportRevision = home.assetRevision + 1;
    home.refreshNoteAssets(exportSource, force: true);
    try {
      await home.assetLoadFuture!;
    } catch (error) {
      if (context.mounted) showShareError(context, 'load its files', error);
      return;
    }
    if (!context.mounted ||
        vault != exportVault ||
        note != exportPath ||
        home.assetRevision != exportRevision ||
        home.previewSource() != exportSource) {
      home.magicFeedback('Page changed before PDF export');
      return;
    }
    final exportFiles = home.typstFiles();
    home.magicFeedback('Building PDF…');
    final Uint8List pdf;
    try {
      pdf = await home.compilePdf(
        source: exportSource,
        files: exportFiles,
        paper: vaultRegistry?.pdfPaper ?? 'a4',
      );
    } catch (error) {
      if (!context.mounted) return;
      // Same escape hatch the preview offers, since the cause is the same: the
      // note does not compile.
      unawaited(home.showTypstHelp(error: error.toString()));
      return;
    }
    if (!context.mounted ||
        vault != exportVault ||
        note != exportPath ||
        home.previewSource() != exportSource) {
      home.magicFeedback('Page changed before PDF export');
      return;
    }
    final name = exportFileStem(
      index?.notesByPath[exportPath]?.title ?? '',
      fallback: exportPath.split('/').last.replaceFirst(RegExp(r'\.typ$'), ''),
    );
    await home.handOutPdf(name, pdf);
  }

  /// More -> Document (DV.4): the open file's Document with its chapters,
  /// words, days left and Inbox (daily lines tagged with its name or root
  /// folder); Build PDF from there.
  Future<void> showDocument() async {
    final v = vault;
    final path = note;
    if (v == null || path == null) return;
    final project = typstProjectFor(path, await typstProjects(v.storage));
    if (project == null || !context.mounted || vault != v) return;
    final files = <String, String>{};
    for (final entry in await v.storage.list(
      path: project.root,
      recursive: true,
    )) {
      if (entry.isDirectory || !entry.path.endsWith('.typ')) continue;
      if (entry.path.split('/').any((s) => s == 'build' || s == '.git')) {
        continue;
      }
      try {
        files[entry.path] = await v.storage.readText(entry.path);
      } catch (error, stack) {
        unawaited(AppLog.instance?.record('count ${entry.path}', error, stack));
      }
    }
    // The open file's unsaved text counts too.
    if (files.containsKey(path)) files[path] = home.previewSource();
    final tags = documentInboxTags(project);
    final days =
        (index?.notes ?? const <NoteRef>[])
            .where(
              (n) =>
                  n.kind == 'daily' &&
                  n.tags.any((t) => tags.contains(t.toLowerCase())),
            )
            .toList()
          ..sort((a, b) => b.path.compareTo(a.path));
    final inbox = <DocumentInboxLine>[];
    for (final day in days.take(60)) {
      try {
        inbox.addAll(
          documentInboxLines(
            day.path,
            await v.storage.readText(day.path),
            tags,
          ),
        );
      } catch (error, stack) {
        unawaited(AppLog.instance?.record('collect ${day.path}', error, stack));
      }
    }
    if (!context.mounted || vault != v) return;
    final choice = await showAppSheet<DocumentChoice>(
      context,
      builder: (_) => DocumentSheet(
        project: project,
        chapters: documentChapters(project, files),
        inbox: inbox,
        daysLeft: daysToDeadline(project, DateTime.now()),
        inboxTag: project.root.split('/').last.toLowerCase(),
      ),
    );
    if (!context.mounted || vault != v) return;
    switch (choice) {
      case BuildDocument():
        await _buildProjectPdf();
      case OpenDocumentPage(:final path):
        if (path != note) await home.openNote(path);
      case null:
        break;
    }
  }

  /// The vault's documents. A damaged list is said once per open vault: its
  /// pages lose their Document menu.
  Future<List<TypstProject>> typstProjects(VaultStorage storage) =>
      loadTypstProjects(
        storage,
        onDamaged: (error) {
          if (!mounted || _toldDamagedDocuments[storage] == true) return;
          _toldDamagedDocuments[storage] = true;
          showSettingsError(context, 'Documents not shown', error);
        },
      );

  /// Builds the open file's Typst project (draft or final) into
  /// `outputs/<project>/` and opens the PDF.
  Future<void> _buildProjectPdf() async {
    final buildVault = vault;
    final path = note;
    if (buildVault == null || path == null) return;
    final project = typstProjectFor(
      path,
      await typstProjects(buildVault.storage),
    );
    if (project == null || !context.mounted) return;
    final finalBuild = await showAppSheet<bool>(
      context,
      builder: (context) => AppSheet(
        title: 'Build PDF',
        children: [
          ListTile(
            leading: const Icon(Icons.edit_note),
            title: const Text('Draft'),
            subtitle: const Text('Draft notes shown'),
            onTap: () => Navigator.pop(context, false),
          ),
          ListTile(
            leading: const Icon(Icons.picture_as_pdf_outlined),
            title: const Text('Final'),
            subtitle: const Text('Draft notes hidden'),
            onTap: () => Navigator.pop(context, true),
          ),
        ],
      ),
    );
    if (finalBuild == null || !context.mounted) return;
    if (dirty && !await save(syncAfter: false)) return;
    if (!context.mounted || vault != buildVault) return;
    home.magicFeedback('Building PDF…');
    try {
      final built = await buildTypstProject(
        buildVault.storage,
        project,
        finalBuild: finalBuild,
      );
      // Written outside a note save, so mark it: unmarked, every sync takes
      // the local-scan shortcut and the PDF never reaches the server.
      buildVault.restoreWriteMarkers(
        built.path,
        stale: false,
        pendingSync: true,
      );
      queueCloudSync();
      if (!context.mounted || vault != buildVault) return;
      await home.openAttachment(built.path, asPaper: false);
      if (finalBuild) {
        final warning = citeCheckMessage(
          await checkProjectCitations(buildVault.storage, project),
        );
        if (warning != null && context.mounted) showSnack(context, warning);
      }
    } catch (error) {
      if (context.mounted) {
        unawaited(home.showTypstHelp(error: error.toString()));
      }
    }
  }

  /// Settings > Calendars: own events and dated tasks as one .ics file.
  Future<void> exportCalendar() async {
    try {
      final ics = await workspace.ownCalendar();
      if (ics == null || !context.mounted) return;
      await shareFileBytes(
        'Anthorum calendar',
        utf8.encode(ics),
        extension: 'ics',
        mimeType: 'text/calendar',
      );
    } catch (error) {
      if (context.mounted) showShareError(context, 'save the calendar', error);
    }
  }

  Future<void> sharePdfBytes(String name, Uint8List pdf) =>
      shareFileBytes(name, pdf, extension: 'pdf', mimeType: 'application/pdf');

  /// Whether the file left the app: saved, or given to another app.
  Future<bool> shareFileBytes(
    String name,
    Uint8List bytes, {
    required String extension,
    required String mimeType,
  }) async {
    final safeName = exportFileStem(name);
    final filename = '$safeName.$extension';
    // Desktop: a save dialog, since the share sheet there has no "save to file".
    if (isDesktopPlatform) {
      final saved = await FilePicker.saveFile(
        fileName: filename,
        bytes: bytes,
        mimeType: mimeType,
        allowedExtensions: [extension],
        type: FileType.custom,
      );
      if (saved != null && mounted) home.magicFeedback('Saved $filename');
      return saved != null;
    }
    // iPad and macOS anchor the share popover to a rect; without one they throw
    // or place it arbitrarily.
    final box = context.findRenderObject() as RenderBox?;
    final result = await SharePlus.instance.share(
      ShareParams(
        files: [
          XFile.fromData(
            bytes,
            mimeType: mimeType,
            name: filename,
            length: bytes.length,
          ),
        ],
        fileNameOverrides: [filename],
        subject: name,
        sharePositionOrigin: box == null
            ? null
            : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
    return result.status == ShareResultStatus.success;
  }

  /// Shares the graph as drawn: its layout, lens colours, edge colours and
  /// dashes. Light colours, since an SVG lands on white paper.
  Future<void> shareGraphSvg(
    NoteGraph graph,
    Map<String, Offset> positions,
  ) async {
    final svg = graphSvg(
      graph,
      positions,
      lens: home.atlas.lens,
      communities: workspace.communities,
    );
    final box = context.findRenderObject() as RenderBox?;
    await SharePlus.instance.share(
      ShareParams(
        files: [
          XFile.fromData(
            Uint8List.fromList(utf8.encode(svg)),
            mimeType: 'image/svg+xml',
            name: 'anthorum-graph.svg',
          ),
        ],
        fileNameOverrides: const ['anthorum-graph.svg'],
        subject: 'Anthorum graph',
        sharePositionOrigin: box == null
            ? null
            : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
  }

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
    final projects = await loadProjectBibliographies(v.storage);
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

  Future<void> insertAttachment() async {
    if (vault == null) return;
    final picked = await FilePicker.pickFiles();
    final sourcePath = picked.isEmpty ? null : picked.single.path;
    if (sourcePath == null) return;
    await attachFile(File(sourcePath));
  }

  Future<String?> attachFile(File source) async {
    final v = vault;
    if (v == null) return null;
    final base = source.path.split(Platform.pathSeparator).last;
    var target = 'assets/$base';
    var suffix = 2;
    while (home.pendingAttach.containsKey(target) ||
        await v.storage.existsNow(target)) {
      final dot = base.lastIndexOf('.');
      final stem = dot < 0 ? base : base.substring(0, dot);
      final extension = dot < 0 ? '' : base.substring(dot);
      target = 'assets/$stem-${suffix++}$extension';
    }
    const imageExtensions = {'.png', '.jpg', '.jpeg', '.gif', '.svg', '.webp'};
    final lower = target.toLowerCase();
    final image = imageExtensions.any(lower.endsWith);
    // Chip first, copy after: the SAF write can queue behind the index for
    // minutes, and the user must see the attachment land at once.
    home.pendingAttach[target] = source;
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
    home.trackSave(base, target, importPlatformFile(v.storage, target, source));
    return target;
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
      await sharePdfBytes(name, export.bytes);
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

  /// More -> New document (DV.2): pick a template, name the document, copy
  /// it into `projects/<slug>/` and open its main file.
  Future<void> newDocument() async {
    final v = vault;
    if (v == null) return;
    if (dirty && !await save(syncAfter: false)) return;
    final templates = await listDocumentTemplates(v.storage);
    if (!context.mounted) return;
    final template = await showAppSheet<DocumentTemplate>(
      context,
      builder: (_) => NewDocumentSheet(templates: templates),
    );
    if (template == null || !context.mounted) return;
    final name = (await home.askText(
      'Name of the document',
      initialValue: template.name,
    ))?.trim();
    if (name == null || name.isEmpty || !context.mounted || vault != v) return;
    try {
      final project = await createDocumentFromTemplate(
        v.storage,
        template,
        name: name,
      );
      await workspace.refreshIndex(always: true);
      if (!context.mounted || vault != v) return;
      await home.openNote('${project.root}/${project.main}');
    } on StateError catch (error) {
      if (context.mounted) showSnack(context, error.message);
    }
  }
}
