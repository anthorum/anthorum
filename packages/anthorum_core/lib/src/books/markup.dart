/// Reads the XML and HTML in books, broken or not, into [BookNode]s, and the
/// text encodings older books use.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:html/dom.dart' as html;
import 'package:html/parser.dart' as html;
import 'package:xml/xml.dart';

import 'book_source.dart';

/// [text] as a tree. XML first, because HTML rules read `<a id="x"/>` as an
/// open link; a file that is not well formed is read as a browser would.
BookNode parseMarkup(String text) {
  try {
    return _fromXml(
      XmlDocument.parse(
        text,
        entityMapping: const XmlDefaultEntityMapping.html5(),
      ).rootElement,
    );
  } on XmlException {
    return parseHtmlMarkup(text);
  }
}

BookNode parseHtmlMarkup(String text) =>
    _fromHtml(html.parse(text).documentElement!);

/// Elements nested deeper than this are unwrapped: no book means them, a file
/// with unclosed tags has them, and walking them overflows the stack.
const _maxDepth = 200;

BookNode _fromXml(XmlElement element, [int depth = 0]) => BookNode(
  element.name.local.toLowerCase(),
  attrs: {
    for (final attribute in element.attributes)
      _attrName(attribute.name.qualified): attribute.value,
  },
  children: depth == _maxDepth
      ? [
          // In reading order, without recursion.
          for (final node in element.descendants)
            if (node is XmlText || node is XmlCDATA)
              BookNode.text(node.value ?? '')
            else if (node is XmlElement &&
                const {'br', 'img', 'image'}.contains(node.name.local))
              _fromXml(node, depth),
        ]
      : [
          for (final child in element.children)
            if (child is XmlElement)
              _fromXml(child, depth + 1)
            else if (child is XmlText || child is XmlCDATA)
              BookNode.text(child.value ?? ''),
        ],
);

BookNode _fromHtml(html.Element element, [int depth = 0]) => BookNode(
  (element.localName ?? '').split(':').last.toLowerCase(),
  attrs: {
    for (final MapEntry(:key, :value) in element.attributes.entries)
      _attrName('$key'): value,
  },
  children: depth == _maxDepth
      ? _flatHtml(element)
      : [
          for (final child in element.nodes)
            if (child is html.Element)
              _fromHtml(child, depth + 1)
            else if (child is html.Text)
              BookNode.text(child.data),
        ],
);

List<BookNode> _flatHtml(html.Element root) {
  final out = <BookNode>[];
  final open = [...root.nodes.reversed];
  while (open.isNotEmpty) {
    final node = open.removeLast();
    if (node is html.Text) {
      out.add(BookNode.text(node.data));
    } else if (node is html.Element &&
        const {'br', 'img', 'image'}.contains(node.localName)) {
      out.add(_fromHtml(node, _maxDepth));
    } else {
      open.addAll(node.nodes.reversed);
    }
  }
  return out;
}

/// `epub:type` and `opf:role` keep their prefix; any prefix of a link goes.
String _attrName(String name) {
  final lower = name.toLowerCase();
  final local = lower.split(':').last;
  return local == 'href' || local == 'id' ? local : lower;
}

/// [bytes] as text: by byte order mark, then [charset], then what the file
/// says in its first line, then UTF-8.
String decodeBookText(Uint8List bytes, {String? charset}) {
  if (bytes.length > 1 &&
      (bytes[0] == 0xFF && bytes[1] == 0xFE ||
          bytes[0] == 0xFE && bytes[1] == 0xFF)) {
    final little = bytes[0] == 0xFF;
    return String.fromCharCodes([
      for (var i = 2; i + 1 < bytes.length; i += 2)
        little ? bytes[i] | bytes[i + 1] << 8 : bytes[i] << 8 | bytes[i + 1],
    ]);
  }
  final start = latin1.decode(bytes.sublist(0, bytes.length.clamp(0, 1024)));
  final named =
      charset ??
      RegExp(
        r'''(?:encoding|charset)\s*=\s*["']?([\w-]+)''',
        caseSensitive: false,
      ).firstMatch(start)?[1];
  final upper = switch (named?.toLowerCase()) {
    'windows-1251' || 'cp1251' => _cp1251,
    'koi8-r' => _koi8r,
    'windows-1252' || 'cp1252' || 'iso-8859-1' || 'latin1' => _cp1252,
    _ => null,
  };
  if (upper == null) {
    final text = utf8.decode(bytes, allowMalformed: true);
    return text.startsWith('\uFEFF') ? text.substring(1) : text;
  }
  final first = 256 - upper.length;
  return String.fromCharCodes([
    for (final byte in bytes)
      byte < first ? byte : upper.codeUnitAt(byte - first),
  ]);
}

// The upper part of each table; what lies below equals Latin-1.
const _cp1251 =
    'ЂЃ‚ѓ„…†‡€‰Љ‹ЊЌЋЏђ‘’“”•–—\u0098™љ›њќћџ\u00A0ЎўЈ¤Ґ¦§Ё©Є«¬\u00AD®Ї°±Ііґµ¶·ё№є»јЅѕї'
    'АБВГДЕЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯабвгдежзийклмнопрстуфхцчшщъыьэюя';
const _koi8r =
    '─│┌┐└┘├┤┬┴┼▀▄█▌▐░▒▓⌠■∙√≈≤≥\u00A0⌡°²·÷═║╒ё╓╔╕╖╗╘╙╚╛╜╝╞╟╠╡Ё╢╣╤╥╦╧╨╩╪╫╬©'
    'юабцдефгхийклмнопярстужвьызшэщчъЮАБЦДЕФГХИЙКЛМНОПЯРСТУЖВЬЫЗШЭЩЧЪ';
const _cp1252 =
    '€\u0081‚ƒ„…†‡ˆ‰Š‹Œ\u008DŽ\u008F\u0090‘’“”•–—˜™š›œ\u009DžŸ'
    '\u00A0¡¢£¤¥¦§¨©ª«¬\u00AD®¯°±²³´µ¶·¸¹º»¼½¾¿'
    'ÀÁÂÃÄÅÆÇÈÉÊËÌÍÎÏÐÑÒÓÔÕÖ×ØÙÚÛÜÝÞßàáâãäåæçèéêëìíîïðñòóôõö÷øùúûüýþÿ';
