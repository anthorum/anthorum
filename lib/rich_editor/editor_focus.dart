import 'package:flutter/widgets.dart';

/// The focus of the note editor. While [selectOnly] is set the editor takes
/// focus without opening the keyboard, so a long press selects text to copy
/// and the page stays where it is.
///
/// Holding the keyboard back here, not with `TextInputType.none`: Android
/// reads the input type only when the field connects and ignores
/// `TextInput.updateConfig`, so a field that connected with `none` never got
/// its keyboard back (0.42 to 0.50.1: a tap on a page opened no keyboard).
class EditorFocusNode extends FocusNode {
  bool selectOnly = false;

  @override
  bool consumeKeyboardToken() => super.consumeKeyboardToken() && !selectOnly;
}
