/// A board as a picture (WB.8): the PNG export, and the small preview of a
/// board linked from a note.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/safe_file_name.dart' show exportFileStem;
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/constants.dart';
import '../board_kinds.dart';
import '../index_views.dart';
import 'save_or_share.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'whiteboard_card_text.dart';
import 'whiteboard_find.dart';
import 'whiteboard_names.dart';
import 'whiteboard_paint.dart';
import 'whiteboard_pictures.dart';

const _margin = kSpace24;
const _maxSide = 4096.0;

/// The pixels of a board unit in a picture: two, fewer for a board too big for
/// that.
double boardPictureScale(Rect bounds) =>
    math.min(2, _maxSide / math.max(bounds.width, bounds.height));

/// The picture in [bytes] for [card], decoded no bigger than it is drawn at
/// [scale] pixels a board unit and never above [maxSide] pixels, so a board
/// of big photographs does not fill the memory. Null when it cannot be read.
Future<ui.Image?> decodeBoardPicture(
  Uint8List bytes,
  BoardCard card,
  double scale, {
  double maxSide = _maxSide,
}) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final box = boardPictureBox(card);
    final w = descriptor.width, h = descriptor.height;
    if (w <= 0 || h <= 0 || box.isEmpty) return null;
    // Cover: the picture fills its box, so the larger of the two ratios.
    final fit = [
      math.max(box.width * scale / w, box.height * scale / h),
      maxSide / math.max(w, h),
      1.0,
    ].reduce(math.min);
    codec = await descriptor.instantiateCodec(
      targetWidth: math.max(1, (w * fit).ceil()),
      targetHeight: math.max(1, (h * fit).ceil()),
    );
    return (await codec.getNextFrame()).image;
  } catch (_) {
    // A missing or unreadable picture shows its name.
    return null;
  } finally {
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}

/// The picture of [card] for a print: a PNG the size of the card, clear but
/// for the picture, shown as on the board. Null when [bytes] cannot be read.
Future<Uint8List?> boardPrintPicture(BoardCard card, Uint8List bytes) async {
  if (card.w <= 0 || card.h <= 0) return null;
  final scale = math.min(2.0, _maxSide / math.max(card.w, card.h));
  final image = await decodeBoardPicture(bytes, card, scale);
  if (image == null) return null;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..scale(scale)
    ..translate(-card.x.toDouble(), -card.y.toDouble());
  paintBoardPicture(canvas, card, image);
  final picture = recorder.endRecording();
  try {
    final drawn = await picture.toImage(
      (card.w * scale).ceil(),
      (card.h * scale).ceil(),
    );
    final data = await drawn.toByteData(format: ui.ImageByteFormat.png);
    drawn.dispose();
    return data?.buffer.asUint8List();
  } finally {
    picture.dispose();
    image.dispose();
  }
}

/// The whole of [board] as PNG bytes; null for an empty board. [readPicture]
/// gives the file of a picture card, and of the picture [portraitOf] a person.
/// With an [index] the cards say what they say on the board, with the words of
/// their pages from [previewOf].
Future<Uint8List?> boardPngBytes(
  Board board,
  BoardLook look, {
  required String Function(String id) titleOf,
  Future<Uint8List?> Function(String path)? readPicture,
  String? Function(BoardCard person)? portraitOf,
  VaultIndex? index,
  Future<String> Function(NoteRef note)? previewOf,
  void Function(int cards)? onUnread,
}) async {
  final content = boardBounds(board);
  if (content == null) return null;
  final bounds = content.inflate(_margin);
  final scale = boardPictureScale(bounds);
  // One after another, each no bigger than it is drawn: the pictures kept
  // until the board is drawn together take about the memory of the result.
  final pictures = <String, ui.Image>{};
  var unread = 0;
  for (final card in board.cards) {
    final path = isPicture(card)
        ? card.ref
        : card.type == 'person'
        ? portraitOf?.call(card)
        : null;
    if (path == null || readPicture == null) continue;
    try {
      final bytes = await readPicture(path);
      final image = bytes == null
          ? null
          : await decodeBoardPicture(bytes, card, scale);
      image == null ? unread++ : pictures[card.id] = image;
    } catch (_) {
      // A missing or unreadable picture shows its name.
      unread++;
    }
  }
  final names = BoardNames.of(index);
  final lines = <String, List<BoardLine>>{};
  if (index != null) {
    for (final card in board.cards) {
      final note = card.type == 'text' ? null : names?.note(card.ref);
      String? preview;
      if (note != null && !note.path.startsWith('olt:')) {
        try {
          preview = await previewOf?.call(note);
        } catch (_) {
          // A page that cannot be read shows its title.
          unread++;
        }
      }
      lines[card.id] = boardCardLines(card, index, preview: preview);
    }
  }
  if (unread > 0) onUnread?.call(unread);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..drawColor(look.colors.surface, BlendMode.src)
    ..scale(scale)
    ..translate(-bounds.left, -bounds.top);
  paintBoard(
    canvas,
    board,
    look,
    titleOf: titleOf,
    // A picture that could not be read shows its name.
    linesOf: (card) => switch (lines[card.id]) {
      final lines? when lines.isNotEmpty => lines,
      _ => null,
    },
    pictures: pictures,
  );
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(
      (bounds.width * scale).ceil(),
      (bounds.height * scale).ceil(),
    );
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  } finally {
    picture.dispose();
    for (final p in pictures.values) {
      p.dispose();
    }
  }
}

/// Says how many cards an export shows without what they hold.
void sayUnreadCards(ScaffoldMessengerState messenger, int cards) {
  if (cards == 0 || !messenger.mounted) return;
  showSnack(
    messenger.context,
    cards == 1
        ? 'One card on it shows only its name: its file could not be read.'
        : '$cards cards on it show only their names: the files could not be '
              'read.',
  );
}

/// Saves the picture on a computer, shares it on a phone.
Future<void> exportBoardPicture(
  BuildContext context,
  Board board, {
  required String Function(String id) titleOf,
  Future<Uint8List?> Function(String path)? readPicture,
  String? Function(BoardCard person)? portraitOf,
  VaultIndex? index,
  Future<String> Function(NoteRef note)? previewOf,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  var unread = 0;
  try {
    final png = await boardPngBytes(
      board,
      BoardLook.of(context, board),
      titleOf: titleOf,
      readPicture: readPicture,
      portraitOf: portraitOf,
      index: index,
      previewOf: previewOf,
      onUnread: (cards) => unread = cards,
    );
    if (png == null || !context.mounted) return;
    await saveOrShareFile(
      context,
      '${exportFileStem(board.title)}.png',
      png,
      mimeType: 'image/png',
    );
    sayUnreadCards(messenger, unread);
  } catch (error, stack) {
    showError(messenger, 'export the whiteboard', error, stack: stack);
  }
}

/// The board a note's link line points to, or null.
String? linkedBoardId(String source) =>
    RegExp(r'^#link\("board:([A-Za-z0-9._-]+)"\)').firstMatch(source)?.group(1);

/// A board linked from a note: a small picture that opens it. [fallback] shows
/// while it loads and when there is no such board.
class BoardPreview extends StatefulWidget {
  const BoardPreview({
    super.key,
    required this.id,
    required this.title,
    required this.load,
    required this.fallback,
    this.onTap,
  });

  /// The vault index the open app has, so that a preview deep in a note's text
  /// names the pages, people and tasks on the board.
  static VaultIndex? Function()? index;

  final String id;
  final String title;
  final Future<Uint8List?> Function(String path) load;
  final Widget fallback;
  final VoidCallback? onTap;

  @override
  State<BoardPreview> createState() => _BoardPreviewState();
}

/// The most pictures a board's preview in a note decodes, and the most
/// pixels on the longer side of each: the preview stays quick on a board of
/// hundreds of photographs. The other pictures show as plain cards.
const kPreviewPictures = 12;
const kPreviewPictureSide = 256.0;

class _BoardPreviewState extends State<BoardPreview> {
  Board? board;
  Map<String, ui.Image> pictures = const {};
  int _reading = 0;

  /// [board] with what the vault knows of a family tree's people on its cards;
  /// made again for another board or index only.
  Board? _shown;
  (Board, VaultIndex?, int?)? _shownFrom;
  Board? get shown {
    final board = this.board, index = BoardPreview.index?.call();
    if (board == null) return null;
    final from = (board, index, index?.viewsRevision);
    if (_shownFrom != from) {
      _shownFrom = from;
      _shown = index == null
          ? board
          : boardKindOf(board)?.decorated(board, index) ?? board;
    }
    return _shown;
  }

  Listenable? _follows;
  String? _text;

  /// A scan or a sync may bring another board, or other names for its cards.
  void _follow() {
    final next = BoardPreview.index?.call()?.viewsChanges;
    if (identical(next, _follows)) return;
    _follows?.removeListener(_indexChanged);
    (_follows = next)?.addListener(_indexChanged);
  }

  void _indexChanged() {
    if (mounted) unawaited(_read(changedOnly: true));
  }

  @override
  void dispose() {
    _follows?.removeListener(_indexChanged);
    _reading++;
    _drop(pictures);
    super.dispose();
  }

  void _drop(Map<String, ui.Image> images) {
    for (final image in images.values) {
      image.dispose();
    }
  }

  // The biggest pictures of the board, one after another, at preview size.
  Future<void> _readPictures(Board shown, int reading) async {
    final bounds = boardBounds(shown)?.inflate(_margin);
    if (bounds == null) return;
    final scale =
        math.min(
          1.0,
          math.min(
            kBoardColumnWidth / bounds.width,
            kBoardColumnWidth / 2 / bounds.height,
          ),
        ) *
        MediaQuery.devicePixelRatioOf(context);
    final cards = [
      for (final c in shown.cards)
        if (isPicture(c)) c,
    ]..sort((a, b) => (b.w * b.h).compareTo(a.w * a.h));
    final next = <String, ui.Image>{};
    for (final card in cards.take(kPreviewPictures)) {
      ui.Image? image;
      try {
        final bytes = await widget.load(card.ref!);
        if (bytes != null) {
          image = await decodeBoardPicture(
            bytes,
            card,
            scale,
            maxSide: kPreviewPictureSide,
          );
        }
      } catch (_) {
        // An unreadable picture shows as a plain card.
      }
      if (!mounted || reading != _reading) {
        image?.dispose();
        _drop(next);
        return;
      }
      if (image != null) next[card.id] = image;
    }
    final old = pictures;
    setState(() => pictures = next);
    _drop(old);
  }

  // Also runs when the route is shown again, after the board was edited.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) ?? true) _read();
  }

  @override
  void didUpdateWidget(BoardPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) _read();
  }

  int _loads = 0;

  /// With [changedOnly] an unchanged board keeps its pictures.
  Future<void> _read({bool changedOnly = false}) async {
    final load = ++_loads;
    Board? next;
    String? text;
    try {
      final bytes = await widget.load(boardPath(widget.id));
      if (bytes != null) next = parseBoard(text = utf8.decode(bytes));
    } catch (_) {
      // An unreadable board leaves the plain link.
    }
    // A later read has the newer board.
    if (!mounted || load != _loads) return;
    if (changedOnly && text == _text) return setState(() {});
    _text = text;
    final reading = ++_reading;
    setState(() => board = next);
    if (next != null) await _readPictures(next, reading);
  }

  @override
  Widget build(BuildContext context) {
    _follow();
    final shown = this.shown;
    if (shown == null || boardBounds(shown) == null) return widget.fallback;
    return Semantics(
      button: true,
      label: 'Open whiteboard ${widget.title}',
      child: Card(
        key: ValueKey('board-preview-${widget.id}'),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onTap,
          child: SizedBox(
            width: kBoardColumnWidth,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: kBoardColumnWidth / 2,
                  child: CustomPaint(
                    painter: _PreviewPainter(
                      shown,
                      BoardLook.of(context, shown),
                      pictures,
                      BoardPreview.index?.call(),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(kSpace8),
                  child: Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PreviewPainter extends CustomPainter {
  _PreviewPainter(this.board, this.look, this.pictures, this.index);

  late final _cards = {for (final c in board.cards) c.id: c};

  /// Empty for a page this vault does not have, never its id.
  String titleOf(String id) {
    final card = _cards[id]!;
    final names = BoardNames.of(index);
    final known =
        card.text != null ||
        isPicture(card) ||
        card.type == 'url' ||
        names?.note(card.ref) != null ||
        names?.task(card.ref) != null;
    return known ? boardCardTitle(card, index, unnamed: '') : '';
  }

  final VaultIndex? index;
  final Board board;
  final BoardLook look;
  final Map<String, ui.Image> pictures;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = boardBounds(board)!.inflate(_margin);
    final zoom = math.min(
      1.0,
      math.min(size.width / bounds.width, size.height / bounds.height),
    );
    canvas
      ..clipRect(Offset.zero & size)
      ..drawColor(look.colors.surfaceContainerLowest, BlendMode.srcOver)
      ..translate(size.width / 2, size.height / 2)
      ..scale(zoom)
      ..translate(-bounds.center.dx, -bounds.center.dy);
    paintBoard(
      canvas,
      board,
      look,
      titleOf: titleOf,
      linesOf: (card) {
        final lines = boardCardLines(card, index);
        return lines.isEmpty || titleOf(card.id).isEmpty ? null : lines;
      },
      pictures: pictures,
    );
  }

  @override
  bool shouldRepaint(_PreviewPainter old) => true;
}
