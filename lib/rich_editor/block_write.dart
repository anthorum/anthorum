import 'dart:io';

import 'package:anthorum_core/table.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../rich_editor.dart';
import 'package:anthorum_ui/ds/snack.dart';
import '../workspace_controller.dart';

/// A table, code block, formula or chip of a page, with the id it has now.
typedef _SpecialBlock = ({String id, String source});

/// The writing side of a dialog open on a protected block. Make it before the
/// dialog opens: the page may be read again from outside while it is open.
class BlockWrite {
  BlockWrite(this.context, this.workspace, this.controller, this.id)
    : _page = workspace.note,
      _before = _blocks(controller.document);

  final BuildContext context;
  final WorkspaceController workspace;
  final AnthorumEditingController controller;
  final String id;
  final String? _page;
  final List<_SpecialBlock> _before;

  /// Writes [next] where the block read [before]; [typed] is what was typed.
  Future<void> block(String before, String next, String typed) async {
    if (!context.mounted || next == before) return;
    final found = _find();
    if (found == null) return _copy('block', typed);
    final now = found.source.trim();
    if (now == before.trim()) {
      controller.replaceProtected(found.id, next);
    } else if (now != next.trim()) {
      await _writeOverOutside(found.id, next, 'block', typed);
    }
  }

  /// Writes [text] into the cell at [row], [column] of the table [model].
  Future<void> cell(
    TypstTableModel model,
    int row,
    int column,
    String text,
  ) async {
    if (!context.mounted) return;
    final found = _find();
    final now = found == null ? null : loadTypstTable(found.source).model;
    final old = _cellAt(model, row, column);
    final target = now == null ? null : _cellAt(now, row, column);
    if (found == null || now == null || old == null || target == null) {
      return _copy('table', text);
    }
    final changed = target.text != old.text;
    // In a table of another shape a different cell may stand at this place.
    if (changed &&
        (now.grid.rows != model.grid.rows ||
            now.grid.columns != model.grid.columns)) {
      return _copy('table', text);
    }
    final patch = patchTypstCellText(now, row, column, text);
    final next = patch.source;
    if (next == null) {
      // The clipboard message stays up; the reason is the second one.
      await _copy('table', text);
      final reason = patch.reason;
      if (context.mounted && reason != null) showSnack(context, reason);
    } else if (next == now.table.source) {
      return;
    } else if (!changed) {
      controller.replaceProtected(found.id, next);
    } else {
      await _writeOverOutside(found.id, next, 'table', text);
    }
  }

  /// The block as it stands now; null when it cannot be told for certain.
  _SpecialBlock? _find() {
    if (workspace.note != _page) return null;
    final now = _blocks(controller.document);
    final old = _before.firstWhere((block) => block.id == id);
    final twins = [
      for (final block in _before)
        if (block.source == old.source) block.id,
    ];
    final unchanged = [
      for (final block in now)
        if (block.source == old.source) block,
    ];
    if (unchanged.length == twins.length) return unchanged[twins.indexOf(id)];
    // Changed: the block at the same place among those of its kind.
    List<_SpecialBlock> ofKind(List<_SpecialBlock> blocks) => [
      for (final block in blocks)
        if (_kind(block.source) == _kind(old.source)) block,
    ];
    final olds = ofKind(_before);
    final news = ofKind(now);
    if (olds.length != news.length) return null;
    final found = news[olds.indexWhere((block) => block.id == id)];
    // A text that stood elsewhere before: the blocks changed places.
    return olds.any((block) => block.source == found.source) ? null : found;
  }

  /// [typed] has no certain place on the page any more.
  Future<void> _copy(String what, String typed) async {
    await Clipboard.setData(ClipboardData(text: typed));
    if (!context.mounted) return;
    showSnack(context, 'The $what changed; your text is on the clipboard.');
  }

  /// Writes [next] into a block that changed on both sides: the page takes the
  /// typed text, the text from outside goes to the conflict screen.
  Future<void> _writeOverOutside(
    String id,
    String next,
    String what,
    String typed,
  ) async {
    final theirs = controller.protectedSource(id);
    final outside = workspace.source;
    controller.replaceProtected(id, next);
    try {
      await workspace.keepOutsideText(outside);
    } on FileSystemException {
      // No copy could be made: the outside text stays on the page.
      controller.replaceProtected(id, theirs);
      await _copy(what, typed);
    }
  }
}

List<_SpecialBlock> _blocks(AnthorumDocument document) => [
  for (final block in document.blocks)
    if (block.isProtected)
      (id: block.id, source: block.originalSource)
    else
      for (final part in block.parts)
        if (part.isAtom) (id: part.id!, source: part.source!),
];

String _kind(String source) =>
    RegExp(r'^\s*(```|\$|//|#[\w.\-]*)').firstMatch(source)?[1] ?? '';

/// The source of the cell that covers [row], [column]; no record without one.
({String? text})? _cellAt(TypstTableModel model, int row, int column) {
  for (final k in model.grid.cells) {
    if (k.row <= row &&
        row < k.row + k.rowSpan &&
        k.column <= column &&
        column < k.column + k.colSpan) {
      final body = k.child?.body;
      return (
        text: body == null
            ? null
            : model.table.source.substring(body.start, body.end),
      );
    }
  }
  return null;
}
