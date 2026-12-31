import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/anthorum_core.dart' show NoteRef;

import '../ds/app_icons.dart';
import '../ds/constants.dart';
import '../ds/dialogs.dart';
import '../ds/app_sheet.dart';
import '../ds/record_properties.dart';
import '../ds/remove_asks.dart';
import '../ds/snack.dart';
import '../ds/unsaved_guard.dart';
import 'cell_editor.dart';
import 'database_controller.dart';

/// Asks the user for one note to link in [column]; [cell] is the cell's current text.
/// [rowPath] is the path of the note being edited, which is never offered.
/// [allowCreate] false (a filter) hides the create row.
typedef PickRelation =
    Future<NoteRef?> Function(
      BuildContext context,
      TableColumn column,
      String cell, {
      Rect? anchor,
      String? rowPath,
      bool allowCreate,
    });

/// Extra controls for the record at [path] (News desk decisions), shown
/// above its fields; null shows none.
typedef RecordActions = Widget? Function(BuildContext context, String path);

/// Record actions that show part of the record themselves: the peek leaves
/// those rows, and its own Open page button, out.
abstract interface class RecordActionsTakeover {
  /// Columns the actions already show, so they get no row of their own.
  Set<String> get shownColumns;

  /// Whether the actions offer Open page themselves ([RecordPeekScope]).
  bool get offersOpenPage;
}

/// What the peek hands to its [RecordActions].
class RecordPeekScope extends InheritedWidget {
  const RecordPeekScope({
    super.key,
    required this.openPage,
    required this.unsaved,
    required super.child,
  });

  /// Saves the record and opens its page; null when the row has none.
  final VoidCallback? openPage;

  /// Record actions that take typing add a check here (true while it is not
  /// saved) and remove it when they go: the peek then asks before it leaves,
  /// and takes the check out when the person throws the text away. One still
  /// here at the end was never asked about.
  final Set<bool Function()> unsaved;

  static Set<bool Function()>? unsavedOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RecordPeekScope>()?.unsaved;

  static VoidCallback? openPageOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RecordPeekScope>()?.openPage;

  @override
  bool updateShouldNotify(RecordPeekScope oldWidget) =>
      openPage != oldWidget.openPage;
}

/// Values typed in a record that are not in the table. [row] is null when the
/// record is gone from it, [notice] names what another writer changed.
typedef UnsavedRow = ({int? row, List<String> values, String? notice});

/// Asks about values that could not be saved, and opens the record with them
/// again unless they are thrown away.
Future<void> keepUnsavedRow(
  BuildContext context,
  DatabaseController controller,
  UnsavedRow unsaved, {
  RecordActions? recordActions,
  void Function(String path)? onOpenPath,
  void Function(String url)? onOpenUrl,
  PickRelation? pickRelation,
}) async {
  final gone = unsaved.row == null;
  if (!context.mounted ||
      await confirmDiscardRowEdits(context, gone: gone) ||
      !context.mounted) {
    return;
  }
  await showRecordPeek(
    context,
    controller: controller,
    row: unsaved.row ?? -1,
    draft: unsaved.values,
    notice: unsaved.notice,
    recordActions: recordActions,
    onOpenPath: onOpenPath,
    onOpenUrl: onOpenUrl,
    pickRelation: pickRelation,
  );
}

/// Edits the Typst source of a note-table cell in its dialog. The rest of the
/// row is written as the table has it at that moment: it can be read again
/// while the dialog is open. The row's place when it was saved, else null.
Future<int?> editRichTableCell(
  BuildContext context,
  DatabaseController controller,
  int row,
  int column,
) async {
  var seen = controller.data!;
  final name = seen.columns[column].name;
  var source = seen.richSources[row]![column]!;
  final saved = await editRichCell(
    context,
    source: source,
    submit: (text) async {
      final now = controller.data!;
      if (!identical(now, seen)) {
        final at = controller.rowAfter(seen, row);
        final place = now.columns.indexWhere((c) => c.name == name);
        if (at == null || place < 0) {
          return 'This row is not in the table any more. Copy your text '
              'before you close this.';
        }
        final theirs = now.richSources[at]?[place] ?? now.rows[at][place];
        final changed = theirs != source;
        (seen, row, column, source) = (now, at, place, theirs);
        if (changed) {
          return 'This cell changed on the other device too. Save again to '
              'keep your text.';
        }
      }
      final values = [
        ...now.rows[row],
        for (var i = now.rows[row].length; i < now.columns.length; i++) '',
      ];
      values[column] = text;
      // The text as it was: nothing to write.
      if (text == source) return null;
      final result = await controller.commitRow(
        row,
        values,
        sourceColumn: column,
      );
      return result == SaveResult.saved
          ? null
          : controller.refusal ?? 'Could not save.';
    },
  );
  return saved ? row : null;
}

/// [values] typed over [row] of [before] in a table whose screen is gone:
/// writes them when the row still reads the same, else opens the record with
/// them over what is on screen now.
Future<void> keepLeftRow(
  NavigatorState navigator,
  DatabaseController left,
  TableData before,
  int row,
  List<String> values, {
  RecordActions? recordActions,
  void Function(String url)? onOpenUrl,
  PickRelation? pickRelation,
}) async {
  if (!navigator.mounted) return;
  // The screen's own controller goes with it.
  final controller = DatabaseController(left.source);
  try {
    await controller.load();
    if (controller.data == null) {
      // Only what was typed: the rest of the record is still in its table.
      final old = row >= 0 && row < before.rows.length
          ? before.rows[row]
          : const <String>[];
      return await _copyLeft(navigator, [
        for (final (i, value) in values.indexed)
          if (i >= old.length || old[i] != value) value,
      ]);
    }
    final typed = controller.typedAfter(before, row, values);
    if (typed.row case final at?) {
      final now = controller.data!.rows[at];
      if (listEquals(now, typed.values)) return;
      if (row < before.rows.length &&
          listEquals(now, before.rows[row]) &&
          await controller.commitRow(at, typed.values) == SaveResult.saved) {
        if (await controller.written()) return;
        return await _copyLeft(navigator, [
          for (final (i, value) in typed.values.indexed)
            if (i >= now.length || now[i] != value) value,
        ]);
      }
      if (controller.hasConflict) await controller.reload();
    }
    if (!navigator.mounted) return;
    await keepUnsavedRow(
      navigator.context,
      controller,
      (
        row: typed.row,
        values: typed.values,
        notice: controller.theirsNotice(typed.row, typed.theirs),
      ),
      recordActions: recordActions,
      onOpenUrl: onOpenUrl,
      pickRelation: pickRelation,
    );
  } finally {
    controller.dispose();
  }
}

/// The table can't be read, so no record can open with [values].
Future<void> _copyLeft(NavigatorState navigator, List<String> values) async {
  final text = values.where((value) => value.isNotEmpty).join('\n');
  // A cleared field leaves nothing to copy.
  if (text.isNotEmpty) await Clipboard.setData(ClipboardData(text: text));
  if (!navigator.mounted) return;
  showSnack(
    navigator.context,
    text.isEmpty
        ? 'Could not save.'
        : 'Could not save. Your text is on the clipboard.',
  );
}

/// [keepLeftRow] for what a record handed on when it closed.
Future<void> keepLeftUnsaved(
  NavigatorState navigator,
  DatabaseController left,
  UnsavedRow unsaved, {
  RecordActions? recordActions,
  void Function(String url)? onOpenUrl,
  PickRelation? pickRelation,
}) async {
  if (left.data case final data?) {
    await keepLeftRow(
      navigator,
      left,
      data,
      unsaved.row ?? -1,
      unsaved.values,
      recordActions: recordActions,
      onOpenUrl: onOpenUrl,
      pickRelation: pickRelation,
    );
  } else {
    await _copyLeft(navigator, unsaved.values);
  }
}

/// Opens the record of [row]. [draft] are values typed earlier and not saved
/// yet; [notice] is a line about them.
Future<void> showRecordPeek(
  BuildContext context, {
  RecordActions? recordActions,
  required DatabaseController controller,
  int row = -1,
  bool isNew = false,
  void Function(String path)? onOpenPath,
  void Function(String url)? onOpenUrl,
  PickRelation? pickRelation,
  List<String>? draft,
  String? notice,
}) async {
  _PeekState? peek;
  final navigator = Navigator.of(context);
  final paths = controller.data?.rowPaths ?? const <String>[];
  // A drag closes a sheet without a question, so none for record actions.
  final drag =
      isNew ||
      row < 0 ||
      row >= paths.length ||
      recordActions?.call(context, paths[row]) == null;
  final path =
      await showAppSheet<String>(
        context,
        isScrollControlled: true,
        enableDrag: drag,
        // Lifts the sheet above the keyboard, so the edited field stays in
        // sight (it was hidden behind it on a phone).
        builder: (sheet) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(sheet).bottom,
          ),
          child: _Peek(
            controller: controller,
            row: isNew ? -1 : row,
            draft: draft,
            notice: notice,
            snackContext: context,
            canOpenPage: onOpenPath != null,
            onOpenUrl: onOpenUrl,
            pickRelation: pickRelation,
            recordActions: recordActions,
            onReady: (state) => peek = state,
            onClose: (path) {
              // A dialog or a picker can stand over the sheet.
              final route = ModalRoute.of(sheet);
              if (route == null || route.isCurrent) {
                Navigator.of(sheet).pop(path);
              } else {
                Navigator.of(sheet).removeRoute(route, path);
              }
            },
          ),
        ),
      ).whenComplete(() async {
        await peek?._leave();
      });
  if (peek?._unsaved case final unsaved?) {
    if (!context.mounted) {
      return keepLeftUnsaved(
        navigator,
        controller,
        unsaved,
        recordActions: recordActions,
        onOpenUrl: onOpenUrl,
        pickRelation: pickRelation,
      );
    }
    return keepUnsavedRow(
      context,
      controller,
      unsaved,
      recordActions: recordActions,
      onOpenPath: onOpenPath,
      onOpenUrl: onOpenUrl,
      pickRelation: pickRelation,
    );
  }
  if (path != null) onOpenPath?.call(path);
}

/// Saves [values] as [row] and tells the user how it went ([count] changes).
Future<SaveResult> commitRowWithSnack(
  BuildContext snackContext,
  DatabaseController controller,
  int row,
  List<String> values, {
  required int count,
}) async {
  final result = await controller.commitRow(row, values);
  if (!snackContext.mounted) return result;
  final messenger = ScaffoldMessenger.of(snackContext)
    // A new message replaces the old one instead of queueing behind it.
    ..clearSnackBars();
  switch (result) {
    case SaveResult.saved:
      await _tellWritten(
        snackContext,
        controller,
        () => showSnack(
          snackContext,
          'Saved $count ${count == 1 ? 'change' : 'changes'}',
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => unawaited(_undo(messenger, controller)),
          ),
          persist: false,
          duration: const Duration(seconds: 6),
          bottomInset: kSnackAboveFab,
        ),
      );
    case SaveResult.failed:
      showSnack(snackContext, 'Could not save.', bottomInset: kSnackAboveFab);
    // The screen's conflict dialog reports a refused save.
    case SaveResult.changedOnDisk || SaveResult.readOnly:
      break;
  }
  return result;
}

Future<void> _undo(
  ScaffoldMessengerState messenger,
  DatabaseController controller,
) async {
  final result = await controller.undo();
  if (result == SaveResult.failed || result == SaveResult.readOnly) {
    showError(messenger, 'undo the change', StateError('Undo: ${result.name}'));
  }
}

/// Runs [tell] once the change is in its file, else says that it is not.
/// [shownBy]: where the Retry stood that asked for this try.
Future<void> _tellWritten(
  BuildContext snackContext,
  DatabaseController controller,
  VoidCallback tell, {
  ScaffoldMessengerState? shownBy,
}) async {
  final written = await controller.written();
  if (!snackContext.mounted) {
    // The table was left: a try that somebody asked for still answers.
    if (shownBy != null && !written) {
      showError(shownBy, 'save your page', StateError('Not written'));
    }
    return;
  }
  final messenger = ScaffoldMessenger.of(snackContext)..clearSnackBars();
  if (written) return tell();
  showSnack(
    snackContext,
    'Could not save your page. Your edits are still here.',
    action: SnackBarAction(
      label: 'Retry',
      onPressed: () => unawaited(
        _tellWritten(snackContext, controller, tell, shownBy: messenger),
      ),
    ),
    persist: true,
    bottomInset: kSnackAboveFab,
  );
}

String lockReasonText(String code) => switch (code) {
  'ext' => 'Imported file',
  'pack' => 'Installed pack',
  'openlabtwin' => 'Lab record',
  _ when code.startsWith('owner:') => 'Kept by ${code.substring(6)}',
  // A sentence for the person, not a code.
  _ when code.contains(' ') => code,
  _ => 'Read-only',
};

// Frame: db_peek_sheet, db_peek_edit
class _Peek extends StatefulWidget {
  const _Peek({
    this.canOpenPage = true,
    required this.controller,
    required this.row,
    required this.snackContext,
    required this.onReady,
    required this.onClose,
    this.panel = false,
    this.draft,
    this.notice,
    this.onOpenUrl,
    this.pickRelation,
    this.recordActions,
  });

  final DatabaseController controller;
  final int row;
  final List<String>? draft;
  final String? notice;
  final BuildContext snackContext;
  final PickRelation? pickRelation;
  final RecordActions? recordActions;
  final void Function(_PeekState) onReady;

  /// Closes the sheet or the panel; [path] is the page to open afterwards.
  final void Function(String? path) onClose;

  /// The side-panel form: saves each change at once, no sheet frame.
  final bool panel;
  final void Function(String url)? onOpenUrl;

  /// Whether whoever shows the record can open its page.
  final bool canOpenPage;

  @override
  State<_Peek> createState() => _PeekState();
}

class _PeekState extends State<_Peek> implements OpenRecord {
  late int _loadedRow;
  late List<String> _draft;
  late List<String> _loaded; // values as opened or last saved
  late TableData
  _opened; // a reload makes the controller's data another instance
  bool _following = false; // a reload this sheet asked for and follows
  // Bumped when the panel's values are reset, so a field that already holds
  // the refused text rebuilds from them.
  int _revision = 0;
  bool _closingCommitted = false;
  bool _busy = false;
  Future<bool>? _pendingCommit;
  late int _discards = widget.controller.discards;
  bool _failed = false; // the last save was refused; the draft is still here
  bool _gone = false; // the record left the table while it had unsaved values

  /// What is typed here and not in the table, after [_leave].
  UnsavedRow? _unsaved;

  /// Says which typed values another writer changed too.
  String? _theirs;
  int _copies = 0; // how often typed values went into a copy of the table

  /// The text of a field that is still open, by its column's name.
  final _open = <String, String>{};
  bool _left = false; // [_leave] has it
  late NavigatorState _navigator;

  /// The values with the text of a field that is still open.
  List<String> get _withOpen => [
    for (final (i, value) in _draft.indexed)
      _open[_opened.columns[i].name] ?? value,
  ];

  /// What the record actions hold typed ([RecordPeekScope.unsaved]).
  final _typing = <bool Function()>{};

  bool get _typed => _typing.any((typed) => typed());

  Future<bool> _mayLeave() async {
    if (!_typed) return true;
    final leave = await askDiscard(context);
    // Thrown away: what is still listed when it goes is kept.
    if (leave) _typing.clear();
    return leave;
  }

  /// The phone may close the app while it is out of view: the sheet keeps a
  /// changed record then, not only when it closes. A new row waits: it is not
  /// finished yet.
  late final _lifecycle = AppLifecycleListener(
    onHide: () {
      if (_loadedRow >= 0 && !_closingCommitted) unawaited(_commitOnClose());
    },
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _navigator = Navigator.of(context);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    widget.controller.openRecords.remove(this);
    exitSavers.remove(_commitOnClose);
    if (!_left && !_closingCommitted && _loadedRow >= 0) _keepAfterwards();
    super.dispose();
  }

  /// The screen went away with typed values in its panel.
  void _keepAfterwards() {
    final keep = widget;
    final before = _opened;
    final row = _loadedRow;
    final values = _withOpen;
    if (before.readOnly || before.isLocked(row)) return;
    unawaited(() async {
      await _pendingCommit;
      if (listEquals(values, _loaded)) return;
      await keepLeftRow(
        _navigator,
        keep.controller,
        // The row as it was opened or last saved.
        TableData(
          title: before.title,
          columns: before.columns,
          rows: List.of(before.rows)..[row] = List.of(_loaded),
          rowPaths: before.rowPaths,
        ),
        row,
        values,
        recordActions: keep.recordActions,
        onOpenUrl: keep.onOpenUrl,
        pickRelation: keep.pickRelation,
      );
    }());
  }

  @override
  void initState() {
    super.initState();
    _lifecycle;
    _loadedRow = widget.row;
    final data = _opened = widget.controller.data!;
    // A negative row is a new, empty draft that is added on close.
    _draft = _loadedRow < 0
        ? List.filled(data.columns.length, '')
        : List.of(data.rows[_loadedRow]);
    _loaded = List.of(_draft);
    if (widget.draft case final draft? when draft.length == _draft.length) {
      _draft = List.of(draft);
    }
    widget.controller.openRecords.add(this);
    exitSavers.add(_commitOnClose);
    widget.onReady(this);
  }

  @override
  int get openRow => _loadedRow;

  @override
  void copied(Map<int, List<String>> edited) {
    final values = edited[_loadedRow];
    if (values == null || values.length != _draft.length) return;
    _copies++;
    _draft = [
      for (var i = 0; i < _draft.length; i++)
        _draft[i] == values[i] ? _loaded[i] : _draft[i],
    ];
    if (!_dirty) _failed = false;
    _resetFields();
  }

  /// Builds the fields anew: the open one goes with its text.
  void _resetFields() {
    _theirs = null;
    _open.clear();
    _revision++;
  }

  bool get _dirty => !listEquals(_draft, _loaded);

  /// True when nothing is left to save.
  Future<bool> _commit() {
    final pending = _pendingCommit;
    if (pending != null) return pending;
    final future = _save();
    _pendingCommit = future;
    return future.whenComplete(() => _pendingCommit = null);
  }

  /// Unfocusing hands the focused field's text over in a microtask.
  Future<void> _unfocus() async {
    FocusManager.instance.primaryFocus?.unfocus();
    await Future<void>.microtask(() {});
  }

  bool get _stale => !identical(widget.controller.data, _opened);

  /// The table was read again under the record: follows its row, and keeps
  /// what is typed. False when the row is gone.
  bool _follow() {
    final now = widget.controller.data!;
    final discarded = _discards != widget.controller.discards;
    _discards = widget.controller.discards;
    final before = _opened;
    if (_loadedRow < 0) {
      if (discarded) return false;
      _draft = widget.controller.typedAfter(before, -1, _draft).values;
      _loaded = List.filled(now.columns.length, '');
      _opened = now;
      return true;
    }
    // The values as opened stand for the row: a save of it may be in [before].
    before.rows[_loadedRow] = List.of(_loaded);
    final (:row, :values, theirs: _) = widget.controller.typedAfter(
      before,
      _loadedRow,
      _draft,
    );
    final theirs = widget.controller
        .typedAfter(before, _loadedRow, _withOpen)
        .theirs;
    if (row == null) {
      // The open field goes with the record: its text counts too.
      final typed = _withOpen;
      _gone = !listEquals(typed, _loaded) && !discarded;
      if (_gone) {
        _draft = widget.controller.typedAfter(before, _loadedRow, typed).values;
      }
      return false;
    }
    _opened = now;
    _loadedRow = row;
    _loaded = List.of(now.rows[row]);
    _draft = discarded ? List.of(_loaded) : values;
    _theirs = widget.controller.theirsNotice(row, theirs) ?? _theirs;
    if (discarded) {
      _failed = false;
      _resetFields();
    }
    return true;
  }

  void _notSaved() {
    _failed = true;
    if (mounted) setState(() {});
  }

  Future<bool> _save() async {
    final controller = widget.controller;
    if (_gone) return false;
    if (_stale) {
      final told = _theirs;
      if (!_follow()) return !_gone;
      // Not on screen yet: the other writer's value is not replaced unseen.
      if (_theirs != told) {
        _notSaved();
        return false;
      }
    }
    final data = controller.data!;
    final sent = List<String>.of(_draft);
    if (data.readOnly || (_loadedRow >= 0 && data.isLocked(_loadedRow))) {
      return true;
    }
    if (_loadedRow < 0) {
      if (sent.every((v) => v.isEmpty)) return true;
      final added = await controller.addRow(sent);
      if (added == SaveResult.saved) {
        _loadedRow = controller.data!.rows.length - 1;
        _loaded = sent;
        _opened = controller.data!;
      } else {
        _notSaved();
      }
      if (!widget.snackContext.mounted) return added == SaveResult.saved;
      ScaffoldMessenger.of(widget.snackContext).clearSnackBars();
      switch (added) {
        case SaveResult.saved:
          await _tellWritten(
            widget.snackContext,
            controller,
            () => showSnack(
              widget.snackContext,
              'Row added',
              bottomInset: kSnackAboveFab,
            ),
          );
        case SaveResult.failed:
          showSnack(
            widget.snackContext,
            'Could not save.',
            bottomInset: kSnackAboveFab,
          );
        case SaveResult.changedOnDisk || SaveResult.readOnly:
          break;
      }
      return added == SaveResult.saved;
    }
    final original = _loaded;
    final count = List.generate(
      _draft.length,
      (i) => i,
    ).where((i) => i >= original.length || sent[i] != original[i]).length;
    if (count == 0 && sent.length == original.length) {
      _failed = false;
      return true;
    }
    final copies = _copies;
    final result = await commitRowWithSnack(
      widget.snackContext,
      controller,
      _loadedRow,
      sent,
      count: count,
    );
    if (result != SaveResult.saved) {
      _notSaved();
      return false;
    }
    _failed = false;
    // It went into the copy, not into this table.
    if (_copies != copies) return true;
    _loaded = sent;
    _theirs = null;
    return true;
  }

  Future<void> _commitOnClose() async {
    if (!_closingCommitted) {
      await _unfocus();
      await _commit();
    }
  }

  /// The sheet or panel goes away: saves, and leaves in [_unsaved] what could
  /// not be. A conflict is the screen's to ask about.
  Future<void> _leave() async {
    _left = true;
    final controller = widget.controller;
    await _commitOnClose();
    controller.openRecords.remove(this);
    if (_gone) {
      _unsaved = (row: null, values: _draft, notice: null);
    } else if (_failed && _dirty && controller.hasConflict) {
      if (controller.conflictScreen != null) return;
      final before = _opened;
      await controller.reload();
      final typed = controller.typedAfter(before, _loadedRow, _draft);
      _unsaved = (
        row: typed.row,
        values: typed.values,
        notice: controller.theirsNotice(typed.row, typed.theirs),
      );
    } else if (_failed && _dirty && identical(controller.data, _opened)) {
      _unsaved = (row: _loadedRow, values: _draft, notice: _theirs);
    }
  }

  Future<void> _delete() async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Delete row?',
      message: 'The row is removed from the file.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    final result = await widget.controller.deleteRow(_loadedRow);
    if (!mounted) return;
    if (result == SaveResult.saved) {
      _closingCommitted = true;
      widget.onClose(null);
    } else if (result != SaveResult.changedOnDisk &&
        widget.snackContext.mounted) {
      // The sheet would cover the snack: close it (the close keeps pending edits).
      widget.onClose(null);
      showSnack(
        widget.snackContext,
        widget.controller.refusal ?? 'Could not delete row.',
        bottomInset: kSnackAboveFab,
      );
    }
  }

  /// A rich note-table cell: the draft is saved first, then its Typst source is
  /// edited in the dialog; the sheet follows the reloaded table.
  Future<void> _editRich(int column) async {
    if (_busy || _loadedRow < 0) return;
    _busy = true;
    try {
      await _unfocus();
      if (!await _commit()) return;
      final data = widget.controller.data;
      if (!mounted ||
          _stale ||
          data?.richSources[_loadedRow]?[column] == null) {
        return;
      }
      final row = await editRichTableCell(
        context,
        widget.controller,
        _loadedRow,
        column,
      );
      if (row == null || !mounted) return;
      _following = true;
      try {
        await widget.controller.reload();
      } finally {
        _following = false;
      }
      final next = widget.controller.data;
      if (!mounted || next == null || row >= next.rows.length) return;
      setState(() {
        _opened = next;
        _loadedRow = row;
        _loaded = List.of(next.rows[row]);
        _draft = List.of(_loaded);
        _resetFields();
      });
    } finally {
      _busy = false;
    }
  }

  Future<void> _copy(String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!widget.snackContext.mounted) return;
    ScaffoldMessenger.of(widget.snackContext).clearSnackBars();
    showSnack(widget.snackContext, 'Copied', bottomInset: kSnackAboveFab);
  }

  Future<void> _go(int? Function(List<int> rows, int position) pick) async {
    if (_busy) return;
    _busy = true;
    await _unfocus();
    // Values that could not be saved stay on screen.
    if (!await _commit() || !mounted || _stale) {
      _busy = false;
      return;
    }
    final now = widget.controller.rows;
    if (pick(now, now.indexOf(_loadedRow)) != _loadedRow &&
        (!await _mayLeave() || !mounted || _stale)) {
      _busy = false;
      return;
    }
    final rows = widget.controller.rows;
    final next = pick(rows, rows.indexOf(_loadedRow));
    if (next != null) {
      setState(() {
        _loadedRow = next;
        _open.clear();
        _theirs = null;
        _draft = List.of(widget.controller.data!.rows[_loadedRow]);
        _loaded = List.of(_draft);
      });
    }
    _busy = false;
  }

  Future<void> _move(int direction) => _go((rows, position) {
    final next = position + direction;
    return position >= 0 && next >= 0 && next < rows.length ? rows[next] : null;
  });

  /// Panel: saves a changed field at once; a second pass catches a change
  /// made while the first save was in flight.
  Future<void> _changed() async {
    if (await _commit() && mounted) await _commit();
  }

  Future<void> _openPage() async {
    if (_busy) return;
    _busy = true;
    await _unfocus();
    // Asked last: after "Discard" nothing may keep the record open.
    if (mounted &&
        await _commit() &&
        mounted &&
        !_stale &&
        await _mayLeave() &&
        mounted &&
        !_stale) {
      _closingCommitted = true;
      widget.onClose(widget.controller.data!.rowPaths[_loadedRow]);
    } else {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      if (_stale && !_following && !_follow()) {
        // The record is gone; [_leave] hands on what was typed in it.
        if (!_closingCommitted) {
          _closingCommitted = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) widget.onClose(null);
          });
        }
        return const SizedBox.shrink();
      }
      final data = widget.controller.data!;
      if (widget.panel &&
          _loadedRow >= 0 &&
          _loadedRow < data.rows.length &&
          listEquals(_draft, _loaded) &&
          !listEquals(data.rows[_loadedRow], _loaded)) {
        // Undo or another writer changed the row: follow the controller.
        _loaded = List.of(data.rows[_loadedRow]);
        _draft = List.of(_loaded);
        _resetFields();
      }
      final rows = widget.controller.rows;
      final position = rows.indexOf(_loadedRow);
      final reason = data.lockedRows[_loadedRow];
      final file = !data.fixedColumns;
      final isNew = _loadedRow < 0;
      final title = _draft[0].isEmpty && _loadedRow < 0 ? 'New row' : _draft[0];
      final nav = [
        IconButton(
          tooltip: 'Previous record',
          onPressed: position > 0 ? () => _move(-1) : null,
          icon: const Icon(Icons.chevron_left),
        ),
        IconButton(
          tooltip: 'Next record',
          onPressed: position >= 0 && position < rows.length - 1
              ? () => _move(1)
              : null,
          icon: const Icon(Icons.chevron_right),
        ),
      ];
      final actions =
          !isNew &&
              widget.recordActions != null &&
              _loadedRow < data.rowPaths.length
          ? widget.recordActions!(context, data.rowPaths[_loadedRow])
          : null;
      final takeover = actions is RecordActionsTakeover
          ? actions as RecordActionsTakeover
          : null;
      final notice =
          _theirs ??
          (_failed && _dirty
              ? 'Could not save. Your changes are still here.'
              : widget.notice);
      final body = [
        if (notice != null)
          Padding(
            padding: const EdgeInsets.only(bottom: kSpace8),
            child: Text(
              notice,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (actions != null)
          RecordPeekScope(
            openPage: data.rowPaths.isEmpty || !widget.canOpenPage
                ? null
                : _openPage,
            unsaved: _typing,
            child: actions,
          ),
        RecordProperties(
          key: ValueKey(_revision),
          hidden: takeover?.shownColumns ?? const {},
          columns: data.columns,
          values: _draft,
          readOnly: data.readOnly,
          includeFirst: file,
          columnValues: file
              ? (i) => [
                  for (final row in data.rows) i < row.length ? row[i] : '',
                ]
              : null,
          onCopy: file ? _copy : null,
          onOpenUrl: widget.onOpenUrl,
          lockedReason: reason == null ? null : lockReasonText(reason),
          onPickLink: widget.pickRelation == null
              ? null
              : (index) async {
                  final note = await widget.pickRelation!(
                    context,
                    data.columns[index],
                    _draft[index],
                    rowPath: !isNew && _loadedRow < data.rowPaths.length
                        ? data.rowPaths[_loadedRow]
                        : null,
                  );
                  return note == null || note.id.isEmpty
                      ? null
                      : (id: note.id, title: note.title);
                },
          onEditRich: (index) =>
              !isNew && data.richSources[_loadedRow]?[index] != null
              ? () => unawaited(_editRich(index))
              : null,
          fixedLinks: (index) => isNew
              ? const {}
              : data.fixedLinks[_loadedRow]?[data.columns[index].name] ??
                    const {},
          onTyping: (index, text) {
            final name = data.columns[index].name;
            text == null ? _open.remove(name) : _open[name] = text;
          },
          onChanged: (index, text) {
            setState(() => _draft[index] = text);
            if (widget.panel) unawaited(_changed());
          },
        ),
        if (file &&
            !isNew &&
            !data.readOnly &&
            data.canDeleteRows &&
            reason == null)
          TextButton.icon(
            key: const Key('record-delete'),
            onPressed: _delete,
            icon: const Icon(AppIcons.delete),
            label: const Text('Delete row'),
          ),
        if (!isNew &&
            widget.canOpenPage &&
            data.rowPaths.isNotEmpty &&
            !(takeover?.offersOpenPage ?? false))
          OutlinedButton.icon(
            key: const Key('peek-open-page'),
            onPressed: _openPage,
            icon: const Icon(Icons.open_in_new),
            label: const Text('Open page'),
          ),
      ];
      if (!widget.panel) {
        final sheet = AppSheet(
          title: title,
          trailing: Row(mainAxisSize: MainAxisSize.min, children: nav),
          children: body,
        );
        return widget.recordActions == null
            ? sheet
            : UnsavedGuard(
                unsaved: () => _typed,
                ask: (_) => _mayLeave(),
                child: sheet,
              );
      }
      final theme = Theme.of(context);
      return Container(
        key: const Key('record-side-panel'),
        color: theme.colorScheme.surfaceContainerLow,
        padding: const EdgeInsets.all(kSpace16),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: theme.textTheme.titleLarge,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    key: const Key('record-side-close'),
                    tooltip: 'Close',
                    onPressed: () async {
                      if (await _mayLeave() && mounted) widget.onClose(null);
                    },
                    icon: const Icon(AppIcons.close),
                  ),
                ],
              ),
              const SizedBox(height: kSpace12),
              ...body,
            ],
          ),
        ),
      );
    },
  );
}

/// A record in the right-hand panel of a wide database screen. Hold a
/// [GlobalKey] to ask it to show another row or to close with a commit.
class RecordSidePanel extends StatefulWidget {
  const RecordSidePanel({
    super.key,
    required this.controller,
    required this.row,
    required this.snackContext,
    required this.onClose,
    this.onOpenUrl,
    this.pickRelation,
    this.recordActions,
  });

  final DatabaseController controller;
  final int row;
  final BuildContext snackContext;
  final void Function(String? path) onClose;
  final void Function(String url)? onOpenUrl;
  final PickRelation? pickRelation;
  final RecordActions? recordActions;

  @override
  State<RecordSidePanel> createState() => RecordSidePanelState();
}

class RecordSidePanelState extends State<RecordSidePanel> {
  _PeekState? _peek;

  /// Commits the shown record, then shows [row].
  Future<void> show(int row) async => _peek?._go((_, _) => row);

  /// Commits the shown record; returns what could not be saved.
  Future<UnsavedRow?> close() async {
    final peek = _peek;
    await peek?._leave();
    return peek?._unsaved;
  }

  @override
  Widget build(BuildContext context) => _Peek(
    controller: widget.controller,
    row: widget.row,
    snackContext: widget.snackContext,
    onOpenUrl: widget.onOpenUrl,
    pickRelation: widget.pickRelation,
    recordActions: widget.recordActions,
    panel: true,
    onReady: (state) => _peek = state,
    onClose: widget.onClose,
  );
}
