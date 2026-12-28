// Surface: whiteboard
/// The colours of a whiteboard (WB.14, WB.15): the droplet that picks a
/// colour from anything drawn on the board, the board's palette of picked
/// colours, and the palette made from a picture.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/loading.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'whiteboard_card_look.dart' show boardHexColor;
import 'whiteboard_ink.dart';
import 'whiteboard_selection.dart';
import 'whiteboard_items.dart' show colourBoardItems;

/// The droplet's glyph, on the top bar and in the palette bar.
const boardPickIcon = Icons.colorize_outlined;

/// How many colours a picture's palette can have.
const boardPaletteCounts = [3, 4, 5, 6, 8];

/// The colour drawn at [at] inside [boundary], over [background] where
/// nothing or something half clear is drawn; null outside it. Reads a picture
/// of the board as it is on screen, one pixel for each logical pixel.
Future<String?> readBoardPixel(
  RenderRepaintBoundary boundary,
  Offset at,
  Color background,
) async {
  if (!(Offset.zero & boundary.size).contains(at)) return null;
  final image = await boundary.toImage();
  try {
    final data = await image.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    );
    if (data == null) return null;
    final x = at.dx.floor().clamp(0, image.width - 1);
    final y = at.dy.floor().clamp(0, image.height - 1);
    final i = (y * image.width + x) * 4;
    final alpha = data.getUint8(i + 3) / 255;
    int part(int drawn, double under) =>
        (drawn * alpha + under * 255 * (1 - alpha)).round().clamp(0, 255);
    final rgb =
        part(data.getUint8(i), background.r) << 16 |
        part(data.getUint8(i + 1), background.g) << 8 |
        part(data.getUint8(i + 2), background.b);
    return '#${rgb.toRadixString(16).padLeft(6, '0')}';
  } finally {
    image.dispose();
  }
}

/// The droplet of one open board: on or off, and the colour it last picked.
/// It is off while the pen is on.
class BoardColors {
  BoardColors(this.pen);

  final BoardPen pen;
  bool _on = false;

  /// The colour last picked here, as `#rrggbb`.
  String? last;

  /// The pick that is being read, so a test can wait for it.
  Future<void> reading = Future.value();

  bool get on {
    if (pen.on) _on = false;
    return _on;
  }

  void toggle() {
    _on = !on;
    if (_on) pen.on = false;
  }
}

/// Wraps the board's canvas: while the droplet is on, a tap or click picks
/// the colour under it into the board's palette, and the palette bar shows.
class BoardColorSurface extends StatefulWidget {
  const BoardColorSurface({
    super.key,
    required this.colors,
    required this.host,
    required this.onChanged,
    required this.transform,
    required this.child,
    this.focus,
    this.enabled = true,
  });

  /// The board's viewer, which two fingers move and zoom.
  final TransformationController transform;

  final BoardColors colors;
  final BoardSelectionHost host;

  /// The droplet or the pen changed: the board's top bar shows it.
  final VoidCallback onChanged;
  final FocusNode? focus;

  /// False on a generated board: nothing is picked there.
  final bool enabled;
  final Widget child;

  @override
  State<BoardColorSurface> createState() => _BoardColorSurfaceState();
}

class _BoardColorSurfaceState extends State<BoardColorSurface> {
  final _boundary = GlobalKey();

  bool get _on => widget.enabled && widget.colors.on;

  /// The pointer that picks where it lifts.
  int? _pointer;
  bool _touch = false;
  Offset _last = Offset.zero;

  /// The fingers that move and zoom the board after a pinch began.
  final _fingers = <int, Offset>{};

  bool _accepts(PointerDownEvent e) {
    if (!_on) return false;
    if (_fingers.isNotEmpty || _pointer != null) {
      return e.kind == PointerDeviceKind.touch &&
          (_fingers.isNotEmpty || _touch);
    }
    return e.buttons != kSecondaryButton;
  }

  void _down(PointerDownEvent e) {
    if (_fingers.isNotEmpty || _pointer != null) {
      // Two fingers move and zoom the board: nothing is picked.
      if (_pointer case final first?) _fingers[first] = _last;
      _pointer = null;
      _fingers[e.pointer] = e.localPosition;
      return;
    }
    _pointer = e.pointer;
    _touch = e.kind == PointerDeviceKind.touch;
    _last = e.localPosition;
  }

  void _event(PointerEvent e) {
    if (_fingers.containsKey(e.pointer)) {
      return pinchBoard(widget.transform, _fingers, e);
    }
    if (e.pointer != _pointer) return;
    _last = e.localPosition;
    if (e is PointerUpEvent) _pick(e.localPosition);
    if (e is PointerUpEvent || e is PointerCancelEvent) _pointer = null;
  }

  void _pick(Offset at) {
    widget.focus?.requestFocus();
    final boundary =
        _boundary.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return;
    final background = Theme.of(context).scaffoldBackgroundColor;
    widget.colors.reading = () async {
      final String? hex;
      try {
        hex = paletteHex(await readBoardPixel(boundary, at, background));
      } on Object {
        // No picture of the board could be made: nothing is picked.
        return;
      }
      if (!mounted || hex == null) return;
      widget.colors.last = hex;
      final board = widget.host.board;
      if (board.palette.firstOrNull == hex) {
        setState(() {});
      } else {
        widget.host.change(board.addPaletteColor(hex));
      }
    }();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      RawGestureDetector(
        behavior: HitTestBehavior.translucent,
        excludeFromSemantics: true,
        gestures: {
          BoardPointerRecognizer:
              GestureRecognizerFactoryWithHandlers<BoardPointerRecognizer>(
                BoardPointerRecognizer.new,
                (recognizer) => recognizer
                  ..accepts = _accepts
                  ..onDown = _down
                  ..onEvent = _event,
              ),
        },
        child: RepaintBoundary(key: _boundary, child: widget.child),
      ),
      if (_on)
        Align(
          alignment: Alignment.bottomCenter,
          child: BoardPaletteBar(
            colors: widget.colors,
            host: widget.host,
            onChanged: widget.onChanged,
          ),
        ),
    ],
  );
}

/// One row: the last picked colour's hex value, the board's palette (newest
/// first, scrolling sideways) and the way out. A swatch opens one menu.
class BoardPaletteBar extends StatelessWidget {
  const BoardPaletteBar({
    super.key,
    required this.colors,
    required this.host,
    required this.onChanged,
  });

  final BoardColors colors;
  final BoardSelectionHost host;
  final VoidCallback onChanged;

  Future<void> _run(BuildContext context, String action, String hex) async {
    final board = host.board;
    switch (action) {
      case 'copy':
        final copied = await guarded(
          context,
          'copy the colour',
          () => Clipboard.setData(ClipboardData(text: hex)),
        );
        if (!copied || !context.mounted) return;
        // Above the palette bar, which stays in use.
        showSnack(context, 'Copied $hex', bottomInset: kSnackAboveFab);
      case 'selection':
        host.change(colourBoardItems(board, host.selection.items, hex));
      case 'pen':
        final brush = colors.pen.brush;
        colors.pen
          ..brush = brush.copyWith(
            tool: brush.erases ? 'pen' : null,
            color: () => hex,
          )
          ..on = true;
        onChanged();
      case 'remove':
        final at = board.palette.indexOf(hex);
        if (colors.last == hex) colors.last = null;
        host.change(board.removePaletteColor(hex));
        showUndoSnack(
          context,
          'Removed $hex',
          () => host.changeLater((now) {
            final palette = now.palette;
            if (palette.contains(hex)) return now;
            return now.withPalette(
              [...palette]..insert(at.clamp(0, palette.length), hex),
            );
          }),
          bottomInset: kSnackAboveFab,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = host.board.palette;
    final last = colors.last;
    final selected = host.selection.items.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.all(kSpace8),
      // A tap on the bar itself is not a tap on the board.
      child: GestureDetector(
        onTap: () {},
        excludeFromSemantics: true,
        child: Card(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(width: kSpace12),
              const Icon(boardPickIcon, size: kIconSmall),
              const SizedBox(width: kSpace8),
              if (last != null || palette.isEmpty)
                Flexible(
                  flex: palette.isEmpty ? 1 : 0,
                  child: Text(
                    last ?? 'Tap the whiteboard to pick a colour',
                    key: const Key('palette-last'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              if (palette.isNotEmpty)
                Flexible(
                  child: SingleChildScrollView(
                    key: const Key('palette-swatches'),
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final hex in palette)
                          PopupMenuButton<String>(
                            key: ValueKey('palette-$hex'),
                            tooltip: hex,
                            onSelected: (action) => _run(context, action, hex),
                            itemBuilder: (_) => [
                              const PopupMenuItem(
                                key: Key('palette-copy'),
                                value: 'copy',
                                child: Text('Copy hex'),
                              ),
                              if (selected)
                                const PopupMenuItem(
                                  key: Key('palette-selection'),
                                  value: 'selection',
                                  child: Text('Use for the selection'),
                                ),
                              const PopupMenuItem(
                                key: Key('palette-pen'),
                                value: 'pen',
                                child: Text('Use for the pen'),
                              ),
                              const PopupMenuItem(
                                key: Key('palette-remove'),
                                value: 'remove',
                                child: Text('Remove'),
                              ),
                            ],
                            child: SizedBox.square(
                              dimension: kMinTapTarget,
                              child: Center(
                                child: BoardSwatch(hex, size: kIcon),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              IconButton(
                key: const Key('palette-close'),
                tooltip: 'Stop picking colours',
                onPressed: () {
                  colors.toggle();
                  onChanged();
                },
                icon: const Icon(AppIcons.close),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A colour as a filled shape with a thin outline, so white shows too.
class BoardSwatch extends StatelessWidget {
  const BoardSwatch(this.hex, {super.key, required this.size, this.width});

  final String hex;

  /// The height; also the width of a round swatch.
  final double size;

  /// Set for a box [width] wide with rounded corners instead of a circle.
  final double? width;

  @override
  Widget build(BuildContext context) => Container(
    width: width ?? size,
    height: size,
    decoration: BoxDecoration(
      color: boardHexColor(hex),
      shape: width == null ? BoxShape.circle : BoxShape.rectangle,
      borderRadius: width == null ? null : BorderRadius.circular(kRadiusSmall),
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
    ),
  );
}

/// Where the bytes of a board's pictures come from.
abstract interface class BoardPictureBytes {
  Future<Uint8List?> imageContent(String ref);
}

/// What [BoardPaletteSheet] closes with: the colours, and whether they go on
/// the board as cards or into its palette.
typedef PaletteChoice = ({List<String> colours, bool onBoard});

/// "Palette…" for the Picture menu: the colours of [picture], which then go
/// to the board's palette or onto the board as a row of colour cards.
BoardSelectionAction boardPaletteAction(
  BoardSelectionHost host,
  BuildContext context,
  BoardCard picture,
) {
  final Object source = host;
  return BoardSelectionAction(
    id: 'picture-palette',
    tooltip: 'Palette…',
    onPressed: source is! BoardPictureBytes
        ? null
        : () async {
            final choice = await showAppSheet<PaletteChoice>(
              context,
              popover: false,
              builder: (_) =>
                  BoardPaletteSheet(bytes: source.imageContent(picture.ref!)),
            );
            if (choice == null || choice.colours.isEmpty) return;
            // The newest board: it may have changed behind the sheet.
            final board = host.board;
            host.change(
              choice.onBoard
                  ? addColourCards(
                      board,
                      picture.id,
                      choice.colours,
                      DateTime.now().microsecondsSinceEpoch,
                    )
                  : board.addPaletteColors(choice.colours),
            );
          },
  );
}

/// [board] with a row of small cards under the card [beside], one for each of
/// [colours]: a text card in that colour that says its hex value. [stamp]
/// (microseconds) makes the ids.
Board addColourCards(
  Board board,
  String beside,
  List<String> colours,
  int stamp,
) {
  const w = 96, h = 48, gap = 8;
  final anchor = board.cards.where((c) => c.id == beside).firstOrNull;
  final left = ((anchor?.x ?? 0) / 8).round() * 8;
  var top = (((anchor?.y ?? 0) + (anchor?.h ?? 0)) / 8).round() * 8 + 16;
  // The row goes below whatever already lies under the picture.
  final width = colours.length * (w + gap) - gap;
  bool free(num y) => !board.cards.any(
    (c) =>
        c.x < left + width && c.x + c.w > left && c.y < y + h && c.y + c.h > y,
  );
  while (!free(top)) {
    top += 8;
  }
  final taken = {for (final c in board.cards) c.id};
  var next = board;
  for (final (i, hex) in colours.indexed) {
    while (taken.contains('$stamp')) {
      stamp++;
    }
    next = next.addCard(
      BoardCard(
        id: '${stamp++}',
        type: 'text',
        text: hex,
        color: hex,
        extra: const {'swatch': true},
        x: left + i * (w + gap),
        y: top,
        w: w,
        h: h,
      ),
    );
  }
  return next;
}

/// The pixels of a picture file, small: at most 160 across.
Future<({Uint8List rgba, int width, int height})?> _pixels(
  Uint8List bytes,
) async {
  final codec = await ui.instantiateImageCodec(
    bytes,
    targetWidth: 160,
    allowUpscaling: false,
  );
  try {
    final image = (await codec.getNextFrame()).image;
    try {
      final data = await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      if (data == null) return null;
      return (
        rgba: data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        width: image.width,
        height: image.height,
      );
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

// Frame: whiteboard_palette
/// Makes 3, 4, 5, 6 or 8 colours from a picture and closes with a
/// [PaletteChoice]: add them to the board's palette, or put them on the board.
class BoardPaletteSheet extends StatefulWidget {
  const BoardPaletteSheet({super.key, required this.bytes, this.count = 5});

  /// The picture file; null when it cannot be read.
  final Future<Uint8List?> bytes;
  final int count;

  @override
  State<BoardPaletteSheet> createState() => _BoardPaletteSheetState();
}

class _BoardPaletteSheetState extends State<BoardPaletteSheet> {
  late var count = widget.count;
  late final pixels = () async {
    try {
      final bytes = await widget.bytes;
      return bytes == null ? null : await _pixels(bytes);
    } on Object {
      // Not a picture this device can read.
      return null;
    }
  }();

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: pixels,
    builder: (context, snapshot) {
      final text = Theme.of(context).textTheme;
      final picture = snapshot.data;
      final loading = snapshot.connectionState != ConnectionState.done;
      final colours = picture == null
          ? const <String>[]
          : paletteFromPixels(
              picture.rgba,
              picture.width,
              picture.height,
              count,
            );
      void close(bool onBoard) =>
          Navigator.pop(context, (colours: colours, onBoard: onBoard));
      return AppSheet(
        title: 'Palette',
        subtitle: 'The main colours of this picture.',
        children: [
          SegmentedButton<int>(
            key: const Key('palette-count'),
            showSelectedIcon: false,
            segments: [
              for (final n in boardPaletteCounts)
                ButtonSegment(value: n, label: Text('$n')),
            ],
            selected: {count},
            onSelectionChanged: (set) => setState(() => count = set.first),
          ),
          const SizedBox(height: kSpace16),
          if (loading)
            const SizedBox(
              height: kMinTapTarget,
              child: Center(
                child: LoadingIndicator(size: kIconSmall, strokeWidth: 2),
              ),
            )
          else if (colours.isEmpty)
            Text('This picture could not be read.', style: text.bodyMedium)
          else
            LayoutBuilder(
              builder: (context, box) {
                // Four in a row on a phone; never narrower than a hex value.
                final width = math.max(64.0, (box.maxWidth - 3 * kSpace8) / 4);
                return Wrap(
                  key: const Key('palette-colours'),
                  spacing: kSpace8,
                  runSpacing: kSpace8,
                  children: [
                    for (final hex in colours)
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          BoardSwatch(hex, size: kMinTapTarget, width: width),
                          const SizedBox(height: kSpace4),
                          Text(hex, style: text.bodySmall),
                        ],
                      ),
                  ],
                );
              },
            ),
          const SizedBox(height: kSpace16),
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(
              spacing: kSpace8,
              runSpacing: kSpace8,
              alignment: WrapAlignment.end,
              children: [
                OutlinedButton(
                  key: const Key('palette-keep'),
                  onPressed: colours.isEmpty ? null : () => close(false),
                  child: const Text('Add to palette'),
                ),
                FilledButton(
                  key: const Key('palette-cards'),
                  onPressed: colours.isEmpty ? null : () => close(true),
                  child: const Text('Put on the whiteboard'),
                ),
              ],
            ),
          ),
        ],
      );
    },
  );
}
