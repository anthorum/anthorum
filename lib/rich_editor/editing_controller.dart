part of '../rich_editor.dart';

class RichEditorSyntaxError implements Exception {
  const RichEditorSyntaxError(this.line);
  final int line;

  @override
  String toString() => 'Syntax error at line $line';
}

int? _richSyntaxErrorLine(String source) {
  // Detect known task corruption and unclosed Typst calls.
  final pattern = RegExp(
    r'text\s*:\s*"(?:\\.|[^"\\])*#(?:tylog|anthorum)\.ref-note\s*\(\s*"',
  );
  for (final block in parseControlledTypst(source).blocks) {
    if (block.kind == ControlledBlockKind.table) {
      final start = block.source.indexOf('#table(');
      if (start >= 0 && inlineCallEnd(block.source, start) == null) {
        return '\n'
                .allMatches(source.substring(0, block.start + start))
                .length +
            1;
      }
    }
    if (block.kind != ControlledBlockKind.task) continue;
    final match = pattern.firstMatch(block.source);
    if (match == null) {
      final start = indexOfHelperCall(block.source, 'task');
      if (start >= 0 && inlineCallEnd(block.source, start) == null) {
        final offset = block.start + start;
        return '\n'.allMatches(source.substring(0, offset)).length + 1;
      }
      continue;
    }
    final offset =
        block.start +
        match.start +
        indexOfHelperCall(match.group(0)!, 'ref-note');
    return '\n'.allMatches(source.substring(0, offset)).length + 1;
  }
  final blocks = parseControlledTypst(source).blocks;
  if (blocks.isEmpty) return null;
  for (var i = blocks.first.start; i < source.length; i++) {
    if (source[i] == r'\') {
      i++;
    } else if (source.startsWith('//', i)) {
      final end = source.indexOf('\n', i + 2);
      i = end < 0 ? source.length : end;
    } else if (source.startsWith('/*', i)) {
      final end = source.indexOf('*/', i + 2);
      i = end < 0 ? source.length : end + 1;
    } else if (source[i] == '`') {
      var end = i;
      while (end < source.length && source[end] == '`') {
        end++;
      }
      final close = source.indexOf(source.substring(i, end), end);
      i = close < 0 ? source.length : close + end - i - 1;
    } else if (source[i] == '#') {
      final end = inlineCallEnd(source, i);
      if (end != null) {
        i = end - 1;
      } else {
        final name = RegExp(
          r'#[A-Za-z][A-Za-z0-9_-]*(?:\.[A-Za-z][A-Za-z0-9_-]*)*',
        ).matchAsPrefix(source, i);
        if (name != null &&
            name.end < source.length &&
            (source[name.end] == '(' || source[name.end] == '[')) {
          return '\n'.allMatches(source.substring(0, i)).length + 1;
        }
      }
    }
  }
  return null;
}

class AnthorumEditingController extends TextEditingController {
  AnthorumEditingController({
    required String source,
    required ValueChanged<String> onSourceChanged,
    required ValueChanged<Object> onError,
    required ValueChanged<String> onProtectedTap,
    ValueChanged<String>? onProtectedLongPress,
    Future<String> Function(String text)? nextTaskId,
    Future<void> Function(String taskId)? beforeTaskDoing,
    Future<Uint8List?> Function(String path)? imageResolver,
    String? Function(String target)? resolveKind,
    Future<String> Function(String path, Uint8List bytes)? imageWriter,
    String? foldScope,
    String? Function(String assetPath)? attachmentLabel,
  }) : this._(
         source,
         onSourceChanged,
         onError,
         onProtectedTap,
         onProtectedLongPress,
         imageResolver,
         resolveKind,
         imageWriter,
         nextTaskId,
         beforeTaskDoing,
         foldScope,
         attachmentLabel,
       );

  AnthorumEditingController._(
    String source,
    this.onSourceChanged,
    this.onError,
    this.onProtectedTap,
    this.onProtectedLongPress,
    this.imageResolver,
    this.resolveKind,
    this.imageWriter,
    this.nextTaskId,
    this.beforeTaskDoing,
    this.foldScope,
    this.attachmentLabel,
  ) : document = AnthorumDocument.parse(source),
      _syntaxErrorLine = _richSyntaxErrorLine(source),
      super() {
    text = document.visibleText;
    _lastValue = value;
    addListener(_handleValue);
  }

  final Future<String> Function(String text)? nextTaskId;
  final Future<void> Function(String taskId)? beforeTaskDoing;
  final Set<AnthorumBlock> _pendingTasks = {};
  TextEditingValue Function(TextEditingValue)? _rebaseTaskIme;

  VoidCallback? onAutocompleteEnter;

  /// Edits one table cell in place; null turns inline table editing off.
  void Function(String id, int row, int column)? onTableCellTap;

  /// Whether tables start locked: null means no inline editing (and no lock
  /// icon), false starts them unlocked (daily notes). The icon flips one table.
  bool? Function() tablesLockedByDefault = () => null;
  final Set<String> _flippedTableLocks = {};

  /// Whether the collapsed caret touches an inline table, which the editor
  /// draws as one placeholder character (so the caret lands mid-table).
  bool get caretOnInlineTable {
    final caret = selection;
    if (!caret.isValid || !caret.isCollapsed) return false;
    final ranges = document.blockRanges;
    for (var i = 0; i < ranges.length; i++) {
      final block = document.blocks[i];
      if (caret.baseOffset < ranges[i].start) return false;
      if (caret.baseOffset > ranges[i].end || !block.isProtected) continue;
      if (_inlineTableCells(block.originalSource) != null) return true;
    }
    return false;
  }

  void toggleTableLock(String id) {
    if (!_flippedTableLocks.remove(id)) _flippedTableLocks.add(id);
    notifyListeners();
  }

  AnthorumDocument document;
  final ValueChanged<String> onSourceChanged;
  final ValueChanged<Object> onError;

  /// Where the last error passed to [onError] came from, for the app log:
  /// a snack can't hold a stack, and without one a range error in an edit
  /// can't be traced (desktop persona round, 2026-12-17).
  StackTrace? lastErrorStack;
  final ValueChanged<String> onProtectedTap;
  final ValueChanged<String>? onProtectedLongPress;

  /// Resolves a `#tylog.ref-note("target")` reference to the target note's
  /// `kind` (person/place/project/…) so the chip shows a matching icon. Null
  /// (no vault index) falls back to a generic note icon.
  final String? Function(String target)? resolveKind;

  /// Optional chip label for a `#tylog.attachment` atom, by asset path.
  final String? Function(String assetPath)? attachmentLabel;

  /// Resolves a vault-relative asset path to its bytes so `#image(...)` atoms
  /// render as real pictures. Null (e.g. read-only previews without a vault)
  /// keeps the old path chip.
  final Future<Uint8List?> Function(String path)? imageResolver;
  final Future<String> Function(String path, Uint8List bytes)? imageWriter;
  String? foldScope;
  final Map<String, Future<Uint8List?>> _imageCache = {};
  double? imageContentWidth;

  /// Width of a text line in the editor (inside its insets, in both the
  /// whole-document and the windowed field). Lets an inline chip wrap in
  /// the room left on its line. Falls back to [imageContentWidth].
  double? lineWidth;

  /// Renders an audio attachment as a player card; set once by the app shell.
  /// Null keeps the plain chip (tests, read-only previews).
  static Widget Function(String assetPath, String label)? audioBuilder;

  /// Cached bytes for [path] — loaded at most once per note so a rebuild on
  /// every keystroke doesn't re-hit SAF/disk.
  Future<Uint8List?> imageBytes(String path) => imageResolver == null
      ? Future.value(null)
      : _imageCache.putIfAbsent(path, () => imageResolver!(path));
  final List<_Snapshot> _undo = [];
  final List<_Snapshot> _redo = [];

  /// Changes of other devices since the oldest step in [_undo] and [_redo]:
  /// a step from before one takes it in when it comes back.
  final List<({String before, String now})> _taken = [];
  static _RichClipboard? _richClipboard;
  final Map<int, TapGestureRecognizer> _foldRecognizers = {};

  /// Read-mode link recognizers by atom id (links render as wrapping text).
  final Map<String, TapGestureRecognizer> _linkRecognizers = {};
  late TextEditingValue _lastValue;
  _Snapshot? _compositionStart;
  bool _updating = false;

  /// Chip text of an atom; [attachmentLabel] may override attachment chips.
  /// The `#let` lines of this note whose name the formula [source] uses.
  String mathRules(String source) => [
    for (final block in document.blocks)
      if (block.isProtected && block.originalSource.startsWith('#let '))
        for (final line in block.originalSource.split('\n'))
          if (RegExp(
                r'^#let ([\p{L}_][\p{L}\p{N}_-]*)',
                unicode: true,
              ).firstMatch(line)?[1]
              case final name? when source.contains(name))
            line,
  ].join('\n');

  String _chipLabel(AnthorumInline part) {
    final source = part.source!;
    if (attachmentLabel != null && startsWithHelperCall(source, 'attachment')) {
      final path = RegExp(r'"((?:\\.|[^"])*)"').firstMatch(source)?.group(1);
      final custom = path == null
          ? null
          : attachmentLabel!(unescapeTypstString(path));
      if (custom != null) return custom;
    }
    final label = part.label!;
    // A long note would stand in the middle of its sentence.
    return _isFootnote(part) && label.length > 28
        ? '${label.substring(0, 27).trimRight()}…'
        : label;
  }

  bool _isFootnote(AnthorumInline part) =>
      part.source?.startsWith('#footnote[') ?? false;

  int _footnoteNumber(AnthorumInline mark) {
    var number = 0;
    for (final block in document.blocks) {
      for (final part in block.parts) {
        if (_isFootnote(part)) number++;
        if (identical(part, mark)) return number;
      }
    }
    return number;
  }

  int? _syntaxErrorLine;
  AnthorumInlineStyle _typingStyle = const AnthorumInlineStyle();

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;
  int? get syntaxErrorLine => _syntaxErrorLine;
  bool get isComposing => _isComposing(value);
  String get selectedPlainText =>
      selection.isValid ? document.plainText(selection) : '';
  String protectedSource(String id) => document.sourceFor(id);

  @override
  void dispose() {
    for (final recognizer in _foldRecognizers.values) {
      recognizer.dispose();
    }
    _foldRecognizers.clear();
    for (final recognizer in _linkRecognizers.values) {
      recognizer.dispose();
    }
    _linkRecognizers.clear();
    _pendingTasks.clear();
    onAutocompleteEnter = null;
    super.dispose();
  }

  /// Shows [source], in which another device changed this same note: the
  /// caret, the selection and the word being composed stay where they are.
  void takeSource(String source) {
    var old = value;
    final at = old.selection.extentOffset;
    // An empty line just opened to type on is not in the parsed text, so it
    // is opened again.
    final emptyLine =
        old.selection.isCollapsed &&
        at > 0 &&
        old.text[at - 1] == '\n' &&
        (at == old.text.length || old.text[at] == '\n') &&
        AnthorumDocument.parse(
              document.toSource(validate: false),
            ).visibleText ==
            old.text.replaceRange(at - 1, at, '');
    if (emptyLine) {
      old = TextEditingValue(
        text: old.text.replaceRange(at - 1, at, ''),
        selection: TextSelection.collapsed(offset: at - 1),
      );
    }
    final before = document.toSource(validate: false);
    _load(
      source,
      place: (text) {
        final moved = movedValue(old, text);
        if (!emptyLine) return moved;
        final offset = document.insertNewline(moved.selection.extentOffset);
        return TextEditingValue(
          text: document.visibleText,
          selection: TextSelection.collapsed(offset: offset),
        );
      },
    );
    if (before == source) return;
    final steps = _undo.followedBy(_redo);
    if (steps.isEmpty) {
      _taken.clear();
    } else if (_taken.isNotEmpty &&
        _taken.last.now == before &&
        steps.every((step) => step.taken < _taken.length)) {
      _taken.last = (before: _taken.last.before, now: source);
    } else {
      _taken.add((before: before, now: source));
    }
  }

  /// Shows [source], this same note as a button of the app changed it. Undo
  /// takes the change back in one step.
  void replaceSource(String source, {int Function()? caret}) {
    final before = _snapshot();
    _typingStyle = const AnthorumInlineStyle();
    _load(source, place: (text) => movedValue(before.value, text));
    if (caret != null) {
      value = value.copyWith(
        selection: TextSelection.collapsed(offset: caret()),
      );
    }
    _addUndo(before);
    _redo.clear();
    onSourceChanged(document.toSource());
    notifyListeners();
  }

  /// Hands over the word being composed without ending the composition.
  void handOverComposition() {
    if (!isComposing || _compositionStart == null) return;
    final String source;
    try {
      source = document.toSource();
    } catch (_) {
      _clearComposition(); // Keeps the word or takes it back, as always.
      return;
    }
    onSourceChanged(source);
  }

  /// Shows a page that was just opened, with the caret at its end.
  void loadSource(String source) {
    _undo.clear();
    _redo.clear();
    _taken.clear();
    _load(source);
  }

  /// [place] puts the caret in the visible text of the same note.
  void _load(String source, {TextEditingValue Function(String text)? place}) {
    _updating = true;
    _pendingTasks.clear();
    _rebaseTaskIme = null;
    if (place == null) {
      _imageCache.clear();
      // Bold switched on and not used yet stays with the page it was meant for.
      _typingStyle = const AnthorumInlineStyle();
    }
    searchReveal = null; // offsets belong to the previous note
    document = AnthorumDocument.parse(source);
    _syntaxErrorLine = _richSyntaxErrorLine(source);
    value =
        place?.call(document.visibleText) ??
        TextEditingValue(
          text: document.visibleText,
          selection: TextSelection.collapsed(
            offset: document.visibleText.length,
          ),
        );
    _lastValue = value;
    _compositionStart = null;
    _updating = false;
    notifyListeners();
  }

  void _handleValue() {
    if (_updating) return;
    _unfoldSelection();
    final rebased = _rebaseTaskIme?.call(value);
    if (rebased != null && rebased != value) {
      _updating = true;
      value = rebased;
      _updating = false;
    }
    final next = value;
    if (next.text == _lastValue.text) {
      if (_compositionStart != null && !_isComposing(next)) {
        _commitComposition(next);
        return;
      }
      _lastValue = next;
      _convertTypedTask();
      _convertTypedList();
      return;
    }
    if (_syntaxErrorLine case final int line) {
      _updating = true;
      value = _lastValue;
      _updating = false;
      onError(RichEditorSyntaxError(line));
      return;
    }
    // Keep the undo snapshot lazy; copying the whole document on every
    // keystroke made plain-text editing scale with note size.
    _Snapshot? before;
    _Snapshot snapshotBefore() =>
        before ??= _Snapshot(document.copy(), _lastValue, _taken.length);
    final composing = _isComposing(next);
    if (composing) _compositionStart ??= snapshotBefore();
    try {
      final change = _replacement(_lastValue.text, next.text);
      final pastedList = change.replacement.contains('\n')
          ? _pastedListSource(change.replacement)
          : null;
      if (!composing && _compositionStart == null && pastedList != null) {
        // The value has already changed, so restore the old controller value
        // before _format snapshots it for undo.
        _updating = true;
        value = _lastValue;
        _updating = false;
        final selection = TextSelection(
          baseOffset: change.start,
          extentOffset: change.oldEnd,
        );
        var offset = change.start + change.replacement.length;
        if (_format(
          () => offset = document.insertBlock(selection, pastedList),
          selectionOffset: () => offset,
          quiet: true,
        )) {
          return;
        }
      }
      if (change.replacement == '\n' && change.start == change.oldEnd) {
        final submit = onAutocompleteEnter;
        if (submit != null) {
          _updating = true;
          value = _lastValue.copyWith(composing: TextRange.empty);
          _updating = false;
          submit();
          return;
        }
        snapshotBefore();
        final previousCaret = _lastValue.selection.extentOffset;
        final enterOffset =
            previousCaret >= 0 &&
                next.selection.extentOffset == previousCaret + 1
            ? previousCaret
            : change.start;
        final taskHit = document._blockAt(enterOffset, preferPrevious: true);
        final continueTask =
            taskHit != null &&
            document.blocks[taskHit.index].style ==
                AnthorumBlockStyle.taskLine &&
            document.blocks[taskHit.index].visibleText.substring(2).isNotEmpty;
        final offset = document.insertNewline(enterOffset);
        final delinked = _autolinkEmailAt(enterOffset);
        _updating = true;
        value = TextEditingValue(
          text: document.visibleText,
          selection: TextSelection.collapsed(offset: offset - delinked),
        );
        _lastValue = value;
        _updating = false;
        final source = document.toSource();
        _addUndo(_compositionStart ?? before!);
        _compositionStart = null;
        _redo.clear();
        onSourceChanged(source);
        if (continueTask) unawaited(createTaskLine(imeValue: next));
        return;
      }
      if (change.replacement.isEmpty && change.oldEnd - change.start == 1) {
        // Backspace at the start of a task's text (deleting inside its 2-char
        // status glyph + space prefix) demotes the whole line to a plain paragraph
        // rather than mangling the checkbox glyph.
        final hit = document._blockAt(change.start, preferPrevious: true);
        if (hit != null &&
            document.blocks[hit.index].style == AnthorumBlockStyle.taskLine &&
            change.start - hit.start >= 0 &&
            change.oldEnd - hit.start <= 2) {
          snapshotBefore();
          _rebaseTaskIme = null;
          final offset = document.setBlockStyle(
            hit.start + 2,
            AnthorumBlockStyle.paragraph,
          );
          _updating = true;
          value = TextEditingValue(
            text: document.visibleText,
            selection: TextSelection.collapsed(offset: offset),
          );
          _lastValue = value;
          _updating = false;
          final source = document.toSource();
          _addUndo(_compositionStart ?? before!);
          _compositionStart = null;
          _redo.clear();
          onSourceChanged(source);
          return;
        }
      }
      // Backspace deleting a newline that sits in the inter-block separator (no
      // block owns it) — merge this block into the previous one. Without this
      // the generic replace no-ops on the separator, the visible text doesn't
      // shrink, and the mismatch trips the crossed-protected-node guard and
      // reverts ("Backspace does nothing before a paragraph after a blank line").
      if (change.replacement.isEmpty &&
          change.oldEnd - change.start == 1 &&
          _lastValue.text.codeUnitAt(change.start) == 10) {
        final ranges = document._ranges;
        const mergeable = {
          AnthorumBlockStyle.paragraph,
          AnthorumBlockStyle.bulletList,
          AnthorumBlockStyle.numberedList,
          AnthorumBlockStyle.heading,
        };
        for (var i = 1; i < ranges.length; i++) {
          final gapStart = ranges[i - 1].end;
          final gapEnd = ranges[i].start;
          if (gapEnd <= gapStart ||
              change.start < gapStart ||
              change.oldEnd > gapEnd) {
            continue;
          }
          final prev = document.blocks[i - 1];
          if (prev.style == AnthorumBlockStyle.taskLine &&
              document.blocks[i].style == AnthorumBlockStyle.paragraph &&
              document.blocks[i].visibleText.isEmpty) {
            snapshotBefore();
            prev.separator = document.blocks.removeAt(i).separator;
            _updating = true;
            value = TextEditingValue(
              text: document.visibleText,
              selection: TextSelection.collapsed(offset: gapStart),
            );
            _lastValue = value;
            _updating = false;
            _addUndo(before!);
            _redo.clear();
            onSourceChanged(document.toSource());
            return;
          }
          if (prev.isProtected ||
              document.blocks[i].isProtected ||
              !mergeable.contains(prev.style)) {
            // Boundary backspace that can't merge (next to a protected node or
            // a task line) — consume it as a no-op instead of falling through
            // to the "crossed a protected node" guard, which would revert with
            // an error. The separator char isn't real content, so the model is
            // already correct; just discard the keystroke and keep the caret.
            _updating = true;
            value = TextEditingValue(
              text: _lastValue.text,
              selection: TextSelection.collapsed(offset: gapEnd),
            );
            _lastValue = value;
            _updating = false;
            return;
          }
          snapshotBefore();
          final offset = document.mergeBackward(i);
          _updating = true;
          value = TextEditingValue(
            text: document.visibleText,
            selection: TextSelection.collapsed(offset: offset),
          );
          _lastValue = value;
          _updating = false;
          final source = document.toSource();
          _addUndo(_compositionStart ?? before!);
          _compositionStart = null;
          _redo.clear();
          onSourceChanged(source);
          return;
        }
      }
      if (change.start == change.oldEnd && change.replacement.isNotEmpty) {
        final hit = document._blockAt(change.start, preferPrevious: true);
        if (hit != null &&
            document.blocks[hit.index].isProtected &&
            (change.start == hit.end || change.start == hit.start)) {
          // Typing at the chip's edge: open a paragraph next to the protected
          // node and put the typed text there (before the chip at its leading
          // edge, after it at its trailing edge).
          snapshotBefore();
          final leading = change.start == hit.start;
          final opened = document.insertNewline(change.start);
          // The new paragraph may start after a widened gap, not at the caret.
          final start = leading
              ? document.blockRanges[hit.index].start
              : opened;
          document.replace(
            start,
            start,
            change.replacement,
            insertionStyle: _typingStyle,
          );
          _updating = true;
          value = TextEditingValue(
            text: document.visibleText,
            selection: TextSelection.collapsed(
              offset: start + change.replacement.length,
            ),
          );
          _lastValue = value;
          _updating = false;
          final source = document.toSource();
          _addUndo(_compositionStart ?? before!);
          _compositionStart = null;
          _redo.clear();
          onSourceChanged(source);
          return;
        }
      }
      if (change.start == change.oldEnd && change.replacement.isNotEmpty) {
        final hit = document._blockAt(change.start, preferPrevious: true);
        if (hit != null) {
          final block = document.blocks[hit.index];
          if (block.style == AnthorumBlockStyle.paragraph &&
              block.parts.length == 1 &&
              block.parts.single.isAtom &&
              _imageLayout(block.parts.single.source!) != null &&
              (change.start == hit.start || change.start == hit.end)) {
            snapshotBefore();
            final leading = change.start == hit.start;
            final paragraph = _newParagraph(
              '',
              DateTime.now().microsecondsSinceEpoch,
              separator: leading ? '\n\n' : block.separator,
            );
            document.blocks.insert(hit.index + (leading ? 0 : 1), paragraph);
            if (!leading) block.separator = '\n\n';
            final start =
                document.blockRanges[hit.index + (leading ? 0 : 1)].start;
            document.replace(
              start,
              start,
              change.replacement,
              insertionStyle: _typingStyle,
            );
            _updating = true;
            value = TextEditingValue(
              text: document.visibleText,
              selection: TextSelection.collapsed(
                offset: start + change.replacement.length,
              ),
            );
            _lastValue = value;
            _updating = false;
            final source = document.toSource();
            _addUndo(_compositionStart ?? before!);
            _compositionStart = null;
            _redo.clear();
            onSourceChanged(source);
            return;
          }
        }
      }
      final indentEdit = document.indentLineStart(
        change.start,
        change.oldEnd,
        change.replacement,
      );
      if (indentEdit != null && !composing) {
        if (indentEdit.replacement.isEmpty) {
          _updating = true;
          value = _lastValue;
          _updating = false;
          return;
        }
        // Indentation typed after a list glyph: insert it before the glyph
        // instead, so the nested item persists rather than reverting.
        snapshotBefore();
        document.replace(
          indentEdit.start,
          indentEdit.start,
          indentEdit.replacement,
          insertionStyle: _typingStyle,
        );
        _updating = true;
        value = TextEditingValue(
          text: document.visibleText,
          selection: TextSelection.collapsed(
            offset: change.start + indentEdit.replacement.length,
          ),
        );
        _lastValue = value;
        _updating = false;
        final source = document.toSource();
        _addUndo(before!);
        _redo.clear();
        onSourceChanged(source);
        return;
      }
      snapshotBefore();
      document.replace(
        change.start,
        change.oldEnd,
        change.replacement,
        insertionStyle: _typingStyle,
      );
      var accepted = next;
      if (document.visibleText != next.text) {
        final removedProtected = _lastValue.text
            .substring(change.start, change.oldEnd)
            .contains(_object);
        if (!removedProtected) {
          throw const FormatException('Edit crossed a protected Typst node.');
        }
        final offset = math.min(
          next.selection.baseOffset,
          document.visibleText.length,
        );
        _updating = true;
        value = TextEditingValue(
          text: document.visibleText,
          selection: TextSelection.collapsed(offset: math.max(0, offset)),
        );
        accepted = value;
        _updating = false;
      }
      // Typing a break char right after an address turns it into a link chip.
      if (!composing &&
          change.replacement.isNotEmpty &&
          _isEmailBreak(
            change.replacement.codeUnitAt(change.replacement.length - 1),
          )) {
        final breakOffset = change.start + change.replacement.length - 1;
        final delinked = _autolinkEmailAt(breakOffset);
        if (delinked > 0) {
          _updating = true;
          value = TextEditingValue(
            text: document.visibleText,
            selection: TextSelection.collapsed(
              offset: (accepted.selection.baseOffset - delinked).clamp(
                0,
                document.visibleText.length,
              ),
            ),
          );
          accepted = value;
          _updating = false;
        }
      }
      _lastValue = accepted;
      if (composing) return;
      // Plain notes have no protected atoms to validate against. Re-parsing
      // the entire document after every keystroke made long paragraphs scale
      // quadratically and blocked Android frames. Structural edits still go
      // through the model; protected documents retain the full round-trip
      // guard that prevents corruption around chips.
      final source = document.toSource(
        validate: document.blocks.any((block) => block.isProtected),
      );
      _addUndo(_compositionStart ?? before!);
      _compositionStart = null;
      _redo.clear();
      onSourceChanged(source);
      _convertTypedTask();
      _convertTypedList();
    } on FormatException catch (error, stack) {
      lastErrorStack = stack;
      // Accept-and-resync — ONLY for the round-trip validation failure (a benign
      // normalization: a char repositioned relative to a list glyph, a
      // paragraph line that re-parses as a list). If the canonical reparse keeps
      // every protected node the *pre-edit* document had, adopt it and remap the
      // caret. Task-integrity and protected-crossing guards raise their own
      // FormatExceptions and must still revert.
      var resynced = false;
      if (error.message == _validateFailMessage) {
        final raw = document.toSource(validate: false);
        final reparsed = AnthorumDocument.parse(raw);
        if (_sameProtectedSources(
          reparsed,
          (before ?? snapshotBefore()).document,
        )) {
          document.blocks = reparsed.blocks;
          document.prefix = reparsed.prefix;
          _updating = true;
          value = TextEditingValue(
            text: document.visibleText,
            selection: TextSelection.collapsed(
              offset: math.min(
                next.selection.baseOffset,
                document.visibleText.length,
              ),
            ),
          );
          _lastValue = value;
          _updating = false;
          _addUndo(_compositionStart ?? before!);
          _compositionStart = null;
          _redo.clear();
          onSourceChanged(raw);
          resynced = true;
        }
      }
      if (!resynced) {
        _restore(_compositionStart ?? before ?? snapshotBefore(), emit: false);
        _compositionStart = null;
        onError(error);
      }
    } catch (error, stack) {
      lastErrorStack = stack;
      _restore(_compositionStart ?? before ?? snapshotBefore(), emit: false);
      _compositionStart = null;
      onError(error);
    }
  }

  void _commitComposition(TextEditingValue next) {
    final before = _compositionStart!;
    try {
      final source = document.toSource();
      _lastValue = next;
      _compositionStart = null;
      _addUndo(before);
      _redo.clear();
      onSourceChanged(source);
      _convertTypedTask();
      _convertTypedList();
    } catch (error, stack) {
      lastErrorStack = stack;
      _restore(before, emit: false);
      _compositionStart = null;
      onError(error);
    }
  }

  void _addUndo(_Snapshot snapshot) {
    _undo.add(snapshot);
    if (_undo.length > 100) _undo.removeAt(0);
  }

  static bool _isComposing(TextEditingValue value) =>
      value.composing.isValid && !value.composing.isCollapsed;

  /// Flips one inline-style flag: on a collapsed caret it only moves the
  /// pending typing style, otherwise it rewrites the selected runs.
  ///
  /// ponytail: three closures because `copyWith` and `document.toggle` take
  /// named args, so the flag can't be passed as a value. Flatten back into
  /// per-flag methods if that ever reads better than the indirection.
  void _toggleFlag({
    required bool Function(AnthorumInlineStyle style) read,
    required AnthorumInlineStyle Function(AnthorumInlineStyle style, bool value)
    write,
    required void Function(bool value) apply,
  }) {
    _clearComposition();
    if (selection.isCollapsed) {
      _typingStyle = write(_typingStyle, !read(_typingStyle));
      notifyListeners();
      return;
    }
    _format(() => apply(!_selectionHas(read)));
  }

  /// Whether the selection is bold, or the next typed letters will be.
  bool get boldOn => _selectionHas((style) => style.bold);
  bool get italicOn => _selectionHas((style) => style.italic);

  void toggleBold() => _toggleFlag(
    read: (style) => style.bold,
    write: (style, value) => style.copyWith(bold: value),
    apply: (value) => document.toggle(selection, bold: value),
  );

  void toggleItalic() => _toggleFlag(
    read: (style) => style.italic,
    write: (style, value) => style.copyWith(italic: value),
    apply: (value) => document.toggle(selection, italic: value),
  );

  void toggleStrike() => _toggleFlag(
    read: (style) => style.strike,
    write: (style, value) => style.copyWith(strike: value),
    apply: (value) => document.toggle(selection, strike: value),
  );

  void toggleUnderline() => _toggleFlag(
    read: (style) => style.underline,
    write: (style, value) => style.copyWith(underline: value),
    apply: (value) => document.toggle(selection, underline: value),
  );

  void toggleMono() => _toggleFlag(
    read: (style) => style.mono,
    write: (style, value) => style.copyWith(mono: value),
    apply: (value) => document.toggle(selection, mono: value),
  );

  /// Sets the highlight fill explicitly — `null` clears it, `''` is Typst's
  /// default fill, anything else is a verbatim `fill:` expression. Used by
  /// the toolbar's long-press palette and by [setHighlight] callers that
  /// already know the target fill.
  void setHighlight(String? fill) {
    _clearComposition();
    if (selection.isCollapsed) {
      _typingStyle = _typingStyle.copyWith(highlight: fill);
      notifyListeners();
      return;
    }
    _format(() => document.toggle(selection, highlight: fill));
  }

  /// Tap behavior for the highlight toolbar button and the "highlight"
  /// magic/slash action: toggles the default fill on/off.
  void toggleHighlight() {
    final active = selection.isCollapsed
        ? _typingStyle.highlight != null
        : _selectionHas((style) => style.highlight != null);
    setHighlight(active ? null : '');
  }

  void clearFormatting() {
    _clearComposition();
    if (selection.isCollapsed) {
      _typingStyle = const AnthorumInlineStyle();
      notifyListeners();
      return;
    }
    _format(() => document.toggle(selection, reset: true));
  }

  void setHeading({int level = 1}) {
    // A heading is a one-line construct: with a ranged selection, apply it to
    // the FIRST selected line (selection.start), never the anchor/base, which
    // sits at the selection end when the user selected bottom-up.
    var offset = selection.isValid ? selection.start : text.length;
    _format(() {
      offset = document.setBlockStyle(
        offset,
        AnthorumBlockStyle.heading,
        headingLevel: level,
      );
    }, selectionOffset: () => offset);
  }

  void setBulletList() => _setListStyle(AnthorumBlockStyle.bulletList);

  void setNumberedList() => _setListStyle(AnthorumBlockStyle.numberedList);

  void indentLine() => _changeLineIndent(outdent: false);

  void outdentLine() => _changeLineIndent(outdent: true);

  void _changeLineIndent({required bool outdent}) {
    _clearComposition();
    _unfoldSelection();
    final offset = selection.isValid ? selection.start : text.length;
    final hit = document._blockAt(offset, preferPrevious: true);
    final block = hit == null ? null : document.blocks[hit.index];
    if (block != null &&
        block.style != AnthorumBlockStyle.paragraph &&
        block.style != AnthorumBlockStyle.bulletList &&
        block.style != AnthorumBlockStyle.numberedList) {
      return;
    }
    final visible = block?.visibleText ?? '';
    final local = (offset - (hit?.start ?? 0)).clamp(0, visible.length);
    final lineStart = local == 0 ? 0 : visible.lastIndexOf('\n', local - 1) + 1;
    final indent = RegExp(r'[ \t]*').matchAsPrefix(visible, lineStart)!;
    if (!outdent &&
        block?.style == AnthorumBlockStyle.paragraph &&
        lineStart > 0) {
      var caret = offset;
      _format(() {
        caret = document.setBlockStyle(
          offset,
          AnthorumBlockStyle.bulletList,
          listIndent: 2,
          splitSeparator: '\n',
        );
      }, selectionOffset: () => caret);
      return;
    }
    var replacement = '  ';
    if (!outdent &&
        (block?.style == AnthorumBlockStyle.bulletList ||
            block?.style == AnthorumBlockStyle.numberedList)) {
      final available =
          AnthorumDocument._previousLineIndent(visible, lineStart) +
          2 -
          indent[0]!.length;
      if (available <= 0) return;
      replacement = replacement.substring(0, available.clamp(0, 2));
    }
    final start = (hit?.start ?? 0) + lineStart;
    var end = start;
    if (outdent) {
      if (indent.end == lineStart) return;
      end += visible.startsWith('  ', lineStart) ? 2 : 1;
      replacement = '';
    } else if (block?.style == AnthorumBlockStyle.bulletList ||
        block?.style == AnthorumBlockStyle.numberedList) {
      final glyph = RegExp(
        r'(?:•|\d+\.)[ \t]*',
      ).matchAsPrefix(visible, indent.end);
      if (glyph == null) {
        // A continuation has no marker to preserve. A nested bullet also
        // leaves the numbering of surrounding ordered items intact.
        end = (hit?.start ?? 0) + indent.end;
        replacement = '  ${indent[0]}• ';
      }
    }
    final caret = math.max(start, offset + replacement.length - (end - start));
    _format(
      () => document.replace(
        start,
        end,
        replacement,
        insertionStyle: const AnthorumInlineStyle(),
      ),
      selectionOffset: () => caret,
    );
  }

  void _setListStyle(AnthorumBlockStyle style) {
    final sel = selection;
    if (sel.isValid && !sel.isCollapsed) {
      var offset = sel.end;
      _format(() {
        offset = document.setBlockStyleRange(sel.start, sel.end, style);
      }, selectionOffset: () => offset);
      return;
    }
    var offset = sel.isValid ? sel.baseOffset : text.length;
    _format(() {
      offset = document.setBlockStyle(offset, style);
    }, selectionOffset: () => offset);
  }

  /// The selected text as a Typst table when it is a Markdown table, else null.
  String? get selectedTableSource {
    if (!selection.isValid || selection.isCollapsed) return null;
    return markdownTableSource(text.substring(selection.start, selection.end));
  }

  String? get selectedPlainLines {
    if (!selection.isValid || selection.isCollapsed) return null;
    final lines = text.substring(selection.start, selection.end);
    return markdownTableSource(lines) != null ||
            detectTableSeparator(lines) != null
        ? lines
        : null;
  }

  /// Replaces a selected table with a Typst table. Returns whether
  /// it did; an unchanged selection means it was not a table.
  bool convertSelectionToTable({String? source}) {
    final table = source ?? selectedTableSource;
    if (table == null || !selection.isValid || selection.isCollapsed) {
      return false;
    }
    _clearComposition();
    // Trim surrounding blank lines off the selection: a selection that runs
    // into the next paragraph would merge it into the table's block, and the
    // table would land after that paragraph instead of in place.
    var start = selection.start;
    var end = selection.end;
    while (end > start && text[end - 1].trim().isEmpty) {
      end--;
    }
    while (start < end && text[start].trim().isEmpty) {
      start++;
    }
    final sel = TextSelection(baseOffset: start, extentOffset: end);
    var offset = sel.end;
    return _format(() {
      offset = document.insertBlock(sel, table, inPlace: true);
    }, selectionOffset: () => offset);
  }

  /// Replaces the current selection with one task block per entry — the
  /// multiline convert-to-tasks flow. One `_format` call: one undo entry,
  /// one round-trip validation, one `onSourceChanged`.
  void insertTasks(List<({String id, String text})> tasks) {
    if (tasks.isEmpty) return;
    _clearComposition();
    final sel = selection.isValid
        ? selection
        : TextSelection.collapsed(offset: text.length);
    final source = tasks
        .map((task) => taskSnippet(id: task.id, text: task.text))
        .join('\n\n');
    var offset = sel.end;
    _format(() {
      offset = document.insertBlock(sel, source);
    }, selectionOffset: () => offset);
  }

  bool _selectionHas(bool Function(AnthorumInlineStyle style) test) {
    if (!selection.isValid) return false;
    if (selection.isCollapsed) return test(_typingStyle);
    for (final range in document._ranges) {
      final block = document.blocks[range.index];
      if (block.isProtected) continue;
      var cursor = range.start;
      for (final part in block.parts) {
        final end = cursor + part.text.length;
        if (!part.isAtom &&
            cursor < selection.end &&
            end > selection.start &&
            test(part.style)) {
          return true;
        }
        cursor = end;
      }
    }
    return false;
  }

  void _clearComposition() {
    if (!_isComposing(value)) return;
    value = value.copyWith(composing: TextRange.empty);
  }

  /// Returns whether the change was kept. [quiet]: a failed change is undone
  /// without reporting it, for callers that have a plainer way to do it.
  bool _format(
    VoidCallback change, {
    int Function()? selectionOffset,
    bool quiet = false,
  }) {
    _clearComposition();
    final before = _snapshot();
    try {
      change();
      final source = document.toSource();
      _addUndo(before);
      _redo.clear();
      if (value.text != document.visibleText) {
        final offset = math.min(
          selectionOffset?.call() ?? selection.baseOffset,
          document.visibleText.length,
        );
        _updating = true;
        value = TextEditingValue(
          text: document.visibleText,
          selection: TextSelection.collapsed(offset: offset),
        );
        _updating = false;
      }
      _lastValue = value;
      notifyListeners();
      onSourceChanged(source);
      return true;
    } catch (error, stack) {
      lastErrorStack = stack;
      _restore(before, emit: false);
      if (!quiet) onError(error);
      return false;
    }
  }

  /// Pasted plain text made only of list items ("- a", "  - b", "1. c") as
  /// the source of one Typst list, else null.
  static String? _pastedListSource(String pasted) {
    final lines = <String>[];
    for (final line in pasted.replaceAll('\r', '').trimRight().split('\n')) {
      final item = RegExp(
        r'^([ \t]*)(?:[-*+•]|(\d+)[.)])[ \t]+(\S.*)$',
      ).firstMatch(line);
      if (item == null) return null;
      lines.add(
        '${item[1]}${item[2] == null ? '-' : '+'} ${escapeMarkup(item[3]!)}',
      );
    }
    return lines.join('\n');
  }

  /// Adds a `- HH:MM` journal item, edited at the source level: typed into
  /// the visible text the dash was escaped into a literal `\-` paragraph, and
  /// at the end of the note it joined the app-written `== Reading` list. It
  /// goes before that section, continuing a list right above it.
  void appendTimestamp(DateTime now) {
    final source = document.toSource();
    final time = localTime(now);
    final reading = RegExp(
      r'^== Reading[ \t]*$',
      multiLine: true,
    ).firstMatch(source);
    var head = (reading == null ? source : source.substring(0, reading.start))
        .trimRight();
    final tail = reading == null
        ? '\n'
        : '\n\n${source.substring(reading.start)}';
    var lastLine = head.substring(head.lastIndexOf('\n') + 1);
    if (RegExp(r'^-([ \t]+\d{1,2}:\d{2})?[ \t]*$').hasMatch(lastLine)) {
      head = head.substring(0, head.lastIndexOf('\n') + 1).trimRight();
      lastLine = head.substring(head.lastIndexOf('\n') + 1);
    }
    final gap = lastLine.startsWith('- ') ? '\n' : '\n\n';
    replaceSource('$head$gap- $time $tail', caret: () => _timeItemEnd(time));
  }

  /// The end of the last bullet with [time] before the Reading heading.
  int _timeItemEnd(String time) {
    var pos = 0;
    var caret = text.length;
    for (var i = 0; i < document.blocks.length; i++) {
      final block = document.blocks[i];
      if (block.style == AnthorumBlockStyle.heading &&
          block.visibleText.trim() == 'Reading') {
        break;
      }
      final visible = block.visibleText;
      if (block.style == AnthorumBlockStyle.bulletList &&
          visible.contains(time)) {
        var end = visible.length;
        while (end > 0 && visible[end - 1] == '\n') {
          end--;
        }
        caret = pos + end;
      }
      pos += visible.length + document.gapAfter(i).length;
    }
    return caret;
  }

  void applyMagic(MagicRequest request) {
    _clearComposition();
    switch (request.action) {
      case MagicAction.time:
        final range = selection.isValid
            ? selection
            : TextSelection.collapsed(offset: text.length);
        final time = request.value ?? localTime(DateTime.now());
        value = TextEditingValue(
          text: text.replaceRange(range.start, range.end, time),
          selection: TextSelection.collapsed(offset: range.start + time.length),
        );
        return;
      case MagicAction.bold:
        toggleBold();
        return;
      case MagicAction.italic:
        toggleItalic();
        return;
      case MagicAction.heading:
        setHeading();
        return;
      case MagicAction.strike:
        toggleStrike();
        return;
      case MagicAction.underline:
        toggleUnderline();
        return;
      case MagicAction.mono:
        toggleMono();
        return;
      case MagicAction.highlight:
        // setHighlight's contract: null clears, '' is Typst's default fill,
        // anything else is a verbatim fill expression. A bare tap (no value,
        // via the toolbar button or the "/" palette) keeps the old on/off
        // toggle; the Magic/slash colour picker sends an explicit fill, or
        // kHighlightNone to clear it outright.
        if (request.value == null) {
          toggleHighlight();
        } else if (request.value == kHighlightNone) {
          setHighlight(null);
        } else {
          setHighlight(request.value);
        }
        return;
      default:
        final selection = this.selection.isValid
            ? this.selection
            : TextSelection.collapsed(offset: text.length);
        final selected = selectedPlainText;
        final edit = applyMagicEdit(
          selected,
          TextSelection(baseOffset: 0, extentOffset: selected.length),
          request,
        );
        // The formatting actions all returned early above, so only the
        // insert-style actions reach here.
        final label = switch (request.action) {
          MagicAction.attachment =>
            request.value?.split('/').last ?? 'Attachment',
          MagicAction.table => 'Table',
          MagicAction.report => 'Report',
          MagicAction.articles => 'Articles',
          _ => request.value ?? selected,
        };
        final before = _snapshot();
        try {
          final isBlock =
              const {
                MagicAction.task,
                MagicAction.table,
                MagicAction.equation,
              }.contains(request.action) ||
              (request.action == MagicAction.block && request.kind != 'inline');
          final offset =
              request.action == MagicAction.attachment &&
                  (request.kind == 'image' || request.kind == 'audio')
              ? document.insertImage(selection, edit.text)
              : isBlock
              ? document.insertBlock(selection, edit.text)
              : document.insertSource(selection, edit.text, label: label);
          final nextText = document.visibleText;
          _updating = true;
          value = TextEditingValue(
            text: nextText,
            selection: TextSelection.collapsed(offset: offset),
          );
          _lastValue = value;
          _updating = false;
          final source = document.toSource();
          _addUndo(before);
          _redo.clear();
          onSourceChanged(source);
        } catch (error, stack) {
          lastErrorStack = stack;
          _restore(before, emit: false);
          onError(error);
        }
    }
  }

  void editImage(
    String id, {
    String? path,
    int? width,
    String? align,
    int move = 0,
    bool delete = false,
  }) => _format(
    () => document.editImage(
      id,
      path: path,
      width: width,
      align: align,
      move: move,
      delete: delete,
    ),
  );

  void replaceProtected(String id, String source) => _format(() {
    document.replaceProtected(id, source);
    _updating = true;
    value = value.copyWith(text: document.visibleText);
    _lastValue = value;
    _updating = false;
  });

  String? get currentTaskBlockId {
    if (!selection.isValid) return null;
    final hit = document._blockAt(selection.extentOffset, preferPrevious: true);
    return hit != null &&
            document.blocks[hit.index].style == AnthorumBlockStyle.taskLine
        ? document.blocks[hit.index].id
        : null;
  }

  static final _typedTask = RegExp(r'^(?:TODO |\[\] |\[ \] )');
  static final _typedListTask = RegExp(
    r'^[ \t]*(?:•|\d+\.)[ \t](?:TODO |\[\] |\[ \] )',
  );

  void _convertTypedTask() {
    if (isComposing || !selection.isValid || nextTaskId == null) return;
    final hit = document._blockAt(selection.extentOffset, preferPrevious: true);
    if (hit == null) return;
    final style = document.blocks[hit.index].style;
    final list =
        style == AnthorumBlockStyle.bulletList ||
        style == AnthorumBlockStyle.numberedList;
    if (!list && style != AnthorumBlockStyle.paragraph) return;
    final local = selection.extentOffset - hit.start;
    final lineStart =
        text.lastIndexOf(
          '\n',
          (selection.extentOffset - 1).clamp(0, text.length),
        ) +
        1;
    final prefix = (list ? _typedListTask : _typedTask).matchAsPrefix(
      text.substring(lineStart),
    );
    // In a list only as it is typed: an old bullet can say TODO as a word.
    if (list && prefix?.end != selection.extentOffset - lineStart) {
      return;
    }
    if (prefix != null && local >= prefix.end) {
      unawaited(createTaskLine(prefixLength: prefix.end));
    }
  }

  void _convertTypedList() {
    if (isComposing || !selection.isValid || !selection.isCollapsed) return;
    final caret = selection.extentOffset;
    final hit = document._blockAt(caret, preferPrevious: true);
    if (hit == null) return;
    final block = document.blocks[hit.index];
    if (block.style != AnthorumBlockStyle.paragraph || block.isProtected) {
      return;
    }
    final lineStart =
        text.lastIndexOf('\n', (caret - 1).clamp(0, text.length)) + 1;
    final marker = RegExp(
      r'^(?:[-*] |1\. )',
    ).matchAsPrefix(text.substring(lineStart, caret));
    if (marker == null || marker.end != caret - lineStart) return;
    final style = marker.group(0) == '1. '
        ? AnthorumBlockStyle.numberedList
        : AnthorumBlockStyle.bulletList;
    var offset = lineStart;
    _format(() {
      document.replace(lineStart, caret, '');
      offset = document.setBlockStyle(lineStart, style);
    }, selectionOffset: () => offset);
  }

  /// Whether the cursor stands on a line that is a task already.
  bool get onTaskLine {
    if (!selection.isValid) return false;
    final hit = document._blockAt(selection.extentOffset, preferPrevious: true);
    return hit != null &&
        document.blocks[hit.index].style == AnthorumBlockStyle.taskLine;
  }

  /// Makes a task of the caret's line; its bullet or number goes. False when
  /// that line can't be one (a heading, a table, a task already).
  Future<bool> createTaskLine({
    int prefixLength = 0,
    TextEditingValue? imeValue,
  }) async {
    final allocate = nextTaskId;
    if (allocate == null || !selection.isValid) return false;
    final hit = document._blockAt(selection.extentOffset, preferPrevious: true);
    if (hit == null) return false;
    final block = document.blocks[hit.index];
    final typed = prefixLength > 0 || imeValue != null;
    final inList =
        block.style == AnthorumBlockStyle.bulletList ||
        block.style == AnthorumBlockStyle.numberedList;
    final list = !typed && inList;
    if (!inList && block.style != AnthorumBlockStyle.paragraph) return false;
    if (!_pendingTasks.add(block)) return true;
    final local = selection.extentOffset - hit.start;
    final start =
        block.visibleText.lastIndexOf(
          '\n',
          (local - 1).clamp(0, block.visibleText.length),
        ) +
        1;
    if (list) {
      prefixLength =
          RegExp(
            r'^[ \t]*(?:•|\d+\.)[ \t]',
          ).matchAsPrefix(block.visibleText.substring(start))?.end ??
          0;
    }
    try {
      final id = await allocate(
        block.visibleText.substring(start + prefixLength).split('\n').first,
      );
      final index = document.blocks.indexOf(block);
      if (index < 0 || !_pendingTasks.contains(block)) return true;
      final range = document._ranges[index];
      final lineEnd = block.visibleText.indexOf('\n', start);
      final end = lineEnd < 0 ? block.visibleText.length : lineEnd;
      if (start + prefixLength > end) return true;
      if (typed &&
          prefixLength > 0 &&
          !(inList ? _typedListTask : _typedTask).hasMatch(
            block.visibleText.substring(start),
          )) {
        return true;
      }
      final oldText = text;
      final oldStart = range.start + start;
      final oldEnd = range.start + end;
      final caret = selection.extentOffset;
      var offset = caret;
      _format(() {
        offset = document.convertTaskLine(
          range.start + start + prefixLength,
          id,
          prefixLength: prefixLength,
        );
        final taskRange = document._ranges.firstWhere(
          (r) => taskField(document.blocks[r.index].originalSource, 'id') == id,
        );
        offset = caret >= oldStart && caret <= oldEnd
            ? taskRange.start +
                  2 +
                  (caret - oldStart - prefixLength).clamp(
                    0,
                    end - start - prefixLength,
                  )
            : caret + document.visibleText.length - oldText.length;
        final canonical = document.visibleText;
        final imeBase = imeValue?.text ?? oldText;
        final imeStart = imeValue?.selection.extentOffset ?? oldStart;
        final imeEnd = imeValue?.selection.extentOffset ?? oldEnd;
        // Android can send the pre-conversion full text again; rebase its edit onto the task.
        _rebaseTaskIme = (incoming) {
          if (!document.blocks.any(
            (b) =>
                b.style == AnthorumBlockStyle.taskLine &&
                taskField(b.originalSource, 'id') == id,
          )) {
            return incoming;
          }
          if (incoming.text.startsWith(
            canonical.substring(0, taskRange.start + 2),
          )) {
            // Once Android acknowledges the glyph, later deletions use canonical offsets.
            if (incoming.text != _lastValue.text) _rebaseTaskIme = null;
            return incoming;
          }
          final deletion = _replacement(_lastValue.text, incoming.text);
          if (deletion.replacement.isEmpty &&
              deletion.oldEnd - deletion.start == 1) {
            _rebaseTaskIme = null;
            return incoming;
          }
          if (!incoming.text.startsWith(
            imeBase.substring(0, imeStart + prefixLength),
          )) {
            return incoming;
          }
          final edit = _replacement(imeBase, incoming.text);
          int map(int p) => p < imeStart
              ? p
              : p < imeStart + prefixLength
              ? taskRange.start + 2
              : p <= imeEnd
              ? taskRange.start + 2 + p - imeStart - prefixLength
              : p + canonical.length - imeBase.length;
          if (edit.start < imeStart + prefixLength && edit.oldEnd > imeStart) {
            return _lastValue;
          }
          return TextEditingValue(
            text: canonical.replaceRange(
              map(edit.start),
              map(edit.oldEnd),
              edit.replacement,
            ),
            selection: TextSelection.collapsed(
              offset: map(incoming.selection.extentOffset).clamp(
                0,
                canonical.length + incoming.text.length - imeBase.length,
              ),
            ),
          );
        };
      }, selectionOffset: () => offset);
    } catch (error, stack) {
      lastErrorStack = stack;
      onError(error);
    } finally {
      _pendingTasks.remove(block);
    }
    return true;
  }

  final taskStripHeights = <String, double>{};
  final failedArticleStripHeights = <String, double>{};

  void refreshTaskStripLayout() => notifyListeners();

  void _updateTaskSources(String source) {
    final calls = {
      for (final call in locateTypstCalls(source, names: const {'tylog.task'}))
        taskField(call.source, 'id'): call.source,
    };
    for (final block in document.blocks.toList()) {
      if (block.style != AnthorumBlockStyle.taskLine) continue;
      final base = block.dirty ? _serializeBlock(block) : block.originalSource;
      final updated = calls[taskField(base, 'id')];
      if (updated != null && updated != base) {
        document.replaceProtected(block.id, updated);
      }
    }
  }

  Future<void> setTaskStatus(String blockId, String next) async {
    try {
      final block = document.blocks.firstWhere((block) => block.id == blockId);
      final id = taskField(
        block.dirty ? _serializeBlock(block) : block.originalSource,
        'id',
      )!;
      final current = document;
      if (next == 'doing' && beforeTaskDoing != null) {
        await beforeTaskDoing!(id);
      }
      if (!identical(current, document)) return;
      _format(() {
        _updateTaskSources(
          applyTaskStatus(
            document.toSource(),
            id,
            next,
            DateTime.now().toUtc(),
          ),
        );
      });
    } catch (error, stack) {
      lastErrorStack = stack;
      onError(error);
    }
  }

  void setCurrentTaskFields({
    String? priority,
    String? recurrence,
    String? due,
    String? scheduled,
  }) {
    final blockId = currentTaskBlockId;
    if (blockId == null) return;
    final block = document.blocks.firstWhere((b) => b.id == blockId);
    final id = taskField(block.originalSource, 'id')!;
    _format(() {
      var source = document.toSource();
      if (priority != null) {
        source = setTaskFields(source, id, priority: priority);
      }
      if (recurrence != null) {
        source = setTaskFields(
          source,
          id,
          recurrence: recurrence == 'none' ? null : recurrence,
        );
      }
      if (due != null) {
        source = setTaskFields(source, id, due: due == 'none' ? null : due);
      }
      if (scheduled != null) {
        source = setTaskFields(
          source,
          id,
          scheduled: scheduled == 'none' ? null : scheduled,
        );
      }
      _updateTaskSources(source);
    });
  }

  void cycleTaskStatus() {
    final id = currentTaskBlockId;
    if (id == null) return;
    final status = taskField(document.sourceFor(id), 'status');
    unawaited(
      setTaskStatus(id, switch (status) {
        'doing' => 'done',
        'done' => 'todo',
        _ => 'doing',
      }),
    );
  }

  /// The repeating tasks of this note, for its ```habits block.
  List<Habit> _habits() => [
    for (final block in document.blocks)
      if (block.style == AnthorumBlockStyle.taskLine)
        ?habitOf(block.dirty ? _serializeBlock(block) : block.originalSource),
  ];

  /// Ticks or unticks [habit] on [day], from the year chart.
  void toggleHabit(Habit habit, DateTime day) {
    try {
      _format(
        () => _updateTaskSources(
          toggleHabitDay(document.toSource(), habit.id, day, DateTime.now()),
        ),
      );
    } catch (error, stack) {
      lastErrorStack = stack;
      onError(error);
    }
  }

  void toggleTask(String id) {
    final block = document.blocks.firstWhere((block) => block.id == id);
    final base = block.dirty ? _serializeBlock(block) : block.originalSource;
    unawaited(
      setTaskStatus(id, taskField(base, 'status') == 'done' ? 'todo' : 'done'),
    );
  }

  /// If the caret sits on a taskLine's checkbox glyph (its first two
  /// characters), tapping toggles the task instead of just placing the
  /// caret there.
  void handleEditorTap() {
    if (!selection.isValid || !selection.isCollapsed) return;
    final offset = selection.baseOffset;
    for (final range in document._ranges) {
      final block = document.blocks[range.index];
      if (block.style != AnthorumBlockStyle.taskLine) continue;
      if (offset < range.start || offset >= range.start + 2) continue;
      toggleTask(block.id);
      selection = TextSelection.collapsed(offset: range.start + 2);
      return;
    }
    final lines = outlineOf(document);
    for (final line in lines) {
      if (!line.isFoldable || line.blockIndex == null) continue;
      if (document.blocks[line.blockIndex!].style !=
          AnthorumBlockStyle.bulletList) {
        continue;
      }
      final glyph = line.start + line.text.length - line.text.trimLeft().length;
      if (offset == glyph || offset == glyph + 1) {
        toggleFold(line);
        return;
      }
    }
  }

  Set<int> get foldedParentLineStarts {
    final scope = foldScope;
    final store = FoldStore.instance;
    if (scope == null || store == null) return const {};
    final keys = foldKeysOf(scope, outlineOf(document));
    return {
      for (final MapEntry(:key, :value) in keys.entries)
        if (store.isFolded(value)) key,
    };
  }

  void _syncFoldRecognizers(Iterable<OutlineLine> lines) {
    final active = {
      for (final line in lines)
        if (line.isFoldable) line.start,
    };
    for (final start in _foldRecognizers.keys.toList()) {
      if (active.contains(start)) continue;
      _foldRecognizers.remove(start)?.dispose();
    }
    for (final start in active) {
      _foldRecognizers.putIfAbsent(
        start,
        () => TapGestureRecognizer()..onTap = () => toggleFoldAt(start),
      );
    }
  }

  void toggleFold(OutlineLine line) {
    final scope = foldScope;
    final store = FoldStore.instance;
    if (scope == null || store == null || !line.isFoldable) return;
    final lines = outlineOf(document);
    unawaited(store.toggle(foldKeyFor(scope, line, lines)));
  }

  void toggleFoldAt(int offset) {
    for (final line in outlineOf(document)) {
      if (line.start == offset) {
        toggleFold(line);
        return;
      }
    }
  }

  void _unfoldSelection() {
    final scope = foldScope;
    final store = FoldStore.instance;
    final selection = this.selection;
    if (scope == null || store == null || !selection.isValid) return;
    final folded = foldedParentLineStarts;
    if (folded.isEmpty) return;
    final lines = outlineOf(document);
    final subtrees = subtreeRanges(lines);
    final keys = foldKeysOf(scope, lines);
    for (final start in folded) {
      final range = subtrees[start];
      if (range == null) continue;
      // A caret right after the parent text is visible; any other position
      // in the subtree, or a selection overlapping it, is not: unfold, so
      // nothing invisible gets edited.
      final touches = selection.isCollapsed
          ? range.start < selection.start && selection.start <= range.end
          : selection.start < range.end && selection.end > range.start;
      if (touches) unawaited(store.toggle(keys[start]!));
    }
  }

  void undo() {
    _rebaseTaskIme = null;
    _pendingTasks.clear();
    if (_undo.isEmpty) return;
    _redo.add(_snapshot());
    _restore(_caughtUp(_undo.removeLast()));
  }

  void redo() {
    _rebaseTaskIme = null;
    _pendingTasks.clear();
    if (_redo.isEmpty) return;
    _addUndo(_snapshot());
    _restore(_caughtUp(_redo.removeLast()));
  }

  /// [step] with what other devices changed since then, so Undo takes back
  /// only what was done here.
  _Snapshot _caughtUp(_Snapshot step) {
    if (step.taken >= _taken.length) return step;
    var source = step.document.toSource(validate: false);
    for (final change in _taken.skip(step.taken)) {
      source = mergedText(
        before: change.before,
        mine: source,
        theirs: change.now,
      );
    }
    final document = AnthorumDocument.parse(source);
    return _Snapshot(
      document,
      movedValue(step.value, document.visibleText),
      _taken.length,
    );
  }

  Future<void> copySelection() async {
    if (!selection.isValid || selection.isCollapsed) return;
    final plain = selectedPlainText;
    _richClipboard = _RichClipboard(plain, document._inlineFragment(selection));
    await Clipboard.setData(ClipboardData(text: plain));
  }

  Future<void> cutSelection() async {
    if (!selection.isValid || selection.isCollapsed) return;
    await copySelection();
    value = value.copyWith(
      text: text.replaceRange(selection.start, selection.end, ''),
      selection: TextSelection.collapsed(offset: selection.start),
      composing: TextRange.empty,
    );
  }

  Future<void> paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final pasted = data?.text ?? _richClipboard?.plain;
    if (pasted == null) return;
    final rich = _richClipboard;
    if (rich != null && rich.plain == pasted && rich.parts != null) {
      final before = _snapshot();
      try {
        document._replaceWithParts(
          selection,
          rich.parts!.map((part) => part.copy()).toList(),
        );
        final start = selection.isValid ? selection.start : text.length;
        final inserted = rich.parts!.fold<int>(
          0,
          (length, part) => length + part.text.length,
        );
        _updating = true;
        value = TextEditingValue(
          text: document.visibleText,
          selection: TextSelection.collapsed(offset: start + inserted),
        );
        _lastValue = value;
        _updating = false;
        final source = document.toSource();
        _addUndo(before);
        _redo.clear();
        onSourceChanged(source);
        return;
      } catch (error, stack) {
        lastErrorStack = stack;
        _restore(before, emit: false);
        onError(error);
        return;
      }
    }
    // A pasted Markdown table becomes a Typst table.
    final table = markdownTableSource(pasted);
    if (table != null) {
      final sel = selection.isValid
          ? selection
          : TextSelection.collapsed(offset: text.length);
      var offset = sel.end;
      if (_format(
        () => offset = document.insertBlock(sel, table),
        selectionOffset: () => offset,
        quiet: true,
      )) {
        return;
      }
    }
    // A pasted list becomes a list. As plain text it would stay a paragraph
    // whose dashes are escaped (`\-`), which is not what was copied.
    final list = _pastedListSource(pasted);
    if (list != null) {
      final sel = selection.isValid
          ? selection
          : TextSelection.collapsed(offset: text.length);
      var offset = sel.end;
      if (_format(
        () => offset = document.insertBlock(sel, list),
        selectionOffset: () => offset,
        quiet: true,
      )) {
        return;
      }
    }
    final start = selection.isValid ? selection.start : text.length;
    final end = selection.isValid ? selection.end : text.length;
    value = value.copyWith(
      text: text.replaceRange(start, end, pasted),
      selection: TextSelection.collapsed(offset: start + pasted.length),
      composing: TextRange.empty,
    );
  }

  /// A character that ends a just-typed email so it can be auto-linked
  /// (whitespace or common trailing punctuation; newline is handled on Enter).
  static bool _isEmailBreak(int c) =>
      c == 32 || c == 9 || c == 44 || c == 59 || c == 41 || c == 93;

  /// If a bare email ends exactly at [endOffset] in the visible text, replace
  /// it in place with a mailto link atom (instant "type an address → chip").
  /// Returns how many characters shorter the visible text became so the caller
  /// can shift the caret; 0 if nothing was converted.
  int _autolinkEmailAt(int endOffset) {
    final text = document.visibleText;
    if (endOffset <= 0 || endOffset > text.length) return 0;
    var start = endOffset;
    while (start > 0 &&
        (_emailLocalChar(text.codeUnitAt(start - 1)) ||
            text.codeUnitAt(start - 1) == 64)) {
      start--;
    }
    final token = text.substring(start, endOffset);
    if (token.contains(_object)) return 0;
    final match = _emailPattern.matchAsPrefix(token);
    if (match == null || match.end != token.length) return 0;
    final hit = document._blockAt(start, preferPrevious: true);
    if (hit == null || document.blocks[hit.index].isProtected) return 0;
    document._replaceWithParts(TextRange(start: start, end: endOffset), [
      AnthorumInline.atom(
        source: mailtoLinkSource(token),
        label: token,
        id: 'atom-email-${DateTime.now().microsecondsSinceEpoch}',
      ),
    ]);
    return token.length - 1;
  }

  _Snapshot _snapshot() => _Snapshot(document.copy(), value, _taken.length);

  void _restore(_Snapshot snapshot, {bool emit = true}) {
    _updating = true;
    document = snapshot.document.copy();
    value = snapshot.value.copyWith(text: document.visibleText);
    _lastValue = value;
    _compositionStart = null;
    _updating = false;
    notifyListeners();
    if (emit) onSourceChanged(document.toSource());
  }

  /// A search match painted as a span background; set briefly when a search
  /// result opens (an unfocused field paints no selection).
  TextRange? searchReveal;

  set _searchReveal(TextRange? range) {
    searchReveal = range;
    notifyListeners();
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) => _textSpan(
    context,
    style,
    withComposing: withComposing,
    revealRange: searchReveal,
  );

  /// A link atom as wrapping text: a small icon, then the label as a tinted
  /// [TextSpan] that breaks across lines like any other words.
  List<InlineSpan> _inlineLinkSpans(
    BuildContext context, {
    required String id,
    required String label,
    required IconData icon,
    required TextStyle style,
    required bool unresolved,
    required VoidCallback? onTap,
    required bool highlight,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final fontSize = style.fontSize ?? 16;
    TapGestureRecognizer? recognizer;
    if (onTap != null) {
      recognizer = _linkRecognizers[id] ??= TapGestureRecognizer();
      recognizer.onTap = onTap;
    }
    final tint = highlight
        ? kSearchRevealFill
        : scheme.primary.withValues(alpha: 0.08);
    return [
      WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: Padding(
          padding: const EdgeInsets.only(right: 3),
          child: Icon(icon, size: fontSize * 0.85, color: scheme.primary),
        ),
      ),
      TextSpan(
        text: label,
        recognizer: recognizer,
        semanticsLabel: label,
        style: style.copyWith(
          backgroundColor: tint,
          color: unresolved ? scheme.onSurfaceVariant : null,
          decoration: unresolved ? TextDecoration.underline : null,
          decorationStyle: unresolved ? TextDecorationStyle.dashed : null,
        ),
      ),
    ];
  }

  /// The spans of [prefix] after its last line break, or null when a
  /// widget (another chip, an image) already sits on that line.
  static List<InlineSpan>? _currentLineSpans(List<InlineSpan> prefix) {
    final line = <InlineSpan>[];
    for (final span in prefix.reversed) {
      if (span is! TextSpan) return null;
      final hasChildren = span.children?.isNotEmpty ?? false;
      if (hasChildren && span.children!.any((c) => c is! TextSpan)) {
        return null;
      }
      final text = hasChildren ? span.toPlainText() : (span.text ?? '');
      final cut = text.lastIndexOf('\n');
      if (cut < 0) {
        line.insert(0, span);
        continue;
      }
      final rest = text.substring(cut + 1);
      if (rest.isNotEmpty) {
        line.insert(0, TextSpan(text: rest, style: span.style));
      }
      return line;
    }
    return line;
  }

  /// The width left on the current line after [prefix] (the spans of this
  /// block so far), when a chip with [label] does not fit there but enough
  /// room is left for it to wrap in place. Null: the chip fits, or there is
  /// too little room and it may move to the next line as before.
  double? _chipFitWidth(
    BuildContext context, {
    required List<InlineSpan> prefix,
    required TextStyle style,
    required String label,
  }) {
    final width = lineWidth ?? imageContentWidth;
    if (width == null || width <= 0) return null;
    // Only the current line matters. A list block holds several timeline
    // lines, and an earlier line's chip (a WidgetSpan) used to make every
    // later long link drop whole below its "• 00:30" (phone bug 2026-12-15).
    final line = _currentLineSpans(prefix);
    if (line == null || line.isEmpty) return null;
    prefix = line;
    final scaler = MediaQuery.textScalerOf(context);
    final inline = style.copyWith(height: 1.55);
    final before = TextPainter(
      text: TextSpan(style: inline, children: prefix),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout(maxWidth: width);
    final plainLength = before.plainText.length;
    final x = before
        .getOffsetForCaret(TextPosition(offset: plainLength), Rect.zero)
        .dx;
    before.dispose();
    final labelPainter = TextPainter(
      text: TextSpan(text: label, style: inline),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final fontSize = scaler.scale(inline.fontSize ?? 16);
    // Icon, its gap, the chip's padding and margin (see _ProtectedChip).
    final natural = labelPainter.width + fontSize * 0.85 + 3 + 2 * kSpace4 + 2;
    labelPainter.dispose();
    // A few px of slack: the editor reserves room for the caret, and a chip
    // one pixel too wide would still drop to the next line.
    final left = width - x - 8;
    if (natural <= left || left < width * 0.35) return null;
    // The label's own width: the chip's padding and margin sit outside it.
    return left - 2 * kSpace4 - 2;
  }

  TextSpan readTextSpan(
    BuildContext context, {
    TextStyle? style,
    bool tappable = false,
    Widget Function(String source)? taskBuilder,
    TextRange? revealRange,
  }) => _textSpan(
    context,
    style,
    withComposing: false,
    interactive: false,
    tappable: tappable,
    taskBuilder: taskBuilder,
    revealRange: revealRange,
  );

  TextRange? searchRevealRange(String query, {int? preferredOffset}) {
    var offset = 0;
    for (final (blockIndex, block) in document.blocks.indexed) {
      if (block.isProtected) {
        offset++;
        offset += document.gapAfter(blockIndex).length;
        continue;
      }
      for (final part in block.parts) {
        final text = part.isAtom ? part.label! : part.text;
        final hit = findSearchRevealRange(text, query);
        if (hit != null) {
          return TextRange(
            start: offset + (part.isAtom ? 0 : hit.start),
            end: offset + (part.isAtom ? 1 : hit.end),
          );
        }
        offset += part.text.length;
      }
      offset += document.gapAfter(blockIndex).length;
    }
    return findSearchRevealRange(text, query, preferredOffset: preferredOffset);
  }

  /// Spans for visible-text range [start, end): the blocks overlapping it,
  /// sliced to the range with the same span code (P12k editing window and
  /// the static chunks around it).
  TextSpan rangeSpan(
    BuildContext context,
    TextStyle? style, {
    required int start,
    required int end,
    required bool withComposing,
  }) {
    final ranges = document.blockRanges;
    if (ranges.isEmpty || start >= end) return TextSpan(style: style);
    int blockAt(int offset) {
      for (var i = 0; i < ranges.length - 1; i++) {
        if (offset < ranges[i + 1].start) return i;
      }
      return ranges.length - 1;
    }

    final first = blockAt(start);
    final last = blockAt(end - 1);
    final full = _textSpan(
      context,
      style,
      withComposing: withComposing,
      firstBlock: first,
      lastBlock: last,
      trailingGap: true,
    );
    final base = ranges[first].start;
    return _sliceSpan(full, start - base, end - base);
  }

  TextSpan _textSpan(
    BuildContext context,
    TextStyle? style, {
    required bool withComposing,
    bool interactive = true,
    bool tappable = false,
    Widget Function(String source)? taskBuilder,
    int firstBlock = 0,
    int? lastBlock,
    bool trailingGap = false,
    TextRange? revealRange,
  }) {
    final children = <InlineSpan>[];
    // Folding off (no note scope or store): no outline work per keystroke.
    final foldOn = foldScope != null && FoldStore.instance != null;
    final outline = foldOn ? outlineOf(document) : const <OutlineLine>[];
    final folded = foldOn ? foldedParentLineStarts : const <int>{};
    final hidden = folded.isEmpty
        ? const <TextRange>[]
        : hiddenRanges(document, folded);
    if (!interactive && foldScope != null && FoldStore.instance != null) {
      _syncFoldRecognizers(outline.where((line) => line.isFoldable));
    } else {
      for (final recognizer in _foldRecognizers.values) {
        recognizer.dispose();
      }
      _foldRecognizers.clear();
    }
    final hiddenStyle = (style ?? DefaultTextStyle.of(context).style).copyWith(
      fontSize: 0.01,
      height: 0,
      color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0),
    );
    final glyphs = <int, bool>{};
    for (final line in outline) {
      if (foldScope == null || FoldStore.instance == null) continue;
      if (!line.isFoldable || line.blockIndex == null) continue;
      final block = document.blocks[line.blockIndex!];
      if (block.style == AnthorumBlockStyle.bulletList) {
        glyphs[line.start + line.text.length - line.text.trimLeft().length] =
            folded.contains(line.start);
      } else if (block.style == AnthorumBlockStyle.taskLine) {
        glyphs[line.start] = false;
      }
    }
    // A glyph inside a hidden range (a folded child that is itself a parent)
    // is rendered hidden with its line, not as a glyph.
    final sortedGlyphs = [
      for (final entry in glyphs.entries)
        if (!hidden.any((r) => r.start <= entry.key && entry.key < r.end))
          entry,
    ]..sort((a, b) => a.key.compareTo(b.key));
    // Parts arrive in text order, so moving pointers keep this linear: each
    // part looks only at the glyphs and hidden ranges it overlaps.
    var glyphAt = 0;
    var hiddenAt = 0;
    void addText(
      String text,
      int offset,
      TextStyle textStyle,
      TextRange composing,
    ) {
      final end = offset + text.length;
      while (hiddenAt < hidden.length && hidden[hiddenAt].end <= offset) {
        hiddenAt++;
      }
      final overlapping = <TextRange>[
        for (var h = hiddenAt; h < hidden.length && hidden[h].start < end; h++)
          hidden[h],
      ];
      void plain(String piece, int at) => _addTextSpans(
        children,
        piece,
        at,
        style: textStyle,
        composing: composing,
        revealRange: revealRange,
        hiddenRanges: overlapping,
        hiddenStyle: hiddenStyle,
      );
      while (glyphAt < sortedGlyphs.length &&
          sortedGlyphs[glyphAt].key < offset) {
        glyphAt++;
      }
      var cursor = 0;
      while (glyphAt < sortedGlyphs.length && sortedGlyphs[glyphAt].key < end) {
        final entry = sortedGlyphs[glyphAt++];
        final relative = entry.key - offset;
        if (relative > cursor) {
          plain(text.substring(cursor, relative), offset + cursor);
        }
        children.add(
          TextSpan(
            text: entry.value ? '▸' : text[relative],
            style: textStyle,
            recognizer: !interactive ? _foldRecognizers[entry.key] : null,
          ),
        );
        cursor = relative + 1;
      }
      if (cursor < text.length || text.isEmpty) {
        plain(text.substring(cursor), offset + cursor);
      }
    }

    var widgetAt = 0;
    WidgetSpan widgetSpan({
      required Widget child,
      required int offset,
      PlaceholderAlignment? alignment,
      TextBaseline? baseline,
    }) {
      while (widgetAt < hidden.length && hidden[widgetAt].end <= offset) {
        widgetAt++;
      }
      final isHidden =
          widgetAt < hidden.length && hidden[widgetAt].start <= offset;
      return WidgetSpan(
        alignment: alignment ?? PlaceholderAlignment.bottom,
        baseline: baseline,
        // The paragraph already scales a WidgetSpan by the text scale; text
        // inside it must not scale again (persona night N-008: a task in
        // Journal at 1.5x drew its text at 2.25x).
        child: isHidden
            ? const SizedBox.shrink()
            : MediaQuery.withNoTextScaling(child: child),
      );
    }

    // An empty document has no blocks: the window then renders nothing.
    final last = math.min(
      lastBlock ?? document.blocks.length - 1,
      document.blocks.length - 1,
    );
    var global = firstBlock == 0 ? 0 : document.blockRanges[firstBlock].start;
    for (var i = firstBlock; i <= last; i++) {
      final block = document.blocks[i];
      final previous = i > 0 ? document.blocks[i - 1] : null;
      final stripHeight = interactive && previous != null
          ? (_taskHasStrip(previous)
                    ? taskStripHeights[previous.id] ?? 0.0
                    : 0.0) +
                (failedArticleStripHeights[previous.id] ?? 0.0)
          : 0.0;
      final reserveStrip = stripHeight > 0;
      if (taskBuilder != null && block.style == AnthorumBlockStyle.taskLine) {
        children.add(
          widgetSpan(
            offset: global,
            child: SizedBox(
              width: imageContentWidth,
              child: taskBuilder(block.originalSource),
            ),
          ),
        );
        global += block.visibleText.length;
      } else if ((block.isProtected
              ? _inlineTableCells(block.originalSource)
              : null)
          case final rows?) {
        children.add(
          widgetSpan(
            offset: global,
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: EdgeInsets.only(top: stripHeight),
              child: SizedBox(
                width: imageContentWidth,
                child: () {
                  final lockedByDefault = interactive && onTableCellTap != null
                      ? tablesLockedByDefault()
                      : null;
                  final locked = lockedByDefault == null
                      ? null
                      : lockedByDefault !=
                            _flippedTableLocks.contains(block.id);
                  return _TypstTableView(
                    rows: rows,
                    onTap: (interactive || tappable)
                        ? () => onProtectedTap(block.id)
                        : null,
                    locked: locked,
                    onToggleLock: () => toggleTableLock(block.id),
                    onCellTap: (r, c) => onTableCellTap?.call(block.id, r, c),
                  );
                }(),
              ),
            ),
          ),
        );
        global++;
      } else if (block.isProtected && block.protectedLabel == 'Code') {
        final range = document.blockRanges[i];
        children.add(
          widgetSpan(
            offset: global,
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: EdgeInsets.only(top: stripHeight),
              child: SizedBox(
                width: imageContentWidth ?? 320,
                child: _CodeBlock(
                  source: block.originalSource,
                  onTap: interactive || tappable
                      ? () {
                          // The caret on the block lets Convert to board find a mermaid fence.
                          if (interactive) {
                            selection = TextSelection.collapsed(
                              offset: range.start,
                            );
                          }
                          onProtectedTap(block.id);
                        }
                      : null,
                ),
              ),
            ),
          ),
        );
        global++;
      } else if (block.isProtected && block.protectedLabel == 'Habits') {
        children.add(
          widgetSpan(
            offset: global,
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: EdgeInsets.only(top: stripHeight),
              child: SizedBox(
                width: imageContentWidth ?? 320,
                child: HabitChart(
                  habits: _habits(),
                  onToggle: interactive ? toggleHabit : null,
                ),
              ),
            ),
          ),
        );
        global++;
      } else if (block.isProtected && block.protectedLabel == 'Equation') {
        children.add(
          widgetSpan(
            offset: global,
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: EdgeInsets.only(top: stripHeight),
              child: MathView(
                key: ValueKey('math-${block.id}'),
                source: block.originalSource.trim(),
                rules: mathRules(block.originalSource),
                style: _styleFor(
                  context,
                  style,
                  AnthorumBlockStyle.paragraph,
                  1,
                  const AnthorumInlineStyle(),
                ),
                block: true,
                maxWidth: imageContentWidth,
                onTap: interactive || tappable
                    ? () => onProtectedTap(block.id)
                    : null,
              ),
            ),
          ),
        );
        global++;
      } else if (block.isProtected) {
        children.add(
          widgetSpan(
            offset: global,
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: EdgeInsets.only(top: stripHeight),
              child: _ProtectedChip(
                label: block.protectedLabel ?? 'Custom Typst',
                block: true,
                onTap: interactive || tappable
                    ? () => onProtectedTap(block.id)
                    : null,
                icon: Icons.code,
              ),
            ),
          ),
        );
        global++;
      } else {
        final taskDone =
            block.style == AnthorumBlockStyle.taskLine &&
            (block.visibleText.startsWith(taskCheckedGlyph) ||
                block.visibleText.startsWith(taskCancelledGlyph));
        // A Typst comment (e.g. the `// tylog:auto-entities` marker) never
        // reaches the PDF: drawn small and faint, still there to edit.
        final comment =
            block.style == AnthorumBlockStyle.paragraph &&
            block.visibleText.trimLeft().startsWith('//');
        final blockStart = children.length;
        for (final part in block.parts) {
          if (part.isAtom) {
            if (issueStatusMetadata.hasMatch(part.source!)) {
              children.add(
                widgetSpan(offset: global, child: const SizedBox.shrink()),
              );
              global++;
              continue;
            }
            if (part.source!.startsWith(r'$')) {
              final display = isDisplayMath(part.source!);
              children.add(
                widgetSpan(
                  offset: global,
                  alignment: display
                      ? PlaceholderAlignment.middle
                      : PlaceholderAlignment.baseline,
                  baseline: TextBaseline.alphabetic,
                  child: MathView(
                    key: ValueKey('math-${part.id}'),
                    source: part.source!,
                    rules: mathRules(part.source!),
                    style: _styleFor(
                      context,
                      style,
                      block.style,
                      block.headingLevel,
                      part.style,
                    ),
                    maxWidth: imageContentWidth,
                    onTap: interactive || tappable
                        ? () => onProtectedTap(part.id!)
                        : null,
                  ),
                ),
              );
              global++;
              continue;
            }
            final divider =
                block.style == AnthorumBlockStyle.paragraph &&
                    block.parts.length == 1
                ? dividerSpec(part.source!)
                : null;
            if (divider != null) {
              children.add(
                widgetSpan(
                  offset: global,
                  alignment: PlaceholderAlignment.middle,
                  child: SizedBox(
                    width: imageContentWidth ?? 320,
                    child: _DividerLine(
                      spec: divider,
                      onTap: interactive
                          ? () => onProtectedTap(part.id!)
                          : null,
                    ),
                  ),
                ),
              );
              global++;
              continue;
            }
            // Read mode never writes back to source, so an unknown wrapper
            // call (e.g. a hand-authored `#step[...]`) can safely be shown
            // as its real inner text instead of a truncated chip. Known
            // reference atoms (links, tags, citations, mentions) stay chips
            // in both modes since they're navigable, not just prose.
            if (!interactive && _isFootnote(part)) {
              children.add(
                widgetSpan(
                  offset: global,
                  alignment: PlaceholderAlignment.top,
                  child: _FootnoteMark(
                    number: _footnoteNumber(part),
                    text: part.label!,
                    style: _styleFor(
                      context,
                      style,
                      block.style,
                      block.headingLevel,
                      part.style,
                    ),
                  ),
                ),
              );
              global++;
              continue;
            }
            if (!interactive && !_isReferenceAtom(part.source!)) {
              final body = _atomBody(part.source!);
              final nested = _parseInline(body) ?? [AnthorumInline.text(body)];
              for (final nestedPart in nested) {
                if (nestedPart.isAtom) {
                  final resolvedKind = _refNoteKind(
                    nestedPart.source!,
                    resolveKind,
                  );
                  children.add(
                    widgetSpan(
                      offset: global,
                      alignment: PlaceholderAlignment.baseline,
                      baseline: TextBaseline.alphabetic,
                      child: _ProtectedChip(
                        label: _chipLabel(nestedPart),
                        block: false,
                        onTap: null,
                        unresolved: resolvedKind == 'unresolved',
                        icon: _atomIcon(
                          nestedPart.source!,
                          resolvedKind: resolvedKind,
                        ),
                        textStyle: _styleFor(
                          context,
                          style,
                          block.style,
                          block.headingLevel,
                          nestedPart.style,
                        ),
                        highlight:
                            revealRange != null &&
                            revealRange.start <= global &&
                            revealRange.end > global,
                      ),
                    ),
                  );
                  global++;
                } else {
                  addText(
                    nestedPart.text,
                    global,
                    _styleFor(
                      context,
                      style,
                      block.style,
                      block.headingLevel,
                      nestedPart.style,
                    ),
                    TextRange.empty,
                  );
                  global += nestedPart.text.length;
                }
              }
              continue;
            }
            final audioPath = audioBuilder == null
                ? null
                : _audioAtomPath(part.source!);
            if (audioPath != null) {
              children.add(
                widgetSpan(
                  offset: global,
                  alignment: PlaceholderAlignment.middle,
                  child: SizedBox(
                    width: math.max(240, imageContentWidth ?? 320),
                    child: audioBuilder!(audioPath, part.label!),
                  ),
                ),
              );
              global++;
              continue;
            }
            final imagePath = _imageAtomPath(part.source!);
            final onTap = interactive || (tappable && imagePath == null)
                ? () => onProtectedTap(part.id!)
                : null;
            final resolvedKind = _refNoteKind(part.source!, resolveKind);
            // A board link alone on its line is a small picture of the board.
            final boardId =
                imageResolver != null &&
                    block.parts.where((p) => p.text.trim().isNotEmpty).length ==
                        1
                ? linkedBoardId(part.source!)
                : null;
            if (boardId != null) {
              final open = interactive || tappable
                  ? () => onProtectedTap(part.id!)
                  : null;
              children.add(
                widgetSpan(
                  offset: global,
                  alignment: PlaceholderAlignment.middle,
                  child: BoardPreview(
                    key: ValueKey(part.id),
                    id: boardId,
                    title: _chipLabel(part),
                    load: imageResolver!,
                    onTap: open,
                    fallback: _ProtectedChip(
                      label: _chipLabel(part),
                      block: false,
                      onTap: open,
                      icon: _atomIcon(part.source!),
                      textStyle: _styleFor(
                        context,
                        style,
                        block.style,
                        block.headingLevel,
                        part.style,
                      ),
                    ),
                  ),
                ),
              );
              global++;
              continue;
            }
            final isImage =
                imagePath != null &&
                (imageResolver != null || _imageLayout(part.source!) != null);
            // Read mode: a link reads as words, so a long title wraps like
            // text after whatever precedes it (a timeline's "• 01:44")
            // instead of a chip box that drops to the next line whole.
            if (!interactive && imagePath == null) {
              final partStyle = _styleFor(
                context,
                style,
                block.style,
                block.headingLevel,
                part.style,
              );
              children.addAll(
                _inlineLinkSpans(
                  context,
                  id: part.id!,
                  label: _chipLabel(part),
                  icon: _atomIcon(part.source!, resolvedKind: resolvedKind),
                  style: partStyle,
                  unresolved: resolvedKind == 'unresolved',
                  onTap: onTap,
                  highlight:
                      revealRange != null &&
                      revealRange.start <= global &&
                      revealRange.end > global,
                ),
              );
              global++;
              continue;
            }
            final chipStyle = _styleFor(
              context,
              style,
              block.style,
              block.headingLevel,
              part.style,
            );
            // A link too long for the rest of its line stays on that line and
            // wraps inside itself (title under title), instead of dropping
            // whole below the text before it ("• 01:44").
            final fitWidth = isImage
                ? null
                : _chipFitWidth(
                    context,
                    prefix: children.sublist(blockStart),
                    style: chipStyle,
                    label: _chipLabel(part),
                  );
            final chip = _ProtectedChip(
              label: _chipLabel(part),
              block: false,
              maxWidth: fitWidth,
              onTap: isImage ? null : onTap,
              onLongPress:
                  interactive &&
                      onProtectedLongPress != null &&
                      RegExp(
                        r'^#(?:tylog|anthorum)\.ref-note\s*\(',
                      ).hasMatch(part.source!.trimLeft())
                  ? () => onProtectedLongPress!(part.id!)
                  : null,
              unresolved: resolvedKind == 'unresolved',
              icon: _atomIcon(part.source!, resolvedKind: resolvedKind),
              textStyle: _styleFor(
                context,
                style,
                block.style,
                block.headingLevel,
                part.style,
              ),
              highlight:
                  revealRange != null &&
                  revealRange.start <= global &&
                  revealRange.end > global,
            );
            children.add(
              widgetSpan(
                offset: global,
                // A chip sits on the text baseline like a word; an inline
                // image is a block and stays centred on the line. A wrapping
                // chip hangs from the line's top so its first line is level
                // with the text before it.
                alignment: isImage
                    ? PlaceholderAlignment.middle
                    : fitWidth != null
                    ? PlaceholderAlignment.top
                    : PlaceholderAlignment.baseline,
                baseline: TextBaseline.alphabetic,
                child: Padding(
                  padding: EdgeInsets.only(
                    top: identical(part, block.parts.first) ? stripHeight : 0,
                  ),
                  child: isImage
                      ? _InlineImage(
                          key: ValueKey(part.id),
                          controller: interactive ? this : null,
                          id: part.id!,
                          layout:
                              block.style == AnthorumBlockStyle.paragraph &&
                                  block.parts
                                          .where(
                                            (part) =>
                                                part.text.trim().isNotEmpty,
                                          )
                                          .length ==
                                      1
                              ? _imageLayout(part.source!)
                              : null,
                          contentWidth: imageContentWidth,
                          // Shares its block with text (the atom itself counts once).
                          fullLine:
                              block.parts
                                  .where((part) => part.text.trim().isNotEmpty)
                                  .length >
                              1,
                          assetPath: imagePath,
                          bytes: imageBytes(imagePath),
                          fallback: chip,
                          onTap: onTap,
                        )
                      : chip,
                ),
              ),
            );
            global++;
          } else {
            var partStyle = _styleFor(
              context,
              style,
              block.style,
              block.headingLevel,
              part.style,
            );
            if (taskDone) {
              partStyle = partStyle.copyWith(
                decoration: TextDecoration.lineThrough,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              );
            }
            if (comment) {
              partStyle = partStyle.copyWith(
                fontSize: (partStyle.fontSize ?? 16) * 0.7,
                color: Theme.of(context).colorScheme.outline,
              );
            }
            final reserveText =
                reserveStrip &&
                identical(part, block.parts.first) &&
                part.text.isNotEmpty;
            final leading = reserveText ? part.text.characters.first.length : 0;
            if (reserveText) {
              // Proportional leading puts about 78% above the baseline.
              addText(
                part.text.substring(0, leading),
                global,
                partStyle.copyWith(
                  leadingDistribution: TextLeadingDistribution.proportional,
                  height:
                      (partStyle.height ?? 1.55) +
                      stripHeight / (0.78 * (partStyle.fontSize ?? 16)),
                ),
                withComposing ? value.composing : TextRange.empty,
              );
            }
            final foldedTask =
                block.style == AnthorumBlockStyle.taskLine &&
                folded.contains(global) &&
                part.text.length > leading + 2;
            if (foldedTask) {
              addText(
                part.text.substring(leading, leading + 2),
                global + leading,
                partStyle,
                withComposing ? value.composing : TextRange.empty,
              );
              addText(
                part.text.substring(leading + 2),
                global + leading + 2,
                partStyle.copyWith(
                  decoration: TextDecoration.underline,
                  decorationStyle: TextDecorationStyle.dotted,
                ),
                withComposing ? value.composing : TextRange.empty,
              );
            } else {
              addText(
                part.text.substring(leading),
                global + leading,
                partStyle,
                withComposing ? value.composing : TextRange.empty,
              );
            }
            global += part.text.length;
          }
        }
      }
      // Must be the same gap document.visibleText used: the span's plain text
      // has to stay byte-identical to value.text or the TextField's caret and
      // selection geometry desync from the model.
      final gap = i < last || trailingGap || lastBlock == null
          ? document.gapAfter(i)
          : '';
      if (gap.isNotEmpty) {
        if (foldScope == null || FoldStore.instance == null) {
          children.add(TextSpan(text: gap, style: style));
        } else {
          addText(
            gap,
            global,
            style ?? DefaultTextStyle.of(context).style,
            TextRange.empty,
          );
        }
        global += gap.length;
      }
    }
    return TextSpan(style: style, children: children);
  }
}

/// The cells of a `#table(...)` as the editor draws it: one row per grid row,
/// a covered or filler slot blank, null when the table model refuses it.
List<List<_InlineCell>>? _inlineTableCells(String source) {
  final model = loadTypstTable(source).model;
  if (model == null) return null;
  final grid = model.grid;
  final text = model.table.source;
  final rows = [
    for (var r = 0; r < grid.rows; r++)
      [for (var c = 0; c < grid.columns; c++) const _InlineCell('', false)],
  ];
  for (final cell in grid.cells) {
    final body = cell.child?.body;
    final shown = body == null
        ? null
        : typstCellText(text.substring(body.start, body.end));
    final bold = (shown?.bold ?? false) || cell.group == TypstGroup.header;
    // A merged cell is one box: no edge inside its span (FR recheck, A24).
    for (var r = cell.row; r < cell.row + cell.rowSpan; r++) {
      for (var c = cell.column; c < cell.column + cell.colSpan; c++) {
        if (r >= grid.rows || c >= grid.columns) continue;
        rows[r][c] = _InlineCell(
          r == cell.row && c == cell.column ? shown?.text ?? '' : '',
          bold,
          right: c == cell.column + cell.colSpan - 1,
          bottom: r == cell.row + cell.rowSpan - 1,
        );
      }
    }
  }
  return rows;
}
