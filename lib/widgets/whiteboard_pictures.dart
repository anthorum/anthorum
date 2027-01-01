import 'dart:io' show File;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:material_ui/material_ui.dart';
import 'package:pasteboard/pasteboard.dart';

import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/loading.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'whiteboard_colors.dart';
import 'whiteboard_selection.dart';
import 'package:anthorum_ui/desktop.dart';

/// Reference pictures on a board, as in PureRef: many added at once and laid
/// tidy, and per picture grey, flip and crop. All three are kept on the card
/// in the board file (`grey: true`, `flip: true`, `crop: [left, top, right,
/// bottom]`, the edges of the part shown as fractions of the picture); the
/// picture file stays whole.

/// A picture the user chose, before it is in the vault.
typedef PictureFile = ({String name, Uint8List bytes});

/// A picture in the vault: its path, the name it came with and, when the
/// file's header gives it, its size in pixels.
typedef StoredPicture = ({String ref, String name, Size? size});

/// The longer side of a new picture card.
const _side = 240.0;

/// The height kept for the picture above the sliders of a crop.
const _previewHeight = 200.0;

/// The least part of a picture a crop keeps, across and down.
const _least = 0.1;

/// The pixel size of a PNG, JPEG, GIF, BMP or WebP picture, read from its
/// first bytes without decoding it; null for anything else. A JPEG that its
/// EXIF orientation turns on its side (a phone photo taken upright) gives the
/// size it is shown in.
Size? pictureSize(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  final n = bytes.length;
  bool starts(List<int> magic, [int at = 0]) {
    if (n < at + magic.length) return false;
    for (var i = 0; i < magic.length; i++) {
      if (bytes[at + i] != magic[i]) return false;
    }
    return true;
  }

  Size? size(int w, int h) =>
      w > 0 && h > 0 ? Size(w.toDouble(), h.toDouble()) : null;
  if (starts(const [0x89, 0x50, 0x4E, 0x47]) && n >= 24) {
    return size(data.getUint32(16), data.getUint32(20));
  }
  if (starts(const [0x47, 0x49, 0x46]) && n >= 10) {
    return size(
      data.getUint16(6, Endian.little),
      data.getUint16(8, Endian.little),
    );
  }
  if (starts(const [0x42, 0x4D]) && n >= 26) {
    return size(
      data.getInt32(18, Endian.little),
      data.getInt32(22, Endian.little).abs(),
    );
  }
  if (starts(const [0x52, 0x49, 0x46, 0x46]) &&
      starts(const [0x57, 0x45, 0x42, 0x50], 8) &&
      n >= 30) {
    if (starts(const [0x56, 0x50, 0x38, 0x58], 12)) {
      int three(int at) => bytes[at] | bytes[at + 1] << 8 | bytes[at + 2] << 16;
      return size(three(24) + 1, three(27) + 1);
    }
    if (starts(const [0x56, 0x50, 0x38, 0x4C], 12)) {
      final bits = data.getUint32(21, Endian.little);
      return size((bits & 0x3FFF) + 1, ((bits >> 14) & 0x3FFF) + 1);
    }
    if (starts(const [0x56, 0x50, 0x38, 0x20], 12)) {
      return size(
        data.getUint16(26, Endian.little) & 0x3FFF,
        data.getUint16(28, Endian.little) & 0x3FFF,
      );
    }
    return null;
  }
  if (starts(const [0xFF, 0xD8])) {
    // The frame header (SOF0 to SOF15, but not the tables C4, C8 and CC).
    var at = 2;
    var turned = false;
    while (at + 9 < n) {
      if (bytes[at] != 0xFF) return null;
      final marker = bytes[at + 1];
      if (marker == 0xFF) {
        at++;
        continue;
      }
      if (marker >= 0xC0 &&
          marker <= 0xCF &&
          marker != 0xC4 &&
          marker != 0xC8 &&
          marker != 0xCC) {
        final w = data.getUint16(at + 7), h = data.getUint16(at + 5);
        return turned ? size(h, w) : size(w, h);
      }
      final length = data.getUint16(at + 2);
      if (marker == 0xE1 &&
          starts(const [0x45, 0x78, 0x69, 0x66, 0, 0], at + 4)) {
        final end = math.min(n, at + 2 + length);
        final orientation = _exifOrientation(data, at + 10, end);
        turned = orientation != null && orientation >= 5 && orientation <= 8;
      }
      at += 2 + length;
    }
  }
  return null;
}

/// The EXIF orientation (tag 0x0112, 1 to 8) of the TIFF block from [start]
/// to [end]; null when it has none.
int? _exifOrientation(ByteData data, int start, int end) {
  if (start + 8 > end) return null;
  final order = switch (data.getUint16(start)) {
    0x4949 => Endian.little,
    0x4D4D => Endian.big,
    _ => null,
  };
  if (order == null) return null;
  final dir = start + data.getUint32(start + 4, order);
  if (dir < start || dir + 2 > end) return null;
  final count = data.getUint16(dir, order);
  for (var i = 0; i < count; i++) {
    final entry = dir + 2 + i * 12;
    if (entry + 12 > end) return null;
    if (data.getUint16(entry, order) == 0x0112) {
      return data.getUint16(entry + 8, order);
    }
  }
  return null;
}

/// Copies [files] into the board's pictures in the vault. A file with no
/// usable ending is left out.
Future<List<StoredPicture>> storePictures(
  VaultStorage storage,
  String boardId,
  List<PictureFile> files,
) async {
  final stored = <StoredPicture>[];
  for (final file in files) {
    final dot = file.name.lastIndexOf('.');
    final ext = dot < 0 ? '' : file.name.substring(dot + 1).toLowerCase();
    if (!RegExp(r'^[a-z0-9]+$').hasMatch(ext)) continue;
    stored.add((
      ref: await storeBoardAsset(storage, boardId, file.bytes, ext),
      name: file.name,
      size: pictureSize(file.bytes),
    ));
  }
  return stored;
}

/// The file endings that are taken as pictures from a paste or a drop.
const boardPictureEndings = {'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp'};

bool _pictureName(String name) {
  final dot = name.lastIndexOf('.');
  return dot >= 0 &&
      boardPictureEndings.contains(name.substring(dot + 1).toLowerCase());
}

/// The ending for picture bytes that came with no name; null when the bytes
/// are no picture a board shows.
String? _pictureEnding(Uint8List bytes) {
  if (pictureSize(bytes) == null) return null;
  return switch (bytes[0]) {
    0x89 => 'png',
    0x47 => 'gif',
    0x42 => 'bmp',
    0x52 => 'webp',
    _ => 'jpg',
  };
}

/// A file dropped on the board: its name, and how to read it.
typedef DroppedFile = ({String name, Future<Uint8List> Function() read});

/// Reads [files]: those that could be read, and how many could not. One
/// file that is gone or locked does not lose the others.
Future<(List<PictureFile>, int)> readPictureFiles(
  Iterable<DroppedFile> files,
) async {
  final read = <PictureFile>[];
  var failed = 0;
  for (final file in files) {
    try {
      read.add((name: file.name, bytes: await file.read()));
    } catch (_) {
      failed++;
    }
  }
  return (read, failed);
}

/// Says once how many pictures could not be read; nothing for none.
void showUnreadPictures(BuildContext context, int failed) {
  if (failed == 0 || !context.mounted) return;
  showSnack(
    context,
    failed == 1
        ? '1 picture could not be read.'
        : '$failed pictures could not be read.',
  );
}

/// Where pasted and dropped pictures come from: the clipboard and drop
/// plugins. A test puts its own in [current], as the plugins need a real
/// window.
class BoardPictureSource {
  const BoardPictureSource({
    this.image = _clipboardImage,
    this.files = _clipboardFiles,
    this.target = _dropTarget,
  });

  /// The picture on the clipboard, if it holds one.
  final Future<Uint8List?> Function() image;

  /// The paths of the files on the clipboard (copied in a file manager).
  final Future<List<String>> Function() files;

  /// Wraps the board so that files dropped on it reach `onDrop`, with the
  /// place in the wrapped widget's own coordinates.
  final Widget Function(
    Widget child,
    void Function(List<DroppedFile> files, Offset at) onDrop,
  )
  target;

  static BoardPictureSource current = const BoardPictureSource();

  static Future<Uint8List?> _clipboardImage() => Pasteboard.image;
  static Future<List<String>> _clipboardFiles() => Pasteboard.files();

  static Widget _dropTarget(
    Widget child,
    void Function(List<DroppedFile> files, Offset at) onDrop,
  ) => isDesktopTarget()
      ? DropTarget(
          onDragDone: (drop) => onDrop([
            for (final file in drop.files)
              (name: file.name, read: file.readAsBytes),
          ], drop.localPosition),
          child: child,
        )
      : child;
}

/// The pictures on the clipboard, and how many of its files could not be
/// read: copied picture files, else a copied picture. With [text] (the
/// clipboard's plain text) that says something, a copied picture is left for
/// the text: a spreadsheet or an editor offers a picture of the copied text
/// too. Empty when it holds neither; throws when it cannot be read.
Future<(List<PictureFile>, int)> clipboardPictures({String? text}) async {
  final source = BoardPictureSource.current;
  try {
    final files = await source.files();
    if (files.isNotEmpty) {
      // Copied files that are no pictures: their icon is not wanted either.
      return await readPictureFiles([
        for (final path in files)
          if (_pictureName(path))
            (
              name: path.split(RegExp(r'[/\\]')).last,
              read: File(path).readAsBytes,
            ),
      ]);
    }
    if (text != null && text.trim().isNotEmpty) {
      return (const <PictureFile>[], 0);
    }
    final bytes = await source.image();
    final ending = bytes == null ? null : _pictureEnding(bytes);
    return (
      <PictureFile>[
        if (ending != null) (name: 'Pasted picture.$ending', bytes: bytes!),
      ],
      0,
    );
  } on MissingPluginException {
    // No picture clipboard on this platform.
    return (const <PictureFile>[], 0);
  }
}

/// Hands the pictures on the clipboard to [add] (the board's one way to add
/// pictures); false when there are none, so the caller pastes [text] (the
/// clipboard's plain text) instead. Text goes before a copied picture, but
/// not before copied picture files.
Future<bool> pasteBoardPictures(
  BuildContext context,
  Future<void> Function(List<PictureFile> files) add, {
  String? text,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  var read = false;
  try {
    final (pictures, failed) = await clipboardPictures(text: text);
    read = true;
    if (context.mounted) showUnreadPictures(context, failed);
    if (pictures.isEmpty) return failed > 0;
    await add(pictures);
  } catch (error, stack) {
    showError(messenger, 'paste the picture', error, stack: stack);
    // The text beside it can still be pasted.
    return read || text == null || text.trim().isEmpty;
  }
  return true;
}

/// Hands the pictures among the dropped [files] to [add]; says once when
/// some of them are no pictures, or could not be read.
Future<void> dropBoardPictures(
  BuildContext context,
  List<DroppedFile> files,
  Future<void> Function(List<PictureFile> files) add,
) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    final named = [
      for (final file in files)
        if (_pictureName(file.name)) file,
    ];
    final (pictures, failed) = await readPictureFiles(named);
    if (!context.mounted) return;
    if (failed > 0) {
      showUnreadPictures(context, failed);
    } else if (named.length < files.length) {
      showSnack(context, 'Only pictures can be dropped on a whiteboard.');
    }
    if (pictures.isNotEmpty) await add(pictures);
  } catch (error, stack) {
    showError(messenger, 'add the pictures', error, stack: stack);
  }
}

/// The board's canvas as a place to drop picture files (desktop).
class BoardPictureDrop extends StatelessWidget {
  const BoardPictureDrop({
    super.key,
    required this.onDrop,
    required this.child,
  });

  /// The dropped files and where they landed, in [child]'s coordinates.
  final void Function(List<DroppedFile> files, Offset at) onDrop;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      BoardPictureSource.current.target(child, onDrop);
}

/// [board] with a card for each of [pictures], in the picture's proportions,
/// packed into rows around [centre], and the ids of the new cards. [stamp]
/// (microseconds) makes the ids: one more for each picture, so the order
/// they were added in stays known.
(Board, Set<String>) addPictureCards(
  Board board,
  List<StoredPicture> pictures,
  Offset centre,
  int stamp,
) {
  if (pictures.isEmpty) return (board, const {});
  num grid(double v) => math.max(40, (v / 8).round() * 8);
  final taken = {for (final c in board.cards) c.id};
  final ids = <String>{};
  var next = board;
  for (final picture in pictures) {
    while (taken.contains('$stamp')) {
      stamp++;
    }
    final id = '${stamp++}';
    ids.add(id);
    final size = picture.size ?? const Size(_side, _side / 2);
    final scale = _side / size.longestSide;
    next = next.addCard(
      BoardCard(
        id: id,
        type: 'asset',
        ref: picture.ref,
        // One step right each, so the packing keeps the order.
        x: ids.length,
        w: grid(size.width * scale),
        h: grid(size.height * scale),
        extra: {'name': picture.name},
      ),
    );
  }
  next = next.tidyCards(ids);
  final added = [
    for (final c in next.cards)
      if (ids.contains(c.id)) c,
  ];
  final left = added.map((c) => c.x).reduce(math.min);
  final top = added.map((c) => c.y).reduce(math.min);
  final right = added.map((c) => c.x + c.w).reduce(math.max);
  final bottom = added.map((c) => c.y + c.h).reduce(math.max);
  final dx = ((centre.dx - (right - left) / 2) / 8).round() * 8 - left;
  final dy = ((centre.dy - (bottom - top) / 2) / 8).round() * 8 - top;
  return (
    next.copyWith(
      cards: [
        for (final c in next.cards)
          if (ids.contains(c.id)) c.copyWith(x: c.x + dx, y: c.y + dy) else c,
      ],
    ),
    ids,
  );
}

/// What a card is called when cards are put in order by name: the name its
/// picture came with, else its text or what it points to.
String boardCardName(BoardCard card) =>
    '${card.extra['name'] ?? card.text ?? card.ref ?? ''}';

/// [board] with the cards [ids] packed into rows where they are, in the order
/// of their names ([byName]) or the order they were added in (their ids are
/// the time they were made). A locked card stays.
Board arrangeCardsBy(Board board, Set<String> ids, {required bool byName}) {
  final picked = [
    for (final c in board.cards)
      if (ids.contains(c.id) && !c.locked) c,
  ];
  if (picked.length < 2) return board;
  int byId(BoardCard a, BoardCard b) {
    final (x, y) = (_made(a.id), _made(b.id));
    final order = x != null && y != null ? x.compareTo(y) : 0;
    return order != 0 ? order : a.id.compareTo(b.id);
  }

  picked.sort((a, b) {
    if (!byName) return byId(a, b);
    final (x, y) = (boardCardName(a), boardCardName(b));
    final order = x.toLowerCase().compareTo(y.toLowerCase());
    return order != 0 ? order : byId(a, b);
  });
  final left = picked.map((c) => c.x).reduce(math.min);
  final top = picked.map((c) => c.y).reduce(math.min);
  // One row, a step apart: the packing reads cards left to right.
  final row = {
    for (final (i, c) in picked.indexed) c.id: c.copyWith(x: left + i, y: top),
  };
  return board
      .copyWith(cards: [for (final c in board.cards) row[c.id] ?? c])
      .tidyCards(row.keys.toSet());
}

BigInt? _made(String id) =>
    BigInt.tryParse(RegExp(r'^\d+').stringMatch(id) ?? '');

bool isPicture(BoardCard card) => card.type == 'asset' && card.ref != null;

/// The file name of a picture card as the user knows it: the name it came
/// with, else the last part of its path. A path that is only the hash the
/// vault stores it under gives nothing, as it says nothing to a reader.
String pictureName(BoardCard card) {
  final name = card.extra['name'];
  if (name is String && name.trim().isNotEmpty) return name.trim();
  final file = (card.ref ?? '').split('/').last;
  final dot = file.lastIndexOf('.');
  final stem = (dot < 0 ? file : file.substring(0, dot)).replaceFirst(
    RegExp(r'(^|[-_.])[0-9a-f]{8,64}$'),
    '',
  );
  return stem.isEmpty ? '' : '$stem${dot < 0 ? '' : file.substring(dot)}';
}

bool pictureGrey(BoardCard card) => card.extra['grey'] == true;
bool pictureFlip(BoardCard card) => card.extra['flip'] == true;

/// The part of the picture a card shows, as fractions of the whole; null for
/// the whole picture, and for a crop that makes no sense.
Rect? pictureCrop(BoardCard card) {
  final crop = card.extra['crop'];
  if (crop is! List || crop.length != 4 || crop.any((v) => v is! num)) {
    return null;
  }
  final [l, t, r, b] = [for (final v in crop) (v as num).toDouble()];
  if (l < 0 || t < 0 || r > 1 || b > 1 || r <= l || b <= t) return null;
  final rect = Rect.fromLTRB(l, t, r, b);
  return rect == _whole ? null : rect;
}

const _whole = Rect.fromLTRB(0, 0, 1, 1);

BoardCard _edited(BoardCard card, Map<String, Object?> set) {
  final json = card.toJson();
  for (final MapEntry(:key, :value) in set.entries) {
    value == null ? json.remove(key) : json[key] = value;
  }
  return BoardCard.fromJson(json);
}

Board _editPictures(
  Board board,
  Set<String> ids,
  BoardCard Function(BoardCard card) edit,
) => board.copyWith(
  cards: [
    for (final c in board.cards)
      if (ids.contains(c.id) && isPicture(c) && !c.locked) edit(c) else c,
  ],
);

/// [board] with the pictures [ids] grey, or in their colours again.
Board greyPictures(Board board, Set<String> ids, bool grey) =>
    _editPictures(board, ids, (c) => _edited(c, {'grey': grey ? true : null}));

/// [board] with each of the pictures [ids] turned left to right, or back.
Board flipPictures(Board board, Set<String> ids) => _editPictures(
  board,
  ids,
  (c) => _edited(c, {'flip': pictureFlip(c) ? null : true}),
);

/// [board] with the pictures [ids] showing only [shown] (as the user sees
/// the picture, so after a flip); null shows the whole picture again. The
/// card keeps its width and takes the height of the part shown.
Board cropPictures(
  Board board,
  Set<String> ids,
  Rect? shown,
) => _editPictures(board, ids, (c) {
  final before = pictureCrop(c) ?? _whole;
  var crop = shown ?? _whole;
  if (pictureFlip(c)) {
    crop = Rect.fromLTRB(1 - crop.right, crop.top, 1 - crop.left, crop.bottom);
  }
  final taller = (crop.height / before.height) / (crop.width / before.width);
  final next = _edited(c, {
    'crop': crop == _whole
        ? null
        : [crop.left, crop.top, crop.right, crop.bottom],
  });
  return next.copyWith(h: math.max(40, (c.h * taller / 8).round() * 8));
});

/// The part of a picture as the user sees it on [card].
Rect shownCrop(BoardCard card) {
  final crop = pictureCrop(card) ?? _whole;
  return pictureFlip(card)
      ? Rect.fromLTRB(1 - crop.right, crop.top, 1 - crop.left, crop.bottom)
      : crop;
}

/// Grey by luminance, as a grey picture card shows.
const pictureGreyFilter = ColorFilter.matrix(<double>[
  0.2126, 0.7152, 0.0722, 0, 0, //
  0.2126, 0.7152, 0.0722, 0, 0, //
  0.2126, 0.7152, 0.0722, 0, 0, //
  0, 0, 0, 1, 0,
]);

/// [image] as [card] says: cropped, grey, flipped.
Widget pictureLook(BoardCard card, Widget image) {
  var look = image;
  if (pictureCrop(card) case final crop?) {
    final whole = look;
    look = LayoutBuilder(
      key: ValueKey('picture-crop-${card.id}'),
      builder: (_, box) {
        if (!box.hasBoundedWidth || !box.hasBoundedHeight) return whole;
        final w = box.maxWidth / crop.width, h = box.maxHeight / crop.height;
        return ClipRect(
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: w,
            maxWidth: w,
            minHeight: h,
            maxHeight: h,
            child: Transform.translate(
              offset: Offset(-crop.left * w, -crop.top * h),
              child: whole,
            ),
          ),
        );
      },
    );
  }
  if (pictureGrey(card)) {
    look = ColorFiltered(
      key: ValueKey('picture-grey-${card.id}'),
      colorFilter: pictureGreyFilter,
      child: look,
    );
  }
  if (pictureFlip(card)) {
    look = Transform.flip(
      key: ValueKey('picture-flip-${card.id}'),
      flipX: true,
      child: look,
    );
  }
  return look;
}

/// "Tidy by name" and "Tidy by order added", for the menu that arranges.
List<BoardSelectionAction> boardArrangeByActions(BoardSelectionHost host) {
  final cards = {...host.selection.cards};
  final free = host.board.cards.where((c) => cards.contains(c.id) && !c.locked);
  return [
    for (final (id, label, byName) in const [
      ('by-name', 'Tidy by name', true),
      ('by-added', 'Tidy by order added', false),
    ])
      BoardSelectionAction(
        id: id,
        tooltip: label,
        onPressed: free.length < 2
            ? null
            : () => host.change(
                arrangeCardsBy(host.board, cards, byName: byName),
              ),
      ),
  ];
}

/// The one menu for the pictures of a selection; nothing when it has none.
List<BoardSelectionAction> boardPictureActions(
  BoardSelectionHost host,
  BuildContext context,
) {
  final board = host.board;
  final ids = {...host.selection.cards};
  final pictures = [
    for (final c in board.cards)
      if (ids.contains(c.id) && isPicture(c)) c,
  ];
  if (pictures.isEmpty) return const [];
  final free = pictures.any((c) => !c.locked);
  final grey = pictures.every(pictureGrey);
  BoardSelectionAction entry(String id, String label, VoidCallback run) =>
      BoardSelectionAction(
        id: 'picture-$id',
        tooltip: label,
        onPressed: free ? run : null,
      );
  return [
    BoardSelectionAction(
      id: 'picture',
      tooltip: 'Picture',
      icon: Icons.image_outlined,
      menu: [
        entry(
          'grey',
          grey ? 'Full colour' : 'Grey',
          () => host.change(greyPictures(board, ids, !grey)),
        ),
        entry('flip', 'Flip', () => host.change(flipPictures(board, ids))),
        entry('crop', 'Crop', () async {
          final Object source = host;
          final bytes = source is BoardPictureBytes
              ? source.imageContent(pictures.first.ref!)
              : Future<Uint8List?>.value();
          final crop = await showAppSheet<Rect>(
            context,
            popover: false,
            isScrollControlled: true,
            builder: (_) =>
                PictureCropSheet(picture: pictures.first, bytes: bytes),
          );
          // The newest board: it may have changed behind the sheet.
          if (crop != null) {
            host.change(
              cropPictures(host.board, ids, crop == _whole ? null : crop),
            );
          }
        }),
        if (pictures.length == 1 && ids.length == 1)
          boardPaletteAction(host, context, pictures.single),
      ],
    ),
  ];
}

// Frame: w64_whiteboard_crop
/// Chooses the part of a picture to show: how much across and how much down,
/// with the whole picture above and a frame around that part. Closes with the
/// part, as fractions of the picture.
class PictureCropSheet extends StatefulWidget {
  const PictureCropSheet({
    super.key,
    required this.picture,
    required this.bytes,
  });

  final BoardCard picture;

  /// The file of [picture]; null when it cannot be read.
  final Future<Uint8List?> bytes;

  @override
  State<PictureCropSheet> createState() => _PictureCropSheetState();
}

class _PictureCropSheetState extends State<PictureCropSheet> {
  late final Rect _shown = shownCrop(widget.picture);
  late var across = RangeValues(_shown.left, _shown.right);
  late var down = RangeValues(_shown.top, _shown.bottom);

  Rect get _part =>
      Rect.fromLTRB(across.start, down.start, across.end, down.end);

  Widget _preview(BuildContext context) => SizedBox(
    height: _previewHeight,
    child: Center(
      child: FutureBuilder<Uint8List?>(
        future: widget.bytes,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const LoadingIndicator();
          }
          final bytes = snapshot.data;
          if (bytes == null) return const Text('Could not read the picture');
          final image = Image.memory(
            bytes,
            cacheHeight:
                (_previewHeight * MediaQuery.devicePixelRatioOf(context))
                    .round(),
            fit: BoxFit.fill,
            errorBuilder: (_, _, _) => const Text('Could not read the picture'),
          );
          final size = pictureSize(bytes);
          return Semantics(
            image: true,
            label: 'The picture, with a frame around the part that shows',
            child: CustomPaint(
              key: const Key('crop-picture'),
              foregroundPainter: PictureCropPainter(
                _part,
                Theme.of(context).colorScheme.primary,
              ),
              // Without the crop: the whole picture, grey or flipped as the
              // card shows it.
              child: pictureLook(
                _edited(widget.picture, {'crop': null}),
                size == null
                    ? image
                    : AspectRatio(aspectRatio: size.aspectRatio, child: image),
              ),
            ),
          );
        },
      ),
    ),
  );

  static String _percent(double v) => '${(v * 100).round()}%';

  List<Widget> side(
    String id,
    String label,
    RangeValues values,
    ValueChanged<RangeValues> set,
  ) => [
    Text(label, style: Theme.of(context).textTheme.titleSmall),
    Text(
      '${_percent(values.start)} – ${_percent(values.end)}',
      key: Key('crop-$id-label'),
      style: Theme.of(context).textTheme.bodyMedium,
    ),
    RangeSlider(
      key: Key('crop-$id'),
      divisions: 20,
      values: values,
      labels: RangeLabels(_percent(values.start), _percent(values.end)),
      semanticFormatterCallback: (v) => '$label ${_percent(v)}',
      onChanged: (next) {
        if (next.end - next.start >= _least - 0.001) setState(() => set(next));
      },
    ),
  ];

  @override
  Widget build(BuildContext context) => AppSheet(
    title: 'Crop',
    subtitle: 'The picture file stays whole.',
    trailing: TextButton(
      key: const Key('crop-whole'),
      onPressed: () => setState(() => across = down = const RangeValues(0, 1)),
      child: const Text('Whole picture'),
    ),
    children: [
      _preview(context),
      const SizedBox(height: kSpace16),
      ...side('across', 'Across', across, (v) => across = v),
      const SizedBox(height: kSpace8),
      ...side('down', 'Down', down, (v) => down = v),
      const SizedBox(height: kSpace8),
      Align(
        alignment: Alignment.centerRight,
        child: FilledButton(
          key: const Key('crop-done'),
          onPressed: () => Navigator.pop(context, _part),
          child: const Text('Crop'),
        ),
      ),
    ],
  );
}

/// Darkens what a crop leaves out and draws a frame around [part], the part
/// that shows (fractions of the picture).
class PictureCropPainter extends CustomPainter {
  const PictureCropPainter(this.part, this.line);

  final Rect part;
  final Color line;

  @override
  void paint(Canvas canvas, Size size) {
    final frame = Rect.fromLTRB(
      part.left * size.width,
      part.top * size.height,
      part.right * size.width,
      part.bottom * size.height,
    );
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(Offset.zero & size)
        ..addRect(frame),
      Paint()..color = Colors.black.withValues(alpha: 0.54),
    );
    canvas.drawRect(
      frame,
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(PictureCropPainter old) =>
      old.part != part || old.line != line;
}
