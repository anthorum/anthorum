/// The colours kept with a whiteboard (its palette) and the colours of a
/// picture. Pure functions; nothing here draws.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'board.dart';

/// The most colours a board keeps.
const boardPaletteMax = 24;

final _hex = RegExp(r'^#[0-9a-fA-F]{6}$');

/// [value] as `#rrggbb` in small letters; null when it is not a colour.
String? paletteHex(Object? value) =>
    value is String && _hex.hasMatch(value) ? value.toLowerCase() : null;

/// The palette of a board: `#rrggbb` colours under the key `palette` of the
/// board file, the newest first. A board without one writes as before.
extension BoardPalette on Board {
  /// The colours, newest first. Anything that is not a colour is left out.
  List<String> get palette {
    final saved = extra['palette'];
    return saved is List ? _colours(saved) : const [];
  }

  /// With [hex] as the newest colour. A colour already there moves to the
  /// front; past [boardPaletteMax] the oldest goes.
  Board addPaletteColor(String hex) => addPaletteColors([hex]);

  /// With [colours] in front, in their order.
  Board addPaletteColors(Iterable<String> colours) {
    final added = _colours(colours);
    if (added.isEmpty) return this;
    return withPalette([...added, ...palette]);
  }

  /// Without [hex]; the same board when it is not there.
  Board removePaletteColor(String hex) {
    final gone = paletteHex(hex);
    final now = palette;
    if (!now.contains(gone)) return this;
    return withPalette(now.where((hex) => hex != gone));
  }

  /// With exactly [colours] as its palette: no duplicates, at most
  /// [boardPaletteMax], and no `palette` key when there are none.
  Board withPalette(Iterable<String> colours) {
    final json = toJson();
    final list = _colours(colours).take(boardPaletteMax).toList();
    if (list.isEmpty) {
      json.remove('palette');
    } else {
      json['palette'] = list;
    }
    return Board.fromJson(json);
  }
}

List<String> _colours(Iterable<Object?> values) {
  final seen = <String>{};
  return [
    for (final value in values)
      if (paletteHex(value) case final hex? when seen.add(hex)) hex,
  ];
}

/// The [count] colours that say most about a picture of [width] by [height]
/// pixels, given as [rgba] bytes: median cut, then the commonest colour of
/// each part (a colour the picture has), the part covering most of the
/// picture first. Fully transparent pixels do not count, and a large picture
/// is read at about 20,000 evenly spread pixels. A picture with fewer
/// different colours than [count] gives fewer.
List<String> paletteFromPixels(
  Uint8List rgba,
  int width,
  int height,
  int count,
) {
  final total = math.min(width * height, rgba.length ~/ 4);
  if (total <= 0 || count <= 0) return const [];
  const most = 20000;
  final take = math.min(total, most);
  final pixels = <int>[];
  for (var k = 0; k < take; k++) {
    final at = (k * total ~/ take) * 4;
    if (rgba[at + 3] == 0) continue;
    pixels.add(rgba[at] << 16 | rgba[at + 1] << 8 | rgba[at + 2]);
  }
  if (pixels.isEmpty) return const [];

  final boxes = [_Box(pixels)];
  while (boxes.length < count) {
    // The box with the widest spread of one colour part; the fuller on a tie.
    _Box? widest;
    for (final box in boxes) {
      if (box.spread == 0) continue;
      if (widest == null ||
          box.spread > widest.spread ||
          (box.spread == widest.spread &&
              box.pixels.length > widest.pixels.length)) {
        widest = box;
      }
    }
    if (widest == null) break;
    boxes
      ..remove(widest)
      ..addAll(widest.split());
  }
  // A stable order: by how much each covers, then as they were cut.
  final order = [for (var i = 0; i < boxes.length; i++) i]
    ..sort((a, b) {
      final by = boxes[b].pixels.length.compareTo(boxes[a].pixels.length);
      return by != 0 ? by : a.compareTo(b);
    });
  return [for (final i in order) boxes[i].colour];
}

class _Box {
  _Box(this.pixels) {
    var widest = -1;
    for (final shift in const [16, 8, 0]) {
      var low = 255, high = 0;
      for (final p in pixels) {
        final v = p >> shift & 255;
        if (v < low) low = v;
        if (v > high) high = v;
      }
      if (high - low > widest) {
        widest = high - low;
        _shift = shift;
      }
    }
    spread = widest;
  }

  final List<int> pixels;

  /// The widest range of red, green or blue here, and which of them it is.
  late final int spread;
  int _shift = 16;

  /// Two halves, cut at the change of value nearest the middle, so equal
  /// colours stay together.
  List<_Box> split() {
    int part(int p) => p >> _shift & 255;
    final sorted = [...pixels]..sort((a, b) => part(a).compareTo(part(b)));
    final middle = sorted.length ~/ 2;
    var cut = -1;
    for (var d = 0; d < sorted.length && cut < 0; d++) {
      for (final at in [middle - d, middle + d]) {
        if (at > 0 &&
            at < sorted.length &&
            part(sorted[at - 1]) != part(sorted[at])) {
          cut = at;
          break;
        }
      }
    }
    return [_Box(sorted.sublist(0, cut)), _Box(sorted.sublist(cut))];
  }

  /// A colour the picture has: the commonest here, counted with five bits
  /// for each of red, green and blue, as the mean of the pixels counted
  /// together. The mean of the whole box could be a colour between two.
  String get colour {
    int bucket(int p) => p & 0xf8f8f8;
    final counts = <int, int>{};
    var most = bucket(pixels.first);
    for (final p in pixels) {
      final n = counts[bucket(p)] = (counts[bucket(p)] ?? 0) + 1;
      if (n > counts[most]! || (n == counts[most] && bucket(p) < most)) {
        most = bucket(p);
      }
    }
    var r = 0, g = 0, b = 0;
    for (final p in pixels) {
      if (bucket(p) != most) continue;
      r += p >> 16 & 255;
      g += p >> 8 & 255;
      b += p & 255;
    }
    final n = counts[most]!;
    final rgb = (r / n).round() << 16 | (g / n).round() << 8 | (b / n).round();
    return '#${rgb.toRadixString(16).padLeft(6, '0')}';
  }
}
