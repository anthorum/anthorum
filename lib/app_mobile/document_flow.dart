// Surface: pageDocument
import 'dart:async';

import 'package:anthorum_core/anthorum_core.dart'
    show
        addStarterTemplate,
        createDocumentFromTemplate,
        daysToDeadline,
        documentChapters,
        DocumentInboxLine,
        documentInboxLines,
        documentInboxTags,
        DocumentTemplate,
        listDocumentTemplates;
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/error_text.dart' show errorCause;
import 'package:anthorum_core/models.dart';
import '../scanner.dart';
import '../thesis/project_bibliography.dart';
import '../thesis/project_build.dart';
import 'package:anthorum_ui/vault_storage.dart';
import '../widgets/document_sheet.dart';
import '../widgets/new_document_sheet.dart';
import 'highlights_flow.dart' show counted;
import 'home_flow.dart';

final _toldDamagedDocuments = Expando<bool>();

/// What [DocumentFlow] needs from the home screen besides [HomeHost].
abstract interface class DocumentHost implements HomeHost {
  Future<String?> askText(String title, {String? initialValue});

  void magicFeedback(String message);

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

  String previewSource();

  Future<void> showTypstHelp({String? error});
}

/// Documents of the vault: a new one, its page of chapters, and its PDF.
class DocumentFlow extends HomeFlow<DocumentHost> {
  DocumentFlow(super.home);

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
    var unread = 0;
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
        unread++;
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
        unread++;
        unawaited(AppLog.instance?.record('collect ${day.path}', error, stack));
      }
    }
    if (!context.mounted || vault != v) return;
    if (unread > 0) {
      showSnack(
        context,
        '${counted(unread, 'page')} could not be read and '
        '${unread == 1 ? 'is' : 'are'} missing here',
      );
    }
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
    } catch (error, stack) {
      if (!context.mounted) return;
      // Typst's own words are for the page's text; a full disk is not one.
      if (errorCause(error) != null) {
        showError(
          ScaffoldMessenger.of(context),
          'build the PDF',
          error,
          stack: stack,
        );
      } else {
        unawaited(home.showTypstHelp(error: error.toString()));
      }
    }
  }

  /// More -> New document (DV.2): pick a template, name the document, copy
  /// it into `projects/<slug>/` and open its main file.
  Future<void> newDocument() async {
    final v = vault;
    if (v == null || toldReader(context, workspace)) return;
    if (dirty && !await save(syncAfter: false)) return;
    if (!context.mounted) return;
    final List<DocumentTemplate> templates;
    try {
      templates = await listDocumentTemplates(
        v.storage,
        onUnread: () => home.magicFeedback('A template could not be read'),
      );
    } catch (error, stack) {
      if (context.mounted) {
        showError(
          ScaffoldMessenger.of(context),
          'read the templates',
          error,
          stack: stack,
        );
      }
      return;
    }
    if (!context.mounted) return;
    final template = await showAppSheet<DocumentTemplate>(
      context,
      builder: (_) => NewDocumentSheet(
        templates: templates,
        addTemplate: () => addStarterTemplate(v.storage),
      ),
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
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('make a document', error, stack));
      if (context.mounted) {
        showSettingsError(context, 'Could not make the document', error);
      }
    }
  }
}
