part of '../app_mobile.dart';

extension _ShareFlow on _HomeScreenState {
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
  Future<void> _sharePdf() async {
    final exportVault = vault;
    final exportPath = note;
    if (exportVault == null || exportPath == null) {
      _magicFeedback('Open a note first');
      return;
    }
    if (!workspace.typstPackagesReady) {
      _magicFeedback('Loading packages…');
      return;
    }
    // A dirty buffer would otherwise share the last-saved bytes.
    if (dirty && !await _save(syncAfter: false)) return;
    if (!mounted || vault != exportVault || note != exportPath) return;
    final exportSource = _previewSource();
    final exportRevision = _assetRevision + 1;
    _refreshNoteAssets(exportSource, force: true);
    try {
      await _assetLoadFuture!;
    } catch (error) {
      _magicFeedback('Could not load assets: $error');
      return;
    }
    if (!mounted ||
        vault != exportVault ||
        note != exportPath ||
        _assetRevision != exportRevision ||
        _previewSource() != exportSource) {
      _magicFeedback('Note changed before PDF export');
      return;
    }
    final exportFiles = _typstFiles();
    _magicFeedback('Building PDF…');
    final Uint8List pdf;
    try {
      pdf = await (widget.onCompilePdf ?? compileSourcePdf)(
        source: exportSource,
        files: exportFiles,
        paper: vaultRegistry?.pdfPaper ?? 'a4',
      );
    } catch (error) {
      if (!mounted) return;
      // Same escape hatch the preview offers, since the cause is the same: the
      // note does not compile.
      unawaited(_showTypstHelp(error: error.toString()));
      return;
    }
    if (!mounted ||
        vault != exportVault ||
        note != exportPath ||
        _previewSource() != exportSource) {
      _magicFeedback('Note changed before PDF export');
      return;
    }
    final name = exportPath.split('/').last.replaceFirst(RegExp(r'\.typ$'), '');
    await (widget.onSharePdf ?? _sharePdfBytes)(name, pdf);
  }

  /// More -> Document (DV.4): the open file's Document with its chapters,
  /// words, days left and Inbox (daily lines tagged with its name or root
  /// folder); Build PDF from there.
  Future<void> _showDocument() async {
    final v = vault;
    final path = note;
    if (v == null || path == null) return;
    final project = typstProjectFor(path, await loadTypstProjects(v.storage));
    if (project == null || !mounted || vault != v) return;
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
      } catch (_) {
        // An unreadable chapter is left out of the count.
      }
    }
    // The open file's unsaved text counts too.
    if (files.containsKey(path)) files[path] = _previewSource();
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
      } catch (_) {
        // A page that went away since indexing has nothing to collect.
      }
    }
    if (!mounted || vault != v) return;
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
    if (!mounted || vault != v) return;
    switch (choice) {
      case BuildDocument():
        await _buildProjectPdf();
      case OpenDocumentPage(:final path):
        if (path != note) await _openNote(path);
      case null:
        break;
    }
  }

  /// Builds the open file's Typst project (draft or final) into
  /// `outputs/<project>/` and opens the PDF.
  Future<void> _buildProjectPdf() async {
    final buildVault = vault;
    final path = note;
    if (buildVault == null || path == null) return;
    final project = typstProjectFor(
      path,
      await loadTypstProjects(buildVault.storage),
    );
    if (project == null || !mounted) return;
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
    if (finalBuild == null || !mounted) return;
    if (dirty && !await _save(syncAfter: false)) return;
    if (!mounted || vault != buildVault) return;
    _magicFeedback('Building PDF…');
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
      _queueCloudSync();
      if (!mounted || vault != buildVault) return;
      await _openAttachment(built.path, asPaper: false);
      if (finalBuild) {
        final warning = citeCheckMessage(
          await checkProjectCitations(buildVault.storage, project),
        );
        if (warning != null && mounted) showSnack(context, warning);
      }
    } catch (error) {
      if (mounted) unawaited(_showTypstHelp(error: error.toString()));
    }
  }

  Future<void> _sharePdfBytes(String name, Uint8List pdf) =>
      _shareFileBytes(name, pdf, extension: 'pdf', mimeType: 'application/pdf');

  Future<void> _shareFileBytes(
    String name,
    Uint8List bytes, {
    required String extension,
    required String mimeType,
  }) async {
    final safeName = safeNoteFileName(name.replaceAll(RegExp(r'[\r\n]'), '-'));
    final filename = '$safeName.$extension';
    // Desktop: a save dialog, since the share sheet there has no "save to file".
    if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
      final saved = await FilePicker.saveFile(
        fileName: filename,
        bytes: bytes,
        mimeType: mimeType,
        allowedExtensions: [extension],
        type: FileType.custom,
      );
      if (saved != null && mounted) _magicFeedback('Saved $filename');
      return;
    }
    // iPad and macOS anchor the share popover to a rect; without one they throw
    // or place it arbitrarily.
    final box = context.findRenderObject() as RenderBox?;
    await SharePlus.instance.share(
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
  }

  /// Shares the graph as drawn: its layout, lens colours, edge colours and
  /// dashes. Light colours, since an SVG lands on white paper.
  Future<void> _shareGraphSvg(
    NoteGraph graph,
    Map<String, Offset> positions,
  ) async {
    final scheme = anthorumColorScheme(Brightness.light);
    String hex(Color c) =>
        '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
    final svg = graphToSvg(
      nodes: [
        for (final node in graph.nodes)
          if (positions[node.path] case final point?)
            SvgGraphNode(
              id: node.path,
              label: node.title,
              x: point.dx,
              y: point.dy,
              radius: node.kind == GraphNodeKind.note ? 12 : 22,
              fill: hex(
                lensColor(
                      node,
                      _atlas.lens,
                      scheme,
                      communities: workspace.communities,
                    ) ??
                    scheme.secondaryContainer,
              ),
            ),
      ],
      edges: [
        for (final edge in graph.edges)
          SvgGraphEdge(
            from: edge.from,
            to: edge.to,
            stroke: hex(edgeColor(edge.kind, Brightness.light)),
            dashed:
                edge.kind == GraphEdgeKind.citation ||
                edge.status == KnowledgeStatus.proposed,
          ),
      ],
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
  Future<List<HayagrivaEntry>> _bibEntries() async {
    final v = vault;
    if (v == null) return const [];
    final entries = <HayagrivaEntry>[];
    if (await v.storage.exists(Vault.bibliographyPath)) {
      final bib = await v.storage.readText(Vault.bibliographyPath);
      bibliographySource = bib;
      entries.addAll(parseHayagrivaBibliography(bib));
    }
    if (await v.storage.exists(Vault.zoteroBibPath)) {
      final bib = await v.storage.readText(Vault.zoteroBibPath);
      zoteroBibSource = bib;
      entries.addAll(parseBibtexBibliography(bib));
    }
    final projects = await loadProjectBibliographies(v.storage);
    workspace.projectBibSources = projects;
    for (final bib in projects.values) {
      entries.addAll(parseBibtexBibliography(bib, origin: 'project'));
    }
    return entries;
  }

  Future<String?> _chooseCitation() async {
    final entries = await _bibEntries();
    if (entries.isEmpty) {
      _magicFeedback('No bibliography entries');
      return null;
    }
    if (!mounted) return null;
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

  Future<void> _insertAttachment() async {
    if (vault == null) return;
    final picked = await FilePicker.pickFiles();
    final sourcePath = picked.isEmpty ? null : picked.single.path;
    if (sourcePath == null) return;
    await _attachFile(File(sourcePath));
  }

  Future<String?> _attachFile(File source) async {
    final v = vault;
    if (v == null) return null;
    final base = source.path.split(Platform.pathSeparator).last;
    var target = 'assets/$base';
    var suffix = 2;
    while (_pendingAttach.containsKey(target) ||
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
    _pendingAttach[target] = source;
    _applyMagic(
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
    _trackSave(base, target, importPlatformFile(v.storage, target, source));
    return target;
  }

  Future<void> _createReport() async {
    final v = vault;
    final ix = index;
    if (v == null || ix == null) return;
    final title = await _askText('Report title');
    if (title == null || title.isEmpty) return;
    final project = await _chooseNote(
      kind: 'project',
      heading: 'Project filter (optional)',
    );
    if (!mounted) return;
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
    if (mounted) {
      _magicFeedback('Created report and PDF');
      _queueCloudSync();
      // The PDF is already in outputs/; the share sheet is the natural
      // completion of "create a report", and dismissing it costs nothing.
      final name = export.path.split('/').last.replaceFirst('.pdf', '');
      await _sharePdfBytes(name, export.bytes);
    }
  }

  Future<void> _showMagicMenu() async {
    try {
      final action = await showAppSheet<MagicAction>(
        context,
        isScrollControlled: true,
        builder: (context) {
          final columns = MediaQuery.sizeOf(context).width < 500 ? 3 : 4;
          return AppSheet.body(
            title: 'Add to note',
            child: SizedBox(
              height: MediaQuery.sizeOf(context).height * 0.8,
              child: CustomScrollView(
                slivers: [
                  for (final group in kMagicActionGroups.entries) ...[
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(
                        kSpace16,
                        kSpace16,
                        kSpace16,
                        kSpace8,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: Text(
                          group.key,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                    ),
                    SliverGrid.count(
                      crossAxisCount: columns,
                      children: group.value
                          // Draft notes need the project template's `draft`.
                          .where(
                            (action) =>
                                action != MagicAction.draft ||
                                _projectPreview?.path == note,
                          )
                          .map((action) {
                            final display = kMagicActionDisplay[action]!;
                            return InkWell(
                              onTap: () => Navigator.pop(context, action),
                              // The tile's own text would be read a second
                              // time after the label (AU.5).
                              child: Semantics(
                                button: true,
                                label: display.$2,
                                excludeSemantics: true,
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    if (action == MagicAction.heading)
                                      Text(
                                        'H1',
                                        style: Theme.of(
                                          context,
                                        ).textTheme.titleLarge,
                                      )
                                    else
                                      Icon(display.$1),
                                    const SizedBox(height: 6),
                                    Text(
                                      display.$2,
                                      textAlign: TextAlign.center,
                                    ),
                                  ],
                                ),
                              ),
                            );
                          })
                          .toList(),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      );
      if (action != null) {
        try {
          await _runMagic(action);
        } catch (error) {
          _magicFeedback('Magic failed: $error');
        }
      }
    } finally {
      if (mounted && (mode == 'source' || mode == 'split')) {
        sourceEditorKey.currentState?.requestFocus();
      }
    }
  }

  /// More -> New document (DV.2): pick a template, name the document, copy
  /// it into `projects/<slug>/` and open its main file.
  Future<void> _newDocument() async {
    final v = vault;
    if (v == null) return;
    if (dirty && !await _save(syncAfter: false)) return;
    final templates = await listDocumentTemplates(v.storage);
    if (!mounted) return;
    final template = await showAppSheet<DocumentTemplate>(
      context,
      builder: (_) => NewDocumentSheet(templates: templates),
    );
    if (template == null || !mounted) return;
    final name = (await _askText(
      'Name of the document',
      initialValue: template.name,
    ))?.trim();
    if (name == null || name.isEmpty || !mounted || vault != v) return;
    try {
      final project = await createDocumentFromTemplate(
        v.storage,
        template,
        name: name,
      );
      await workspace.refreshIndex(always: true);
      if (!mounted || vault != v) return;
      await _openNote('${project.root}/${project.main}');
    } on StateError catch (error) {
      if (mounted) showSnack(context, error.message);
    }
  }
}
