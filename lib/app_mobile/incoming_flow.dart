part of '../app_mobile.dart';

extension _IncomingFlow on _HomeScreenState {
  /// Writes an agent's suggestion into its pages, or drops it (SL.8).
  Future<void> _decideAgentProposal(AgentProposal proposal, bool accept) async {
    final v = vault;
    final device = vaultRegistry?.deviceId;
    if (v == null || device == null) return;
    if (!accept) {
      await decideAgentProposal(
        v.storage,
        proposal,
        'rejected',
        device: device,
      );
      return;
    }
    final done = await acceptAgentProposal(
      v.storage,
      proposal,
      device: device,
      write: (path, text, edit) async {
        if (!await v.storage.exists(path)) {
          await v.storage.createDirectory(
            path.substring(0, path.lastIndexOf('/')),
          );
          await v.saveNote(path, text);
          return true;
        }
        var fits = true;
        final saved = await workspace.mutateNote(path, (current) {
          final next = edit(current);
          fits = next != null;
          return next ?? current;
        });
        return saved && fits;
      },
    );
    if (!done) {
      if (mounted) showSnack(context, 'Could not change ${proposal.title}');
      return;
    }
    unawaited(workspace.refreshIndex(updateStatus: false, always: true));
  }

  /// Accept adds the draft to its page (missing properties, new sections and
  /// sources); either way the decision goes to the ledger.
  Future<void> _decideFill(FillDraft draft, bool accept) async {
    final v = vault;
    final device = vaultRegistry?.deviceId;
    if (v == null || device == null) return;
    if (accept &&
        !await workspace.mutateNote(
          draft.note,
          (source) => applyFillDraft(source, draft),
        )) {
      if (mounted) showSnack(context, 'Could not update ${draft.title}');
      return;
    }
    await _appendIncomingDecision(
      v,
      device,
      Decision(
        at: DateTime.now().toIso8601String(),
        device: device,
        item: draft.item,
        source: 'fill',
        action: accept ? 'accepted' : 'rejected',
        target: draft.note,
      ),
    );
    if (accept) {
      unawaited(workspace.refreshIndex(updateStatus: false, always: true));
    }
  }

  Future<void> _decideAudioProposal(AudioProposal proposal, bool accept) async {
    final v = vault;
    final device = vaultRegistry?.deviceId;
    final fromScreenshot = proposal.source == 'screenshot';
    final sourceNote = index?.notesByPath[proposal.note];
    if (v == null ||
        device == null ||
        sourceNote?.kind != (fromScreenshot ? 'screenshot' : 'audio')) {
      return;
    }
    if (accept &&
        fromScreenshot &&
        proposal.kind == 'agenda' &&
        proposal.date != null) {
      // A dated item is an event entity of its own, shown in Calendar.
      await workspace.createPage(
        proposal.title,
        kind: 'event',
        event: screenshotEvent(
          proposal,
          date: proposal.date!,
          from: sourceNote!.id,
        ),
      );
    } else if (accept &&
        (proposal.kind == 'alias' || proposal.kind == 'tags')) {
      // An accepted card writes the header through the guarded writer; the
      // title and the file name are never touched.
      final written = await workspace.mutateNote(proposal.note, (source) {
        if (proposal.kind == 'tags') {
          return addEnrichHeaderTags(source, proposal.note, [
            for (final tag in proposal.text.split(','))
              if (tag.trim().isNotEmpty) tag.trim(),
          ]);
        }
        final m = scanNote(proposal.note, source);
        if (m.aliases.isNotEmpty) return source;
        return replaceNoteHeader(
          source,
          NoteMetadataDraft(
            id: m.id,
            title: m.title,
            kind: m.kind,
            project: m.project,
            date: m.date,
            tags: m.tags,
            aliases: [proposal.text.trim()],
            properties: m.properties,
          ),
        );
      });
      if (!written) {
        if (mounted) showSnack(context, 'Could not update that note.');
        return;
      }
    } else if (accept) {
      await workspace.mutateNote(proposal.note, (source) {
        final id = proposal.id
            .replaceFirst('audio:', 'audio-')
            .replaceAll(':', '-');
        if (source.contains('id: ${typstString(id)}')) return source;
        final marker = source.indexOf('// tylog:auto-entities');
        final offset = marker < 0 ? source.length : marker;
        final before = source.substring(0, offset);
        final separator = before.isEmpty || before.endsWith('\n') ? '' : '\n';
        String? sender;
        final fromLinks = RegExp(
          r'^From:[ \t]*#(?:tylog|anthorum)\.ref-note\([ \t]*("(?:\\["\\/bfnrt]|\\u[0-9a-fA-F]{4}|[^"\\\r\n])*")[ \t]*\)',
          multiLine: true,
        ).allMatches(before);
        for (final match in fromLinks) {
          final id = jsonDecode(match[1]!) as String;
          final person = index?.notes.where(
            (note) =>
                note.id == id && (note.kind == 'person' || note.kind == 'note'),
          );
          if (person != null && person.isNotEmpty) sender = id;
        }
        return '$before$separator${taskSnippet(id: id, text: proposal.text, due: proposal.date, assignee: sender)}\n${source.substring(offset)}';
      });
    }
    await _appendIncomingDecision(
      v,
      device,
      Decision(
        at: DateTime.now().toIso8601String(),
        device: device,
        item: proposal.id,
        source: proposal.source,
        action: accept ? 'accepted' : 'rejected',
        target: proposal.note,
      ),
    );
    if (accept) {
      unawaited(workspace.refreshIndex(updateStatus: false, always: true));
    }
  }

  /// Puts events found in screenshots into the calendar without asking and
  /// without a message; the Incoming of the screenshot's day lists them. What
  /// [automaticEventDate] is not sure about stays an Incoming suggestion.
  ///
  /// Only on a computer, which is also where screenshots are read: a second
  /// device adding from a half-synced vault would bring back removed events.
  Future<void> _addScreenshotEvents() async {
    final v = vault;
    final device = vaultRegistry?.deviceId;
    if (v == null ||
        device == null ||
        index == null ||
        !_enrichAutoWrite ||
        _addingScreenshotEvents) {
      return;
    }
    _addingScreenshotEvents = true;
    try {
      bool unseen(AudioProposal proposal) =>
          !_screenshotEventsSeen.contains((v, proposal.id)) &&
          index?.notesByPath[proposal.note]?.kind == 'screenshot';
      // The ledger is read only when a sidecar holds something new.
      if (!(await _actionableSidecars.undecided(
        v.storage,
        const [],
        only: 'screenshot',
      )).any(unseen)) {
        return;
      }
      final open = (await _actionableSidecars.undecided(
        v.storage,
        await loadDecisions(v.storage, includeEnrichment: false),
        only: 'screenshot',
      )).where(unseen).toList();
      final added = <FeedEvent>[];
      for (final proposal in open) {
        if (!mounted || !identical(vault, v)) return;
        final shot = index?.notesByPath[proposal.note];
        if (shot == null) continue;
        final source = await v.storage.readText(proposal.note);
        final captured = screenshotCapturedAt(shot);
        final date = automaticEventDate(
          proposal,
          captured: captured,
          text: source.split(RegExp(r'^== Text\s*$', multiLine: true)).last,
        );
        if (!mounted || !identical(vault, v)) return;
        if (date != null) {
          final event = screenshotEvent(
            proposal,
            date: date,
            from: shot.id,
            foundOn: shot.date ?? isoDay(captured!),
          );
          final known =
              added
                  .where(
                    (e) => sameEvent(
                      event,
                      e.title,
                      e.date,
                      e.properties['start'],
                    ),
                  )
                  .firstOrNull
                  ?.path ??
              workspace.feedEvents
                  .where(
                    (e) => sameEvent(
                      event,
                      e.title,
                      e.date,
                      e.properties['start'],
                    ),
                  )
                  .firstOrNull
                  ?.path ??
              index?.notes
                  .where(
                    (n) =>
                        n.kind == 'event' &&
                        sameEvent(
                          event,
                          n.title,
                          n.date,
                          n.properties['start'],
                        ),
                  )
                  .firstOrNull
                  ?.path;
          if (known == null) {
            await workspace.createPage(
              event.title,
              kind: 'event',
              event: event,
            );
            added.add(event);
          }
          await _appendIncomingDecision(
            v,
            device,
            Decision(
              at: DateTime.now().toIso8601String(),
              device: device,
              item: proposal.id,
              source: 'screenshot',
              action: 'accepted',
              target: known ?? event.path,
              context: 'auto',
            ),
          );
        }
        _screenshotEventsSeen.add((v, proposal.id));
      }
      if (added.isNotEmpty) {
        unawaited(workspace.refreshIndex(updateStatus: false, always: true));
      }
    } catch (error) {
      // Tried again with the next index change.
      debugPrint('Could not add screenshot events: $error');
    } finally {
      _addingScreenshotEvents = false;
    }
  }

  /// Removes an event the app added by itself; Undo writes it back as it was.
  Future<void> _removeFoundEvent(Vault v, String device, NoteRef note) async {
    final source = await v.storage.readText(note.path);
    Future<void> record(String action) => _appendIncomingDecision(
      v,
      device,
      Decision(
        at: DateTime.now().toIso8601String(),
        device: device,
        item: '${note.properties[kEventProposal]}',
        source: 'screenshot',
        action: action,
        target: note.path,
      ),
    );
    if (!await workspace.deleteNote(note.path)) {
      if (mounted) showSnack(context, 'Could not remove ${note.title}');
      return;
    }
    try {
      await record('rejected');
    } catch (error) {
      // The event is gone: Undo has to come up all the same.
      debugPrint('Could not note the removed event: $error');
    }
    unawaited(workspace.refreshIndex(updateStatus: false, always: true));
    if (!mounted) return;
    showUndoSnack(context, 'Removed ${note.title}', () {
      unawaited(() async {
        await v.storage.writeText(note.path, source);
        // Another vault is open by now: this one reads the page on opening.
        if (!identical(vault, v)) return record('accepted');
        await workspace.persistCreatedNote(note.path);
        await record('accepted');
        await workspace.refreshIndex(updateStatus: false, always: true);
      }());
    });
  }

  Future<void> _decideIncoming(NoteRef note, String action) async {
    final v = vault;
    final device = vaultRegistry?.deviceId;
    if (v == null || device == null) return;
    if (action == 'removed') return _removeFoundEvent(v, device, note);
    if (RegExp(
          r'^ext/([^/]+)/items/(item-[a-zA-Z0-9_-]+)\.typ$',
        ).firstMatch(note.path)
        case final botMatch?) {
      if (!{'accepted', 'rejected'}.contains(action)) return;
      final mount = workspace.mounts
          .where((mount) => mount.id == botMatch[1])
          .firstOrNull;
      if (mount?.source.extra['botVault'] != true ||
          mount?.source.path == null) {
        return;
      }
      await BotVaultDecisions(
        Directory(mount!.source.path!),
      ).record(botMatch[2]!, action);
      _rebuild(() => _botDecidedItems.add(note.id));
      unawaited(workspace.refreshIndex(updateStatus: false, always: true));
      return;
    }
    if (note.kind == 'github-conflict') {
      final entry = workspace.githubConflicts
          .where(
            (entry) =>
                note.path == 'github-conflict:${entry.mountId}/${entry.id}',
          )
          .firstOrNull;
      if (entry == null ||
          !await workspace.resolveGitHubConflict(entry, action)) {
        return;
      }
      await _appendIncomingDecision(
        v,
        device,
        Decision(
          at: DateTime.now().toIso8601String(),
          device: device,
          item: note.id,
          source: 'github',
          action: action,
        ),
      );
      return;
    }
    if (note.properties['source'] == 'lab') {
      final dir = await oltCacheDirectory();
      await addDecidedOltId(dir, note.id);
      if (mounted) _markOltDecided(note.id);
      await _appendIncomingDecision(
        v,
        device,
        Decision(
          at: DateTime.now().toIso8601String(),
          device: device,
          item: note.id,
          source: 'lab',
          action: action,
        ),
      );
      return;
    }
    var targetDay = isoDay(DateTime.now());
    if (action == 'scheduled') {
      final selected = await showDatePicker(
        context: context,
        firstDate: DateTime(1900),
        lastDate: DateTime(2200),
        initialDate: DateTime.now(),
      );
      if (selected == null || !mounted) return;
      targetDay = isoDay(selected);
    }
    final external = note.path.startsWith('olt:');
    if (action == 'added-to-today' || action == 'scheduled') {
      final day = action == 'added-to-today'
          ? DateTime.now()
          : DateTime.parse(targetDay);
      final path = await workspace.ensureTodayNote(day);
      await workspace.mutateNote(path, (source) {
        final line =
            '- #$helperName.ref-note(${typstString(note.id)})[${escapeMarkup(note.title)}]';
        if (source.contains('ref-note(${typstString(note.id)})')) return source;
        return appendAboveAutoBlock(source, line);
      });
    }
    if (external && (action == 'added-to-today' || action == 'scheduled')) {
      final props = <String, Object?>{
        'source': 'openlabtwin',
        'derivation': 'institutional',
        'attention': 'acted',
        if (note.properties['starts_at'] != null)
          'starts_at': note.properties['starts_at'],
        if (note.properties['ends_at'] != null)
          'ends_at': note.properties['ends_at'],
      };
      final path = await workspace.createPage(
        note.title,
        kind: note.kind,
        id: note.id,
        exclusive: true,
      );
      await workspace.mutateNote(
        path,
        (source) => replaceNoteHeader(
          source,
          NoteMetadataDraft(
            id: note.id,
            title: note.title,
            kind: note.kind,
            properties: props,
          ),
        ),
      );
    }
    if (external) {
      final dir = await oltCacheDirectory();
      await addDecidedOltId(dir, note.id);
      if (mounted) _markOltDecided(note.id);
      final row = Decision(
        at: DateTime.now().toIso8601String(),
        device: device,
        item: note.id,
        source: 'openlabtwin',
        action: action,
        target: action == 'scheduled' ? targetDay : null,
      );
      await _appendIncomingDecision(v, device, row);
      unawaited(workspace.refreshIndex(updateStatus: false, always: true));
      return;
    }
    final newAttention = action == 'dismissed' ? 'archived' : 'acted';
    await workspace.mutateNote(note.path, (source) {
      final current = NoteMetadataDraft.fromNote(scanNote(note.path, source));
      return replaceNoteHeader(
        source,
        NoteMetadataDraft(
          id: current.id,
          title: current.title,
          kind: current.kind,
          project: current.project,
          date: current.date,
          tags: current.tags,
          aliases: current.aliases,
          properties: {
            ...current.properties,
            'attention': newAttention,
            // The screenshot shelf reads its own status vocabulary.
            if (note.kind == 'screenshot') 'status': newAttention,
          },
        ),
      );
    });
    final row = Decision(
      at: DateTime.now().toIso8601String(),
      device: device,
      item: note.id,
      source: note.kind,
      action: action,
      target: action == 'scheduled' ? targetDay : null,
    );
    await _appendIncomingDecision(v, device, row);
    unawaited(workspace.refreshIndex(updateStatus: false, always: true));
  }

  Future<void> _appendIncomingDecision(Vault v, String device, Decision row) {
    final write = _enrichLedgerWrite.then((_) async {
      final ledger = '$decisionsDir/$device.jsonl';
      await v.storage.createDirectory(decisionsDir);
      await v.storage.appendBytes(ledger, utf8.encode(encodeDecisions([row])));
    });
    // One write that fails must not stop the ones after it.
    _enrichLedgerWrite = write.catchError((_) {});
    return write;
  }
}
