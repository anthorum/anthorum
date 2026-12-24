/// Reads Kindle books that are not copy-protected (`.mobi`, `.prc`, `.azw`,
/// `.azw3`) into a [BookSource]. A file that holds the old and the new format
/// is read in the old one.
///
/// Written from the format's description in the MobileRead wiki and the
/// behaviour of KindleUnpack; no code was copied.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'book_source.dart';
import 'epub.dart' show readBookStyle;
import 'markup.dart';

bool isMobi(Uint8List bytes) =>
    bytes.length > 78 &&
    const {
      'BOOKMOBI',
      'TEXtREAd',
    }.contains(latin1.decode(bytes.sublist(60, 68)));

BookSource readMobi(Uint8List bytes) {
  final file = _Records(bytes);
  final first = file[0];
  final head = ByteData.sublistView(first);
  if (head.getUint16(12) != 0) {
    throw const BookProblem(
      'This book is copy-protected, so it can\'t be read here',
    );
  }
  final mobi =
      first.length > 132 && latin1.decode(first.sublist(16, 20)) == 'MOBI';
  // A header field that this file's header is too short for is absent.
  int field(int at) =>
      mobi && at + 4 <= 16 + head.getUint32(20) ? head.getUint32(at) : _none;
  final utf = mobi && field(28) == 65001;
  String text(List<int> data) => utf
      ? utf8.decode(data, allowMalformed: true)
      : decodeBookText(Uint8List.fromList(data), charset: 'cp1252');

  final extra = mobi && head.getUint32(20) >= 228 ? head.getUint16(242) : 0;
  final raw = _text(file, head, extra, field);
  final facts = mobi ? _facts(first, head) : const <int, List<Uint8List>>{};
  String fact(int type) => facts[type] == null ? '' : text(facts[type]!.first);
  var title = fact(503);
  if (title.isEmpty && mobi) {
    final at = field(84), length = field(88);
    if (at + length <= first.length) {
      title = text(first.sublist(at, at + length));
    }
  }

  final firstImage = field(108);
  final modern = field(36) == 8;
  final pictures = <String, Uint8List>{};
  String? image(int number) {
    final at = firstImage + number - 1;
    if (firstImage == _none || number < 1 || at >= file.length) return null;
    pictures['picture-$number'] ??= file[at];
    return 'picture-$number';
  }

  final contents = field(0xF4) == _none
      ? const <_Entry>[]
      : _index(file, field(0xF4));
  final toc = <BookTocEntry>[];
  final italic = <String>{}, bold = <String>{}, hidden = <String>{};
  final List<BookDoc> docs;
  if (modern) {
    final parts = _Parts(file, field, raw);
    for (final sheet in parts.styles) {
      readBookStyle(text(sheet), italic, bold, hidden);
    }
    for (final entry in contents) {
      final place = entry.tags[6];
      if (place == null || place.length < 2) continue;
      toc.add((
        title: text(entry.label()),
        target: parts.place(place[0], place[1]),
        depth: entry.tags[4]?.first ?? 0,
      ));
    }
    docs = parts.docs(text);
  } else {
    final links = {
      for (final match in RegExp(
        r'''filepos=["']?(\d+)''',
      ).allMatches(latin1.decode(raw)))
        int.parse(match[1]!),
    };
    for (final entry in contents) {
      final at = entry.tags[1]?.first;
      if (at == null) continue;
      links.add(at);
      toc.add((
        title: text(entry.label()),
        target: 'text#$at',
        depth: entry.tags[4]?.first ?? 0,
      ));
    }
    _blankContents(raw);
    // An open <mbp:pagebreak/> would hold the rest of the book.
    final marked = text(
      _withPlaces(raw, {for (final at in links) at: '$at'}),
    ).replaceAll(RegExp(r'</?mbp:[^>]*>'), '');
    docs = [(name: 'text', body: _indents(parseHtmlMarkup(marked)))];
  }

  for (final doc in docs) {
    for (final node in doc.body.all) {
      final attrs = node.attrs;
      if (node.tag == 'a' && attrs['filepos'] != null) {
        attrs['href'] = 'text#${int.tryParse(attrs['filepos']!) ?? 0}';
      }
      if (node.tag == 'img' || node.tag == 'image') {
        final number =
            int.tryParse(attrs['recindex'] ?? '') ??
            _base32(
              RegExp(
                r'^kindle:embed:(\w+)',
              ).firstMatch(attrs['src'] ?? attrs['href'] ?? '')?[1],
            );
        attrs
          ..remove('href')
          ..['src'] = number == null ? '' : image(number) ?? '';
      }
    }
  }
  final coverAt = facts[201]?.first;
  final cover = coverAt == null || coverAt.length != 4
      ? null
      : image(ByteData.sublistView(coverAt).getUint32(0) + 1);
  return BookSource(
    title: oneLine(title),
    author: [
      for (final author in facts[100] ?? const <Uint8List>[])
        oneLine(text(author)),
    ].join(', '),
    language: fact(524),
    docs: docs,
    toc: toc,
    pictures: pictures,
    cover: cover,
    italic: italic,
    bold: bold,
    hidden: hidden,
  );
}

/// How the header says that something is not there.
const _none = 0xFFFFFFFF;

int? _base32(String? text) =>
    text == null ? null : int.tryParse(text, radix: 32);

class _Records {
  _Records(this.bytes) {
    final data = ByteData.sublistView(bytes);
    final count = data.getUint16(76);
    _starts = [
      for (var i = 0; i < count; i++) data.getUint32(78 + 8 * i),
      bytes.length,
    ];
  }

  final Uint8List bytes;
  late final List<int> _starts;

  int get length => _starts.length - 1;

  Uint8List operator [](int index) =>
      Uint8List.sublistView(bytes, _starts[index], _starts[index + 1]);
}

/// The EXTH records: facts about the book by their number.
Map<int, List<Uint8List>> _facts(Uint8List first, ByteData head) {
  final start = 16 + head.getUint32(20);
  final out = <int, List<Uint8List>>{};
  if (start + 12 > first.length ||
      latin1.decode(first.sublist(start, start + 4)) != 'EXTH') {
    return out;
  }
  var at = start + 12;
  for (
    var i = head.getUint32(start + 8);
    i > 0 && at + 8 <= first.length;
    i--
  ) {
    final length = head.getUint32(at + 4);
    if (length < 8 || at + length > first.length) break;
    (out[head.getUint32(at)] ??= []).add(first.sublist(at + 8, at + length));
    at += length;
  }
  return out;
}

// The text records.

Uint8List _text(
  _Records file,
  ByteData head,
  int extra,
  int Function(int) field,
) {
  final Uint8List Function(Uint8List) unpack;
  switch (head.getUint16(0)) {
    case 1:
      unpack = (data) => data;
    case 2:
      unpack = _unpackPalm;
    case 17480:
      final at = field(112), count = field(116);
      unpack = _Huffman([for (var i = 0; i < count; i++) file[at + i]]).unpack;
    default:
      throw const BookProblem('This Kindle file is packed in an unknown way');
  }
  final out = BytesBuilder(copy: false);
  final count = head.getUint16(8);
  for (var i = 1; i <= count && i < file.length; i++) {
    final record = file[i];
    out.add(
      unpack(Uint8List.sublistView(record, 0, _withoutExtra(record, extra))),
    );
  }
  return out.takeBytes();
}

/// The length of a text record without the data that follows its text.
int _withoutExtra(Uint8List record, int flags) {
  var end = record.length;
  for (var bits = flags >> 1; bits > 0; bits >>= 1) {
    if (bits & 1 == 0) continue;
    var size = 0;
    for (var i = end < 4 ? 0 : end - 4; i < end; i++) {
      if (record[i] & 0x80 != 0) size = 0;
      size = size << 7 | record[i] & 0x7F;
    }
    end = (end - size).clamp(0, end);
  }
  if (flags & 1 != 0 && end > 0) end -= (record[end - 1] & 3) + 1;
  return end < 0 ? 0 : end;
}

Uint8List _unpackPalm(Uint8List data) {
  final out = <int>[];
  for (var i = 0; i < data.length;) {
    final byte = data[i++];
    if (byte >= 1 && byte <= 8) {
      final end = (i + byte).clamp(0, data.length);
      out.addAll(data.sublist(i, end));
      i = end;
    } else if (byte < 0x80) {
      out.add(byte);
    } else if (byte >= 0xC0) {
      out
        ..add(0x20)
        ..add(byte ^ 0x80);
    } else {
      if (i >= data.length) break;
      final pair = byte << 8 | data[i++];
      final back = pair >> 3 & 0x7FF;
      if (back == 0 || back > out.length) continue;
      for (var n = (pair & 7) + 3; n > 0; n--) {
        out.add(out[out.length - back]);
      }
    }
  }
  return Uint8List.fromList(out);
}

/// Kindle's Huffman packing: a code table (HUFF) and phrases (CDIC), which can
/// be packed themselves.
class _Huffman {
  _Huffman(List<Uint8List> records) {
    final table = ByteData.sublistView(records.first);
    final short = table.getUint32(8), long = table.getUint32(12);
    for (var i = 0; i < 256; i++) {
      final value = table.getUint32(short + 4 * i);
      final length = value & 0x1F;
      _short.add((
        length: length,
        done: value & 0x80 != 0,
        max: ((value >> 8) + 1 << 32 - length) - 1,
      ));
    }
    for (var length = 1; length <= 32; length++) {
      final at = long + 8 * (length - 1);
      _least.add(table.getUint32(at) << 32 - length);
      _most.add((table.getUint32(at + 4) + 1 << 32 - length) - 1);
    }
    for (final record in records.skip(1)) {
      final data = ByteData.sublistView(record);
      final total = data.getUint32(8), room = 1 << data.getUint32(12);
      final count = total - _phrases.length < room
          ? total - _phrases.length
          : room;
      for (var i = 0; i < count; i++) {
        final at = 16 + data.getUint16(16 + 2 * i);
        final size = data.getUint16(at);
        _phrases.add((
          data: Uint8List.sublistView(record, at + 2, at + 2 + (size & 0x7FFF)),
          plain: size & 0x8000 != 0,
        ));
      }
    }
  }

  final _short = <({int length, bool done, int max})>[];
  final _least = [0], _most = [0];
  final _phrases = <({Uint8List data, bool plain})>[];

  Uint8List unpack(Uint8List packed, [int depth = 0]) {
    if (depth > 32) throw const FormatException('Phrases in a circle');
    final data = ByteData(packed.length + 12);
    data.buffer.asUint8List().setAll(0, packed);
    final out = BytesBuilder();
    var bit = 0;
    final end = packed.length * 8;
    while (bit < end) {
      final at = bit >> 3, shift = bit & 7;
      final code =
          (data.getUint32(at) << 8 | data.getUint8(at + 4)) >> 8 - shift &
          0xFFFFFFFF;
      var (:length, :done, :max) = _short[code >> 24];
      if (!done) {
        while (code < _least[length]) {
          length++;
        }
        max = _most[length];
      }
      if (length == 0) throw const FormatException('Not a code');
      bit += length;
      if (bit > end) break;
      final number = max - code >> 32 - length;
      var phrase = _phrases[number];
      if (!phrase.plain) {
        phrase = _phrases[number] = (
          data: unpack(phrase.data, depth + 1),
          plain: true,
        );
      }
      out.add(phrase.data);
    }
    return out.takeBytes();
  }
}

// Index records: the table of contents and how a KF8 book is put together.

class _Entry {
  _Entry(this.name, this.tags, this.label);

  final String name;
  final Map<int, List<int>> tags;

  /// The text its tag 3 points at. Asked for only in a table of contents: other
  /// indexes use that tag for something else.
  final List<int> Function() label;
}

List<_Entry> _index(_Records file, int at) {
  final main = file[at];
  if (latin1.decode(main.sublist(0, 4)) != 'INDX') return const [];
  final head = ByteData.sublistView(main);
  final count = head.getUint32(24), labels = head.getUint32(52);
  final tagx = head.getUint32(4);
  final tagxEnd = tagx + head.getUint32(tagx + 4);
  final control = head.getUint32(tagx + 8);
  final table = [
    for (var i = tagx + 12; i < tagxEnd; i += 4)
      (tag: main[i], values: main[i + 1], mask: main[i + 2], end: main[i + 3]),
  ];

  List<int> label(int offset) {
    final record = file[at + 1 + count + (offset >> 16)];
    final (length, start) = _varint(record, offset & 0xFFFF);
    return record.sublist(start, start + length);
  }

  final out = <_Entry>[];
  for (var i = 1; i <= count; i++) {
    final record = file[at + i];
    final data = ByteData.sublistView(record);
    final offsets = data.getUint32(20), entries = data.getUint32(24);
    for (var j = 0; j < entries; j++) {
      final start = data.getUint16(offsets + 4 + 2 * j);
      final end = j + 1 < entries
          ? data.getUint16(offsets + 6 + 2 * j)
          : offsets;
      final nameEnd = start + 1 + record[start];
      final tags = _tags(table, control, record, nameEnd, end);
      final offset = tags[3]?.firstOrNull;
      out.add(
        _Entry(
          latin1.decode(record.sublist(start + 1, nameEnd)),
          tags,
          () => offset == null || labels == 0 ? const [] : label(offset),
        ),
      );
    }
  }
  return out;
}

Map<int, List<int>> _tags(
  List<({int tag, int values, int mask, int end})> table,
  int control,
  Uint8List data,
  int start,
  int end,
) {
  var byte = start, at = start + control;
  int next() {
    final (value, after) = _varint(data, at);
    at = after;
    return value;
  }

  // The counts come first, then all values.
  final found = <({int tag, int values, int? count, int? size})>[];
  for (final (:tag, :values, :mask, end: last) in table) {
    if (last == 1) {
      byte++;
      continue;
    }
    var bits = mask, value = data[byte] & mask;
    if (value == 0) continue;
    final wide = bits & (bits - 1) != 0;
    if (value == mask && wide) {
      found.add((tag: tag, values: values, count: null, size: next()));
      continue;
    }
    while (bits & 1 == 0) {
      bits >>= 1;
      value >>= 1;
    }
    found.add((tag: tag, values: values, count: value, size: null));
  }
  final out = <int, List<int>>{};
  for (final (:tag, :values, :count, :size) in found) {
    final list = out[tag] = <int>[];
    if (count != null) {
      for (var i = count * values; i > 0 && at < end; i--) {
        list.add(next());
      }
    } else {
      final stop = at + size!;
      while (at < stop && at < end) {
        list.add(next());
      }
    }
  }
  return out;
}

/// Seven bits a byte; the last byte has its high bit set.
(int, int) _varint(Uint8List data, int at) {
  var value = 0;
  while (at < data.length) {
    final byte = data[at++];
    value = value << 7 | byte & 0x7F;
    if (byte & 0x80 != 0) break;
  }
  return (value, at);
}

/// Blanks the page an old Kindle book lists its chapters on, without moving
/// what follows: places are counted in bytes.
void _blankContents(Uint8List raw) {
  final text = latin1.decode(raw);
  final entry = RegExp(
    r'<reference\b[^>]*\btype="toc"[^>]*>',
    caseSensitive: false,
  ).firstMatch(text)?[0];
  final from = int.tryParse(
    RegExp(r'''filepos=["']?(\d+)''').firstMatch(entry ?? '')?[1] ?? '',
  );
  if (from == null || from >= raw.length) return;
  var to = text.indexOf('<mbp:pagebreak', from + 1);
  if (to < 0) to = text.indexOf('</body>', from);
  if (to < 0) to = raw.length;
  // A list of links is short; anything longer is text.
  if (to - from < raw.length ~/ 4) raw.fillRange(from, to, 0x20);
}

/// [data] with an empty link at each place, so that others can point at it. A
/// place inside a tag moves before that tag.
Uint8List _withPlaces(Uint8List data, Map<int, String> places) {
  final at = <int, List<String>>{};
  for (final MapEntry(key: place, value: id) in places.entries) {
    if (place < 0 || place > data.length) continue;
    var spot = place;
    for (var i = place - 1; i >= 0 && data[i] != 0x3E; i--) {
      if (data[i] == 0x3C) {
        spot = i;
        break;
      }
    }
    (at[spot] ??= []).add(id);
  }
  final out = BytesBuilder(copy: false);
  var from = 0;
  for (final spot in at.keys.toList()..sort()) {
    out.add(Uint8List.sublistView(data, from, spot));
    for (final id in at[spot]!) {
      out.add(utf8.encode('<a id="$id"></a>'));
    }
    from = spot;
  }
  out.add(Uint8List.sublistView(data, from));
  return out.takeBytes();
}

/// The files of a KF8 book: each is a frame with fragments to put into it.
class _Parts {
  _Parts(_Records file, int Function(int) field, Uint8List raw) {
    final flows = <Uint8List>[];
    final flowsAt = field(0xC0);
    if (flowsAt != _none &&
        flowsAt < file.length &&
        latin1.decode(file[flowsAt].sublist(0, 4)) == 'FDST') {
      final data = ByteData.sublistView(file[flowsAt]);
      for (var i = 0; i < data.getUint32(8); i++) {
        final start = data.getUint32(12 + 8 * i);
        final end = data.getUint32(16 + 8 * i).clamp(start, raw.length);
        flows.add(Uint8List.sublistView(raw, start, end));
      }
    }
    final text = flows.isEmpty ? raw : flows.first;
    styles = flows.skip(1).toList();
    for (final entry in _index(file, field(0xF8))) {
      _fragments.add((into: int.parse(entry.name), length: entry.tags[6]![1]));
    }
    var next = 0;
    for (final entry in _index(file, field(0xFC))) {
      final start = entry.tags[6]![0];
      var at = start + entry.tags[6]![1];
      var whole = text.sublist(start, at);
      for (var i = entry.tags[1]!.first; i > 0; i--) {
        final (:into, :length) = _fragments[next++];
        final cut = into - start;
        whole = Uint8List.fromList([
          ...whole.sublist(0, cut),
          ...text.sublist(at, at + length),
          ...whole.sublist(cut),
        ]);
        at += length;
      }
      _files.add((start: start, data: whole));
    }
    if (_files.isEmpty) _files.add((start: 0, data: text));
    for (final (start: _, :data) in _files) {
      for (final match in _link.allMatches(latin1.decode(data))) {
        place(_base32(match[1])!, _base32(match[2])!);
      }
    }
  }

  static final _link = RegExp(r'kindle:pos:fid:(\w+):off:(\w+)');

  final _fragments = <({int into, int length})>[];
  final _files = <({int start, Uint8List data})>[];

  /// The places links point at, by position in the whole text.
  final _places = <int>{};

  /// Everything beside the text; mostly style sheets.
  late final List<Uint8List> styles;

  /// The name of the place [offset] behind the start of a fragment.
  String place(int fragment, int offset) {
    if (fragment >= _fragments.length) return '';
    final at = _fragments[fragment].into + offset;
    _places.add(at);
    return '${_fileAt(at)}#$at';
  }

  int _fileAt(int at) {
    final index = _files.lastIndexWhere((file) => file.start <= at);
    return index < 0 ? 0 : index;
  }

  List<BookDoc> docs(String Function(List<int>) decode) => [
    for (final (index, (:start, :data)) in _files.indexed)
      (
        name: '$index',
        body: _linked(
          parseHtmlMarkup(
            decode(
              _withPlaces(data, {
                for (final at in _places)
                  if (_fileAt(at) == index) at - start: '$at',
              }),
            ).replaceFirst(RegExp(r'^\s*<\?xml[^>]*\?>'), ''),
          ),
        ),
      ),
  ];

  BookNode _linked(BookNode body) {
    for (final node in body.all) {
      final match = _link.firstMatch(node.attrs['href'] ?? '');
      if (node.tag == 'a' && match != null) {
        node.attrs['href'] = place(_base32(match[1])!, _base32(match[2])!);
      }
    }
    return body;
  }
}

/// The old format has no indents, so its books use quotes for them: plain in a
/// list or a quote, and one for each paragraph of a longer quote.
BookNode _indents(BookNode node, {bool inside = false}) {
  final out = <BookNode>[];
  for (final child in node.children) {
    if (child.isText) {
      out.add(child);
      continue;
    }
    final item = _indents(
      child,
      inside: inside || {'li', 'blockquote'}.contains(child.tag),
    );
    if (item.tag != 'blockquote') {
      out.add(item);
    } else if (inside) {
      out.add(BookNode('div', attrs: item.attrs, children: item.children));
    } else {
      while (out.isNotEmpty &&
          out.last.isText &&
          out.last.text.trim().isEmpty) {
        out.removeLast();
      }
      final last = out.lastOrNull;
      if (last?.tag != 'blockquote') {
        out.add(item);
        continue;
      }
      BookNode paragraph(BookNode quote) =>
          quote.children.any((it) => it.tag == 'p')
          ? BookNode('div', attrs: quote.attrs, children: quote.children)
          : BookNode('p', attrs: quote.attrs, children: quote.children);
      out.last = BookNode(
        'blockquote',
        children: [
          if (last!.attrs['joined'] != null)
            ...last.children
          else
            paragraph(last),
          paragraph(item),
        ],
        attrs: {'joined': ''},
      );
    }
  }
  return BookNode(node.tag, attrs: node.attrs, children: out);
}
