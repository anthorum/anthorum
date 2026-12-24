/// Reads FictionBook 2 (`.fb2`, also inside a zip) into a [BookSource].
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'book_source.dart';
import 'markup.dart';

BookSource readFb2(Uint8List bytes) {
  if (bytes.length > 1 && bytes[0] == 0x50 && bytes[1] == 0x4B) {
    final inner = ZipDecoder()
        .decodeBytes(bytes)
        .files
        .where((file) => file.name.toLowerCase().endsWith('.fb2'))
        .firstOrNull;
    if (inner == null) throw const BookProblem('This zip has no FB2 book');
    bytes = inner.readBytes()!;
  }
  final root = parseMarkup(decodeBookText(bytes));
  final book = root.all.where((n) => n.tag == 'fictionbook').firstOrNull;
  if (book == null) throw const BookProblem('This is not an FB2 book');

  final info = book.all.where((n) => n.tag == 'title-info').firstOrNull;
  Iterable<BookNode> facts(String tag) =>
      info?.children.where((node) => node.tag == tag) ?? const [];
  String name(BookNode author) {
    String part(String tag) =>
        author.children.where((n) => n.tag == tag).firstOrNull?.plain ?? '';
    final full = [
      part('first-name'),
      part('middle-name'),
      part('last-name'),
    ].where((text) => text.isNotEmpty).join(' ');
    return full.isEmpty ? part('nickname') : full;
  }

  final reader = _Reader();
  final cover = facts('coverpage')
      .expand((node) => node.all)
      .where((node) => node.tag == 'image')
      .map((node) => _key(node.attrs['href']))
      .firstOrNull;
  final docs = <BookDoc>[];
  for (final (at, body)
      in book.children.where((n) => n.tag == 'body').indexed) {
    docs.add((
      name: '$_file${at == 0 ? '' : at}',
      body: BookNode('body', children: reader.body(body, notes: at > 0)),
    ));
  }
  if (docs.isEmpty) throw const BookProblem('This book has no text');
  // Links name an id, whichever body holds it.
  final homes = {
    for (final doc in docs.reversed)
      for (final node in doc.body.all) ?node.attrs['id']: doc.name,
  };
  for (final doc in docs) {
    for (final node in doc.body.all) {
      final target = node.attrs['href'];
      if (node.tag == 'a' && target != null && target.startsWith('#')) {
        final id = target.substring(1);
        node.attrs['href'] = '${homes[id] ?? _file}#$id';
      }
    }
  }
  return BookSource(
    title: facts('book-title').firstOrNull?.plain ?? '',
    author: facts('author').map(name).where((n) => n.isNotEmpty).join(', '),
    language: facts('lang').firstOrNull?.plain ?? '',
    docs: docs,
    toc: reader.toc,
    pictures: {
      for (final node in book.children)
        if (node.tag == 'binary' && node.attrs['id'] != null)
          node.attrs['id']!: ?_base64(node),
    },
    cover: cover,
  );
}

const _file = 'text';

String _key(String? href) => (href ?? '').replaceFirst('#', '');

Uint8List? _base64(BookNode node) {
  try {
    return base64.decode(
      base64.normalize(
        node.children.map((c) => c.text).join().replaceAll(RegExp(r'\s'), ''),
      ),
    );
  } on FormatException {
    return null;
  }
}

/// FB2's own tags as the HTML ones the writer knows.
class _Reader {
  final toc = <BookTocEntry>[];
  var _count = 0;

  List<BookNode> body(BookNode body, {required bool notes}) => [
    for (final child in body.children)
      if (notes && child.tag == 'title')
        BookNode('h1', children: _title(child))
      else
        ..._block(child, 0, notes: notes),
  ];

  List<BookNode> _title(BookNode title) => [
    for (final (at, line)
        in title.children.where((node) => node.tag == 'p').indexed) ...[
      if (at > 0) BookNode.text(' '),
      ...line.children.map(_inline),
    ],
  ];

  List<BookNode> _blocks(BookNode node, int depth, {bool notes = false}) => [
    for (final child in node.children) ..._block(child, depth, notes: notes),
  ];

  List<BookNode> _block(BookNode node, int depth, {bool notes = false}) {
    final attrs = {'id': ?node.attrs['id']};
    BookNode as(String tag, List<BookNode> children) =>
        BookNode(tag, attrs: attrs, children: children);
    switch (node.tag) {
      case 'section':
        final title = node.children.where((n) => n.tag == 'title').firstOrNull;
        if (notes) return [as('aside', _blocks(node, depth + 1, notes: true))];
        // Its place in the list of chapters, found by an id of its own.
        final id = 'section-${_count++}';
        if (title != null) {
          toc.add((title: title.plain, target: '$_file#$id', depth: depth));
        }
        return [
          BookNode('a', attrs: {'id': id}),
          as('section', _blocks(node, depth + 1)),
        ];
      case 'title':
        if (notes) return [as('p', _title(node))];
        return [as('h${depth.clamp(1, 6)}', _title(node))];
      case 'subtitle':
        return [
          as('h${(depth + 1).clamp(1, 6)}', [...node.children.map(_inline)]),
        ];
      case 'cite' || 'epigraph' || 'annotation':
        return [as('blockquote', _blocks(node, depth))];
      case 'poem':
        return [as('div', _blocks(node, depth))];
      case 'stanza':
        final lines = node.children.where((n) => n.tag == 'v').toList();
        return [
          for (final child in node.children)
            if (child.tag == 'title' || child.tag == 'subtitle')
              ..._block(child, depth),
          as('p', [
            for (final (at, line) in lines.indexed) ...[
              if (at > 0) BookNode('br'),
              ...line.children.map(_inline),
            ],
          ]),
        ];
      case 'text-author' || 'date':
        return [
          as('p', [
            BookNode('em', children: node.children.map(_inline).toList()),
          ]),
        ];
      case 'p' || 'v':
        return [as('p', node.children.map(_inline).toList())];
      case 'table':
        return [as('table', node.children.map(_inline).toList())];
      case 'image':
        return [
          as('p', [_inline(node)]),
        ];
      case 'empty-line' || '':
        return const [];
      default:
        return _blocks(node, depth);
    }
  }

  BookNode _inline(BookNode node) {
    if (node.isText) return node;
    final attrs = {...node.attrs};
    var tag = node.tag;
    switch (node.tag) {
      case 'emphasis':
        tag = 'em';
      case 'strikethrough' || 'style':
        tag = 'span';
      case 'image':
        return BookNode('img', attrs: {'src': _key(node.attrs['href'])});
      case 'a' when node.attrs['type'] == 'note':
        attrs['role'] = 'doc-noteref';
    }
    return BookNode(
      tag,
      attrs: attrs,
      children: node.children.map(_inline).toList(),
    );
  }
}
