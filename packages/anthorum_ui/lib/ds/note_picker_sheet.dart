// Surface: design system
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/anthorum_core.dart' show NameQuery, PageNames;

import 'app_icons.dart';
import 'constants.dart';
import 'app_search_field.dart';
import 'app_sheet.dart';

/// Returned by [NotePickerSheet] when its typed-text create row is tapped.
class NotePickerCreate {
  const NotePickerCreate(this.text);
  final String text;
}

/// The note picker as a popover anchored at [anchor] (a global rectangle),
/// for wide screens. Returns what [NotePickerSheet] returns: the chosen
/// [NoteRef], a [NotePickerCreate], or null when dismissed.
Future<Object?> showNotePickerPopover(
  BuildContext context, {
  required Rect anchor,
  required List<NoteRef> notes,
  String? heading,
  String Function(String typed)? createLabelFor,
  String Function(NoteRef note)? subtitleFor,
  String? createSubtitle,
}) {
  // The route fills its navigator, which need not start at the window's corner.
  final navigator = Navigator.of(context);
  final area = navigator.context.findRenderObject()! as RenderBox;
  return navigator.push<Object?>(
    PageRouteBuilder<Object?>(
      opaque: false,
      barrierColor: const Color(0x00000000),
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (_, _, _) => _PickerPopover(
        anchor: area.globalToLocal(anchor.topLeft) & anchor.size,
        bounds: area.size,
        child: _PickerList(
          notes: notes,
          heading: heading,
          showDismissHint: false,
          createLabelFor: createLabelFor,
          createSubtitle: createSubtitle,
          subtitleFor: subtitleFor ?? NotePickerSheet._idSubtitle,
          autofocus: true,
          inlineTitle: true,
        ),
      ),
    ),
  );
}

class _PickerPopover extends StatelessWidget {
  const _PickerPopover({
    required this.anchor,
    required this.bounds,
    required this.child,
  });

  final Rect anchor;
  final Size bounds;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final left =
        (anchor.left + kPickerPopoverWidth > bounds.width
                ? bounds.width - kPickerPopoverWidth
                : anchor.left)
            .clamp(0.0, double.infinity);
    // Below, or above where it fits there or has more room: in a low window
    // it is lower too, or its last row could not be reached.
    final below = bounds.height - anchor.bottom;
    final above = below < kPickerPopoverMaxHeight && anchor.top > below;
    final room = (above ? anchor.top : below).clamp(
      0.0,
      kPickerPopoverMaxHeight,
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
      },
      child: Stack(
        children: [
          Positioned.fill(
            child: Semantics(
              label: 'Close menu',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(context).pop(),
              ),
            ),
          ),
          Positioned(
            left: left,
            top: above ? null : anchor.bottom,
            bottom: above ? bounds.height - anchor.top : null,
            width: kPickerPopoverWidth,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: room),
              child: Material(
                key: const ValueKey('note-picker-popover'),
                color: Theme.of(context).colorScheme.surfaceContainerHigh,
                elevation: kElevation2,
                borderRadius: BorderRadius.circular(kRadiusSmall),
                child: Padding(
                  padding: const EdgeInsets.all(kSpace8),
                  child: child,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Bottom-sheet note picker with a filter field. The magic-menu choosers used
/// to render every note in the vault as one unsearchable ListView — unusable
/// at a few thousand notes. Returns the chosen [NoteRef], or
/// [NotePickerSheet.createSentinel] when the create row is tapped.
class NotePickerSheet extends StatelessWidget {
  const NotePickerSheet({
    super.key,
    required this.notes,
    this.heading,
    this.createLabel,
    this.createSubtitle,
    this.createLabelFor,
    this.showDismissHint = true,
    this.subtitleFor = _idSubtitle,
    this.searchHint = 'Filter pages',
    this.recency = const {},
  });

  static const createSentinel = 'create';

  final List<NoteRef> notes;

  final String? heading;

  /// Label for the create row; null hides it.
  final String? createLabel;

  /// A second line under the typed-text create row, for example
  /// `New organization`.
  final String? createSubtitle;

  /// When set, a last row offers to create a note from the typed text; shown
  /// only when the text is not empty and matches no title or alias exactly. A
  /// tap returns a [NotePickerCreate].
  final String Function(String typed)? createLabelFor;

  /// False hides the line 'Dismiss to use no filter'.
  final bool showDismissHint;
  final String Function(NoteRef) subtitleFor;

  /// The search field's hint; name what the rows are when they are not notes.
  final String searchHint;

  /// See [NameQuery.recency].
  final Map<String, int> recency;

  static String _idSubtitle(NoteRef note) => note.id;

  @override
  Widget build(BuildContext context) => AppSheet.body(
    title: heading ?? 'Choose page',
    child: _PickerList(
      notes: notes,
      heading: heading,
      createLabel: createLabel,
      createLabelFor: createLabelFor,
      createSubtitle: createSubtitle,
      showDismissHint: showDismissHint,
      subtitleFor: subtitleFor,
      searchHint: searchHint,
      recency: recency,
    ),
  );
}

/// Filter field and rows shared by the sheet and the popover. With [heading]
/// null and no sheet around it, no title is drawn; the popover draws its own.
class _PickerList extends StatefulWidget {
  const _PickerList({
    required this.notes,
    required this.heading,
    required this.showDismissHint,
    required this.subtitleFor,
    this.createLabel,
    this.createLabelFor,
    this.createSubtitle,
    this.autofocus = false,
    this.inlineTitle = false,
    this.searchHint = 'Filter pages',
    this.recency = const {},
  });

  final String searchHint;
  final Map<String, int> recency;
  final List<NoteRef> notes;
  final String? heading;
  final String? createLabel;
  final String Function(String typed)? createLabelFor;
  final String? createSubtitle;
  final bool showDismissHint;
  final String Function(NoteRef) subtitleFor;
  final bool autofocus;
  final bool inlineTitle;

  @override
  State<_PickerList> createState() => _PickerListState();
}

class _PickerListState extends State<_PickerList> {
  var _query = '';
  var _visibleLimit = 50;

  /// Folded at the first letter typed, and again for another list.
  List<PageNames>? _names;

  @override
  void didUpdateWidget(_PickerList old) {
    super.didUpdateWidget(old);
    if (!identical(old.notes, widget.notes)) _names = null;
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    // Best match first; the order of the list while nothing is typed.
    final filtered = q.isEmpty
        ? widget.notes
        : NameQuery(
            _query,
            recency: widget.recency,
          ).rank(_names ??= [for (final note in widget.notes) PageNames(note)]);
    final visible = filtered.take(_visibleLimit).toList();
    final typed = _query.trim();
    final create =
        widget.createLabelFor != null &&
            typed.isNotEmpty &&
            !widget.notes.any(
              (n) =>
                  n.title.toLowerCase() == q ||
                  n.aliases.any((a) => a.toLowerCase() == q),
            )
        ? typed
        : null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.inlineTitle && widget.heading != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              kSpace8,
              kSpace4,
              kSpace8,
              kSpace8,
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                widget.heading!,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          ),
        if (widget.heading != null && widget.showDismissHint)
          const ListTile(subtitle: Text('Dismiss to use no filter')),
        AppSearchField(
          hintText: widget.searchHint,
          autofocus: widget.autofocus,
          onChanged: (value) => setState(() => _query = value),
          onSubmitted: (_) {
            if (q.isNotEmpty && visible.isNotEmpty) {
              Navigator.pop(context, visible.first);
            }
          },
        ),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final item in visible)
                ListTile(
                  leading: Icon(iconForKind(item.kind)),
                  title: Text(item.title),
                  subtitle: Text(widget.subtitleFor(item)),
                  onTap: () => Navigator.pop(context, item),
                ),
              if (visible.length < filtered.length)
                ListTile(
                  leading: const Icon(AppIcons.overflow),
                  title: Text(
                    'Load more (${filtered.length - visible.length})',
                  ),
                  onTap: () => setState(() => _visibleLimit += 50),
                ),
            ],
          ),
        ),
        // Last, and below the list: always in view, however many pages match.
        if (create != null)
          ListTile(
            leading: const Icon(Icons.add),
            title: Text(widget.createLabelFor!(create)),
            subtitle: widget.createSubtitle == null
                ? null
                : Text(widget.createSubtitle!),
            onTap: () => Navigator.pop(context, NotePickerCreate(create)),
          ),
        if (widget.createLabel != null)
          ListTile(
            leading: const Icon(Icons.add),
            title: Text(widget.createLabel!),
            onTap: () => Navigator.pop(context, NotePickerSheet.createSentinel),
          ),
      ],
    );
  }
}
