part of '../app_mobile.dart';

extension _NavigationFlow on _HomeScreenState {
  Future<void> _tapProtected(String id) async {
    final divider = dividerSpec(richController.protectedSource(id));
    if (divider != null) return _editDivider(id, divider);
    final path = note;
    if (path != null &&
        await openNoteTable(context, richController, id, path)) {
      return;
    }
    return _handleAtomSource(
      richController.protectedSource(id),
      allowEdit: true,
      protectedId: id,
    );
  }

  /// Edits one cell of an unlocked note table in place. A cell with markup
  /// (links, functions, line breaks) goes to the table screen instead, so its
  /// markup is not flattened.
  Future<void> _editTableCell(String id, int row, int column) async {
    final model = loadTypstTable(richController.protectedSource(id)).model;
    if (model == null) return _tapProtected(id);
    final cell = model.grid.cells.firstWhere(
      (k) =>
          k.row <= row &&
          row < k.row + k.rowSpan &&
          k.column <= column &&
          column < k.column + k.colSpan,
    );
    final body = cell.child?.body;
    final raw = body == null
        ? null
        : model.table.source.substring(body.start, body.end);
    final current = raw == null ? null : typstCellText(raw);
    // A link or emphasis around plain text is edited in place, keeping the link.
    if (current != null && !current.plain && typstCellWrapper(raw!) == null) {
      return _tapProtected(id);
    }
    var draft = current?.text ?? '';
    final text = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Edit cell'),
        content: TextFormField(
          key: const Key('table-cell-field'),
          initialValue: draft,
          autofocus: true,
          onChanged: (value) => draft = value,
          decoration: const InputDecoration(border: kFieldBorder),
          onFieldSubmitted: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, draft),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (!mounted || text == null) return;
    // The note may have changed while the dialog was open.
    if (richController.protectedSource(id) != model.table.source) {
      showSnack(context, 'The table changed; try again.');
      return;
    }
    final patch = patchTypstCellText(model, row, column, text);
    final next = patch.source;
    if (next == null) {
      showSnack(context, patch.reason ?? 'The cell could not be changed.');
    } else if (next != model.table.source) {
      richController.replaceProtected(id, next);
    }
  }

  Future<void> _editDivider(String id, DividerSpec spec) async {
    final next = await showAppSheet<DividerSpec>(
      context,
      builder: (context) => AppSheet(
        title: 'Divider',
        children: [
          for (final dash in ['solid', 'dashed', 'dotted'])
            ListTile(
              key: Key('divider-style-$dash'),
              minTileHeight: kMinTapTarget,
              title: Text(dash[0].toUpperCase() + dash.substring(1)),
              trailing: spec.dash == dash ? const Icon(Icons.check) : null,
              onTap: () => Navigator.pop(context, (
                thickness: spec.thickness,
                dash: dash,
              )),
            ),
          for (final (weight, label) in [
            (1.0, 'Thin'),
            (2.0, 'Medium'),
            (4.0, 'Thick'),
          ])
            ListTile(
              key: Key('divider-weight-${weight.toInt()}'),
              minTileHeight: kMinTapTarget,
              title: Text(label),
              trailing: spec.thickness == weight
                  ? const Icon(Icons.check)
                  : null,
              onTap: () =>
                  Navigator.pop(context, (thickness: weight, dash: spec.dash)),
            ),
        ],
      ),
    );
    if (next != null && mounted) {
      richController.replaceProtected(id, dividerSource(next));
    }
  }

  Future<void> _longPressProtected(String id) async {
    final source = richController.protectedSource(id);
    final match = RegExp(
      r'^#(?:tylog|anthorum)\.ref-note\s*\(\s*"((?:\\.|[^"\\])*)"',
    ).firstMatch(source.trim());
    if (match == null) return;
    final target = match[1]!.replaceAllMapped(RegExp(r'\\(.)'), (m) => m[1]!);
    final action = await showAppSheet<String>(
      context,
      builder: (context) => AppSheet(
        title: 'Reference actions',
        children: [
          for (final action in ['Rename', 'Edit Typst', 'Remove'])
            ListTile(
              minTileHeight: 48,
              title: Text(action),
              onTap: () => Navigator.pop(context, action),
            ),
        ],
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'Edit Typst') {
      await _editProtectedBlock(id);
      return;
    }
    if (action == 'Remove') {
      richController.replaceProtected(id, '');
      return;
    }
    final resolution =
        workspace.linkResolver?.resolve(target) ?? _resolveLink(target);
    final path = resolution.path;
    if (path == null) {
      showSnack(context, 'Resolve this reference before renaming.');
      return;
    }
    final currentTitle =
        index?.notes.where((n) => n.path == path).firstOrNull?.title ?? target;
    var draftTitle = currentTitle;
    final title = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rename note'),
        content: TextFormField(
          initialValue: currentTitle,
          onChanged: (value) => draftTitle = value,
          autofocus: true,
          decoration: const InputDecoration(
            border: kFieldBorder,
            labelText: 'Title',
          ),
          onFieldSubmitted: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, draftTitle),
            child: const Text('Rename'),
          ),
        ],
      ),
    );
    if (!mounted || title == null) return;
    if (_currentSource() != workspace.source) workspace.edit(_currentSource());
    final result = await workspace.renameNote(path, title);
    if (mounted) showSnack(context, result.message);
  }

  Future<void> _handleAtomSource(
    String source, {
    required bool allowEdit,
    String? protectedId,
  }) async {
    source = source.trim();
    if (source.startsWith('#draft[') && allowEdit && protectedId != null) {
      await _editDraftNote(protectedId);
      return;
    }
    if (startsWithHelperCall(source, 'passage')) {
      final passage = parsePassages(source).firstOrNull;
      final paper = _currentNoteRef();
      if (passage == null || paper == null || paper.kind != 'paper') return;
      final primary = paper.properties['pdf-primary'];
      final pdfPath =
          (primary is String && primary.toLowerCase().endsWith('.pdf')
                  ? primary
                  : paper.fileRefs
                        .where((path) => path.toLowerCase().endsWith('.pdf'))
                        .firstOrNull)
              ?.replaceFirst(RegExp(r'^/+'), '');
      if (pdfPath != null) {
        await _openAttachment(pdfPath, initialPassage: passage);
      }
      return;
    }
    final attachment = tappedAttachmentPath(source);
    if (attachment != null) {
      await _openAttachment(attachment);
      return;
    }
    final match = RegExp(
      r'^#(?:tylog|anthorum)\.date-ref\("(\d{4})-(\d{2})-(\d{2})"',
    ).firstMatch(source);
    if (match != null) {
      await _openDay(
        DateTime(
          int.parse(match.group(1)!),
          int.parse(match.group(2)!),
          int.parse(match.group(3)!),
        ),
      );
      return;
    }
    final citation =
        RegExp(r'^@([A-Za-z0-9_:.+-]+)$').firstMatch(source)?.group(1) ??
        RegExp(r'^#cite\(\s*<([^<>\s]+)>').firstMatch(source)?.group(1);
    if (citation != null) {
      await _openCitedPaper(citation.replaceFirst(RegExp(r'[.,;:!?]+$'), ''));
      return;
    }
    final boardId = RegExp(
      r'^#link\("board:([^"]+)"\)',
    ).firstMatch(source)?.group(1);
    if (boardId != null) {
      final storage = vault?.storage;
      final board = storage == null ? null : await readBoard(storage, boardId);
      if (!mounted) return;
      if (board == null) {
        showSnack(context, 'Board not found');
      } else {
        _openBoardScreen(context, board);
      }
      return;
    }
    final link = RegExp(
      r'^#link\("(mailto:[^"]+|https?://[^"]+)"\)',
    ).firstMatch(source);
    if (link != null) {
      final uri = Uri.tryParse(link.group(1)!);
      if (uri == null || !await launchExternalUri(uri)) {
        if (!mounted) return;
        showSnack(context, "Couldn't open ${link.group(1)}");
      }
      return;
    }
    // Tapping a note reference (`@mention` / `[[link]]`) navigates to the
    // note; a dangling reference offers to create it (Logseq muscle memory),
    // an ambiguous one lets the user pick which owner to open.
    final ref = RegExp(
      r'^#(?:tylog|anthorum)\.ref-note\("((?:\\.|[^"])*)"',
    ).firstMatch(source);
    if (ref != null) {
      final target = ref
          .group(1)!
          .replaceAll(r'\"', '"')
          .replaceAll(r'\\', r'\');
      final heading = refNoteHeading(source);
      final passage = refNoteLabel(source);
      final resolution =
          workspace.linkResolver?.resolve(target) ?? _resolveLink(target);
      switch (resolution.status) {
        case LinkResolutionStatus.resolved:
          await _openNote(resolution.path!, heading: heading, passage: passage);
        case LinkResolutionStatus.ambiguous:
          await _chooseLinkOwner(
            target,
            resolution.candidates,
            heading: heading,
            passage: passage,
          );
        case LinkResolutionStatus.unresolved:
          final recent = workspace.recentNotePaths[target];
          if (recent != null) {
            await _openNote(recent, heading: heading, passage: passage);
          } else {
            final label = RegExp(
              r'\)\[([^\[\]]+)\]$',
            ).firstMatch(source)?.group(1);
            await _createFromLink(target, heading: heading, label: label);
          }
      }
      return;
    }
    final tag = RegExp(
      r'^#(?:tylog|anthorum)\.tag\("((?:\\.|[^"\\])*)"\)$',
    ).firstMatch(source)?.group(1);
    if (tag != null) {
      await _showKnowledge(
        initialQuery:
            '#${tag.replaceAllMapped(RegExp(r'\\(.)'), (m) => m[1]!)}',
      );
      return;
    }
    if (allowEdit && protectedId != null) {
      await _editProtectedBlock(protectedId);
    }
  }

  /// Opens the paper page for a citation key, or offers to create one.
  Future<void> _openCitedPaper(String key) async {
    final paper = (index?.notes ?? const <NoteRef>[])
        .where(
          (note) =>
              note.properties['citekey'] == key ||
              (note.kind == 'paper' && note.aliases.contains(key)),
        )
        .firstOrNull;
    if (paper != null) {
      await _openNote(paper.path);
      return;
    }
    final entry = (await _bibEntries()).where((e) => e.key == key).firstOrNull;
    if (!mounted) return;
    final create = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('No paper page for $key'),
        content: entry == null ? null : Text(cleanBibText(entry.title)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    if (!mounted || create != true) return;
    final bib = entry ?? HayagrivaEntry(key: key, type: 'article', title: key);
    final path = await workspace.createPage(
      cleanBibText(bib.title),
      kind: 'paper',
      exclusive: true,
    );
    await workspace.mutateNote(
      path,
      (source) => paperPageSource(bib, id: scanNote(path, source).id),
    );
    unawaited(workspace.refreshIndex(always: true));
    await _openNote(path);
  }

  Future<void> _createFromLink(
    String target, {
    String? heading,
    String? label,
  }) async {
    final generation = ++_openGeneration;
    final v = vault;
    if (v == null) return;
    // The resolver lags behind a just-created note until the background
    // rescan lands (minutes on a big vault), so check the direct
    // title->file mapping before claiming the note doesn't exist. Same
    // sanitization as Vault.page.
    final direct = 'notes/${safeNoteFileName(target.trim())}.typ';
    if (await v.storage.exists(direct)) {
      await _openNote(direct, heading: heading, generation: generation);
      return;
    }
    final similar = findExistingPage(index?.notes ?? const [], target);
    if (similar != null) {
      await _openNote(similar.path, heading: heading, generation: generation);
      if (mounted) showSnack(context, 'Opened existing page ${similar.title}');
      return;
    }
    if (!mounted) return;
    var name = (label?.trim().isNotEmpty == true ? label! : target).trim();
    var kind = 'note';
    final create = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Create note?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: name,
                decoration: const InputDecoration(
                  border: kFieldBorder,
                  labelText: 'Name',
                ),
                onChanged: (value) => name = value,
              ),
              DropdownButton<String>(
                value: kind,
                items: const [
                  DropdownMenuItem(value: 'note', child: Text('Note')),
                  DropdownMenuItem(value: 'person', child: Text('Person')),
                ],
                onChanged: (value) => setDialogState(() => kind = value!),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Create'),
            ),
          ],
        ),
      ),
    );
    if (create != true || !mounted || name.trim().isEmpty || vault != v) return;
    name = name.trim();
    final result = await workspace.openOrCreatePage(
      name,
      kind: kind,
      id: target,
    );
    // Open first — the refresh only serves future link resolution and can
    // block for minutes behind an in-flight full rebuild.
    await _openNote(result.path, heading: heading, generation: generation);
    if ((result.existed || heading == null) && mounted) {
      showSnack(
        context,
        result.existed
            ? 'Opened existing page ${workspace.index?.notesByPath[result.path]?.title ?? name}'
            : 'Created ${result.path}',
      );
    }
    unawaited(workspace.refreshIndex(always: true));
  }

  Future<void> _chooseLinkOwner(
    String target,
    List<String> candidates, {
    String? heading,
    String? passage,
  }) async {
    final generation = ++_openGeneration;
    final choice = await showAppSheet<String>(
      context,
      builder: (context) => AppSheet(
        title: '“$target” matches ${candidates.length} notes',
        children: [
          for (final path in candidates)
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: Text(path),
              onTap: () => Navigator.pop(context, path),
            ),
        ],
      ),
    );
    if (choice != null) {
      await _openNote(
        choice,
        heading: heading,
        passage: passage,
        generation: generation,
      );
    }
  }

  Future<void> _editProtectedBlock(String id) async {
    final input = TextEditingController(
      text: richController.protectedSource(id),
    );
    final updated = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Edit Typst block'),
        content: SizedBox(
          width: 640,
          child: TextField(
            controller: input,
            autofocus: true,
            minLines: 5,
            maxLines: 16,
            style: const TextStyle(
              fontFamily: kMonoFontFamily,
              fontFamilyFallback: kMonoFontFallback,
            ),
            decoration: const InputDecoration(border: kFieldBorder),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, input.text),
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    if (updated != null) richController.replaceProtected(id, updated);
  }

  Future<bool> _openNote(
    String path, {
    String? heading,
    String? passage,
    int? generation,
    bool rememberView = true,
    String? searchQuery,
    int? searchOffset,
  }) async {
    final request = generation ??= ++_openGeneration;
    final external = workspace.externalEntities.where(
      (item) => item.id == path,
    );
    if (external.isNotEmpty) {
      if (dirty && !await _save()) return false;
      if (!mounted) return false;
      unawaited(
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (context) => ExternalEntityPage(
              entity: external.first,
              offlineSince: _olt.offlineSince,
              signedOut: _olt.signedOut,
              onSignIn: () => unawaited(
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        ExtensionsPage(workspace: workspace, only: 'olt'),
                  ),
                ),
              ),
              notes: index?.notes ?? const <NoteRef>[],
              onOpen: (path) {
                Navigator.of(context).pop();
                unawaited(_openPath(path));
              },
            ),
          ),
        ),
      );
      return true;
    }
    final v = vault;
    if (v == null) return false;
    if (dirty && !await _save()) return false;
    if (!mounted || request != _openGeneration || vault != v) return false;
    late final ({String source, int mutationVersion, int editRevision})
    snapshot;
    try {
      snapshot = await workspace.readNoteSnapshot(path);
    } on StateError {
      return false;
    } on FileSystemException {
      return false;
    }
    if (!mounted || request != _openGeneration || vault != v) return false;
    final openedNote = scanNote(path, snapshot.source);
    if (openedNote.kind == 'audio') {
      await _openAudioNote(openedNote, generation: request);
      return mounted && request == _openGeneration && vault == v;
    }
    final noteChanged = path != note;
    final fromToday =
        mode == 'normal' &&
        primaryDestination == 0 &&
        _backViews.isEmpty &&
        path != note;
    // A link followed from a page goes back to that page. Stepping through the
    // days is no such link: Back leaves the Journal's day at once.
    final stepsDays = _dailyDateOf(note) != null && openedNote.kind == 'daily';
    final fromPage = noteChanged && !stepsDays ? note : null;
    if (!workspace.adoptNoteRead(path, snapshot)) return false;
    if (rememberView && _leaveSearch()) {
      // Back goes to Search, which is kept already.
    } else if (rememberView &&
        (mode == 'library' || mode == 'graph' || mode == 'database')) {
      _rememberView();
    } else if (rememberView && fromToday) {
      _rememberView(today: true);
    } else if (rememberView && fromPage != null) {
      _rememberView(today: fromPage == _todayNotePath, page: fromPage);
    }
    _loadSource(snapshot.source);
    // A link to a section or passage reveals it the way a search hit does.
    String? missing;
    if (passage != null) {
      final marked = parsePassages(
        snapshot.source,
      ).where((p) => p.id == passage).firstOrNull;
      if (marked == null) {
        missing = 'Passage not found';
      } else {
        searchQuery = passageChipLabel(marked.page, marked.quote);
        searchOffset = null;
      }
    } else if (heading != null) {
      final text = richController.text;
      final exact = RegExp(
        '^${RegExp.escape(heading)}\$',
        multiLine: true,
      ).firstMatch(text);
      final offset = exact?.start ?? text.indexOf(heading);
      if (offset < 0) {
        missing = 'Heading "$heading" not found';
      } else {
        searchQuery = heading;
        searchOffset = offset;
      }
    }
    _searchRevealQuery = searchQuery;
    _searchRevealOffset = searchOffset;
    if (searchQuery != null) _searchRevealGeneration++;
    _rebuild(() {
      mode = 'normal';
      if (noteChanged) _editScreenshot = false;
    });
    if (missing != null && mounted) showSnack(context, missing);
    final entry = _activeRegistryEntry;
    if (entry != null) {
      // Adopt another device's position on the first local open of a note
      // this device has never read (recordOpen keeps a local record if any).
      var synced = 0.0;
      for (final r in workspace.mergedReading) {
        if (r.path == path) {
          synced = r.progress;
          break;
        }
      }
      unawaited(
        vaultRegistry!
            .recordOpen(entry, path, fallbackProgress: synced)
            .then((_) => _writeReadingFile()),
      );
    }
    return true;
  }

  Future<bool> _openToday() async {
    final generation = ++_openGeneration;
    final v = vault;
    if (v == null) return false;
    if (dirty && !await _save()) return false;
    if (!mounted || generation != _openGeneration || vault != v) return false;
    final path = await workspace.ensureTodayNote();
    if (!mounted || generation != _openGeneration || vault != v) return false;
    if (!await _openNote(path, generation: generation, rememberView: false)) {
      return false;
    }
    // Rebuilds: the Journal shows the older days only under this page.
    _rebuild(() {
      _todayNotePath = path;
      _todayOpenedAt = DateTime.now();
    });
    return true;
  }

  /// The Journal from its top: today first.
  void _journalToTop() {
    _journalScroll.kept = 0;
    if (_journalScroll.hasClients) _journalScroll.jumpTo(0);
  }

  Future<bool> _captureTimestamp() async {
    if (vault == null && _vaultOpening) {
      // Tapped while start-up is still opening the vault: wait for it.
      await _vaultOpened.future.timeout(
        const Duration(seconds: 20),
        onTimeout: () {},
      );
      if (!mounted) return false;
    }
    if (vault == null) {
      showSnack(context, 'Open a vault first.');
      return false;
    }
    _navDebounce?.cancel();
    _navDay = null;
    try {
      final path = await workspace.ensureTodayNote();
      if (!mounted) return false;
      // A tap right after start-up lands while Today is still opening; that
      // open overtakes ours and ours gives up. Wait for it and try again
      // instead of dropping the tap (persona night N-011: 6 of 72 captures
      // did nothing, with no message).
      for (var attempt = 0; note != path; attempt++) {
        if (await _openToday() || !mounted) break;
        if (attempt == 4) break;
        await Future<void>.delayed(Duration(milliseconds: 150 * (attempt + 1)));
        if (!mounted) return false;
      }
      if (!mounted) return false;
      if (note != path) {
        showSnack(context, 'Today is still opening. Tap again in a moment.');
        return false;
      }
      _timestampCapturePath = path;
      _backViews.clear();
      _showEditor();
      richController.appendTimestamp(DateTime.now());
      _rebuild(() {
        primaryDestination = kJournalPlace;
        _todayNotePath = path;
        _todayOpenedAt = DateTime.now();
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || note != path) return;
        _captureFocus.requestFocus();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || note != path) return;
          final context = _captureFocus.context;
          final editable = context
              ?.findAncestorStateOfType<EditableTextState>()
              ?.renderEditable;
          if (editable == null || !_journalScroll.hasClients) return;
          final caret = editable.getLocalRectForCaret(
            richController.selection.extent,
          );
          // The new line goes to the middle of the page, above the keyboard.
          final view = _journalScroll.position;
          final room = view.viewportDimension / 2 - caret.height;
          editable.showOnScreen(
            rect: room <= 0
                ? caret
                : Rect.fromLTRB(
                    caret.left,
                    caret.top - room,
                    caret.right,
                    caret.bottom + room,
                  ),
          );
        });
        WidgetsBinding.instance.ensureVisualUpdate();
      });
      return true;
    } catch (error) {
      if (mounted) showSnack(context, 'Could not capture: $error');
      return false;
    }
  }

  Future<bool> _openDay(DateTime day) async {
    final generation = ++_openGeneration;
    final v = vault;
    if (v == null) return false;
    if (dirty && !await _save()) return false;
    // Today picked in the Journal is the Journal itself, not a page over it.
    if (primaryDestination == kJournalPlace &&
        isoDay(day) == isoDay(DateTime.now())) {
      _journalToTop();
      await _showToday();
      return true;
    }
    return _openNote(
      await workspace.ensureTodayNote(day),
      generation: generation,
    );
  }

  /// Steps the journal by [delta] days.
  ///
  /// Coalesced, because one step is not cheap: opening a day saves the dirty
  /// buffer, creates the month directory, checks for the file, writes it when
  /// missing and reads it back — five SAF round-trips that queue behind any
  /// running sync. Uncoalesced, a user who taps `>` four times waited for four
  /// of those sequences *and* left an empty daily note behind for every day
  /// merely passed through. Now the label moves on the tap, the taps collapse,
  /// and only the day actually landed on is created.
  void _stepDay(int delta, {DateTime? target}) {
    final from = _navDay ?? _dailyDateOf(note);
    if (from == null) return;
    final next = target ?? DateTime(from.year, from.month, from.day + delta);
    _rebuild(() => _navDay = next);
    _navDebounce?.cancel();
    _navDebounce = Timer(const Duration(milliseconds: 180), () {
      final target = _navDay;
      if (target == null || !mounted) return;
      unawaited(
        _openDay(target).whenComplete(() {
          if (!mounted) return;
          // Only clear when nothing has stepped past this open in the meantime.
          if (_navDay == target) _rebuild(() => _navDay = null);
        }),
      );
    });
  }

  /// Date of the currently open note when it is a daily journal file.
  DateTime? _dailyDateOf(String? path) {
    if (path == null) return null;
    final match = RegExp(
      r'^daily/\d{4}/\d{2}/(\d{4})-(\d{2})-(\d{2})\.typ$',
    ).firstMatch(path);
    if (match == null) return null;
    return DateTime(
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3)!),
    );
  }

  /// Swiping the date in the app bar steps the journal a day (left = next).
  /// By distance, not velocity: a slow drag has none worth reading.
  Widget _swipeDay(Widget child) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onHorizontalDragStart: (_) => _swipeDx = 0,
    onHorizontalDragUpdate: (details) => _swipeDx += details.delta.dx,
    onHorizontalDragEnd: (_) {
      if (_swipeDx.abs() >= 48) _stepDay(_swipeDx < 0 ? 1 : -1);
      _swipeDx = 0;
    },
    child: child,
  );

  Future<void> _showCalendarPicker() async {
    final open = _navDay ?? _dailyDateOf(vault == null ? null : note);
    final day = await showDialog<DateTime>(
      context: context,
      builder: (context) => Dialog(
        // Seven days of a full tap size fit a phone 360 wide.
        insetPadding: const EdgeInsets.symmetric(
          horizontal: kSpace8,
          vertical: kSpace24,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: kSpace4,
              vertical: kSpace12,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  MonthCalendar(
                    screenshotDays: {
                      for (final n in index?.notes ?? const <NoteRef>[])
                        if (n.kind == 'screenshot' && n.date != null) n.date!,
                    },
                    dayMarks: workspace.calendarDayMarks,
                    initialMonth: open,
                    currentDay: open,
                    onOpenDay: (day) => Navigator.pop(context, day),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Close'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (day != null) await _openDay(day);
  }

  Future<void> _openLink(String title) async {
    final generation = ++_openGeneration;
    final v = vault;
    if (v == null) return;
    final event = workspace.feedEvents
        .where((e) => e.id == title || e.title == title)
        .firstOrNull;
    if (event != null) {
      await workspace.materializeEvent(event.path);
      await _openNote(event.path, generation: generation);
      return;
    }
    final existing = _pathForLink(title);
    if (existing != null) {
      await _openNote(existing, generation: generation);
      return;
    }
    final result = await workspace.openOrCreatePage(title);
    await _openNote(result.path, generation: generation);
    if (mounted) {
      showSnack(
        context,
        result.existed
            ? 'Opened existing page ${workspace.index?.notesByPath[result.path]?.title ?? title}'
            : 'Created ${result.path}',
      );
    }
    // Without the refresh the new note stays unresolvable to every chip
    // until the next unrelated scan; run it behind the navigation.
    unawaited(workspace.refreshIndex(always: true));
  }

  Future<void> _newPage({String kind = 'note'}) async {
    if (_newPageInFlight) return;
    _newPageInFlight = true;
    final generation = ++_openGeneration;
    try {
      final v = vault;
      if (v == null) return;
      final title = await _askPageTitle();
      if (!mounted || generation != _openGeneration || vault != v) return;
      if (title == null || title.trim().isEmpty) return;
      final template = await _chooseTemplate(v);
      if (!mounted || generation != _openGeneration || vault != v) return;
      if (dirty && !await _save()) return;
      if (!mounted || generation != _openGeneration || vault != v) return;
      final result = await workspace.openOrCreatePage(
        title,
        kind: kind,
        template: template,
      );
      if (!await _openNote(result.path, generation: generation)) return;
      unawaited(workspace.refreshIndex(always: true));
      if (mounted) {
        showSnack(
          context,
          result.existed
              ? 'Opened existing page ${workspace.index?.notesByPath[result.path]?.title ?? title}'
              : 'Created ${result.path}',
        );
      }
    } catch (error) {
      if (mounted) showSnack(context, 'Could not create page: $error');
    } finally {
      _newPageInFlight = false;
    }
  }

  Future<String?> _chooseTemplate(Vault v) async {
    final templates =
        (await v.storage.list(path: '_system/templates'))
            .where(
              (entity) => !entity.isDirectory && entity.path.endsWith('.typ'),
            )
            .map((entity) => entity.path)
            .toList()
          ..sort();
    if (templates.isEmpty) return null;
    if (!mounted) return null;
    return showDialog<String?>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Choose template'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context),
            child: const Text('Blank note'),
          ),
          for (final file in templates)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, file),
              child: Text(file.split('/').last),
            ),
        ],
      ),
    );
  }

  Future<String?> _askPageTitle() {
    final title = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('New page'),
        content: _dialogField(
          title,
          label: 'Title',
          autofocus: true,
          // An empty title closed the dialog without a page or a word
          // (AU.5): Create waits for a title instead.
          onSubmitted: (value) {
            if (value.trim().isNotEmpty) Navigator.pop(context, value);
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: title,
            builder: (context, value, _) => FilledButton(
              onPressed: value.text.trim().isEmpty
                  ? null
                  : () => Navigator.pop(context, title.text),
              child: const Text('Create'),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _editCurrentMetadata() async {
    final v = vault;
    final ix = index;
    final n = note;
    if (v == null || ix == null || n == null) return;
    final path = n;
    final current = ix.notesByPath[path];
    if (current == null) return;
    if (!hasNoteHeader(_currentSource())) {
      final convert = await showConfirmDialog(
        context,
        title: 'Convert metadata header?',
        message:
            'This page has no details at the top that Anthorum can read. '
            'Saving writes them there in the standard form. The text of the '
            'page does not change.',
        confirmLabel: 'Convert',
      );
      if (!convert) return;
      if (!mounted) return;
    }
    final title = TextEditingController(text: current.title);
    final kindField = TextEditingController(text: current.kind);
    final details = TextEditingController(
      text: metadataLines(current, ix.notes),
    );
    final hidden = metadataNotInLines(current);
    String? unreadable;
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Edit details'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SelectableText('ID: ${current.id}'),
                const SizedBox(height: kSpace12),
                _dialogField(title, label: 'Title'),
                const SizedBox(height: kSpace12),
                _dialogField(
                  kindField,
                  label: 'Kind',
                  hint: 'note, project, person, place…',
                ),
                TextField(
                  key: const Key('metadata-details'),
                  controller: details,
                  minLines: 4,
                  maxLines: 12,
                  decoration: InputDecoration(
                    border: kFieldBorder,
                    labelText: 'Details',
                    helperText:
                        'One detail per line, written name:: value. For alias, '
                        'tags and part of, put commas between several values.'
                        '${hidden.isEmpty ? '' : ' Not shown here, and kept: '
                                  '${hidden.join(', ')}.'}',
                    helperMaxLines: 8,
                    errorText: unreadable == null
                        ? null
                        : 'Write this line as name:: value: $unreadable',
                    errorMaxLines: 3,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final line = unreadableMetadataLine(details.text);
                if (line == null) return Navigator.pop(context, true);
                setDialogState(() => unreadable = line);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (saved == true) {
      final kind = kindField.text.trim();
      final updated = editMetadataLines(
        _currentSource(),
        current,
        details.text,
        ix.notes,
        title: title.text.trim().isEmpty ? null : title.text.trim(),
        kind: kind.isEmpty ? null : kind,
      );
      _loadSource(updated);
      _queueAutosave();
      await _save();
    }
  }
}
