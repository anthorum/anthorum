// The look of a page, so that an unchanged page is not asked again: its
// elements without what changes by itself, and a coarse grid of its colours.
// No Flutter here, so the PNG is read by hand.
import 'dart:io';
import 'dart:typed_data';

const _columns = 24, _rows = 48;

final _changing = RegExp(
  r'\d+|\b(january|february|march|april|may|june|july|august|september|october'
  r'|november|december|monday|tuesday|wednesday|thursday|friday|saturday|sunday'
  r'|jan|feb|mar|apr|jun|jul|aug|sep|sept|oct|nov|dec'
  r'|mon|tue|wed|thu|fri|sat|sun)\b',
  caseSensitive: false,
);

/// The elements of a shot as text: digits, months and weekdays are `#`,
/// places are rounded to 8 dp.
String lookText(Map<String, Object?> shot) {
  int round(Object? value) => ((value as num? ?? 0) / 8).round() * 8;
  return [
    for (final key in ['page', 'platform', 'width', 'height', 'overlay'])
      '${shot[key]}',
    for (final element in (shot['elements'] as List? ?? const []).cast<Map>())
      [
        element['n'],
        '${element['label'] ?? ''}'.replaceAll(_changing, '#'),
        element['role'],
        for (final key in ['x', 'y', 'w', 'h']) round(element[key]),
        element['selected'],
        element['enabled'],
      ].join(' '),
  ].join('\n');
}

/// Average colour of 24x48 cells, three bytes each. Null when the file is not
/// a PNG of 8 bits, RGB or RGBA, as Flutter writes them.
Uint8List? colourGrid(File file) {
  if (!file.existsSync()) return null;
  final bytes = file.readAsBytesSync();
  if (bytes.length < 33 || bytes[1] != 0x50) return null;
  final data = ByteData.sublistView(bytes);
  final width = data.getUint32(16), height = data.getUint32(20);
  final bytesPerPixel = switch (bytes[25]) {
    2 => 3,
    6 => 4,
    _ => 0,
  };
  if (bytes[24] != 8 || bytesPerPixel == 0 || bytes[28] != 0) return null;
  final packed = BytesBuilder(copy: false);
  for (var at = 8; at + 8 <= bytes.length;) {
    final length = data.getUint32(at);
    if (String.fromCharCodes(bytes, at + 4, at + 8) == 'IDAT') {
      packed.add(Uint8List.sublistView(bytes, at + 8, at + 8 + length));
    }
    at += 12 + length;
  }
  final raw = zlib.decode(packed.takeBytes());
  final stride = width * bytesPerPixel;
  var before = Uint8List(stride), line = Uint8List(stride);
  final sums = Int64List(_columns * _rows * 3);
  final counts = Int32List(_columns * _rows);
  for (var y = 0; y < height; y++) {
    final start = y * (stride + 1);
    final filter = raw[start];
    for (var i = 0; i < stride; i++) {
      final a = i < bytesPerPixel ? 0 : line[i - bytesPerPixel];
      final b = before[i];
      final c = i < bytesPerPixel ? 0 : before[i - bytesPerPixel];
      line[i] =
          raw[start + 1 + i] +
          switch (filter) {
            1 => a,
            2 => b,
            3 => (a + b) >> 1,
            4 => _paeth(a, b, c),
            _ => 0,
          };
    }
    final row = y * _rows ~/ height * _columns;
    for (var x = 0; x < width; x++) {
      final cell = row + x * _columns ~/ width;
      counts[cell]++;
      for (var channel = 0; channel < 3; channel++) {
        sums[cell * 3 + channel] += line[x * bytesPerPixel + channel];
      }
    }
    (before, line) = (line, before);
  }
  return Uint8List.fromList([
    for (var i = 0; i < sums.length; i++)
      counts[i ~/ 3] == 0 ? 0 : sums[i] ~/ counts[i ~/ 3],
  ]);
}

int _paeth(int a, int b, int c) {
  final pa = (b - c).abs(), pb = (a - c).abs(), pc = (a + b - 2 * c).abs();
  return pa <= pb && pa <= pc ? a : (pb <= pc ? b : c);
}

/// A few cells may differ, a clock or a cursor; more than that is another look.
bool sameGrid(List<int>? a, List<int>? b) {
  if (a == null || b == null) return a == null && b == null;
  if (a.length != b.length) return false;
  var changed = 0;
  for (var i = 0; i < a.length; i += 3) {
    for (var channel = 0; channel < 3; channel++) {
      if ((a[i + channel] - b[i + channel]).abs() > 16) {
        changed++;
        break;
      }
    }
  }
  return changed <= 6;
}
