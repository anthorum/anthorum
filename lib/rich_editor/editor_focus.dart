import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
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

/// Lets a finger select text in the field that [builder] makes without the
/// keyboard: it covers half the page and moves the text away under the finger
/// (phone bug 2026-12-15). A tap opens it.
class SelectWithoutKeyboard extends StatefulWidget {
  const SelectWithoutKeyboard({
    super.key,
    required this.focusNode,
    required this.builder,
    this.enabled = true,
  });

  final EditorFocusNode focusNode;
  final bool enabled;

  /// The field is read only while `selecting`: Flutter asks for the keyboard
  /// with every change of a selection, also when a handle moves, and only a
  /// field that takes no text does not get it. It calls `tapped` on a tap.
  final Widget Function(
    BuildContext context,
    bool selecting,
    VoidCallback tapped,
  )
  builder;

  @override
  State<SelectWithoutKeyboard> createState() => _SelectWithoutKeyboardState();
}

class _SelectWithoutKeyboardState extends State<SelectWithoutKeyboard>
    with WidgetsBindingObserver {
  EditorFocusNode get _focus => widget.focusNode;

  /// A finger is on text that had no focus.
  bool _touched = false;

  /// The first tap of a double tap: its focus may still be on the way.
  bool _justTapped = false;

  bool _keyboardUp = false;

  /// The keyboard was here and is closed again (Back on Android), while this
  /// text kept the focus.
  bool _putAway = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _focus.addListener(_focusChanged);
  }

  @override
  void didUpdateWidget(SelectWithoutKeyboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode == _focus) return;
    oldWidget.focusNode.removeListener(_focusChanged);
    _focus.addListener(_focusChanged);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focus.removeListener(_focusChanged);
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    final up = View.of(context).viewInsets.bottom > 0;
    if (up != _keyboardUp) _putAway = !up && _focus.hasFocus;
    _keyboardUp = up;
  }

  void _focusChanged() {
    if (!_focus.hasFocus && !_touched) _focus.selectOnly = false;
    // New focus: its keyboard is still on the way, not put away.
    _putAway = false;
    setState(() {});
  }

  void _down(PointerDownEvent event) {
    final phone =
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    if (!phone ||
        !widget.enabled ||
        _justTapped ||
        event.kind != PointerDeviceKind.touch) {
      return;
    }
    if (_focus.hasFocus) {
      if (!_putAway || _focus.selectOnly) return;
      // With the focus any selection would bring the keyboard back.
      _focus.unfocus();
    }
    _touched = _focus.selectOnly = true;
  }

  void _up(PointerEvent event) {
    _touched = false;
    // A scroll or a cancelled touch takes no focus. Drop the flag then, so a
    // later focus from code (timestamp, new note) still brings the keyboard.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_focus.hasFocus) _focus.selectOnly = false;
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _tapped() {
    _justTapped = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _justTapped = false);
    WidgetsBinding.instance.ensureVisualUpdate();
    if (_focus.selectOnly) setState(() => _focus.selectOnly = false);
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _down,
    onPointerUp: _up,
    onPointerCancel: _up,
    child: widget.builder(
      context,
      _focus.hasFocus && _focus.selectOnly,
      _tapped,
    ),
  );
}
