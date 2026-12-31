import 'package:flutter/widgets.dart';

import '../live/live_text.dart';
import '../rich_editor.dart';
import 'virtual_plain_editor.dart';

/// Puts [source], the text the open page has now, into its editors. [samePage]:
/// it was on screen already (another device or program changed it), so the
/// cursor stays where it was. [foldScope] is the page's path.
void showPageText(
  String source, {
  required bool samePage,
  required String? foldScope,
  required TextEditingController field,
  required AnthorumEditingController rich,
  required VirtualPlainEditorState? plain,
}) {
  // A save/sync round-trip can hand back a cosmetically different but
  // semantically identical source — e.g. trailing blank lines left by an
  // exited list. Reloading the rich editor then would clobber its live state,
  // wiping the empty line the user just opened to type on. Only reload when
  // the text on screen, a written block or the note header changes.
  final incoming = AnthorumDocument.parse(source);
  final current = rich.document;
  final changed =
      incoming.prefix != current.prefix ||
      incoming.visibleText != current.visibleText ||
      !sameWrittenBlocks(incoming, current);
  field.value = samePage
      ? movedValue(field.value, source)
      : TextEditingValue(text: source);
  if (samePage && !changed) return;
  rich.foldScope = foldScope;
  if (!samePage) return rich.loadSource(source);
  rich.takeSource(source);
  // Typed and not handed over yet: the editor merges that itself.
  if (plain != null && !plain.hasPendingChanges) plain.takeSource(rich.text);
}
