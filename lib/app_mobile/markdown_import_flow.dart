import 'dart:async';

import 'package:anthorum_core/helper_name.dart';
import 'package:anthorum_core/values.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:typst_flutter/typst_flutter.dart';

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/dialogs.dart';
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/progress_dialog.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/error_text.dart';
import 'package:anthorum_ui/graph.dart';
import '../markdown_article_import.dart';
import 'package:anthorum_core/models.dart';
import '../scanner.dart';
import '../vault.dart';
import '../write_turns.dart';
import 'home_flow.dart';
import 'note_text.dart';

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

/// The page is no longer the one that was shown.
class _ChangedMeanwhile implements Exception {
  const _ChangedMeanwhile();
}

/// What [MarkdownImportFlow] needs from the home screen besides [HomeHost].
abstract interface class MarkdownImportHost implements HomeHost {
  Future<MarkdownTypstResult> Function({
    String? baseUrl,
    required String markdown,
    required String title,
  })?
  get markdownConverterForTesting;
}

/// Turns Markdown articles into pages and links related articles.
class MarkdownImportFlow extends HomeFlow<MarkdownImportHost> {
  MarkdownImportFlow(super.home);

  Future<void> importMarkdownArticles() =>
      guarded(context, 'import the articles', _pickAndImportArticles);

  Future<void> _pickAndImportArticles() async {
    final opened = vault;
    if (opened == null) return;
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['md', 'markdown'],
    );
    if (picked.isEmpty) return;
    if (dirty && !await save(syncAfter: false)) return;
    if (!context.mounted || vault != opened) return;

    final writtenPaths = <String>{};
    final report = await withProgress(
      context,
      'Importing Markdown articles',
      (progress) =>
          _writeMarkdownArticles(opened, picked, progress, writtenPaths),
    );
    if (!context.mounted) return;
    final successful = report
        .where((item) => item.outcome != _MarkdownImportOutcome.failed)
        .length;
    rebuild(() {
      workspace.status =
          'Markdown import: $successful succeeded, '
          '${report.length - successful} failed';
    });
    await _showMarkdownImportReport(report);
  }

  String _importFailure(Object error) {
    unawaited(AppLog.instance?.record('Markdown import', error, null));
    return switch (error) {
      FormatException(:final message) || StateError(:final message) => message,
      _ => errorText(error, doing: 'import it'),
    };
  }

  /// Turns [picked] into article pages of [opened], one after the other, and
  /// stops when another vault is opened meanwhile.
  Future<List<_MarkdownImportReportItem>> _writeMarkdownArticles(
    Vault opened,
    List<PlatformFile> picked,
    WorkProgress progress,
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
      progress.say('Preparing ${index + 1} of ${picked.length}\n${file.name}');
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
              converter: home.markdownConverterForTesting,
            ),
          ),
        );
      } catch (error) {
        report.add(
          _MarkdownImportReportItem(
            name: file.name,
            outcome: _MarkdownImportOutcome.failed,
            detail: _importFailure(error),
          ),
        );
      }
    }
    final articles = (index?.notes ?? const <NoteRef>[])
        .where((note) => note.kind == 'article')
        .toList();
    var wroteFiles = false;
    for (final (at, item) in prepared.indexed) {
      progress.say('Saving ${at + 1} of ${prepared.length}\n${item.name}');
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
            if (!await createInTurn(
              opened.storage,
              path,
              () => opened.saveNote(path, typstSource),
            )) {
              throw StateError(
                'A page with this name just came by sync. Import it again.',
              );
            }
            if (vault == opened) await workspace.persistCreatedNote(path);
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
            final decision = await _decideAndReplace(
              opened,
              existing.path,
              typstSource,
              draft.title,
              checkVault,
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
                    ? 'Combined · ${existing.path}'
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
            detail: _importFailure(error),
          ),
        );
      }
    }

    if (wroteFiles && vault == opened) {
      await workspace.refreshIndex(updateStatus: false, always: true);
      await _autoLinkImportedArticles(writtenPaths);
      queueCloudSync();
    }
    return report;
  }

  /// Asks what to do with the page [path] that [incoming] changes, and writes
  /// it. Asks again when the page changed while the question was open.
  Future<_MarkdownDuplicateDecision> _decideAndReplace(
    Vault opened,
    String path,
    String incoming,
    String title,
    void Function() checkVault,
  ) async {
    var draft = incoming;
    var again = false;
    while (true) {
      final before = note == path
          ? currentSource()
          : await opened.readText(path);
      final decision = await _resolveMarkdownDuplicate(
        existing: before,
        incoming: incoming,
        draft: draft,
        title: title,
        again: again,
      );
      if (decision.choice == _MarkdownDuplicateChoice.keepExisting) {
        return decision;
      }
      if (note == path && dirty) {
        throw StateError(
          'Save the open note before replacing it from the import.',
        );
      }
      checkVault();
      await opened.snapshotNotes([path]);
      checkVault();
      try {
        final written = await workspace.mutateNote(path, (current) {
          if (current != before) throw const _ChangedMeanwhile();
          return decision.source ?? incoming;
        });
        if (!written) {
          throw StateError('This page could not be changed. Try again.');
        }
        return decision;
      } on _ChangedMeanwhile {
        draft = decision.source ?? draft;
        again = true;
      }
    }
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
        ? '$stripped\n\n$autoRelatedMarker\n== Related\n${lines.join('\n')}\n'
        : stripped;
  }

  Future<bool> _appendRelatedSection(
    String path,
    List<String> targetPaths,
  ) async {
    var changed = false;
    final saved = await workspace.mutateNote(path, (source) {
      final updated = _withRelatedSection(source, targetPaths);
      changed = updated != source;
      return updated;
    });
    if (!saved) throw StateError('Nothing was written');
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

  Future<void> relinkVault() =>
      guarded(context, 'relink all articles', _confirmAndRelink);

  Future<void> _confirmAndRelink() async {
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
    if (!confirmed || !context.mounted) return;
    if (dirty && !await save(syncAfter: false)) return;
    if (!context.mounted) return;

    final opened = vault;
    if (opened == null) return;
    var done = 0, failed = 0;
    await withProgress(context, 'Relinking', (progress) async {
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
        progress.say('${done + failed} of ${articles.length}');
      }
    });
    await workspace.waitForMutationRefresh();
    if (!context.mounted) return;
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
    required String draft,
    required String title,
    required bool again,
  }) async {
    final merged = TextEditingController(text: draft);
    final result = await showDialog<_MarkdownDuplicateDecision>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        insetPadding: const EdgeInsets.all(kSpace16),
        title: again
            ? Text('Your page changed again: $title')
            : Text('Article changed: $title'),
        content: ConstrainedBox(
          // A fixed width, as far as the screen has it: the panes below can't
          // tell a dialog how wide they want to be.
          constraints: BoxConstraints(
            minWidth: 1000,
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
                      _markdownSourcePane('Your page', existing),
                      _markdownSourcePane('Imported', incoming),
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
              const Text(
                'Use imported replaces your page, with what you changed in it. '
                'A copy of your page is kept in .anthorum/undo.',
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
                    labelText: 'Combined text',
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
                showSnack(context, 'The combined text is empty');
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
            child: const Text('Save combined text'),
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
                  '${switch (item.outcome) {
                    _MarkdownImportOutcome.imported => 'Imported',
                    _MarkdownImportOutcome.replaced => 'Replaced',
                    _MarkdownImportOutcome.kept => 'Your page was kept',
                    _MarkdownImportOutcome.unchanged => 'No changes',
                    _MarkdownImportOutcome.failed => 'Not imported',
                  }}${item.detail == null ? '' : ' · ${item.detail}'}',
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
