import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'app_icons.dart';
import 'constants.dart';
import 'app_popover.dart';
import '../desktop.dart';

/// Material 3 stops a bottom sheet here; on a wider window it is centred.
const kSheetMaxWidth = 640.0;

/// Width of a short choice shown next to its button.
const kPopoverWidth = 360.0;

/// Opens a modal bottom sheet. The only place the app calls
/// [showModalBottomSheet], so every sheet shares one drag handle and frame.
///
/// [builder] returns an [AppSheet] (or a widget built on one, such as a
/// picker). Set [isScrollControlled] when the sheet holds a text field or
/// needs more than half the screen.
///
/// On a large window ([kPopoverMinWindow]) a short choice opens next to what
/// was pressed (Material 3: a menu, not a bottom sheet). [popover] decides it;
/// by default every sheet that is not [isScrollControlled] is a short choice.
/// Sheets the app opens by itself stay at the bottom.
Future<T?> showAppSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  bool isDismissible = true,
  bool enableDrag = true,
  BoxConstraints? constraints,
  bool? popover,
  double popoverWidth = kPopoverWidth,
}) {
  final window = MediaQuery.sizeOf(context);
  final short = popover ?? (!isScrollControlled && constraints == null);
  if (short && isDismissible && window.width >= kPopoverMinWindow) {
    if (PopoverAnchor.anchor() case final anchor?) {
      return showPopover<T>(
        context,
        anchor: anchor,
        width: popoverWidth,
        builder: builder,
      );
    }
  }
  // No frame: the design system's way to open any sheet
  return showModalBottomSheet<T>(
    context: context,
    // AppSheet draws the handle, so the Material one would be a second handle.
    showDragHandle: false,
    isScrollControlled: isScrollControlled,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    // A full-height sheet would slide under the status bar; `useSafeArea`
    // would also cut it off above the system navigation, so cap the height.
    constraints:
        constraints ??
        (isScrollControlled
            ? BoxConstraints(
                // Passing constraints drops Material's own limit, so it is
                // repeated here (every tall sheet filled the Mac window).
                maxWidth: math.min(window.width, kSheetMaxWidth),
                maxHeight:
                    window.height -
                    // The view's own inset: under a SafeArea the padding the
                    // context reports is already zero.
                    View.of(context).viewPadding.top /
                        View.of(context).devicePixelRatio,
              )
            : null),
    builder: builder,
  );
}

// No frame: design-system component (lib/ds), drawn on the Components page
/// The one frame for bottom sheets: drag handle, `titleLarge` title, safe
/// area and [kSpace16] gutters. Open it with [showAppSheet].
///
/// The default constructor scrolls its [children] when they outgrow the sheet.
/// [AppSheet.body] takes a single child that manages its own scrolling or
/// flex (a search field above a list, for example).
class AppSheet extends StatelessWidget {
  const AppSheet({
    super.key,
    required this.title,
    required this.children,
    this.subtitle,
    this.trailing,
  }) : body = null,
       edgeToEdge = false;

  /// Keeps a scrolling or flex-based body bounded by the sheet height.
  const AppSheet.body({
    super.key,
    required this.title,
    required Widget child,
    this.subtitle,
    this.trailing,
    this.edgeToEdge = false,
  }) : body = child,
       children = const [];

  final String title;

  /// One or two lines of context under the title, such as the text a choice
  /// refers to.
  final String? subtitle;

  /// An action on the title row, such as Skip.
  final Widget? trailing;
  final List<Widget> children;
  final Widget? body;

  /// The body takes the whole width and keeps its own gutters.
  final bool edgeToEdge;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final popover = PopoverScope.of(context);
    final heading = Semantics(
      header: true,
      child: Text(
        title,
        style: popover
            ? theme.textTheme.titleMedium
            : theme.textTheme.titleLarge,
      ),
    );
    // A mouse user has no drag gesture to close a sheet: on a desktop a
    // dismissible sheet gets a Close button (desktop tester D-CLOSE,
    // 2026-12-17: "Choose note" could only be dragged down).
    final route = ModalRoute.of(context);
    final dismissible = route is ModalBottomSheetRoute && route.isDismissible;
    final close = isDesktopTarget(theme.platform) && dismissible
        ? IconButton(
            icon: const Icon(AppIcons.close),
            tooltip: 'Close',
            onPressed: () => Navigator.maybePop(context),
          )
        : null;
    final top = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!popover)
          Center(
            child: Container(
              width: kMinTapTarget,
              height: kSpace4,
              margin: const EdgeInsets.only(top: kSpace8, bottom: kSpace16),
              decoration: BoxDecoration(
                color: theme.colorScheme.onSurfaceVariant,
                borderRadius: BorderRadius.circular(kRadiusSmall),
              ),
            ),
          ),
        if (trailing == null && close == null)
          heading
        else
          Row(
            children: [
              Expanded(child: heading),
              ?trailing,
              ?close,
            ],
          ),
      ],
    );
    final content = [
      if (popover || !dismissible)
        top
      else
        // Material 3 has no X on a normal sheet: a tap on the handle closes
        // it too, for whoever doesn't know the swipe (role tests PT.9). The
        // tap area lies over the title row, so the sheet is not taller.
        Stack(
          alignment: Alignment.topCenter,
          children: [
            top,
            Semantics(
              button: true,
              label: 'Close',
              child: GestureDetector(
                key: const Key('sheet-handle'),
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.maybePop(context),
                child: const SizedBox.square(dimension: kMinTapTarget),
              ),
            ),
          ],
        ),
      if (subtitle != null) ...[
        const SizedBox(height: kSpace4),
        Text(
          subtitle!,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
      SizedBox(height: popover ? kSpace8 : kSpace12),
    ];
    final side = edgeToEdge ? 0.0 : kSpace16;
    return SafeArea(
      child: Padding(
        padding: popover
            ? EdgeInsets.symmetric(vertical: kSpace16, horizontal: side)
            : EdgeInsets.fromLTRB(side, 0, side, kSpace24),
        // The sheet already supplies the 16dp gutter, so rows inside it take
        // no inset of their own: their text lines up with the title.
        child: ListTileTheme.merge(
          contentPadding: EdgeInsets.zero,
          child: _content(content),
        ),
      ),
    );
  }

  Widget _content(List<Widget> content) => body != null
      ? Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (edgeToEdge)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: kSpace16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: content,
                ),
              )
            else
              ...content,
            Flexible(child: body!),
          ],
        )
      : SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [...content, ...children],
          ),
        );
}
