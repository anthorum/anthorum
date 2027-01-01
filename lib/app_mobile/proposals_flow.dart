import 'dart:async';

import 'package:anthorum_core/enrich.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/constants.dart' show kindOntology;
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/note_picker_sheet.dart';
import 'package:anthorum_ui/ds/snack.dart';
import '../enrich_support.dart';
import '../incoming_writes.dart'
    show
        DecisionNotRecorded,
        afterPageWrite,
        withOtherNames,
        withoutNewLinks,
        withoutOtherNames;
import 'package:anthorum_core/models.dart';
import '../scanner.dart';
import '../vault.dart';
import '../widgets/enrich_review.dart';
import 'package:anthorum_ui/widgets/proposed_entities.dart';
import 'enrich_view.dart';
import 'home_flow.dart';

/// What [ProposalsFlow] needs from the home screen besides [HomeHost].
abstract interface class ProposalsHost implements HomeHost {
  Future<bool> acceptEnrich(
    String path,
    EnrichMention mention,
    NoteRef target, {
    bool refresh,
  });

  Future<void> appendEnrichLedger(
    Vault v,
    String directory,
    String device,
    List<EnrichFeedback> events,
  );

  Future<NoteRef?> createEntity({
    String? initialName,
    String? initialKind,
    List<String> partOf,
  });

  void forgetEnrichMemory({bool pages});

  Future<EnrichMentions?> readMentions(Vault v, String path);

  Future<void> refreshEnrichDay(String path);
}

/// The pages that [entity] can be another name of: those with a name like it
/// first, then those of its type.
List<NoteRef> pagesForName(ProposedEntity entity, Iterable<NoteRef> notes) {
  final wanted = {for (final surface in entity.surfaces) enrichKey(surface)};
  int rank(NoteRef page) {
    for (final name in [page.title, ...page.aliases]) {
      final key = enrichKey(name);
      if (key.length > 2 &&
          wanted.any((w) => w.contains(key) || key.contains(w))) {
        return 0;
      }
    }
    return page.kind == entity.type ? 1 : 2;
  }

  final ranked = [
    for (final page in notes)
      if (isEnrichTarget(page, kindOntology)) (rank(page), page),
  ];
  ranked.sort((a, b) {
    final byRank = a.$1.compareTo(b.$1);
    return byRank != 0
        ? byRank
        : a.$2.title.toLowerCase().compareTo(b.$2.title.toLowerCase());
  });
  return [for (final (_, page) in ranked) page];
}

/// New pages the enrich worker proposes: loads them, makes or drops them.
class ProposalsFlow extends HomeFlow<ProposalsHost> {
  ProposalsFlow(super.home);

  /// The proposals of one vault at one index revision, null after an answer.
  (Vault, int, Future<ProposalData>)? _proposalCache;

  Future<ProposalData> loadProposals(Vault v, VaultIndex currentIndex) {
    final revision = workspace.indexRevision;
    final cached = _proposalCache;
    if (cached != null && identical(cached.$1, v) && cached.$2 == revision) {
      return cached.$3;
    }
    final future = () async {
      final (:mentions, :ledger) = await readProposalInputs(v.storage);
      final all = proposedEntities(mentions, currentIndex, ledger);
      final proposals = weeklyProposals(all, ledger);
      final rejected = {
        for (final row in ledger)
          if (!row.accepted) row.entity,
      };
      final candidates = [
        for (final entity in all)
          if (!entity.keys.any((key) => rejected.contains('proposed:$key')))
            entity,
      ];
      // One line of each name that is offered: a vault can have thousands of
      // candidates on thousands of pages, and Incoming waits for this.
      final examples = <String, String>{};
      for (final entity in proposals) {
        final lines = await _readLines(
          v,
          entity,
          mentions,
          currentIndex,
          limit: 1,
        );
        if (lines.firstOrNull case final first?) {
          examples[entity.key] = first.line;
        }
      }
      return (
        proposals: proposals,
        candidates: candidates,
        mentions: mentions,
        examples: examples,
      );
    }();
    _proposalCache = (v, revision, future);
    // A failed read is tried again at the next look, not kept.
    future.ignore();
    unawaited(
      future.then<void>(
        (_) {},
        onError: (Object _) {
          if (identical(_proposalCache?.$3, future)) {
            _proposalCache = null;
          }
        },
      ),
    );
    return future;
  }

  Future<List<ProposedMention>> _readLines(
    Vault v,
    ProposedEntity entity,
    Map<String, EnrichMentions> mentions,
    VaultIndex currentIndex, {
    int? limit,
  }) => proposedLines(
    entity,
    mentions,
    currentIndex,
    (path) async =>
        path == note ? workspace.source : await v.storage.readText(path),
    limit: limit,
  );

  /// Whether a proposal was answered since the last [loadProposals].
  bool get proposalAnswered => _proposalCache == null;

  Future<void> _recordProposal(
    Vault v,
    ProposedEntity entity, {
    required bool accepted,
    String? type,
  }) async {
    final device = vaultRegistry?.deviceId;
    if (device == null) return;
    await home.appendEnrichLedger(v, enrichFeedbackDir, device, [
      EnrichFeedback(
        surface: entity.name,
        entity: 'proposed:${entity.key}',
        accepted: accepted,
        note: entity.notes.first,
        at: DateTime.now().toUtc().toIso8601String(),
        context: [
          if (type != null) 'type:$type',
          if (type != null)
            for (final source in entity.sources) 'src:$source',
        ],
      ),
    ]);
  }

  Future<bool> createProposedPage(
    Vault v,
    ProposalData proposalData,
    ProposedEntity entity,
    String type,
  ) async {
    final created = await home.createEntity(
      initialName: entity.name,
      initialKind: type,
    );
    if (created == null || !identical(vault, v)) return false;
    final (:pages, :notLinked) = await _link(v, proposalData, entity, created);
    if (notLinked > 0 && context.mounted) {
      showSnack(
        context,
        'Could not link ${entity.name} in $notLinked '
        '${notLinked == 1 ? 'page' : 'pages'}',
      );
    }
    _proposalCache = null;
    await afterPageWrite(
      _recordProposal(v, entity, accepted: true, type: type),
    );
    return true;
  }

  /// Makes [entity] another name of a page that the person chooses, and links
  /// it where it was found. False when they chose none.
  Future<bool> addProposalToPage(
    Vault v,
    ProposalData proposalData,
    ProposedEntity entity,
    BuildContext context,
  ) async {
    final chosen = await showAppSheet<Object>(
      context,
      isScrollControlled: true,
      builder: (context) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .7,
          child: NotePickerSheet(
            heading: 'Which page is “${entity.name}”?',
            notes: pagesForName(entity, index?.notes ?? const []),
            showDismissHint: false,
            subtitleFor: (page) => page.kind == 'note' ? 'page' : page.kind,
          ),
        ),
      ),
    );
    if (chosen is! NoteRef || !identical(vault, v)) return false;
    var page = chosen;
    final before = {
      for (final path in {chosen.path, ...entity.notes})
        path: ?await _read(v, path),
    };
    final named = await workspace.mutateNote(chosen.path, (source) {
      final updated = withOtherNames(source, chosen.path, entity.surfaces);
      page = scanNote(chosen.path, updated);
      return updated;
    });
    if (!named) throw StateError('${chosen.path} was not written');
    final (:pages, :notLinked) = await _link(v, proposalData, entity, page);
    if (this.context.mounted) {
      final linked = pages - notLinked;
      final after = {
        for (final path in before.keys) path: ?await _read(v, path),
      };
      if (this.context.mounted) {
        showUndoSnack(
          this.context,
          '${entity.name} is now another name of ${page.title}. '
          '${notLinked == 0 ? 'Linked in $linked ${linked == 1 ? 'page' : 'pages'}' : 'Linked in $linked of $pages pages'}',
          () => unawaited(
            guarded(this.context, 'undo this', () async {
              await _undoAdd(v, entity, chosen, before, after);
              return null;
            }),
          ),
          duration: const Duration(seconds: 10),
        );
      }
    }
    _proposalCache = null;
    await afterPageWrite(
      _recordProposal(v, entity, accepted: true, type: page.kind),
    );
    unawaited(workspace.refreshIndex(updateStatus: false, always: true));
    return true;
  }

  /// The page as it is now, null when it is gone.
  Future<String?> _read(Vault v, String path) async => path == note
      ? workspace.source
      : await v.storage.exists(path)
      ? await v.storage.readText(path)
      : null;

  /// Takes back what [addProposalToPage] did: the other names of [page], the
  /// links in the pages that were [before] and are [after], and the answer.
  Future<void> _undoAdd(
    Vault v,
    ProposedEntity entity,
    NoteRef page,
    Map<String, String> before,
    Map<String, String> after,
  ) async {
    if (!identical(vault, v)) return;
    final names = [
      for (final name in entity.surfaces)
        if (withOtherNames(before[page.path]!, page.path, [name]) !=
            before[page.path])
          name,
    ];
    var left = 0;
    await workspace.batchMutations(() async {
      for (final MapEntry(key: path, value: old) in before.entries) {
        if (after[path] == null || after[path] == old) continue;
        String unlinked(String text) {
          final plain = withoutNewLinks(text, old, page.id);
          return path == page.path
              ? withoutOtherNames(plain, path, names)
              : plain;
        }

        // Only a page in which nothing else changed while it was linked gets
        // its older text back. The open page can hold words typed meanwhile.
        final plain = withoutNewLinks(after[path]!, old, page.id);
        final mine = path == page.path
            ? withOtherNames(old, path, entity.surfaces)
            : old;
        final whole =
            path != note &&
            plain.endsWith(mine) &&
            // The first link of a page brings the import line.
            RegExp(
              r'^(#import [^\n]*\s*)?$',
            ).hasMatch(plain.substring(0, plain.length - mine.length));
        var done = false;
        final saved = await workspace.mutateNote(path, (current) {
          if (whole && current == after[path]) {
            done = true;
            return old;
          }
          final text = unlinked(current);
          done = text != current;
          return text;
        });
        if (!saved || !done) left++;
        final mentions = await home.readMentions(v, path);
        if (saved &&
            mentions != null &&
            mentions.contentSha == enrichContentSha(after[path]!) &&
            await _read(v, path) == old) {
          await retargetMentions(v.storage, path, old);
        }
      }
    });
    if (vaultRegistry?.deviceId case final device?) {
      final at = DateTime.now().toUtc().toIso8601String();
      EnrichFeedback forget(String surface, String target) => EnrichFeedback(
        surface: surface,
        entity: target,
        accepted: false,
        signal: enrichForgotten,
        note: '',
        at: at,
        proposedBy: 'user',
      );
      await home.appendEnrichLedger(v, enrichFeedbackDir, device, [
        for (final surface in entity.surfaces) forget(surface, page.id),
        forget(entity.name, 'proposed:${entity.key}'),
      ]);
    }
    _proposalCache = null;
    home.forgetEnrichMemory();
    workspace.lessonsChanged();
    unawaited(workspace.refreshIndex(updateStatus: false, always: true));
    if (context.mounted) {
      showSnack(
        context,
        left == 0
            ? 'Taken back. Incoming asks about ${entity.name} again'
            : 'Taken back, but $left ${left == 1 ? 'page' : 'pages'} changed '
                  'since and stayed as they are',
      );
    }
  }

  /// Links [target] in the pages that name [entity].
  Future<({int pages, int notLinked})> _link(
    Vault v,
    ProposalData proposalData,
    ProposedEntity entity,
    NoteRef target,
  ) async {
    final variants = entity.surfaces.map(enrichKey).toSet();
    final paths = entity.notes
        .where(
          (path) => (proposalData.mentions[path]?.mentions ?? <EnrichMention>[])
              .any((mention) => variants.contains(enrichKey(mention.surface))),
        )
        .toSet()
        .toList();
    // One snack for the whole run; closing and reopening per note trips
    // the Scaffold's snack bar queue assertion.
    var notLinked = 0;
    final linking = ValueNotifier<int>(0);
    final progress = paths.isEmpty || !context.mounted
        ? null
        : showSnack(
            context,
            'Linking',
            content: ValueListenableBuilder<int>(
              valueListenable: linking,
              builder: (_, n, _) => Text('Linking $n of ${paths.length}'),
            ),
            duration: const Duration(days: 1),
          );
    try {
      Future<void> linkAll() => workspace.batchMutations(() async {
        for (var i = 0; i < paths.length; i++) {
          final path = paths[i];
          linking.value = i + 1;
          try {
            var all = true;
            for (final mention in proposalData.mentions[path]!.mentions) {
              if (variants.contains(enrichKey(mention.surface)) &&
                  !await home.acceptEnrich(
                    path,
                    mention,
                    target,
                    refresh: false,
                  )) {
                all = false;
              }
            }
            // The page changed since it was read, so its lines are others now.
            if (!all && !await _linkByText(path, entity, target)) notLinked++;
          } catch (error, stack) {
            // The page is made: link the rest. A note deleted since the
            // proposal was built is no fault.
            if (await v.storage.exists(path)) notLinked++;
            unawaited(AppLog.instance?.record('link $path', error, stack));
          }
        }
      });
      // One answer that links many places is no yes to each of them.
      final places = paths
          .expand((path) => proposalData.mentions[path]!.mentions)
          .where((mention) => variants.contains(enrichKey(mention.surface)));
      await (places.length > 1 ? answeredInBulk(linkAll) : linkAll());
      home.forgetEnrichMemory();
      for (final path in paths) {
        await home.refreshEnrichDay(path);
      }
    } finally {
      progress?.close();
      linking.dispose();
    }
    return (pages: paths.length, notLinked: notLinked);
  }

  /// Links the first place in the page at [path] that names [entity]. True
  /// when the page links [target] in the end.
  Future<bool> _linkByText(
    String path,
    ProposedEntity entity,
    NoteRef target,
  ) async {
    var linked = false;
    final saved = await workspace.mutateNote(path, (source) {
      linked = scanNote(path, source).outgoingLinks.contains(target.id);
      if (linked) return source;
      final lines = source.split('\n').length;
      for (final surface in entity.surfaces) {
        for (var line = 1; line <= lines; line++) {
          final updated = linkMentionInline(
            source,
            EnrichMention(surface: surface, type: entity.type, line: line),
            target,
          );
          if (updated != source) {
            linked = true;
            return updated;
          }
        }
      }
      return source;
    });
    return saved && linked;
  }

  Future<void> rejectProposedPage(Vault v, ProposedEntity entity) async {
    await _recordProposal(v, entity, accepted: false);
    _proposalCache = null;
  }

  /// What an answer threw comes once the sheet is closed: to the caller that
  /// brings [createProposal], else on the screen.
  Future<void> showProposalSheet(
    Vault v,
    ProposalData proposalData,
    ProposedEntity entity,
    BuildContext context, [
    Future<bool> Function(ProposedEntity, String)? createProposal,
  ]) async {
    final lines = await _readLines(
      v,
      entity,
      proposalData.mentions,
      index ?? VaultIndex(notesByPath: {}, backlinksByTarget: {}),
    );
    if (!context.mounted) return;
    (Object, StackTrace)? fault;
    var closed = false;
    void tell(Object error, StackTrace stack) {
      if (error is DecisionNotRecorded && home.context.mounted) {
        unawaited(AppLog.instance?.record('note the answer', error, stack));
        showSnack(home.context, pageChangedText);
      } else {
        failed('answer ${entity.name}', error, stack);
      }
    }

    await showAppSheet<void>(
      context,
      isScrollControlled: true,
      builder: (sheetContext) {
        Future<void> answer(Future<bool> Function() action) async {
          var close = true;
          try {
            close = await action();
          } catch (error, stack) {
            // The person closed the sheet while it was written.
            if (closed) return tell(error, stack);
            fault = (error, stack);
          }
          if (close && sheetContext.mounted) Navigator.pop(sheetContext);
        }

        return ProposedEntitySheet(
          entity: entity,
          mentions: lines,
          onCreate: (type) => unawaited(
            answer(
              () =>
                  createProposal?.call(entity, type) ??
                  createProposedPage(v, proposalData, entity, type),
            ),
          ),
          onAddToPage: () => unawaited(
            answer(
              () => addProposalToPage(v, proposalData, entity, sheetContext),
            ),
          ),
          onReject: () => unawaited(
            answer(() async {
              await rejectProposedPage(v, entity);
              return true;
            }),
          ),
        );
      },
    );
    closed = true;
    if (fault case (final error, final stack)?) {
      if (createProposal != null) Error.throwWithStackTrace(error, stack);
      tell(error, stack);
    }
  }
}
