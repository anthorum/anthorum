part of '../rich_editor.dart';

class AnthorumRichEditor extends StatefulWidget {
  const AnthorumRichEditor({
    super.key,
    required this.controller,
    this.focusNode,
    required this.onInsert,
    this.onApplyMagic,
    this.onMentionQuery,
    this.onCommandSelected,
    this.onCreateNote,
    this.onSelectMention,
    this.popupBottomY,
    this.revealQuery,
    this.revealOffset,
    this.revealGeneration = 0,
    this.readOnly = false,
    this.issueAction,
    this.closeIssueAction,
    this.processingJobs,
    this.notePath,
    this.boardStorage,
    this.hintText = 'Start writing…',
    this.pageScroll,
    this.above,
    this.below,
  });

  /// Shown while the note is empty.
  final String hintText;

  /// With [below] the note is the first part of a longer page: the text grows
  /// with its content and scrolls together with [above] and the [below]
  /// slivers, driven by [pageScroll]. The formatting dock stays pinned.
  final ScrollController? pageScroll;
  final Widget? above;
  final List<Widget>? below;

  /// Where Convert to whiteboard saves the board of a ```mermaid fence; without it
  /// the action is not offered.
  final VaultStorage? boardStorage;
  final ProcessingJobs? processingJobs;
  final String? notePath;
  final VoidCallback? Function(int line)? issueAction;

  /// "Close on GitHub" for an issue line marked done (`@done`, SC.5b).
  final VoidCallback? Function(int line)? closeIssueAction;
  final double? Function()? popupBottomY;
  final bool readOnly;
  final String? revealQuery;
  final int? revealOffset;

  /// Bumped by the host on every search-result open, so opening a second
  /// result with the same query reveals again.
  final int revealGeneration;
  final AnthorumEditingController controller;
  final FocusNode? focusNode;
  final Future<void> Function() onInsert;
  final void Function(MagicRequest request)? onApplyMagic;

  /// Resolves candidates for the inline "@" mention popup. Kept decoupled
  /// from anthorum_core's search index — the parent maps its own search
  /// results into [MentionSuggestion]s.
  final Future<List<MentionSuggestion>> Function(
    String query,
    AutocompleteTriggerKind kind,
  )?
  onMentionQuery;

  /// Invoked when a "/" palette entry is selected — the parent should run
  /// the exact same handler the Magic menu uses for that action.
  final Future<void> Function(MagicAction action)? onCommandSelected;

  /// Allocates an id locally; creation runs after the reference is inserted.
  final ({String id, Future<void> Function() create})? Function(
    String title,
    String kind,
  )?
  onCreateNote;
  final Future<void> Function(MentionSuggestion)? onSelectMention;

  @override
  State<AnthorumRichEditor> createState() => _AnthorumRichEditorState();
}

class AnthorumReadView extends StatefulWidget {
  const AnthorumReadView({
    super.key,
    required this.source,
    this.imageResolver,
    this.resolveKind,
    this.onAtomTap,
    this.taskBuilder,
    this.foldScope,
    this.revealRange,
    this.onRevealPosition,
    this.annotations = const [],
    this.selectionActions = const [],
  });

  /// Review annotations drawn as highlights where they still anchor.
  final List<Annotation> annotations;

  /// Extra selection-menu entries (Highlight, Comment, ...).
  final List<ReadSelectionAction> selectionActions;
  final Widget Function(String source)? taskBuilder;
  final String? foldScope;
  final TextRange? revealRange;
  final ValueChanged<double>? onRevealPosition;
  final String source;
  final Future<Uint8List?> Function(String path)? imageResolver;
  final String? Function(String target)? resolveKind;
  final void Function(String source)? onAtomTap;

  @override
  State<AnthorumReadView> createState() => _AnthorumReadViewState();
}

class _AnthorumReadViewState extends State<AnthorumReadView> {
  final _textKey = GlobalKey();
  final _selectionNotifier = SelectionListenerNotifier();
  String _selectedText = '';

  /// The visible text this view draws; annotation offsets count in it.
  String get visibleText => controller.document.visibleText;
  late final AnthorumEditingController controller = AnthorumEditingController(
    source: widget.source,
    onSourceChanged: (_) {},
    onError: (_) {},
    onProtectedTap: (id) =>
        widget.onAtomTap?.call(controller.protectedSource(id)),
    imageResolver: widget.imageResolver,
    resolveKind: widget.resolveKind,
    foldScope: widget.foldScope,
  );

  @override
  void didUpdateWidget(AnthorumReadView oldWidget) {
    super.didUpdateWidget(oldWidget);
    controller.foldScope = widget.foldScope;
    if (widget.source != oldWidget.source) controller.loadSource(widget.source);
  }

  @override
  void dispose() {
    _selectionNotifier.dispose();
    controller.dispose();
    super.dispose();
  }

  Widget _contextMenu(BuildContext context, SelectableRegionState state) {
    final range = _selectionNotifier.registered
        ? _selectionNotifier.selection.range
        : null;
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: state.contextMenuAnchors,
      // Review actions first: on a phone the toolbar folds what doesn't
      // fit into its overflow menu, and Copy is the one to give up.
      buttonItems: [
        for (final action in widget.selectionActions)
          ContextMenuButtonItem(
            label: action.label,
            onPressed: () {
              final located = locateReadSelection(
                visibleText,
                _selectedText,
                range == null
                    ? null
                    : range.startOffset < range.endOffset
                    ? range.startOffset
                    : range.endOffset,
              );
              state.hideToolbar();
              if (located == null) {
                showSnack(context, 'Select plain text, without links or chips');
                return;
              }
              action.onSelected(located);
            },
          ),
        ...state.contextMenuButtonItems,
      ],
    );
  }

  @override
  // Text.rich (RenderParagraph), not SelectableText.rich (RenderEditable):
  // RenderEditable mispositions WidgetSpans whose size changes after first
  // layout (async inline images), painting chips over the surrounding text.
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      controller.imageContentWidth = constraints.maxWidth;
      Widget child() => Text.rich(
        applyReadMarks(
          controller.readTextSpan(
            context,
            style: Theme.of(
              context,
            ).textTheme.bodyLarge?.copyWith(height: 1.55),
            tappable: widget.onAtomTap != null,
            taskBuilder: widget.taskBuilder,
            revealRange: widget.revealRange,
          ),
          widget.annotations.isEmpty
              ? const []
              : annotationMarks(
                  visibleText,
                  widget.annotations,
                  Theme.of(context).brightness,
                ),
        ),
        key: _textKey,
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final range = widget.revealRange;
        final paragraph = _textKey.currentContext?.findRenderObject();
        if (!mounted || range == null) return;
        if (paragraph is RenderParagraph) {
          final boxes = paragraph.getBoxesForSelection(
            TextSelection(baseOffset: range.start, extentOffset: range.end),
          );
          if (boxes.isNotEmpty) {
            widget.onRevealPosition?.call(
              paragraph.localToGlobal(boxes.first.toRect().topLeft).dy,
            );
          }
        }
      });
      return ValueListenableBuilder<FoldStore?>(
        valueListenable: FoldStore.current,
        builder: (context, store, _) {
          final content = store == null
              ? child()
              : ListenableBuilder(
                  listenable: store,
                  builder: (context, _) => child(),
                );
          if (widget.selectionActions.isEmpty) {
            return SelectionArea(child: content);
          }
          return SelectionArea(
            onSelectionChanged: (selected) =>
                _selectedText = selected?.plainText ?? '',
            contextMenuBuilder: _contextMenu,
            child: SelectionListener(
              selectionNotifier: _selectionNotifier,
              child: content,
            ),
          );
        },
      );
    },
  );
}

const _defaultAutocompleteDebounce = Duration(milliseconds: 150);
const _autocompleteRowHeight = 48.0;
const _autocompleteMaxVisible = 6;

class _AnthorumRichEditorState extends State<AnthorumRichEditor>
    with WidgetsBindingObserver {
  late final FocusNode focusNode;
  final GlobalKey _editorKey = GlobalKey();

  /// The visible part of a page that scrolls past the note.
  final GlobalKey _pageKey = GlobalKey();

  /// The note is part of a longer page, see [AnthorumRichEditor.below].
  bool get _inPage => widget.below != null && _window == null;

  /// What the reader sees of the note: popups stay inside it.
  RenderBox get _visibleBox =>
      (_pageKey.currentContext ?? _editorKey.currentContext)!
              .findRenderObject()!
          as RenderBox;
  final ScrollController _taskScroll = ScrollController();
  late final SelectionDragScroll _dragScroll;
  final _caretOnTable = ValueNotifier(false);
  final ValueNotifier<_AutocompleteState?> _autocomplete = ValueNotifier(null);
  OverlayEntry? _overlayEntry;
  Timer? _debounce;
  Timer? _revealTimer;
  int _mentionQueryToken = 0;
  Completer<void> _mentionQueryCancelled = Completer<void>();
  bool _popupLayoutPending = false;
  final GlobalKey _headingButtonKey = GlobalKey();
  final GlobalKey _moreButtonKey = GlobalKey();
  AnthorumWindowController? _window;
  final ScrollController _windowScroll = ScrollController();
  final GlobalKey _windowFieldKey = GlobalKey();
  int _renderedWindowStart = 0;
  String? _taskField;
  String? _taskFieldBlock;
  int _taskFieldOffset = 0;
  String? _taskFieldText;
  final TextEditingController _dateInput = TextEditingController();
  final FocusNode _dateFocus = FocusNode();
  List<DateTime> get _dateCandidates =>
      parseDateWords(_dateInput.text, DateTime.now());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _autocomplete.addListener(_schedulePopupLayout);
    _autocomplete.addListener(_offerEnter);
    _taskScroll.addListener(_schedulePopupLayout);
    _windowScroll.addListener(_schedulePopupLayout);
    if (debugEnableEditorWindow) _attachWindow();
    _dragScroll = SelectionDragScroll(
      selection: () => focusNode.hasFocus && _window == null
          ? widget.controller.selection
          : const TextSelection.collapsed(offset: -1),
      select: (selection) => widget.controller.selection = selection,
      offsetAt: (global) => _editableIn(
        _editorKey.currentContext,
      )?.getPositionForPoint(global).offset,
      view: () =>
          (_pageKey.currentContext ?? _editorKey.currentContext)
                  ?.findRenderObject()
              as RenderBox?,
      scroll: () => _inPage ? widget.pageScroll : _taskScroll,
    );
    focusNode = widget.focusNode ?? FocusNode();
    focusNode.onKeyEvent = _handleKey;
    _dateFocus.onKeyEvent = _handleKey;
    focusNode.addListener(_focusChanged);
    widget.controller.addListener(_handleControllerChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _revealSearchMatch());
  }

  void _revealSearchMatch() {
    final query = widget.revealQuery;
    if (!mounted || query == null) return;
    final range = widget.controller.searchRevealRange(
      query,
      preferredOffset: widget.revealOffset,
    );
    if (range == null) return;
    final previous = widget.controller.selection;
    final shown = widget.controller.value = widget.controller.value.copyWith(
      selection: TextSelection(
        baseOffset: range.start,
        extentOffset: range.end,
      ),
    );
    widget.controller._searchReveal = range;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final scroll = _inPage ? widget.pageScroll : _taskScroll;
      if (!mounted || scroll == null || !scroll.hasClients) return;
      final editable = _editableIn(_editorKey.currentContext);
      if (editable == null) return;
      final rect = editable.getLocalRectForCaret(
        TextPosition(offset: range.start),
      );
      final box = _inPage ? _visibleBox : editable;
      final top = box.globalToLocal(editable.localToGlobal(rect.topLeft)).dy;
      scroll.jumpTo(
        (scroll.offset + top - box.size.height / 3)
            .clamp(0, scroll.position.maxScrollExtent)
            .toDouble(),
      );
    });
    _revealTimer?.cancel();
    _revealTimer = Timer(const Duration(seconds: 2), () {
      if (!mounted) return;
      // Not when the user has typed or moved the caret meanwhile.
      if (widget.controller.text == shown.text &&
          widget.controller.selection == shown.selection) {
        widget.controller.selection = previous;
      }
      widget.controller._searchReveal = null;
    });
  }

  void _focusChanged() {
    if (!focusNode.hasFocus && _taskField == null) _cancelAutocomplete();
    if (!focusNode.hasFocus) _selectOnly = false;
    setState(() {});
  }

  /// True while a touch that started on the unfocused editor may turn into
  /// a long-press selection: the field then takes focus with no soft
  /// keyboard, so selecting text to copy does not pop the keyboard up and
  /// scroll the page away from the selection (phone bug 2026-12-15). A tap
  /// to type clears it and shows the keyboard ([_editorTapped]).
  bool _selectOnly = false;

  bool get _touchPlatform =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  void _editorPointerDown(PointerDownEvent event) {
    if (!_touchPlatform ||
        widget.readOnly ||
        focusNode.hasFocus ||
        event.kind != PointerDeviceKind.touch) {
      return;
    }
    setState(() => _selectOnly = true);
  }

  void _editorPointerUp(PointerEvent event) {
    if (!_selectOnly) return;
    // A tap focuses the field during this pointer up; a scroll or a
    // cancelled touch does not. Drop the flag then, so a later focus from
    // code (timestamp, new note) still brings the keyboard.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _selectOnly && !focusNode.hasFocus) {
        setState(() => _selectOnly = false);
      }
    });
  }

  void _editorTapped() {
    if (_selectOnly) {
      setState(() => _selectOnly = false);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && focusNode.hasFocus) {
          unawaited(
            SystemChannels.textInput.invokeMethod<void>('TextInput.show'),
          );
        }
      });
    }
    widget.controller.handleEditorTap();
  }

  LocalHistoryEntry? _taskMenuHistory;
  LocalHistoryEntry? _autocompleteHistory;
  late final _taskMenu = ContextMenuController(
    onRemove: () {
      final history = _taskMenuHistory;
      _taskMenuHistory = null;
      history?.remove();
    },
  );

  void _showTaskStatus(int index) {
    final editable = _editableIn(_editorKey.currentContext);
    if (editable == null) return;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final range = widget.controller.document._ranges[index];
    final local = editable.getLocalRectForCaret(
      TextPosition(offset: range.start - (_window?.start ?? 0)),
    );
    final anchor =
        editable.localToGlobal(local.topLeft, ancestor: overlay) & local.size;
    final box = _visibleBox;
    final bounds = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
    final id = widget.controller.document.blocks[index].id;
    _taskMenu.remove();
    _taskMenuHistory = LocalHistoryEntry(onRemove: _taskMenu.remove);
    ModalRoute.of(context)?.addLocalHistoryEntry(_taskMenuHistory!);
    _taskMenu.show(
      context: context,
      contextMenuBuilder: (context) => Stack(
        children: [
          Positioned.fill(
            child: Semantics(
              label: 'Close menu',
              child: GestureDetector(
                onTap: _taskMenu.remove,
                behavior: HitTestBehavior.opaque,
              ),
            ),
          ),
          TaskFieldPopup(
            field: 'status',
            anchor: anchor,
            bounds: Rect.fromLTRB(
              bounds.left,
              bounds.top,
              bounds.right,
              math.min(
                bounds.bottom,
                widget.popupBottomY?.call() ?? bounds.bottom,
              ),
            ),
            onPicked: (status) {
              _taskMenu.remove();
              unawaited(widget.controller.setTaskStatus(id, status));
            },
          ),
        ],
      ),
    );
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    if (node == focusNode &&
        event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.tab &&
        !keyboard.isControlPressed &&
        !keyboard.isMetaPressed &&
        !keyboard.isAltPressed) {
      keyboard.isShiftPressed
          ? widget.controller.outdentLine()
          : widget.controller.indentLine();
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent &&
        (event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.numpadEnter) &&
        (HardwareKeyboard.instance.isControlPressed ||
            HardwareKeyboard.instance.isMetaPressed) &&
        _taskField == null &&
        widget.controller.currentTaskBlockId != null) {
      widget.controller.cycleTaskStatus();
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent && _autocomplete.value != null) {
      final key = event.logicalKey;
      if (key == LogicalKeyboardKey.arrowDown) {
        _moveHighlight(1);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowUp) {
        _moveHighlight(-1);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.enter ||
          key == LogicalKeyboardKey.numpadEnter) {
        if (!_canPick) return KeyEventResult.ignored;
        _activateHighlighted();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.escape) {
        _cancelAutocomplete();
        focusNode.requestFocus();
        return KeyEventResult.handled;
      }
    }
    // Ctrl+B / I / U (Cmd on a Mac): the toolbar tooltips name them
    if (node == focusNode &&
        event is KeyDownEvent &&
        (keyboard.isControlPressed || keyboard.isMetaPressed) &&
        !keyboard.isShiftPressed &&
        !keyboard.isAltPressed) {
      final format = switch (event.logicalKey) {
        LogicalKeyboardKey.keyB => widget.controller.toggleBold,
        LogicalKeyboardKey.keyI => widget.controller.toggleItalic,
        LogicalKeyboardKey.keyU => widget.controller.toggleUnderline,
        _ => null,
      };
      if (format != null) {
        format();
        return KeyEventResult.handled;
      }
    }
    // The date field of a task undoes its own words.
    if (node != focusNode ||
        event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.keyZ ||
        !keyboard.isControlPressed && !keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    keyboard.isShiftPressed
        ? widget.controller.redo()
        : widget.controller.undo();
    return KeyEventResult.handled;
  }

  void _invalidateMentionQuery() {
    _mentionQueryToken++;
    _mentionQueryCancelled.complete();
    _mentionQueryCancelled = Completer<void>();
  }

  @override
  void didChangeMetrics() => _schedulePopupLayout();

  /// Another page or sheet stands on this one.
  bool _covered = false;

  /// The popup's own date picker is open.
  bool _pickingDate = false;

  /// The popup floats above every page of the navigator: when another one
  /// opens, it goes. For its own date picker it only hides.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final covered = !(ModalRoute.isCurrentOf(context) ?? true);
    if (covered == _covered) return;
    _covered = covered;
    if (_overlayEntry == null) return;
    if (!covered || _pickingDate) {
      _schedulePopupLayout();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _covered) _cancelAutocomplete();
      });
    }
  }

  void _schedulePopupLayout() {
    if (_popupLayoutPending || _overlayEntry == null) return;
    _popupLayoutPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _popupLayoutPending = false;
      if (mounted) _overlayEntry?.markNeedsBuild();
    });
  }

  /// The number (among the note's mermaid fences) of the fence the caret is
  /// in, or null.
  int? _mermaidFenceAtCaret() {
    final c = widget.controller;
    if (widget.boardStorage == null ||
        widget.readOnly ||
        !c.selection.isValid) {
      return null;
    }
    final hit = c.document._blockAt(
      c.selection.extentOffset,
      preferPrevious: true,
    );
    if (hit == null) return null;
    var before = 0;
    for (var i = 0; i < hit.index; i++) {
      final source = c.document.blocks[i].originalSource;
      if (source.contains('mermaid')) before += mermaidFences(source).length;
    }
    final own = c.document.blocks[hit.index].originalSource;
    return own.contains('mermaid') && mermaidFences(own).isNotEmpty
        ? before
        : null;
  }

  /// Draws fence [number] as a new board and links it under the fence. The
  /// fence bytes stay as written; a parse error saves nothing.
  Future<void> _convertMermaid(int number) async {
    final storage = widget.boardStorage;
    if (storage == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final c = widget.controller;
    final source = c.document.toSource();
    final fences = mermaidFences(source);
    if (number >= fences.length) return;
    final stem = (widget.notePath ?? '')
        .split('/')
        .last
        .replaceAll(RegExp(r'\.typ$'), '')
        .replaceAll(RegExp(r'[^A-Za-z0-9 -]'), ' ')
        .trim();
    final title = [
      stem.isEmpty ? 'Mermaid diagram' : 'Diagram from $stem',
      if (number > 0) '${number + 1}',
    ].join(' ');
    try {
      var id = 'mermaid-1';
      for (var n = 2; await storage.exists(boardPath(id)); n++) {
        id = 'mermaid-$n';
      }
      final body = fences[number].body;
      if (isMermaidChart(mermaidHeader(body).kind)) {
        if (!mounted) return;
        showSnack(context, 'A chart is drawn in Preview, not on a whiteboard');
        return;
      }
      final board = mermaidTextBoard(body, id: id, title: title);
      final next = linkBoardUnderFence(
        source,
        number,
        boardLinkLine(id, title),
      );
      await writeBoard(storage, board);
      if (!mounted || next == source) return;
      c.replaceSource(next);
    } on MermaidParseError catch (e) {
      if (mounted) showSnack(context, mermaidProblem(e));
    } catch (error, stack) {
      showError(messenger, 'convert the diagram', error, stack: stack);
    }
  }

  void _handleControllerChanged() {
    _caretOnTable.value = widget.controller.caretOnInlineTable;
    if (_taskField != null) {
      final c = widget.controller;
      if ((c.selection.isValid &&
              (!c.selection.isCollapsed ||
                  c.currentTaskBlockId != _taskFieldBlock)) ||
          c.text != _taskFieldText) {
        _cancelAutocomplete();
      }
      return;
    }
    final selection = widget.controller.selection;
    if (!selection.isValid || !selection.isCollapsed) {
      _cancelAutocomplete();
      return;
    }
    final trigger = detectTrigger(widget.controller.text, selection.baseOffset);
    if (trigger == null) {
      _cancelAutocomplete();
      return;
    }
    // IME composing/selection notifications for the same trigger must not
    // restart a pending query or reset keyboard selection.
    if (_autocomplete.value?.trigger == trigger) {
      _schedulePopupLayout();
      return;
    }
    _invalidateMentionQuery();
    if (trigger.kind == AutocompleteTriggerKind.command) {
      _debounce?.cancel();
      _autocomplete.value = _AutocompleteState(
        trigger: trigger,
        mentionItems: const [],
        commandItems: _filterCommands(
          trigger.query,
        ).where((a) => a != MagicAction.task).toList(),
        taskItems:
            [
              for (final command
                  in widget.controller.currentTaskBlockId == null
                      ? [
                          'todo',
                          'task',
                          if (isIssueLineText(
                            lineAround(widget.controller.text, trigger.start),
                          ))
                            'done',
                          for (final command in shortCommandRegistry.value)
                            command.name,
                        ]
                      : taskCommands.where((c) => c != 'task'))
                if (command.startsWith(trigger.query.toLowerCase())) command,
            ]..sort(
              (a, b) => a == trigger.query
                  ? -1
                  : b == trigger.query
                  ? 1
                  : 0,
            ),
        highlighted: 0,
        loading: false,
      );
      if (_autocomplete.value!.commandItems.isEmpty &&
          _autocomplete.value!.taskItems.isEmpty) {
        _cancelAutocomplete();
      } else {
        _ensureOverlay();
      }
      return;
    }
    final previous = _autocomplete.value;
    final samePosition =
        previous != null &&
        previous.trigger.kind == trigger.kind &&
        previous.trigger.start == trigger.start;
    _autocomplete.value = _AutocompleteState(
      trigger: trigger,
      mentionItems: samePosition
          ? [
              for (final item in previous.mentionItems)
                if (!item.create)
                  item
                else
                  MentionSuggestion(
                    id: trigger.query,
                    title: trigger.query,
                    noteKind: item.noteKind,
                    subtitle: item.subtitle,
                    create: true,
                  ),
            ]
          : const [],
      commandItems: const [],
      highlighted: samePosition ? previous.highlighted : 0,
      loading: true,
    );
    _ensureOverlay();
    _debounce?.cancel();
    _debounce = Timer(
      _defaultAutocompleteDebounce,
      () => _runMentionQuery(trigger),
    );
  }

  @override
  void didUpdateWidget(AnthorumRichEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_window != null &&
        !identical(oldWidget.controller, widget.controller)) {
      _window!.dispose();
      _attachWindow();
    }
    if (widget.revealQuery != oldWidget.revealQuery ||
        widget.revealOffset != oldWidget.revealOffset ||
        widget.revealGeneration != oldWidget.revealGeneration) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _revealSearchMatch());
    }
  }

  void _attachWindow() {
    final window = AnthorumWindowController(widget.controller);
    _window = window;
    _renderedWindowStart = window.start;
    window.windowRevision.addListener(_windowMoved);
  }

  RenderEditable? _windowEditable() =>
      _editableIn(_windowFieldKey.currentContext);

  RenderEditable? _editableIn(BuildContext? context) {
    RenderEditable? found;
    void visit(Element element) {
      if (found != null) return;
      final render = element.renderObject;
      if (render is RenderEditable) {
        found = render;
        return;
      }
      element.visitChildren(visit);
    }

    if (context is Element) visit(context);
    return found;
  }

  /// Keeps the text under the viewport still when lines move between the
  /// window and the static text above it (the window is the scroll centre).
  void _windowMoved() {
    final window = _window!;
    final oldStart = _renderedWindowStart;
    final newStart = window.start;
    _renderedWindowStart = newStart;
    if (!debugWindowScrollCompensation) return;
    if (!_windowScroll.hasClients || oldStart == newStart) return;
    final offset = _windowScroll.offset;
    if (newStart > oldStart) {
      // Lines [oldStart, newStart) left the top of the old window: measure
      // them there before the field shows the new text.
      final editable = _windowEditable();
      final moved = newStart - oldStart;
      if (editable == null || moved > editable.plainText.length) return;
      final height = editable
          .getLocalRectForCaret(TextPosition(offset: moved))
          .top;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_windowScroll.hasClients) _windowScroll.jumpTo(offset - height);
      });
    } else {
      // Lines [newStart, oldStart) joined the top of the window.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final editable = _windowEditable();
        final moved = oldStart - newStart;
        if (editable == null ||
            !_windowScroll.hasClients ||
            moved > editable.plainText.length) {
          return;
        }
        final height = editable
            .getLocalRectForCaret(TextPosition(offset: moved))
            .top;
        _windowScroll.jumpTo(offset + height);
      });
    }
  }

  @override
  void dispose() {
    _dragScroll.dispose();
    _caretOnTable.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _autocomplete.removeListener(_schedulePopupLayout);
    _invalidateMentionQuery();
    _taskMenu.remove();
    _taskScroll.dispose();
    _windowScroll.dispose();
    _window?.dispose();
    _debounce?.cancel();
    _revealTimer?.cancel();
    _removeOverlay();
    widget.controller.removeListener(_handleControllerChanged);
    focusNode.removeListener(_focusChanged);
    widget.controller.onAutocompleteEnter = null;
    _dateInput.dispose();
    _dateFocus.dispose();
    // The next page's editor may have the same focus node already: its keys
    // stay.
    if (focusNode.onKeyEvent == _handleKey) focusNode.onKeyEvent = null;
    if (widget.focusNode == null) focusNode.dispose();
    super.dispose();
  }

  void _selectAll(EditableTextState state) {
    final window = _window;
    if (window == null) {
      state.selectAll(SelectionChangedCause.toolbar);
      return;
    }
    // The field holds only a window: select the whole document instead.
    widget.controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.controller.text.length,
    );
  }

  Map<String, ProcessingJob> _failedArticleJobs() {
    final jobs = widget.processingJobs;
    if (jobs == null || widget.notePath == null) return {};
    final byUrl = <String, ProcessingJob>{};
    for (final job in jobs.jobs) {
      if (job.kind == 'articles' &&
          job.failed &&
          job.text('origin') == widget.notePath &&
          job.text('url') != null) {
        byUrl.putIfAbsent(job.text('url')!, () => job);
      }
    }
    if (byUrl.isEmpty) return {};
    final result = <String, ProcessingJob>{};
    for (final block in widget.controller.document.blocks) {
      if (block.style != AnthorumBlockStyle.paragraph ||
          block.parts.any((p) => p.isAtom)) {
        continue;
      }
      final text = block.visibleText.trim();
      if (RegExp(r'^https?://[^\s]+$').hasMatch(text) && byUrl[text] != null) {
        result[block.id] = byUrl[text]!;
      }
    }
    return result;
  }

  Widget _field(
    TextEditingController controller,
    TextStyle? textStyle, {
    required bool expands,
  }) {
    // Room for what is drawn under the last block.
    double bottom() {
      final rich = widget.controller;
      final last = rich.document.blocks.lastOrNull?.id;
      return math.max(
        kEditorInset,
        (rich.taskStripHeights[last] ?? 0) +
            (rich.failedArticleStripHeights[last] ?? 0),
      );
    }

    return ValueListenableBuilder<bool>(
      valueListenable: _caretOnTable,
      builder: (context, hideCaret, _) => Listener(
        onPointerDown: _editorPointerDown,
        onPointerUp: _editorPointerUp,
        onPointerCancel: _editorPointerUp,
        child: Semantics(
          label: 'Page text',
          child: TextField(
            readOnly: widget.readOnly,
            keyboardType: _selectOnly
                ? TextInputType.none
                : TextInputType.multiline,
            // On a table the caret would sit mid-height at its edge: hide it there.
            cursorColor: hideCaret ? const Color(0x00000000) : null,
            key: const Key('rich-journal-editor'),
            controller: controller,
            scrollController: _taskScroll,
            // Inside a page the page scrolls, never the field.
            scrollPhysics: _inPage
                ? const NeverScrollableScrollPhysics()
                : null,
            focusNode: focusNode,
            expands: expands,
            // A short day still offers a few lines to tap into.
            minLines: _inPage ? 3 : null,
            maxLines: null,
            textAlignVertical: TextAlignVertical.top,
            style: textStyle,
            // Without this, TextField forces every line box to the strut
            // height and tall WidgetSpans (inline images) paint over the
            // neighbouring lines; non-forced strut keeps it as a minimum.
            strutStyle: textStyle == null
                ? null
                : StrutStyle.fromTextStyle(textStyle, forceStrutHeight: false),
            decoration: expands || _inPage
                ? InputDecoration(
                    hintText: widget.hintText,
                    contentPadding: const EdgeInsets.all(
                      kEditorInset,
                    ).copyWith(bottom: bottom()),
                  )
                // The windowed field has no decorator: InputDecorator asks for a
                // dry baseline, a second full text layout on every keystroke
                // (P12). Its hint is painted by _windowedField instead.
                : controller is AnthorumWindowController
                ? null
                : InputDecoration.collapsed(
                    hintText: widget.controller.text.isEmpty
                        ? widget.hintText
                        : null,
                  ),
            onTap: _editorTapped,
            onTapOutside: (_) => focusNode.unfocus(),
            contextMenuBuilder: (context, state) {
              final doc = widget.controller.document;
              final offset = widget.controller.selection.baseOffset;
              final ranges = doc._ranges;
              final hit = ranges
                  .where((r) => offset >= r.start && offset <= r.end)
                  .firstOrNull;
              VoidCallback? action;
              VoidCallback? close;
              if (hit != null &&
                  (widget.issueAction != null ||
                      widget.closeIssueAction != null)) {
                var line = '\n'.allMatches(doc.prefix).length + 1;
                for (var i = 0; i < hit.index; i++) {
                  final block = doc.blocks[i];
                  line += '\n'
                      .allMatches(
                        block.dirty
                            ? _serializeBlock(block)
                            : block.originalSource,
                      )
                      .length;
                  line += '\n'
                      .allMatches(
                        block.separator.isEmpty ? '\n\n' : block.separator,
                      )
                      .length;
                }
                line += '\n'
                    .allMatches(
                      doc.blocks[hit.index].visibleText.substring(
                        0,
                        offset - hit.start,
                      ),
                    )
                    .length;
                action = widget.issueAction?.call(line);
                close = widget.closeIssueAction?.call(line);
              }
              return TextFieldTapRegion(
                child: AdaptiveTextSelectionToolbar.buttonItems(
                  anchors: state.contextMenuAnchors,
                  buttonItems: [
                    if (action != null)
                      ContextMenuButtonItem(
                        label: 'Send to GitHub',
                        onPressed: () {
                          state.hideToolbar();
                          action!();
                        },
                      ),
                    if (close != null)
                      ContextMenuButtonItem(
                        label: 'Close on GitHub',
                        onPressed: () {
                          state.hideToolbar();
                          close!();
                        },
                      ),
                    if (widget.controller.selectedPlainLines case final lines?)
                      ContextMenuButtonItem(
                        label: 'Make table',
                        onPressed: () async {
                          state.hideToolbar();
                          final table = await showToTableSheet(context, lines);
                          if (table != null) {
                            widget.controller.convertSelectionToTable(
                              source: table,
                            );
                          }
                        },
                      ),
                    if (!widget.controller.selection.isCollapsed)
                      ContextMenuButtonItem(
                        type: ContextMenuButtonType.copy,
                        onPressed: () {
                          state.hideToolbar();
                          widget.controller.copySelection();
                        },
                      ),
                    if (!widget.controller.selection.isCollapsed)
                      ContextMenuButtonItem(
                        type: ContextMenuButtonType.cut,
                        onPressed: () {
                          state.hideToolbar();
                          widget.controller.cutSelection();
                        },
                      ),
                    ContextMenuButtonItem(
                      type: ContextMenuButtonType.paste,
                      onPressed: () {
                        state.hideToolbar();
                        widget.controller.paste();
                      },
                    ),
                    ContextMenuButtonItem(
                      type: ContextMenuButtonType.selectAll,
                      onPressed: () {
                        _selectAll(state);
                      },
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  /// Static text above and below a bounded editing window (P12k): 20-line
  /// chunks laid out once; only the window's lines are re-laid out per edit.
  Widget _windowedField(TextStyle? textStyle) {
    final window = _window!;
    final strut = textStyle == null
        ? null
        : StrutStyle.fromTextStyle(textStyle, forceStrutHeight: false);
    Widget chunk(BuildContext context, int start, int end) => _StaticChunk(
      span: widget.controller.rangeSpan(
        context,
        textStyle,
        start: start,
        end: end,
        withComposing: false,
      ),
      strutStyle: strut,
      onTapOffset: (offset) {
        window.placeCaret((start + offset).clamp(start, end));
        focusNode.requestFocus();
      },
    );
    return Actions(
      actions: {
        // The field holds only a window: select-all means the document.
        SelectAllTextIntent: CallbackAction<SelectAllTextIntent>(
          onInvoke: (_) {
            widget.controller.selection = TextSelection(
              baseOffset: 0,
              extentOffset: widget.controller.text.length,
            );
            return null;
          },
        ),
      },
      child: ValueListenableBuilder<int>(
        valueListenable: window.windowRevision,
        builder: (context, _, _) {
          final text = widget.controller.text;
          // Window edges are unit breaks: a line end, or a space inside a
          // long line. A chunk drops its final line break only; the next
          // widget starts on its own line anyway.
          int chunkEnd(int end) =>
              end > 0 && text.codeUnitAt(end - 1) == 0x0A ? end - 1 : end;
          // Line starts of the chunks before the window, and of the chunks
          // after it relative to window.end (stable while typing inside).
          final before = _chunkStarts(text, 0, window.start);
          final afterBase = window.end;
          final afterFrom =
              afterBase < text.length && text.codeUnitAt(afterBase) == 0x0A
              ? afterBase + 1
              : afterBase;
          final after = afterFrom < text.length
              ? _chunkStarts(
                  text,
                  afterFrom,
                  text.length,
                ).map((offset) => offset - afterBase).toList()
              : const <int>[];
          // The window is the scroll centre: it is always built (so the
          // field exists for the IME) and static text above it grows upwards.
          return CustomScrollView(
            controller: _windowScroll,
            center: const ValueKey('editing-window'),
            slivers: [
              if (widget.above case final above?)
                SliverToBoxAdapter(child: above),
              const SliverToBoxAdapter(child: SizedBox(height: kEditorInset)),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: kEditorInset),
                sliver: SliverList.builder(
                  itemCount: before.length,
                  // Built from the window upwards: item 0 is the last chunk.
                  // Stable keys: re-centring shifts indices, not content;
                  // reuse chunks by offset.
                  findChildIndexCallback: (key) {
                    if (key is! ValueKey<int>) return null;
                    final at = before.indexOf(key.value);
                    return at < 0 ? null : before.length - 1 - at;
                  },
                  itemBuilder: (context, i) {
                    final at = before.length - 1 - i;
                    return KeyedSubtree(
                      key: ValueKey<int>(before[at]),
                      child: chunk(
                        context,
                        before[at],
                        chunkEnd(
                          at + 1 < before.length
                              ? before[at + 1]
                              : window.start,
                        ),
                      ),
                    );
                  },
                ),
              ),
              SliverPadding(
                key: const ValueKey('editing-window'),
                padding: const EdgeInsets.symmetric(horizontal: kEditorInset),
                sliver: SliverToBoxAdapter(
                  child: KeyedSubtree(
                    key: _windowFieldKey,
                    child: Stack(
                      children: [
                        _field(window, textStyle, expands: false),
                        ListenableBuilder(
                          listenable: window,
                          builder: (context, _) => window.main.text.isEmpty
                              ? IgnorePointer(
                                  child: Text(
                                    widget.hintText,
                                    style: textStyle?.copyWith(
                                      color: Theme.of(context).hintColor,
                                    ),
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: kEditorInset),
                sliver: SliverList.builder(
                  itemCount: after.length,
                  // Stable keys: reuse the "after" chunks by their negative
                  // offset so they survive re-centre shifts.
                  findChildIndexCallback: (key) {
                    if (key is! ValueKey<int>) return null;
                    final at = after.indexOf(-1 - key.value);
                    return at < 0 ? null : at;
                  },
                  itemBuilder: (context, i) {
                    final base = window.end;
                    final length = widget.controller.text.length;
                    return KeyedSubtree(
                      key: ValueKey<int>(-1 - after[i]),
                      child: chunk(
                        context,
                        base + after[i],
                        i + 1 < after.length
                            ? chunkEnd(base + after[i + 1])
                            : length,
                      ),
                    );
                  },
                ),
              ),
              if (widget.below case final below?)
                ...below
              else
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    // The text field above has the name; this is empty room.
                    excludeFromSemantics: true,
                    onTap: () {
                      window.placeCaret(widget.controller.text.length);
                      focusNode.requestFocus();
                    },
                    child: const SizedBox(height: kEditorInset),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  RelativeRect _menuPositionBelow(BuildContext context, GlobalKey key) {
    final button = key.currentContext!.findRenderObject()! as RenderBox;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final topLeft = button.localToGlobal(Offset.zero, ancestor: overlay);
    final bottomRight = button.localToGlobal(
      button.size.bottomRight(Offset.zero),
      ancestor: overlay,
    );
    return RelativeRect.fromRect(
      Rect.fromPoints(topLeft, bottomRight),
      Offset.zero & overlay.size,
    );
  }

  /// The formatting tools that do not fit the dock row: one menu below the
  /// More button, each with its icon and, where it has one, its shortcut.
  Future<void> _showMoreFormatting(BuildContext context) async {
    final c = widget.controller;
    // The dock folds away while a menu has focus, so take the anchor now
    // and open any follow-up menu from the editor's own context.
    final anchor = _menuPositionBelow(context, _moreButtonKey);
    final tools = <(String, String, IconData, VoidCallback?)>[
      ('redo', 'Redo', Icons.redo, c.canRedo ? c.redo : null),
      if (!isDesktopTarget())
        ('italic', 'Italic', Icons.format_italic, c.toggleItalic),
      ('heading', 'Heading level…', Icons.title, null),
      (
        'underline',
        _withShortcut('Underline', 'U'),
        Icons.format_underline,
        c.toggleUnderline,
      ),
      ('strike', 'Strikethrough', Icons.format_strikethrough, c.toggleStrike),
      ('mono', 'Monospace', Icons.code, c.toggleMono),
      ('highlight', 'Highlight', Icons.border_color, c.toggleHighlight),
      ('colors', 'Highlight color…', Icons.palette_outlined, null),
      (
        'numbered',
        'Numbered list',
        Icons.format_list_numbered,
        c.setNumberedList,
      ),
      if (isDesktopTarget()) ...[
        ('indent', 'Indent (Tab)', Icons.format_indent_increase, c.indentLine),
        (
          'outdent',
          'Outdent (Shift+Tab)',
          Icons.format_indent_decrease,
          c.outdentLine,
        ),
      ],
      ('clear', 'Clear formatting', Icons.format_clear, c.clearFormatting),
    ];
    final picked = await showMenu<String>(
      context: context,
      position: anchor,
      items: [
        for (final (id, label, icon, action) in tools)
          PopupMenuItem(
            key: Key('dock-more-$id'),
            value: id,
            enabled: action != null || id == 'heading' || id == 'colors',
            child: Row(
              children: [
                Icon(icon, size: kIconSmall),
                const SizedBox(width: kSpace12),
                Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
              ],
            ),
          ),
      ],
    );
    if (!mounted || picked == null) {
      if (mounted) focusNode.requestFocus();
      return;
    }
    switch (picked) {
      case 'heading':
        await _showHeadingMenu(this.context, position: anchor);
      case 'colors':
        await _showHighlightMenu(this.context, position: anchor);
      default:
        for (final (id, _, _, action) in tools) {
          if (id == picked) action?.call();
        }
        focusNode.requestFocus();
    }
  }

  Future<void> _showHeadingMenu(
    BuildContext context, {
    RelativeRect? position,
  }) async {
    final level = await showMenu<int>(
      context: context,
      position: position ?? _menuPositionBelow(context, _headingButtonKey),
      items: [
        if (position != null)
          const PopupMenuItem(value: 1, child: Text('Heading 1')),
        const PopupMenuItem(value: 2, child: Text('Heading 2')),
        PopupMenuItem(value: 3, child: Text('Heading 3')),
        PopupMenuItem(value: 4, child: Text('Heading 4')),
      ],
    );
    if (level != null) widget.controller.setHeading(level: level);
    if (mounted) focusNode.requestFocus();
  }

  // Built from kHighlightChoices — the single source of truth shared with the
  // Magic/slash colour picker — so this menu and that one can never drift.
  Future<void> _showHighlightMenu(
    BuildContext context, {
    required RelativeRect position,
  }) async {
    final fill = await showMenu<String>(
      context: context,
      position: position,
      items: [
        for (final (choiceFill, label) in kHighlightChoices)
          PopupMenuItem(
            value: choiceFill,
            child: Row(
              children: [
                Container(
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(
                    color: highlightSwatchColor(choiceFill),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Theme.of(context).colorScheme.outline,
                    ),
                  ),
                ),
                const SizedBox(width: kSpace12),
                Text(label),
              ],
            ),
          ),
      ],
    );
    if (fill != null) {
      // Same three-way contract as applyMagic's MagicAction.highlight case:
      // '' is Typst's default fill, kHighlightNone clears it, anything else
      // is a verbatim fill expression.
      widget.controller.setHighlight(fill == kHighlightNone ? null : fill);
    }
    if (mounted) focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final textStyle = Theme.of(
      context,
    ).textTheme.bodyLarge?.copyWith(height: 1.55);
    return Column(
      children: [
        Expanded(
          child: ReadingWidth(
            child: NotificationListener<ScrollNotification>(
              onNotification: (_) {
                _overlayEntry?.markNeedsBuild();
                return false;
              },
              child: LayoutBuilder(
                builder: (context, constraints) {
                  widget.controller.imageContentWidth =
                      constraints.maxWidth - (_window == null ? 36 : 0);
                  widget.controller.lineWidth =
                      constraints.maxWidth - 2 * kEditorInset;
                  Widget editorBody() => ListenableBuilder(
                    listenable: Listenable.merge([
                      widget.controller,
                      widget.processingJobs,
                    ]),
                    builder: (context, _) {
                      final failedJobs = _failedArticleJobs();
                      widget.controller.failedArticleStripHeights.removeWhere(
                        (id, _) => !failedJobs.containsKey(id),
                      );
                      final field = SizedBox(
                        key: _editorKey,
                        child: _window == null
                            ? _field(
                                widget.controller,
                                textStyle,
                                expands: !_inPage,
                              )
                            : _windowedField(textStyle),
                      );
                      return Stack(
                        clipBehavior: Clip.hardEdge,
                        children: [
                          if (_inPage) field else Positioned.fill(child: field),
                          Positioned.fill(
                            child: Flow(
                              delegate: _TaskStripFlow(
                                controller: widget.controller,
                                failedJobs: failedJobs,
                                window: _window,
                                editable: () =>
                                    _editableIn(_editorKey.currentContext),
                                origin: () =>
                                    _editorKey.currentContext
                                            ?.findRenderObject()
                                        as RenderBox?,
                                repaint: Listenable.merge([
                                  widget.controller,
                                  _taskScroll,
                                ]),
                              ),
                              children: [
                                for (final range
                                    in widget.controller.document._ranges)
                                  if (widget
                                          .controller
                                          .document
                                          .blocks[range.index]
                                          .style ==
                                      AnthorumBlockStyle.taskLine) ...[
                                    Semantics(
                                      label: 'Task status',
                                      button: true,
                                      child: GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onTap: () =>
                                            widget.controller.toggleTask(
                                              widget
                                                  .controller
                                                  .document
                                                  .blocks[range.index]
                                                  .id,
                                            ),
                                        onLongPress: () =>
                                            _showTaskStatus(range.index),
                                        child: const SizedBox(
                                          width: 24,
                                          height: 24,
                                        ),
                                      ),
                                    ),
                                    if (_taskHasStrip(
                                      widget.controller.document.blocks[range
                                          .index],
                                    ))
                                      TaskChipStrip(
                                        task: taskFromSource(
                                          widget.controller.document.sourceFor(
                                            widget
                                                .controller
                                                .document
                                                .blocks[range.index]
                                                .id,
                                          ),
                                        ),
                                        onCommand: (command) =>
                                            _openTaskChip(range.index, command),
                                      ),
                                  ] else if (failedJobs[widget
                                          .controller
                                          .document
                                          .blocks[range.index]
                                          .id]
                                      case final job?)
                                    FailedArticleRow(
                                      jobs: widget.processingJobs!,
                                      job: job,
                                    ),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  );
                  final editor = ValueListenableBuilder<FoldStore?>(
                    valueListenable: FoldStore.current,
                    builder: (context, store, _) => store == null
                        ? editorBody()
                        : ListenableBuilder(
                            listenable: store,
                            builder: (context, _) => editorBody(),
                          ),
                  );
                  if (!_inPage) return editor;
                  return CustomScrollView(
                    key: _pageKey,
                    controller: widget.pageScroll,
                    slivers: [
                      if (widget.above case final above?)
                        SliverToBoxAdapter(child: above),
                      SliverToBoxAdapter(child: editor),
                      ...widget.below!,
                    ],
                  );
                },
              ),
            ),
          ),
        ),
        ListenableBuilder(
          listenable: widget.controller,
          builder: (context, _) {
            final fence = _mermaidFenceAtCaret();
            return AnimatedSize(
              duration: kMotionDock,
              curve: kEasingStandardDecelerate,
              alignment: Alignment.topCenter,
              child: fence == null
                  ? const SizedBox(width: double.infinity, height: 0)
                  : Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: kSpace8,
                        ),
                        child: TextButton.icon(
                          key: const Key('mermaid-convert'),
                          onPressed: () => _convertMermaid(fence),
                          icon: const Icon(Icons.account_tree),
                          label: const Text('Convert to whiteboard'),
                        ),
                      ),
                    ),
            );
          },
        ),
        // AnimatedSize slides the dock open/closed instead of snapping the
        // text field by 48px on every focus change. In flow on purpose:
        // overlaying would cover the last line of text.
        AnimatedSize(
          duration: kMotionDock,
          curve: kEasingStandardDecelerate,
          alignment: Alignment.topCenter,
          child: !focusNode.hasFocus || widget.readOnly
              ? const SizedBox(width: double.infinity, height: 0)
              : TextFieldTapRegion(
                  child: SafeArea(
                    top: false,
                    child: SizedBox(
                      height: 48,
                      // every dock button is a full 48 dp target; Material 3's
                      // 40 dp default left the narrow ones (the heading arrow)
                      // under the touch minimum (persona night N-015)
                      child: IconButtonTheme(
                        data: IconButtonThemeData(
                          style: IconButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
                        ),
                        child: ListenableBuilder(
                          listenable: widget.controller,
                          builder: (context, _) => Row(
                            children: [
                              IconButton(
                                tooltip: 'Add to page',
                                onPressed: () async {
                                  try {
                                    await widget.onInsert();
                                  } finally {
                                    if (mounted) focusNode.requestFocus();
                                  }
                                },
                                icon: const Icon(Icons.add_circle_outline),
                              ),
                              Expanded(
                                child: ListView(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: kSpace8,
                                  ),
                                  scrollDirection: Axis.horizontal,
                                  children: [
                                    IconButton(
                                      tooltip: 'Undo',
                                      onPressed: widget.controller.canUndo
                                          ? widget.controller.undo
                                          : null,
                                      icon: const Icon(Icons.undo),
                                    ),
                                    // About five tools in the row, the rest
                                    // under More (desktop persona round
                                    // 2026-12-17: 14-18 buttons in one row).
                                    // Phones keep Indent and Outdent in the
                                    // row: no Tab key there (W48.15).
                                    if (!isDesktopTarget())
                                      for (final (tip, press, icon)
                                          in <(String, VoidCallback, IconData)>[
                                            (
                                              'Indent',
                                              widget.controller.indentLine,
                                              Icons.format_indent_increase,
                                            ),
                                            (
                                              'Outdent',
                                              widget.controller.outdentLine,
                                              Icons.format_indent_decrease,
                                            ),
                                          ])
                                        IconButton(
                                          tooltip: tip,
                                          onPressed: press,
                                          icon: Icon(icon),
                                        ),
                                    if (isDesktopTarget())
                                      IconButton(
                                        key: _headingButtonKey,
                                        tooltip: 'Heading 1',
                                        onPressed: widget.controller.setHeading,
                                        onLongPress: () =>
                                            _showHeadingMenu(context),
                                        icon: Text(
                                          'H1',
                                          style: Theme.of(
                                            context,
                                          ).textTheme.titleMedium,
                                        ),
                                      ),
                                    for (final (tip, press, icon)
                                        in <(String, VoidCallback, IconData)>[
                                          (
                                            _withShortcut('Bold', 'B'),
                                            widget.controller.toggleBold,
                                            Icons.format_bold,
                                          ),
                                          if (isDesktopTarget())
                                            (
                                              _withShortcut('Italic', 'I'),
                                              widget.controller.toggleItalic,
                                              Icons.format_italic,
                                            ),
                                          (
                                            'Bulleted list',
                                            widget.controller.setBulletList,
                                            Icons.format_list_bulleted,
                                          ),
                                        ])
                                      IconButton(
                                        tooltip: tip,
                                        isSelected: switch (icon) {
                                          Icons.format_bold =>
                                            widget.controller.boldOn,
                                          Icons.format_italic =>
                                            widget.controller.italicOn,
                                          _ => null,
                                        },
                                        onPressed: press,
                                        icon: Icon(icon),
                                      ),
                                    IconButton(
                                      key: _moreButtonKey,
                                      tooltip: 'More formatting',
                                      onPressed: () =>
                                          _showMoreFormatting(context),
                                      icon: const Icon(AppIcons.overflow),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

/// On a wide window (a desktop) the note keeps a reading width: lines of 80
/// to 100 characters instead of the whole window (desktop round 2026-12-17,
/// D2-WIDE). Narrower than [_readingWidth], nothing changes.
const _readingWidth = 820.0;

class ReadingWidth extends StatelessWidget {
  const ReadingWidth({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: _readingWidth),
      child: child,
    ),
  );
}

/// A toolbar tooltip with its keyboard shortcut on a desktop: "Bold (Ctrl+B)",
/// "Bold (⌘B)" on a Mac; the plain name on a phone.
String _withShortcut(String name, String key) {
  if (!isDesktopTarget()) return name;
  return defaultTargetPlatform == TargetPlatform.macOS
      ? '$name (⌘$key)'
      : '$name (Ctrl+$key)';
}
