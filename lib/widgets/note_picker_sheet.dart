import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show queryNeedles, containsAnyNeedle;

import 'app_icons.dart';
import 'constants.dart';
import 'ds/app_search_field.dart';
import 'ds/app_sheet.dart';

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
    final above =
        anchor.bottom + kPickerPopoverMaxHeight > bounds.height &&
        anchor.top >= kPickerPopoverMaxHeight;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
      },
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(context).pop(),
            ),
          ),
          Positioned(
            left: left,
            top: above ? null : anchor.bottom,
            bottom: above ? bounds.height - anchor.top : null,
            width: kPickerPopoverWidth,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxHeight: kPickerPopoverMaxHeight,
              ),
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
    this.pendingNotes,
    this.searchHint = 'Filter notes',
  });

  static const createSentinel = 'create';

  /// Shown at once; [pendingNotes], when given, replaces them once it
  /// completes with a list (null keeps these).
  final List<NoteRef> notes;

  /// A fuller list still loading, such as the paged database read. The sheet
  /// opens straight away with [notes] and a progress bar instead of waiting
  /// for it (AU.5: the Note link picker took ~2 s to appear).
  final Future<List<NoteRef>?>? pendingNotes;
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

  static String _idSubtitle(NoteRef note) => note.id;

  @override
  Widget build(BuildContext context) => AppSheet.body(
    title: heading ?? 'Choose note',
    child: _PickerList(
      notes: notes,
      heading: heading,
      createLabel: createLabel,
      createLabelFor: createLabelFor,
      createSubtitle: createSubtitle,
      showDismissHint: showDismissHint,
      subtitleFor: subtitleFor,
      pendingNotes: pendingNotes,
      searchHint: searchHint,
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
    this.pendingNotes,
    this.searchHint = 'Filter notes',
  });

  final String searchHint;
  final List<NoteRef> notes;
  final Future<List<NoteRef>?>? pendingNotes;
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
  late List<NoteRef> _notes = widget.notes;
  late bool _loading = widget.pendingNotes != null;

  @override
  void initState() {
    super.initState();
    widget.pendingNotes?.then(
      (loaded) {
        if (!mounted) return;
        setState(() {
          if (loaded != null) _notes = loaded;
          _loading = false;
        });
      },
      onError: (Object _) {
        if (mounted) setState(() => _loading = false);
      },
    );
  }

  /// 0 exact title or alias, 1 title prefix, 2 a title word starting with
  /// [q], 3 elsewhere in the title, 4 alias, 5 id; null when nothing matches.
  static int? _rank(
    NoteRef note,
    String q,
    RegExp wordStart,
    List<String> needles,
  ) {
    final title = note.title.toLowerCase();
    final aliases = [for (final alias in note.aliases) alias.toLowerCase()];
    if (title == q || aliases.contains(q)) return 0;
    if (title.startsWith(q)) return 1;
    if (wordStart.hasMatch(title)) return 2;
    if (title.contains(q) || containsAnyNeedle(note.title, needles)) return 3;
    if (aliases.any((alias) => alias.contains(q)) ||
        note.aliases.any((alias) => containsAnyNeedle(alias, needles))) {
      return 4;
    }
    if (note.id.toLowerCase().contains(q)) return 5;
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final wordStart = RegExp(
      '(?:^|[^\\p{L}\\p{N}])${RegExp.escape(q)}',
      unicode: true,
    );
    final needles = queryNeedles(q);
    // Best match first, vault order within a tier.
    final tiers = List.generate(6, (_) => <NoteRef>[]);
    for (final note in _notes) {
      final rank = q.isEmpty ? 0 : _rank(note, q, wordStart, needles);
      if (rank != null) tiers[rank].add(note);
    }
    final filtered = [for (final tier in tiers) ...tier];
    final visible = filtered.take(_visibleLimit).toList();
    final typed = _query.trim();
    final create =
        widget.createLabelFor != null &&
            typed.isNotEmpty &&
            !_notes.any(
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
        if (_loading)
          const LinearProgressIndicator(
            key: ValueKey('note-picker-loading'),
            minHeight: 2,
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
