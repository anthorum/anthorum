part of '../rich_editor.dart';

/// Renders an image atom (`#image(...)`) as a real inline picture, loaded from
/// the vault via the controller's cached [bytes] future. While loading it shows
/// a compact placeholder; on a missing file / decode error it falls back to
/// [fallback] (the original path chip) so a dead reference is still visible.
class _InlineImage extends StatefulWidget {
  const _InlineImage({
    super.key,
    required this.bytes,
    required this.fallback,
    required this.onTap,
    required this.id,
    this.assetPath,
    this.controller,
    this.layout,
    this.contentWidth,
    this.fullLine = false,
  });

  final String id;

  /// Vault path of the picture; keys its fold state in [FoldStore].
  final String? assetPath;
  final AnthorumEditingController? controller;
  final (int, String)? layout;
  final double? contentWidth;
  final bool fullLine;
  final Future<Uint8List?> bytes;
  final Widget fallback;
  final VoidCallback? onTap;

  @override
  State<_InlineImage> createState() => _InlineImageState();
}

class _InlineImageState extends State<_InlineImage> {
  final LayerLink _link = LayerLink();
  final GlobalKey _targetKey = GlobalKey();
  OverlayEntry? _toolbar;
  bool _editing = false;
  Uint8List? _decodedData;

  @override
  void initState() {
    super.initState();
    widget.controller?.addListener(_changed);
  }

  @override
  void didUpdateWidget(_InlineImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bytes != widget.bytes) _decodedData = null;
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.removeListener(_changed);
      widget.controller?.addListener(_changed);
      _dismiss();
    }
  }

  void _changed() {
    if (!_editing) _dismiss();
  }

  void _dismiss() {
    if (_toolbar == null) return;
    _toolbar!.remove();
    _toolbar!.dispose();
    _toolbar = null;
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.controller?.removeListener(_changed);
    _toolbar?.remove();
    _toolbar?.dispose();
    super.dispose();
  }

  void _edit({int? width, String? align, int move = 0, bool delete = false}) {
    _editing = true;
    widget.controller!.editImage(
      widget.id,
      width: width,
      align: align,
      move: move,
      delete: delete,
    );
    _editing = false;
    if (delete) {
      _dismiss();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _toolbar == null) return;
        _dismiss();
        _select();
      });
    }
  }

  Future<void> _crop() async {
    final controller = widget.controller!;
    final document = controller.document;
    final source = controller.protectedSource(widget.id);
    final path = _imageAtomPath(source)!;
    final bytes = _decodedData!;
    _dismiss();
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (context) => ImageCropPage(
          bytes: bytes,
          onError: controller.onError,
          onDone: (bytes) async {
            if (!mounted ||
                !identical(controller.document, document) ||
                controller.protectedSource(widget.id) != source) {
              throw StateError('Image changed while cropping');
            }
            final next = await controller.imageWriter!(path, bytes);
            if (!mounted ||
                !identical(controller.document, document) ||
                controller.protectedSource(widget.id) != source) {
              throw StateError('Image changed while cropping');
            }
            controller.editImage(widget.id, path: next);
          },
        ),
      ),
    );
  }

  void _select() {
    if (widget.controller == null) {
      widget.onTap?.call();
      return;
    }
    if (_toolbar != null) return;
    final box = _targetKey.currentContext!.findRenderObject()! as RenderBox;
    final overlayBox =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    // A collapsed picture shows only its top strip; anchor below the strip.
    final folded =
        widget.assetPath != null &&
        (FoldStore.instance?.isFolded('asset:${widget.assetPath}') ?? false);
    final shown = folded
        ? math.min(box.size.height, kImageFoldHeight)
        : box.size.height;
    final origin = box.localToGlobal(Offset(0, shown), ancestor: overlayBox);
    final toolbarWidth = math.min(MediaQuery.sizeOf(context).width - 16, 360.0);
    final dx =
        origin.dx.clamp(
          8.0,
          math.max(8.0, overlayBox.size.width - toolbarWidth - 8),
        ) -
        origin.dx;
    final dy =
        origin.dy + 148 >
            overlayBox.size.height - MediaQuery.viewInsetsOf(context).bottom
        ? -box.size.height - 148.0
        : 4.0 - (box.size.height - shown);
    final blocks = widget.controller!.document.blocks;
    final index = blocks.indexWhere(
      (block) => block.parts.any((part) => part.id == widget.id),
    );
    final alone =
        index >= 0 &&
        blocks[index].style == AnthorumBlockStyle.paragraph &&
        blocks[index].parts
                .where((part) => part.text.trim().isNotEmpty)
                .length ==
            1;
    _toolbar = OverlayEntry(
      builder: (context) => Positioned(
        width: math.min(MediaQuery.sizeOf(context).width - 16, 360),
        child: CompositedTransformFollower(
          link: _link,
          showWhenUnlinked: false,
          targetAnchor: Alignment.bottomLeft,
          followerAnchor: Alignment.topLeft,
          offset: Offset(dx, dy),
          child: TextFieldTapRegion(
            child: TapRegion(
              groupId: this,
              child: Material(
                elevation: kElevation2,
                borderRadius: BorderRadius.circular(kRadiusSmall),
                child: Wrap(
                  children: [
                    if (_decodedData != null &&
                        widget.controller!.imageWriter != null)
                      IconButton(
                        tooltip: 'Crop',
                        onPressed: _crop,
                        icon: const Icon(Icons.crop),
                      ),
                    for (final (label, tooltip, width) in [
                      ('S', 'Small', 33),
                      ('M', 'Medium', 60),
                      ('Full', 'Full width', 100),
                    ])
                      Tooltip(
                        message: tooltip,
                        child: TextButton(
                          onPressed: () => _edit(width: width),
                          child: Text(label),
                        ),
                      ),
                    for (final (align, icon) in [
                      ('left', Icons.format_align_left),
                      ('center', Icons.format_align_center),
                      ('right', Icons.format_align_right),
                    ])
                      IconButton(
                        tooltip: 'Align $align',
                        onPressed: () => _edit(align: align),
                        icon: Icon(icon),
                      ),
                    for (final (label, icon, action)
                        in <(String, IconData, VoidCallback)>[
                          (
                            'Move image up',
                            Icons.arrow_upward,
                            () => _edit(move: -1),
                          ),
                          (
                            'Move image down',
                            Icons.arrow_downward,
                            () => _edit(move: 1),
                          ),
                          (
                            'Delete image',
                            AppIcons.delete,
                            () => _edit(delete: true),
                          ),
                          (
                            'Open image',
                            Icons.open_in_new,
                            () {
                              _dismiss();
                              widget.onTap?.call();
                            },
                          ),
                          if (FoldStore.instance case final store?
                              when widget.assetPath != null)
                            (
                              store.isFolded('asset:${widget.assetPath}')
                                  ? 'Show image'
                                  : 'Collapse image',
                              store.isFolded('asset:${widget.assetPath}')
                                  ? AppIcons.expand
                                  : AppIcons.collapse,
                              () {
                                _dismiss();
                                unawaited(
                                  store.toggle('asset:${widget.assetPath}'),
                                );
                              },
                            ),
                        ])
                      IconButton(
                        tooltip: label,
                        onPressed:
                            label == 'Move image up' &&
                                    (!alone || index == 0) ||
                                label == 'Move image down' &&
                                    (!alone || index == blocks.length - 1)
                            ? null
                            : action,
                        icon: Icon(icon),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    Overlay.of(context).insert(_toolbar!);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final layout = widget.layout;
    final contentWidth =
        widget.contentWidth ?? MediaQuery.sizeOf(context).width;
    final width = layout == null ? null : contentWidth * layout.$1 / 100;
    final maxHeight =
        MediaQuery.sizeOf(context).height * (layout == null ? 0.4 : 0.6);
    final picture = FutureBuilder<Uint8List?>(
      future: widget.bytes,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return Semantics(
            label: 'Image',
            child: const LoadingIndicator(size: kIconDense, strokeWidth: 2),
          );
        }
        final data = snapshot.data;
        if (data == null || data.isEmpty) return widget.fallback;
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: width ?? MediaQuery.sizeOf(context).width * 0.7,
            maxHeight: maxHeight,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(kRadiusSmall),
            child: Image.memory(
              data,
              width: width,
              fit: BoxFit.contain,
              semanticLabel: 'Image',
              frameBuilder: (context, child, frame, synchronous) {
                if (frame != null || synchronous) _decodedData = data;
                return child;
              },
              // Bound decoding to the display width, including for large originals.
              cacheWidth:
                  ((layout == null
                              ? MediaQuery.sizeOf(context).width
                              : contentWidth) *
                          MediaQuery.devicePixelRatioOf(context))
                      .round(),
              errorBuilder: (context, _, _) {
                _decodedData = null;
                return widget.fallback;
              },
            ),
          ),
        );
      },
    );
    final selectable = TapRegion(
      groupId: this,
      onTapOutside: (_) => _dismiss(),
      child: CompositedTransformTarget(
        key: _targetKey,
        link: _link,
        child: GestureDetector(
          onTap: widget.controller != null || widget.onTap != null
              ? _select
              : null,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(
                color: _toolbar == null
                    ? Colors.transparent
                    : Theme.of(context).colorScheme.primary,
                width: 2,
              ),
            ),
            child: picture,
          ),
        ),
      ),
    );
    final foldKey = widget.assetPath == null
        ? null
        : 'asset:${widget.assetPath}';
    final shown = foldKey == null
        ? selectable
        : ValueListenableBuilder<FoldStore?>(
            valueListenable: FoldStore.current,
            builder: (context, store, _) => store == null
                ? selectable
                : ListenableBuilder(
                    listenable: store,
                    builder: (context, _) {
                      final folded = store.isFolded(foldKey);
                      final picture = folded
                          ? _foldedStrip(selectable)
                          : selectable;
                      // The editor routes taps through selection, so its toggle lives
                      // in the image toolbar; the reading view gets a button.
                      if (widget.controller != null) return picture;
                      return ConstrainedBox(
                        // Min width keeps the button on tiny pictures.
                        constraints: const BoxConstraints(
                          minWidth: kImageFoldHeight,
                        ),
                        child: Stack(
                          children: [
                            picture,
                            Positioned(
                              top: kSpace4,
                              right: kSpace4,
                              child: IconButton.filledTonal(
                                visualDensity: VisualDensity.compact,
                                tooltip: folded
                                    ? 'Show image'
                                    : 'Collapse image',
                                icon: Icon(
                                  folded ? AppIcons.expand : AppIcons.collapse,
                                ),
                                onPressed: () =>
                                    unawaited(store.toggle(foldKey)),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          );
    final image = Padding(
      padding: const EdgeInsets.symmetric(vertical: kSpace4),
      child: layout == null
          ? shown
          : SizedBox(
              width: contentWidth,
              child: Align(
                alignment: switch (layout.$2) {
                  'left' => Alignment.centerLeft,
                  'right' => Alignment.centerRight,
                  _ => Alignment.center,
                },
                child: shown,
              ),
            ),
    );
    // A picture sharing its line with text fills the line, so the text wraps
    // above and below it as in the compiled page (Typst `align` is a block).
    return widget.fullLine
        ? SizedBox(
            width: contentWidth.isFinite ? contentWidth : double.infinity,
            child: Align(alignment: Alignment.centerLeft, child: image),
          )
        : image;
  }
}

/// One position of the note-view table grid. [right] and [bottom] say whether
/// the cell's edge is drawn there; inside a merged cell they are false.
class _InlineCell {
  const _InlineCell(
    this.text,
    this.bold, {
    this.right = true,
    this.bottom = true,
  });
  final String text;
  final bool bold, right, bottom;
}

class _TypstTableView extends StatelessWidget {
  const _TypstTableView({
    required this.rows,
    required this.onTap,
    this.locked,
    this.onToggleLock,
    this.onCellTap,
  });

  final List<List<_InlineCell>> rows;
  final VoidCallback? onTap; // opens the table screen

  /// Null: no inline editing. False: a cell tap edits that cell, and the
  /// expand icon opens the table screen. True: a tap opens the table screen.
  final bool? locked;
  final VoidCallback? onToggleLock;
  final void Function(int row, int column)? onCellTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final style = theme.textTheme.bodyMedium;
    final border = BorderSide(color: scheme.outlineVariant);
    // The buttons stand over the last header cell, which leaves them room.
    final under = locked == null
        ? 0.0
        : theme.materialTapTargetSize == MaterialTapTargetSize.padded
        ? 40.0
        : 32.0;
    final buttons = under * (locked == false && onTap != null ? 2 : 1);
    return Semantics(
      button: onTap != null,
      label: 'Table, ${rows.length} rows',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: kSpace4),
        child: Stack(
          children: [
            InkWell(
              onTap: locked == false ? null : onTap,
              borderRadius: BorderRadius.circular(kRadiusSmall),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final (widths, beside) = _columnWidths(
                    context,
                    constraints.maxWidth,
                    border,
                    buttons,
                  );
                  return Table(
                    columnWidths: widths,
                    border: TableBorder(
                      top: border,
                      bottom: border,
                      left: border,
                      right: border,
                    ),
                    children: [
                      for (final (r, row) in rows.indexed)
                        TableRow(
                          children: [
                            for (final (c, cell) in row.indexed)
                              TableCell(
                                // Cells draw the inside edges, so every edge of a
                                // row spans the row's full height.
                                verticalAlignment:
                                    TableCellVerticalAlignment.intrinsicHeight,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    border: Border(
                                      right: cell.right && c < row.length - 1
                                          ? border
                                          : BorderSide.none,
                                      bottom: cell.bottom && r < rows.length - 1
                                          ? border
                                          : BorderSide.none,
                                    ),
                                  ),
                                  child: InkWell(
                                    key: Key('table-cell-$r-$c'),
                                    onTap: locked == false && onCellTap != null
                                        ? () => onCellTap!(r, c)
                                        : null,
                                    child: Padding(
                                      // Beside the buttons, or under them when
                                      // the columns are too narrow for that.
                                      padding: EdgeInsets.fromLTRB(
                                        kSpace8,
                                        kSpace4 +
                                            (r == 0 && !beside ? under : 0),
                                        kSpace8 +
                                            (r == 0 &&
                                                    c == row.length - 1 &&
                                                    beside
                                                ? buttons
                                                : 0),
                                        kSpace4,
                                      ),
                                      child: Text(
                                        cell.text,
                                        style: cell.bold
                                            ? style?.copyWith(
                                                fontWeight: FontWeight.w600,
                                              )
                                            : style,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                    ],
                  );
                },
              ),
            ),
            if (locked != null)
              Positioned(
                top: 0,
                right: 0,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!locked! && onTap != null)
                      IconButton(
                        key: const Key('table-open'),
                        tooltip: 'Open as table',
                        visualDensity: VisualDensity.compact,
                        iconSize: 16,
                        icon: const Icon(Icons.open_in_full),
                        onPressed: onTap,
                      ),
                    IconButton(
                      key: const Key('table-lock'),
                      tooltip: locked! ? 'Unlock to edit cells' : 'Lock table',
                      visualDensity: VisualDensity.compact,
                      iconSize: 16,
                      icon: Icon(
                        locked! ? Icons.lock_outline : Icons.lock_open,
                      ),
                      onPressed: onToggleLock,
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Weighted by the longest cell, but a column is never narrower than its
  /// longest word, so a short word is not broken mid-word. When the longest
  /// words of all columns cannot fit [available], the plain weights stay.
  /// shortcut: the longest word is picked by character count and measured
  /// once per column; a narrower glyph run that is longer in characters can win.
  ///
  /// The last header gets [buttons] more room, unless the columns don't fit
  /// then: the second value is false and the headers go under the buttons.
  (Map<int, TableColumnWidth>, bool) _columnWidths(
    BuildContext context,
    double available,
    BorderSide border,
    double buttons,
  ) {
    final style = Theme.of(context).textTheme.bodyMedium;
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    double widthOf(String word, bool bold) {
      final painter = TextPainter(
        text: TextSpan(
          text: word,
          style: bold ? style?.copyWith(fontWeight: FontWeight.w600) : style,
        ),
        textDirection: direction,
        textScaler: scaler,
      )..layout();
      final width = painter.width.ceilToDouble() + 2 * kSpace8 + border.width;
      painter.dispose();
      return width;
    }

    final weights = <double>[];
    final minimums = <double>[];
    for (final column in rows.first.asMap().keys) {
      var longest = 4;
      var word = '';
      var wordBold = false;
      for (final row in rows) {
        final _InlineCell(:text, :bold) = row[column];
        longest = math.max(longest, text.length);
        for (final part in text.split(RegExp(r'\s+'))) {
          if (part.length > word.length) {
            word = part;
            wordBold = bold;
          }
        }
      }
      weights.add(longest.clamp(4, 30).toDouble());
      minimums.add(widthOf(word, wordBold));
    }
    var beside = true;
    if (buttons > 0) {
      final _InlineCell(:text, :bold) = rows.first.last;
      final header = [
        for (final word in text.split(RegExp(r'\s+'))) widthOf(word, bold),
      ].reduce(math.max);
      final room = math.max(minimums.last, header + buttons);
      final others = minimums.fold(0.0, (a, b) => a + b) - minimums.last;
      beside = others + room <= available;
      if (beside) minimums.last = room;
    }
    final flex = {
      for (final (i, weight) in weights.indexed) i: FlexColumnWidth(weight),
    };
    if (!available.isFinite ||
        minimums.fold(0.0, (a, b) => a + b) > available) {
      return (flex, beside);
    }
    // Give a column its minimum when its weighted share is smaller, then share
    // what is left among the others by weight; repeat until stable.
    final pinned = <int>{};
    var changed = true;
    while (changed) {
      changed = false;
      final left = available - pinned.fold(0.0, (sum, i) => sum + minimums[i]);
      final total = [
        for (final (i, w) in weights.indexed)
          if (!pinned.contains(i)) w,
      ].fold(0.0, (a, b) => a + b);
      for (final (i, w) in weights.indexed) {
        if (!pinned.contains(i) && left * w / total < minimums[i]) {
          pinned.add(i);
          changed = true;
        }
      }
    }
    if (pinned.isEmpty) return (flex, beside);
    return (
      {
        for (final i in flex.keys)
          i: pinned.contains(i) ? FixedColumnWidth(minimums[i]) : flex[i]!,
      },
      beside,
    );
  }
}

/// A ```` ``` ```` code fence drawn as a block that scrolls sideways (W67.C-14).
class _CodeBlock extends StatefulWidget {
  const _CodeBlock({required this.source, this.onTap});

  final String source;
  final VoidCallback? onTap;

  /// The code between the fences, without the language word and the last break.
  static String code(String source) {
    var body = source.trim();
    body = body.substring(3, math.max(3, body.length - 3));
    final lines = body.split('\n');
    if (lines.length > 1 &&
        RegExp(r'^[\p{L}\p{N}_-]*$', unicode: true).hasMatch(lines.first)) {
      lines.removeAt(0);
    }
    return lines.join('\n').replaceFirst(RegExp(r'\n$'), '');
  }

  @override
  State<_CodeBlock> createState() => _CodeBlockState();
}

class _CodeBlockState extends State<_CodeBlock> {
  // In memory only: nothing is written to the note.
  bool showTree = true;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final code = _CodeBlock.code(widget.source);
    final rows = parseAsciiTree(code);
    final asTree = rows != null && showTree;
    final scheme = theme.colorScheme;
    final Widget body = asTree
        ? Column(
            key: const Key('tree-view'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final row in rows)
                Padding(
                  padding: EdgeInsets.only(left: row.depth * kSpace16),
                  child: Row(
                    children: [
                      Icon(
                        row.isDir
                            ? AppIcons.folder
                            : Icons.insert_drive_file_outlined,
                        size: kIconSmall,
                        color: scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: kSpace8),
                      Flexible(child: Text(row.name)),
                      if (row.comment != null) ...[
                        const SizedBox(width: kSpace8),
                        Flexible(
                          child: Text(
                            row.comment!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
            ],
          )
        : SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Text(
              code,
              softWrap: false,
              style: theme.textTheme.bodyMedium?.apply(
                fontFamily: kMonoFontFamily,
                fontFamilyFallback: kMonoFontFallback,
                fontSizeFactor: 0.9,
              ),
            ),
          );
    final block = Container(
      key: asTree ? null : const Key('code-block-scroll'),
      width: double.infinity,
      padding: const EdgeInsets.all(kSpace8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(kRadiusMedium),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (rows != null)
            Align(
              alignment: Alignment.centerRight,
              child: IconButton(
                tooltip: showTree ? 'Show as text' : 'Show as tree',
                icon: Icon(showTree ? Icons.code : Icons.account_tree_outlined),
                onPressed: () => setState(() => showTree = !showTree),
              ),
            ),
          body,
        ],
      ),
    );
    return widget.onTap == null
        ? block
        : Semantics(
            label: 'Code',
            child: GestureDetector(onTap: widget.onTap, child: block),
          );
  }
}

/// A `#line(length: 100%)` divider drawn as a rule (W67.C-6).
class _DividerLine extends StatelessWidget {
  const _DividerLine({required this.spec, this.onTap});

  final DividerSpec spec;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final line = Padding(
      key: const Key('divider-line'),
      padding: const EdgeInsets.symmetric(vertical: kSpace8),
      child: SizedBox(
        width: double.infinity,
        height: spec.thickness,
        child: CustomPaint(
          painter: DividerPainter(spec, Theme.of(context).colorScheme.outline),
        ),
      ),
    );
    return onTap == null
        ? line
        : GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: line,
          );
  }
}

/// A raised number while reading; a tap shows the note's words.
class _FootnoteMark extends StatelessWidget {
  const _FootnoteMark({
    required this.number,
    required this.text,
    required this.style,
  });

  final int number;
  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: text,
    triggerMode: TooltipTriggerMode.tap,
    showDuration: const Duration(minutes: 1),
    margin: const EdgeInsets.symmetric(horizontal: kSpace16),
    textStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(
      color: Theme.of(context).colorScheme.onInverseSurface,
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: kSpace4),
      child: Text(
        '$number',
        semanticsLabel: 'Footnote $number',
        style: style.copyWith(
          fontSize: (style.fontSize ?? 16) * .75,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    ),
  );
}

class _ProtectedChip extends StatelessWidget {
  const _ProtectedChip({
    required this.label,
    required this.block,
    required this.onTap,
    this.onLongPress,
    required this.icon,
    this.unresolved = false,
    this.textStyle,
    this.highlight = false,
    this.maxWidth,
  });

  final String label;
  final bool block;

  /// Set when an inline chip wraps in place in the room left on its line;
  /// its icon then sits on the first line.
  final double? maxWidth;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final IconData icon;
  final bool unresolved;

  /// The style of the text run this chip sits in. A `WidgetSpan` does not
  /// inherit the surrounding `TextSpan` style — without this the label falls
  /// back to the Material default and the chip reads as a foreign object
  /// dropped into the sentence. Null for block chips, which stand alone.
  final TextStyle? textStyle;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final inline = textStyle?.copyWith(height: 1.55);
    final radius = BorderRadius.circular(block ? kRadiusMedium : kRadiusSmall);
    return Semantics(
      button: onTap != null,
      label: '$label, in the page',
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: block ? 0 : 1,
          vertical: block ? 2 : 0,
        ),
        child: Material(
          // Inline: a tint that sits under the prose rather than an opaque
          // block that interrupts it.
          color: highlight
              ? kSearchRevealFill
              : block
              ? scheme.surfaceContainerHighest
              : scheme.primary.withValues(alpha: 0.08),
          borderRadius: radius,
          child: InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            borderRadius: radius,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: block ? kSpace12 : kSpace4,
                vertical: block ? 10 : 1,
              ),
              // Bounded (not single-line-ellipsized) so a long extracted
              // label — e.g. a hand-authored `#step[...]` body — stays fully
              // readable instead of being cut to "…" after a few words.
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: maxWidth ?? MediaQuery.sizeOf(context).width * 0.7,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  // Inline chips are one line — center the icon with the text
                  // so it doesn't float above the baseline. Block chips can
                  // wrap to several lines, so keep their icon on the first.
                  crossAxisAlignment: block || maxWidth != null
                      ? CrossAxisAlignment.start
                      : CrossAxisAlignment.center,
                  children: [
                    SizedBox(
                      // A wrapping inline chip centres its icon on the first
                      // text line rather than at the very top.
                      height: maxWidth == null
                          ? null
                          : MediaQuery.textScalerOf(
                                  context,
                                ).scale(inline?.fontSize ?? 16) *
                                1.55,
                      child: Icon(
                        icon,
                        // Scales with the prose instead of fixing a 16px icon
                        // into a possibly-smaller run.
                        size: block ? 16 : (inline?.fontSize ?? 16) * 0.85,
                        color: block ? null : scheme.primary,
                      ),
                    ),
                    SizedBox(width: block ? 5 : 3),
                    Flexible(
                      child: Text(
                        label,
                        style: unresolved
                            ? (inline ?? const TextStyle()).copyWith(
                                color: scheme.onSurfaceVariant,
                                decoration: TextDecoration.underline,
                                decorationStyle: TextDecorationStyle.dashed,
                              )
                            : inline,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
