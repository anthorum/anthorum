part of '../app_mobile.dart';

enum _MarkdownImportOutcome { imported, replaced, kept, unchanged, failed }

class _MarkdownImportReportItem {
  const _MarkdownImportReportItem({
    required this.name,
    required this.outcome,
    this.detail,
  });

  final String name;
  final _MarkdownImportOutcome outcome;
  final String? detail;
}

class _PreparedMarkdownArticle {
  const _PreparedMarkdownArticle(this.name, this.draft);

  final String name;
  final MarkdownArticleDraft draft;
}

enum _MarkdownDuplicateChoice { keepExisting, useImported, merged }

class _MarkdownDuplicateDecision {
  const _MarkdownDuplicateDecision(this.choice, [this.source]);

  final _MarkdownDuplicateChoice choice;
  final String? source;
}

extension _MarkdownImportFlow on _HomeScreenState {
  Future<void> _importMarkdownArticles() async {
    final opened = vault;
    if (opened == null) return;
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['md', 'markdown'],
    );
    if (picked.isEmpty) return;
    if (dirty && !await _save(syncAfter: false)) return;
    if (!mounted || vault != opened) return;

    final writtenPaths = <String>{};
    final List<_MarkdownImportReportItem> report;
    try {
      report = await _withImportProgress(
        'Importing Markdown articles',
        (message, _) =>
            _writeMarkdownArticles(opened, picked, message, writtenPaths),
      );
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('Markdown import', error, stack));
      if (mounted) showSnack(context, importErrorText(error));
      return;
    }
    if (!mounted) return;
    final successful = report
        .where((item) => item.outcome != _MarkdownImportOutcome.failed)
        .length;
    _rebuild(() {
      status =
          'Markdown import: $successful succeeded, '
          '${report.length - successful} failed';
    });
    await _showMarkdownImportReport(report);
  }

  /// Shows [title] and a changing line until [work] is done. Back does not
  /// close it, and it closes itself only: never the page below.
  Future<T> _withImportProgress<T>(
    String title,
    Future<T> Function(ValueNotifier<String> message, bool Function() cancelled)
    work, {
    bool canCancel = false,
  }) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    final message = ValueNotifier('Preparing');
    var cancelled = false;
    final route = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      builder: (context) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: Text(title),
          content: ValueListenableBuilder<String>(
            valueListenable: message,
            builder: (context, text, _) => SizedBox(
              width: 360,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const LinearProgressIndicator(),
                  const SizedBox(height: kSpace16),
                  Text(text),
                ],
              ),
            ),
          ),
          actions: [
            if (canCancel)
              TextButton(
                onPressed: () {
                  cancelled = true;
                  message.value = 'Cancelling…';
                },
                child: const Text('Cancel'),
              ),
          ],
        ),
      ),
    );
    unawaited(navigator.push(route));
    try {
      // On screen before work that keeps this thread busy.
      await WidgetsBinding.instance.endOfFrame;
      return await work(message, () => cancelled);
    } finally {
      if (route.isActive) navigator.removeRoute(route);
    }
  }

  /// Turns [picked] into article pages of [opened], one after the other, and
  /// stops when another vault is opened meanwhile.
  Future<List<_MarkdownImportReportItem>> _writeMarkdownArticles(
    Vault opened,
    List<PlatformFile> picked,
    ValueNotifier<String> progress,
    Set<String> writtenPaths,
  ) async {
    void checkVault() {
      if (vault != opened) {
        throw StateError('Another vault was opened. Import this file again.');
      }
    }

    final prepared = <_PreparedMarkdownArticle>[];
    final report = <_MarkdownImportReportItem>[];
    for (var index = 0; index < picked.length; index++) {
      final file = picked[index];
      progress.value =
          'Preparing ${index + 1} of ${picked.length}\n${file.name}';
      try {
        final lower = file.name.toLowerCase();
        if (!lower.endsWith('.md') && !lower.endsWith('.markdown')) {
          throw const FormatException(
            'Only .md and .markdown files are supported',
          );
        }
        prepared.add(
          _PreparedMarkdownArticle(
            file.name,
            await buildMarkdownArticleDraft(
              bytes: await file.readAsBytes(),
              sourceName: file.name,
            ),
          ),
        );
      } catch (error) {
        report.add(
          _MarkdownImportReportItem(
            name: file.name,
            outcome: _MarkdownImportOutcome.failed,
            detail: error.toString(),
          ),
        );
      }
    }
    final articles = (index?.notes ?? const <NoteRef>[])
        .where((note) => note.kind == 'article')
        .toList();
    var wroteFiles = false;
    for (final (at, item) in prepared.indexed) {
      progress.value = 'Saving ${at + 1} of ${prepared.length}\n${item.name}';
      final draft = item.draft;
      try {
        checkVault();
        final duplicate = classifyMarkdownDuplicate(draft, articles);
        // Fetch remote images into the vault (except for unchanged articles,
        // which are not rewritten) so #image(...) references resolve.
        final assets = duplicate.kind == MarkdownDuplicateKind.unchanged
            ? (
                typst: draft.typstSource,
                diagnostics: const <MarkdownArticleDiagnostic>[],
              )
            : await downloadArticleImages(
                typst: draft.typstSource,
                articleId: draft.id,
                storage: opened.storage,
              );
        checkVault();
        final typstSource = assets.typst;
        final warningCount =
            draft.diagnostics.length + assets.diagnostics.length;
        final warningDetail = warningCount == 0
            ? null
            : '$warningCount conversion warning${warningCount == 1 ? '' : 's'}';
        switch (duplicate.kind) {
          case MarkdownDuplicateKind.newArticle:
            final path = await nextMarkdownArticlePath(
              opened.storage,
              draft.title,
            );
            checkVault();
            await opened.saveNote(path, typstSource);
            checkVault();
            await workspace.persistCreatedNote(path);
            articles.add(_noteForImportedArticle(path, draft));
            wroteFiles = true;
            writtenPaths.add(path);
            report.add(
              _MarkdownImportReportItem(
                name: item.name,
                outcome: _MarkdownImportOutcome.imported,
                detail: warningDetail ?? path,
              ),
            );
            break;
          case MarkdownDuplicateKind.unchanged:
            report.add(
              _MarkdownImportReportItem(
                name: item.name,
                outcome: _MarkdownImportOutcome.unchanged,
                detail: duplicate.existing?.path,
              ),
            );
            break;
          case MarkdownDuplicateKind.changed:
            final existing = duplicate.existing!;
            final existingSource = await opened.readText(existing.path);
            final decision = await _resolveMarkdownDuplicate(
              existing: existingSource,
              incoming: typstSource,
              title: draft.title,
            );
            if (decision.choice == _MarkdownDuplicateChoice.keepExisting) {
              report.add(
                _MarkdownImportReportItem(
                  name: item.name,
                  outcome: _MarkdownImportOutcome.kept,
                  detail: existing.path,
                ),
              );
              continue;
            }
            final source = decision.choice == _MarkdownDuplicateChoice.merged
                ? decision.source!
                : typstSource;
            if (note == existing.path && dirty) {
              throw StateError(
                'Save the open note before replacing it from the import.',
              );
            }
            checkVault();
            await opened.snapshotNotes([existing.path]);
            checkVault();
            if (!await workspace.mutateNote(existing.path, (_) => source)) {
              throw StateError('This page could not be changed. Try again.');
            }
            final position = articles.indexOf(existing);
            if (position >= 0) {
              articles[position] = _noteForImportedArticle(
                existing.path,
                draft,
              );
            }
            wroteFiles = true;
            report.add(
              _MarkdownImportReportItem(
                name: item.name,
                outcome: _MarkdownImportOutcome.replaced,
                detail: decision.choice == _MarkdownDuplicateChoice.merged
                    ? 'Manual merge · ${existing.path}'
                    : warningDetail ?? existing.path,
              ),
            );
            break;
        }
      } catch (error) {
        report.add(
          _MarkdownImportReportItem(
            name: item.name,
            outcome: _MarkdownImportOutcome.failed,
            detail: error.toString(),
          ),
        );
      }
    }

    if (wroteFiles && vault == opened) {
      await workspace.refreshIndex(updateStatus: false, always: true);
      await _autoLinkImportedArticles(writtenPaths);
      _queueCloudSync();
    }
    return report;
  }

  NoteRef _noteForImportedArticle(String path, MarkdownArticleDraft draft) =>
      NoteRef(
        id: draft.id,
        path: path,
        title: draft.title,
        kind: 'article',
        date: draft.date,
        tags: draft.tags,
        aliases: draft.aliases,
        outgoingLinks: const [],
        properties: draft.properties,
        metadataSource: 'typst-query',
      );

  String _withRelatedSection(String source, List<String> targetPaths) {
    final lines = [
      for (final targetPath in targetPaths)
        if (index?.notesByPath[targetPath] case final target?)
          // Bulleted so the block renders as a list, and so article-pipeline
          // (which writes the same marked block from its LLM suggestions)
          // produces byte-identical markup.
          '- #$helperName.ref-note(${typstString(target.id)})[${escapeMarkup(target.title)}]',
    ];
    final stripped = stripAutoRelated(source);
    return lines.isNotEmpty
        ? '$stripped\n\n$_autoRelatedMarker\n== Related\n${lines.join('\n')}\n'
        : stripped;
  }

  Future<bool> _appendRelatedSection(
    String path,
    List<String> targetPaths,
  ) async {
    var changed = false;
    await workspace.mutateNote(path, (source) {
      final updated = _withRelatedSection(source, targetPaths);
      changed = updated != source;
      return updated;
    });
    return changed;
  }

  /// Appends a clearly-labeled links section to freshly imported articles
  /// whose tags/citations/properties match existing vault notes. Only
  /// touches notes just written by this import — never edits pre-existing
  /// files silently.
  Future<void> _autoLinkImportedArticles(Set<String> paths) async {
    final opened = vault;
    final currentIndex = index;
    if (opened == null || currentIndex == null || paths.isEmpty) return;
    var appended = false;
    // One resolver for the batch: suggestLinkTargets builds a whole-vault
    // LinkResolver per call, so calling it per imported article was quadratic.
    final suggestions = suggestLinkTargetsForNotes(
      [for (final path in paths) currentIndex.notesByPath[path]].nonNulls,
      currentIndex,
    );
    for (final entry in suggestions.entries) {
      appended =
          await _appendRelatedSection(entry.key, entry.value) || appended;
    }
    if (appended) {
      await workspace.waitForMutationRefresh();
    }
  }

  Future<void> _relinkVault() async {
    if (vault == null || index == null) return;
    final idx = index!;
    final communities = computeCommunities(idx);
    final articles = relinkCandidates(idx.notes);
    final skipped =
        idx.notes.where((n) => n.kind == 'article').length - articles.length;
    // The old wording asked only "rescan and refresh?", which does not describe
    // what happens: relinking *replaces* the existing Related block, so
    // anything written inside it is gone. `stripAutoRelated` now keeps whatever
    // follows the block, but the block's own contents are still overwritten.
    final confirmed = await showConfirmDialog(
      context,
      title: 'Relink vault',
      message:
          'Rescan ${articles.length} article'
          '${articles.length == 1 ? '' : 's'} and replace the '
          '"Related" section in each one? Anything written inside those '
          'sections is overwritten.'
          '${skipped > 0 ? '\n\n$skipped already linked by a language model are left unchanged.' : ''}',
      confirmLabel: 'Relink',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    if (dirty && !await _save(syncAfter: false)) return;
    if (!mounted) return;

    final opened = vault;
    if (opened == null) return;
    var done = 0, failed = 0;
    try {
      await _withImportProgress('Relinking', (message, _) async {
        // One resolver for every article, not one per article — the per-article
        // form was quadratic and cost tens of seconds of frozen UI on a large
        // vault (see suggestLinkTargetsForNotes).
        final suggestions = suggestLinkTargetsForNotes(articles, idx);
        final pending = <String, List<String>>{};
        for (final note in articles) {
          final sourceCluster = communities.noteToCluster[note.path];
          final targets = (suggestions[note.path] ?? const <String>[]).where((
            targetPath,
          ) {
            final targetCluster = communities.noteToCluster[targetPath];
            return sourceCluster == null ||
                targetCluster == null ||
                sourceCluster == targetCluster;
          }).toList();
          try {
            final source = await opened.readText(note.path);
            if (_withRelatedSection(source, targets) != source) {
              pending[note.path] = targets;
            } else {
              done++;
            }
          } catch (error, stack) {
            unawaited(AppLog.instance?.record('relink', error, stack));
            failed++;
          }
        }
        await opened.snapshotNotes(pending.keys);
        for (final MapEntry(key: path, value: targets) in pending.entries) {
          if (vault != opened) throw StateError('Another vault was opened');
          try {
            await _appendRelatedSection(path, targets);
            done++;
          } catch (error, stack) {
            unawaited(AppLog.instance?.record('relink', error, stack));
            failed++;
          }
          message.value = '${done + failed} of ${articles.length}';
        }
      });
      await workspace.waitForMutationRefresh();
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('relink', error, stack));
      if (mounted) {
        showSnack(
          context,
          'Relinking stopped after $done articles. Try again.',
        );
      }
      return;
    }
    if (!mounted) return;
    if (ScaffoldMessenger.maybeOf(context) != null) {
      showSnack(
        context,
        'Relinked $done articles'
        '${failed == 0 ? '' : ', $failed could not be changed'}',
      );
    }
  }

  Future<_MarkdownDuplicateDecision> _resolveMarkdownDuplicate({
    required String existing,
    required String incoming,
    required String title,
  }) async {
    final merged = TextEditingController(text: incoming);
    final result = await showDialog<_MarkdownDuplicateDecision>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        insetPadding: const EdgeInsets.all(kSpace16),
        title: Text('Article changed: $title'),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 1000,
            maxHeight: MediaQuery.sizeOf(context).height * 0.7,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final panes = [
                      _markdownSourcePane('Existing Typst', existing),
                      _markdownSourcePane('Incoming Typst', incoming),
                    ];
                    return constraints.maxWidth >= 700
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(child: panes[0]),
                              const SizedBox(width: kSpace12),
                              Expanded(child: panes[1]),
                            ],
                          )
                        : ListView(
                            children: [
                              SizedBox(height: 180, child: panes[0]),
                              const SizedBox(height: kSpace12),
                              SizedBox(height: 180, child: panes[1]),
                            ],
                          );
                  },
                ),
              ),
              const SizedBox(height: kSpace12),
              Row(
                children: [
                  TextButton(
                    onPressed: () => merged.text = existing,
                    child: const Text('Edit existing'),
                  ),
                  TextButton(
                    onPressed: () => merged.text = incoming,
                    child: const Text('Edit imported'),
                  ),
                ],
              ),
              SizedBox(
                height: 180,
                child: TextField(
                  key: const ValueKey('markdown-manual-merge'),
                  controller: merged,
                  expands: true,
                  maxLines: null,
                  minLines: null,
                  textAlignVertical: TextAlignVertical.top,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontFamily: kMonoFontFamily,
                    fontFamilyFallback: kMonoFontFallback,
                  ),
                  decoration: const InputDecoration(
                    border: kFieldBorder,
                    labelText: 'Manual merged Typst source',
                    alignLabelWithHint: true,
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(
              context,
              const _MarkdownDuplicateDecision(
                _MarkdownDuplicateChoice.keepExisting,
              ),
            ),
            child: const Text('Keep existing'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(
              context,
              const _MarkdownDuplicateDecision(
                _MarkdownDuplicateChoice.useImported,
              ),
            ),
            child: const Text('Use imported'),
          ),
          FilledButton(
            onPressed: () {
              if (merged.text.trim().isEmpty) {
                showSnack(context, 'Merged Typst cannot be empty');
                return;
              }
              Navigator.pop(
                context,
                _MarkdownDuplicateDecision(
                  _MarkdownDuplicateChoice.merged,
                  merged.text,
                ),
              );
            },
            child: const Text('Save manual merge'),
          ),
        ],
      ),
    );
    // Not disposed here: the dialog still reads it while it closes.
    return result ??
        const _MarkdownDuplicateDecision(_MarkdownDuplicateChoice.keepExisting);
  }

  Widget _markdownSourcePane(String title, String source) => DecoratedBox(
    decoration: BoxDecoration(
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      borderRadius: BorderRadius.circular(kRadiusSmall),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(kSpace8),
          child: Text(title, style: Theme.of(context).textTheme.titleSmall),
        ),
        const Divider(height: 1),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(kSpace8),
            child: SelectableText(
              source,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                fontFamily: kMonoFontFamily,
                fontFamilyFallback: kMonoFontFallback,
              ),
            ),
          ),
        ),
      ],
    ),
  );

  Future<void> _showMarkdownImportReport(
    List<_MarkdownImportReportItem> report,
  ) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Markdown import complete'),
      content: SizedBox(
        width: 560,
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final item in report)
              ListTile(
                dense: true,
                leading: Icon(switch (item.outcome) {
                  _MarkdownImportOutcome.imported => Icons.file_download_done,
                  _MarkdownImportOutcome.replaced => Icons.swap_horiz,
                  _MarkdownImportOutcome.kept => Icons.inventory_2_outlined,
                  _MarkdownImportOutcome.unchanged =>
                    Icons.check_circle_outline,
                  _MarkdownImportOutcome.failed => Icons.error_outline,
                }),
                title: Text(item.name),
                subtitle: Text(
                  '${item.outcome.name}${item.detail == null ? '' : ' · ${item.detail}'}',
                ),
              ),
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Done'),
        ),
      ],
    ),
  );
}
