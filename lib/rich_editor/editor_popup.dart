// Surface: editor
part of '../rich_editor.dart';

extension _EditorPopup on _AnthorumRichEditorState {
  List<MagicAction> _filterCommands(String query) {
    final actions = kMagicActionDisplay.keys.toList();
    if (query.isEmpty) return actions;
    return actions
        .where((action) => magicActionMatches(action, query))
        .toList();
  }

  Future<void> _runMentionQuery(AutocompleteTrigger trigger) async {
    final onMentionQuery = widget.onMentionQuery;
    final token = _mentionQueryToken;
    List<MentionSuggestion>? results;
    try {
      results = await Future.any<List<MentionSuggestion>?>([
        onMentionQuery?.call(
              trigger.query,
              trigger.kind == AutocompleteTriggerKind.tag
                  ? AutocompleteTriggerKind.wikiLink
                  : trigger.kind,
            ) ??
            Future.value(const []),
        _mentionQueryCancelled.future.then((_) => null),
      ]).timeout(const Duration(seconds: 3));
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('find mentions', error, stack));
      if (mounted && token == _mentionQueryToken) {
        showSnack(context, 'Could not find mentions. Try typing again.');
      }
      results = const [];
    }
    if (!mounted || token != _mentionQueryToken || results == null) return;
    final current = _autocomplete.value;
    if (current == null ||
        !_isMentionLike(current.trigger.kind) ||
        current.trigger.start != trigger.start) {
      return;
    }
    final items = orderMentionSuggestions(
      current.trigger.kind == AutocompleteTriggerKind.tag
          ? results.where((item) => item.kind == MentionKind.concept).toList()
          : results,
      previous: current.mentionItems,
    );
    final selected = current.highlighted < current.mentionItems.length
        ? current.mentionItems[current.highlighted]
        : null;
    // A create row on top was not picked by hand: it only stood there while
    // nothing matched, so the highlight moves to the first match.
    final highlighted = selected?.create == true && current.highlighted == 0
        ? 0
        : items.indexWhere(
            (item) =>
                item.key == selected?.key &&
                item.create == selected?.create &&
                (selected?.create != true ||
                    item.noteKind == selected?.noteKind),
          );
    _autocomplete.value = _AutocompleteState(
      trigger: current.trigger,
      mentionItems: items,
      commandItems: const [],
      highlighted: math.max(0, highlighted),
      loading: false,
    );
  }

  void _moveHighlight(int delta) {
    final state = _autocomplete.value;
    if (state == null) return;
    final count = _isMentionLike(state.trigger.kind)
        ? state.mentionItems.length
        : _taskField == 'repeat'
        ? taskRepeats.length
        : _taskField == 'priority'
        ? taskPriorities.length
        : _taskField != null
        ? _dateCandidates.length + 1
        : state.taskItems.length + state.commandItems.length;
    if (count == 0) return;
    final next = (state.highlighted + delta) % count;
    _autocomplete.value = state.copyWith(
      highlighted: next < 0 ? next + count : next,
    );
  }

  /// Whether Enter has something to pick. While the names are still looked up
  /// it makes a new line, as always.
  bool get _canPick {
    final state = _autocomplete.value;
    return state != null &&
        (_taskField != null ||
            !_isMentionLike(state.trigger.kind) ||
            state.mentionItems.isNotEmpty);
  }

  void _offerEnter() => widget.controller.onAutocompleteEnter = _canPick
      ? _activateHighlighted
      : null;

  void _activateHighlighted() {
    final state = _autocomplete.value;
    if (state == null) return;
    if (_taskField != null) {
      if (_taskField == 'priority') {
        _pickPriority(taskPriorities[state.highlighted]);
      } else if (_taskField == 'repeat') {
        _pickRepeat(taskRepeats[state.highlighted]);
      } else if (state.highlighted < _dateCandidates.length) {
        _pickDate(_dateCandidates[state.highlighted]);
      } else if (_dateInput.text.trim().isNotEmpty && _dateCandidates.isEmpty) {
        showSnack(context, kTypeADate);
      } else {
        _clearTaskDate();
      }
    } else if (_isMentionLike(state.trigger.kind)) {
      if (state.highlighted < state.mentionItems.length) {
        _selectMention(state.mentionItems[state.highlighted]);
      }
    } else if (state.trigger.kind == AutocompleteTriggerKind.detail) {
      _selectDetailName(state.taskItems[state.highlighted]);
    } else {
      if (state.highlighted < state.taskItems.length) {
        _selectTaskCommand(state.taskItems[state.highlighted]);
      } else if (state.highlighted - state.taskItems.length <
          state.commandItems.length) {
        _selectCommand(
          state.commandItems[state.highlighted - state.taskItems.length],
        );
      }
    }
  }

  // Wiki-links (`[[`) share the mention popup, query, and state machine.
  static bool _isMentionLike(AutocompleteTriggerKind kind) =>
      kind == AutocompleteTriggerKind.mention ||
      kind == AutocompleteTriggerKind.wikiLink ||
      kind == AutocompleteTriggerKind.tag;

  Future<void> _selectMention(MentionSuggestion item) async {
    final trigger = _autocomplete.value?.trigger;
    if (trigger == null) return;
    final caret = widget.controller.selection.baseOffset;
    final messenger = ScaffoldMessenger.of(context);
    final page = widget.notePath;
    final before = widget.controller.text;
    _cancelAutocomplete();
    try {
      if (!item.create) await widget.onSelectMention?.call(item);
    } catch (error, stack) {
      showError(messenger, 'add ${item.title}', error, stack: stack);
      return;
    }
    if (!mounted) return;
    final now = widget.controller.text;
    if (page != widget.notePath ||
        !samePlace(before, now, trigger.start, caret)) {
      showSnack(context, 'The text changed. Choose ${item.title} again.');
      return;
    }
    final creation = item.create && item.kind == MentionKind.note
        ? widget.onCreateNote?.call(item.title, item.noteKind ?? 'note')
        : null;
    final createdId = creation?.id;
    // One atomic edit: the selection is set over the "@query"/"#query"/"[[query"
    // trigger text and applyMagic replaces it wholesale (replaceSelection).
    // The old delete-then-insert pair left a revert window between the two
    // controller writes in which a failed round-trip mangled the document.
    widget.controller.selection = TextSelection(
      baseOffset: trigger.start,
      extentOffset: caret,
    );
    final request = switch (item.kind) {
      MentionKind.concept => MagicRequest(
        action: MagicAction.tag,
        value: item.id,
        replaceSelection: true,
      ),
      MentionKind.note =>
        trigger.kind == AutocompleteTriggerKind.wikiLink
            ? MagicRequest(
                action: MagicAction.noteLink,
                id: createdId ?? item.id,
                value: item.title,
                heading: item.heading,
                label: item.label,
                replaceSelection: true,
              )
            : MagicRequest(
                action: MagicAction.mention,
                id: createdId ?? item.id,
                value: item.title,
                replaceSelection: true,
              ),
    };
    (widget.onApplyMagic ?? widget.controller.applyMagic)(request);
    widget.controller.value = spaceAfterChip(widget.controller.value);
    focusNode.requestFocus();
    if (creation != null) {
      unawaited(
        Future<void>.sync(creation.create).catchError(
          (Object error, StackTrace stack) =>
              showError(messenger, 'create ${item.title}', error, stack: stack),
        ),
      );
    }
  }

  /// Writes [name] in place of the word before `::`.
  void _selectDetailName(String name) {
    final trigger = _autocomplete.value?.trigger;
    if (trigger == null) return;
    final c = widget.controller;
    final caret = c.selection.baseOffset;
    _cancelAutocomplete();
    final written = '$name:: ';
    c.value = c.value.copyWith(
      text: c.text.replaceRange(trigger.start, caret, written),
      selection: TextSelection.collapsed(
        offset: trigger.start + written.length,
      ),
      composing: TextRange.empty,
    );
    focusNode.requestFocus();
  }

  Future<void> _selectCommand(MagicAction action) async {
    final trigger = _autocomplete.value?.trigger;
    if (trigger == null) return;
    final caret = widget.controller.selection.baseOffset;
    _cancelAutocomplete();
    // Remove the "/query" text first so the chosen action's own handler
    // inserts at the trigger's position, exactly as if invoked from the
    // Magic menu with the cursor there.
    widget.controller.value = widget.controller.value.copyWith(
      text: widget.controller.text.replaceRange(trigger.start, caret, ''),
      selection: TextSelection.collapsed(offset: trigger.start),
      composing: TextRange.empty,
    );
    final handler = widget.onCommandSelected;
    if (handler != null) {
      await guarded(context, 'do that', () => handler(action));
    }
    if (mounted) focusNode.requestFocus();
  }

  Future<void> _selectTaskCommand(String command) async {
    final state = _autocomplete.value;
    if (state == null) return;
    final c = widget.controller;
    final caret = c.selection.extentOffset;
    final trigger = state.trigger.start;
    if (command == 'done' && c.currentTaskBlockId == null) {
      // SC.5b: on an issue line /done writes `@done`; the issue scan reads it
      // as done and the board's GitHub sync closes the issue.
      _cancelAutocomplete();
      c.value = TextEditingValue(
        text: c.text.replaceRange(trigger, caret, '@done'),
        selection: TextSelection.collapsed(offset: trigger + 5),
      );
      if (mounted) focusNode.requestFocus();
      return;
    }
    final short = c.currentTaskBlockId == null
        ? shortCommandNamed(command)
        : null;
    if (short != null) {
      // ADR 0005: an extension command is a typing shortcut that writes its
      // text in place of `/name` (`/loan ` stays and typedLoanOffers reads it).
      _cancelAutocomplete();
      c.value = TextEditingValue(
        text: c.text.replaceRange(trigger, caret, short.writes),
        selection: TextSelection.collapsed(
          offset: trigger + short.writes.length,
        ),
      );
      if (mounted) focusNode.requestFocus();
      return;
    }
    final start =
        caret > trigger &&
            trigger > 0 &&
            c.text[trigger - 1] == ' ' &&
            (c.currentTaskBlockId == null ||
                trigger - 1 >
                    c.document._blockAt(trigger, preferPrevious: true)!.start +
                        1)
        ? trigger - 1
        : trigger;
    final blockId = c.currentTaskBlockId;
    final field = const [
      'due',
      'scheduled',
      'deadline',
      'repeat',
      'priority',
    ].contains(command);
    if (field) {
      _taskField = command == 'deadline' ? 'scheduled' : command;
      _taskFieldBlock = blockId;
      final range = c.document._blockAt(start, preferPrevious: true);
      _taskFieldOffset = start - (range?.start ?? 0);
      _taskFieldText = c.text.replaceRange(start, caret, '');
      _dateInput.clear();
    } else {
      _cancelAutocomplete();
    }
    c.value = TextEditingValue(
      text: c.text.replaceRange(start, caret, ''),
      selection: TextSelection.collapsed(offset: start),
    );
    if (field) {
      _autocomplete.value = state.copyWith(highlighted: 0);
      _ensureOverlay();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _taskField != 'repeat' && _taskField != 'priority') {
          _dateFocus.requestFocus();
        }
      });
      return;
    }
    if (blockId == null) {
      await guarded(context, 'make the task', c.createTaskLine);
    } else if (const ['todo', 'doing', 'done', 'cancel'].contains(command)) {
      await c.setTaskStatus(
        blockId,
        command == 'cancel' ? 'cancelled' : command,
      );
    } else {
      c.setCurrentTaskFields(
        priority: const {
          'a': 'high',
          'b': 'normal',
          'c': 'low',
          'urgent': 'urgent',
        }[command],
      );
    }
    if (mounted) focusNode.requestFocus();
  }

  void _openTaskChip(int index, String command) {
    if (widget.readOnly) return;
    _cancelAutocomplete();
    final c = widget.controller;
    final end = c.document.blockRanges[index].end;
    c.selection = TextSelection.collapsed(offset: end);
    _autocomplete.value = _AutocompleteState(
      trigger: AutocompleteTrigger(
        kind: AutocompleteTriggerKind.command,
        query: '',
        start: end,
      ),
      mentionItems: const [],
      commandItems: const [],
      taskItems: const [],
      highlighted: 0,
      loading: false,
    );
    unawaited(_selectTaskCommand(command));
  }

  bool _restoreTaskFieldCaret() {
    final c = widget.controller;
    final index = c.document.blocks.indexWhere((b) => b.id == _taskFieldBlock);
    if (index < 0) {
      _cancelAutocomplete();
      return false;
    }
    c.selection = TextSelection.collapsed(
      offset:
          c.document._ranges[index].start +
          _taskFieldOffset.clamp(
            2,
            c.document.blocks[index].visibleText.length,
          ),
    );
    return true;
  }

  void _pickPriority(String priority) =>
      _setTaskFields((c) => c.setCurrentTaskFields(priority: priority));

  void _pickRepeat(String repeat) => _setTaskFields(
    (c) => c.setCurrentTaskFields(recurrence: taskRepeatRule(repeat)),
  );

  void _pickDate(DateTime date) => _setTaskDate(taskDateText(date));

  void _setTaskDate(String value) => _setTaskFields(
    (c) => c.setCurrentTaskFields(
      due: _taskField == 'due' ? value : null,
      scheduled: _taskField == 'scheduled' ? value : null,
    ),
  );

  void _setTaskFields(void Function(AnthorumEditingController) write) {
    if (!_restoreTaskFieldCaret()) return;
    write(widget.controller);
    _cancelAutocomplete();
    focusNode.requestFocus();
  }

  void _clearTaskDate() => _setTaskDate('none');

  Future<void> _calendarTaskDate() async {
    _pickingDate = true;
    final date = await showDatePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      initialDate: _dateCandidates.firstOrNull ?? DateTime.now(),
    ).whenComplete(() => _pickingDate = false);
    if (!mounted || _taskField == null) return;
    if (date != null) {
      _pickDate(date);
    } else {
      _dateFocus.requestFocus();
    }
  }

  Widget _taskFieldList(_AutocompleteState state) => TaskFieldList(
    field: _taskField!,
    input: _dateInput,
    focus: _dateFocus,
    dates: _dateCandidates,
    highlighted: state.highlighted,
    onChanged: (_) => _autocomplete.value = state.copyWith(highlighted: 0),
    onSubmitted: (_) => _activateHighlighted(),
    onCalendar: _calendarTaskDate,
    onRepeat: _pickRepeat,
    onPriority: _pickPriority,
    onDate: _pickDate,
    onClear: _clearTaskDate,
  );

  void _cancelAutocomplete() {
    widget.controller.onAutocompleteEnter = null;
    _taskField = _taskFieldBlock = _taskFieldText = null;
    _debounce?.cancel();
    _debounce = null;
    _invalidateMentionQuery();
    if (_autocomplete.value != null) _autocomplete.value = null;
    _removeOverlay();
  }

  void _ensureOverlay() {
    _offerEnter();
    if (_overlayEntry != null) return;
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;
    _overlayEntry = OverlayEntry(builder: _buildOverlayContent);
    overlay.insert(_overlayEntry!);
    _autocompleteHistory = LocalHistoryEntry(
      onRemove: () =>
          _autocompleteHistory == null ? null : _cancelAutocomplete(),
    );
    ModalRoute.of(context)?.addLocalHistoryEntry(_autocompleteHistory!);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _overlayEntry?.markNeedsBuild(),
    );
  }

  void _removeOverlay() {
    _overlayEntry?.remove();
    _overlayEntry = null;
    final history = _autocompleteHistory;
    _autocompleteHistory = null;
    history?.remove();
  }

  Widget _buildOverlayContent(
    BuildContext context,
  ) => ValueListenableBuilder<_AutocompleteState?>(
    valueListenable: _autocomplete,
    builder: (context, state, _) {
      final editable = editableIn(_editorKey.currentContext);
      if (state == null || editable == null || _covered) {
        return const SizedBox.shrink();
      }
      final overlay =
          Overlay.of(context).context.findRenderObject()! as RenderBox;
      final selection = widget.controller.selection;
      if (!selection.isValid) return const SizedBox.shrink();
      // The overlay can build before the field consumes the latest edit.
      final caretLocal = editable.getLocalRectForCaret(
        TextPosition(
          offset: math.min(selection.extentOffset, editable.plainText.length),
        ),
      );
      final extra = math.max(
        0.0,
        editable.preferredLineHeight - caretLocal.height,
      );
      final local = Rect.fromLTRB(
        caretLocal.left,
        caretLocal.top - extra / 2,
        caretLocal.right,
        caretLocal.bottom + extra / 2,
      );
      final caret = Rect.fromPoints(
        editable.localToGlobal(local.topLeft, ancestor: overlay),
        editable.localToGlobal(local.bottomRight, ancestor: overlay),
      );
      final count = _isMentionLike(state.trigger.kind)
          ? math.max(1, state.mentionItems.length)
          : _taskField == 'repeat'
          ? taskRepeats.length
          : _taskField == 'priority'
          ? taskPriorities.length
          : _taskField != null
          ? 2 + _dateCandidates.length
          : math.max(1, state.taskItems.length + state.commandItems.length);
      final editorBox = _visibleBox;
      final editorBottom = editorBox
          .localToGlobal(Offset(0, editorBox.size.height), ancestor: overlay)
          .dy;
      final safeTop = MediaQuery.paddingOf(context).top;
      final bottom = math.min(
        math.min(
          overlay.size.height - MediaQuery.viewInsetsOf(context).bottom,
          editorBottom,
        ),
        widget.popupBottomY?.call() ?? overlay.size.height,
      );
      final rect = autocompletePopupRect(
        caret.shift(Offset(0, -safeTop)),
        Size(overlay.size.width, math.max(0, bottom - safeTop)),
        Size(
          320,
          _autocompleteRowHeight *
              (_isMentionLike(state.trigger.kind)
                  ? _autocompleteMaxVisible
                  : math.min(count, _autocompleteMaxVisible)),
        ),
      ).shift(Offset(0, safeTop));
      return Positioned.fromRect(
        rect: rect,
        child: TextFieldTapRegion(
          child: Material(
            key: const Key('autocomplete-popup'),
            elevation: kElevation2,
            borderRadius: BorderRadius.circular(kRadiusMedium),
            clipBehavior: Clip.antiAlias,
            child: _taskField != null
                ? _taskFieldList(state)
                : _isMentionLike(state.trigger.kind)
                ? _mentionList(state)
                : _commandList(state),
          ),
        ),
      );
    },
  );

  Widget _mentionList(_AutocompleteState state) {
    if (state.loading && state.mentionItems.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(kSpace16),
        child: LoadingIndicator(size: kIconSmall, strokeWidth: 2),
      );
    }
    if (state.mentionItems.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(kSpace16),
        child: Text('No matches'),
      );
    }
    return ListView.builder(
      key: const Key('autocomplete-mention-list'),
      padding: EdgeInsets.zero,
      shrinkWrap: true,
      itemCount: state.mentionItems.length,
      itemBuilder: (context, index) {
        final item = state.mentionItems[index];
        return ListTile(
          key: Key(
            'autocomplete-mention-${item.key}${item.create && item.noteKind != null ? '-${item.noteKind}' : ''}',
          ),
          minTileHeight: 48,
          dense: true,
          tileColor: index == state.highlighted
              ? Theme.of(context).colorScheme.surfaceContainerHighest
              : null,
          leading: Icon(
            item.create
                ? Icons.add_circle_outline
                : item.kind == MentionKind.concept
                ? Icons.tag
                // The note's own kind, so a project reads as a project and an
                // imported article as an article.
                : iconForKind(item.noteKind),
          ),
          title: Text(item.title),
          // A raw id ("md-3b7a2305beedce32") tells the user nothing, and two
          // scraped copies of one page are otherwise identical rows.
          subtitle: Text(
            item.subtitle ?? item.id,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => _selectMention(item),
        );
      },
    );
  }

  Widget _commandList(_AutocompleteState state) {
    if (state.commandItems.isEmpty && state.taskItems.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(kSpace16),
        child: Text('No matching commands'),
      );
    }
    return ListView.builder(
      key: const Key('autocomplete-command-list'),
      padding: EdgeInsets.zero,
      shrinkWrap: true,
      itemCount: state.taskItems.length + state.commandItems.length,
      itemBuilder: (context, index) {
        if (state.trigger.kind == AutocompleteTriggerKind.detail) {
          final name = state.taskItems[index];
          return ListTile(
            key: Key('autocomplete-detail-$name'),
            minTileHeight: 48,
            dense: true,
            selected: state.highlighted == index,
            leading: const Icon(Icons.label_outline),
            title: Text(name),
            onTap: () => _selectDetailName(name),
          );
        }
        if (index < state.taskItems.length) {
          final command = state.taskItems[index];
          return ListTile(
            key: Key('autocomplete-task-$command'),
            minTileHeight: 48,
            dense: true,
            selected: state.highlighted == index,
            leading: Icon(
              shortCommandNamed(command) == null
                  ? Icons.task_alt
                  : Icons.extension_outlined,
            ),
            title: Text(command == 'task' ? 'Task' : '/$command'),
            subtitle: command == 'task'
                ? const Text('/task')
                : switch (shortCommandNamed(command)) {
                    final short? => Text(short.help),
                    null => null,
                  },
            onTap: () => _selectTaskCommand(command),
          );
        }
        final action = state.commandItems[index - state.taskItems.length];
        final display = kMagicActionDisplay[action];
        return ListTile(
          key: Key('autocomplete-command-${action.name}'),
          minTileHeight: 48,
          dense: true,
          tileColor: index == state.highlighted
              ? Theme.of(context).colorScheme.surfaceContainerHighest
              : null,
          leading: Icon(display?.$1 ?? Icons.bolt),
          title: Text(display?.$2 ?? action.name),
          onTap: () => _selectCommand(action),
        );
      },
    );
  }
}
