/// Reads EPUB 2 and 3 into a [BookSource].
library;

import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'book_source.dart';
import 'markup.dart';

BookSource readEpub(Uint8List bytes) {
  final zip = _Zip(ZipDecoder().decodeBytes(bytes));
  final container = zip.markup('META-INF/container.xml');
  final opfPath =
      container?.all
          .where((node) => node.tag == 'rootfile')
          .map((node) => node.attrs['full-path'])
          .nonNulls
          .firstOrNull ??
      zip.names
          .where((name) => name.toLowerCase().endsWith('.opf'))
          .firstOrNull;
  final opf = opfPath == null ? null : zip.markup(opfPath);
  if (opf == null) throw const BookProblem('This is not an EPUB book');
  _refuseLocked(zip);

  String meta(String tag) =>
      opf.all
          .where((node) => node.tag == tag)
          .map((node) => node.plain)
          .where((text) => text.isNotEmpty)
          .firstOrNull ??
      '';
  // Only who wrote it, not who drew or translated it.
  final roles = {
    for (final node in opf.all)
      if (node.tag == 'meta' && node.attrs['property'] == 'role')
        node.attrs['refines']: node.plain,
  };
  final authors = [
    for (final node in opf.all)
      if (node.tag == 'creator' &&
          const {
            null,
            '',
            'aut',
          }.contains(node.attrs['opf:role'] ?? roles['#${node.attrs['id']}']))
        node.plain,
  ];

  final items = <String, ({String path, BookNode node})>{
    for (final node in opf.all)
      if (node.tag == 'item' && node.attrs['href'] != null)
        node.attrs['id'] ?? node.attrs['href']!: (
          path: resolveBookPath(opfPath!, node.attrs['href']!),
          node: node,
        ),
  };
  bool nav(BookNode node) =>
      (node.attrs['properties'] ?? '').split(' ').contains('nav');

  final docs = <BookDoc>[];
  final pictures = <String, Uint8List>{};
  final tooLarge = <String>{};
  final italic = <String>{}, bold = <String>{}, hidden = <String>{};
  final styles = <String>{};
  void style(String css) => readBookStyle(css, italic, bold, hidden);
  void picture(String path) {
    if (pictures.containsKey(path)) return;
    // Its size is known without unpacking it.
    if (zip.size(path) > maxBookPictureBytes) {
      tooLarge.add(path);
      return;
    }
    if (zip.bytes(path) case final data?) pictures[path] = data;
  }

  for (final ref in opf.all.where((node) => node.tag == 'itemref')) {
    final item = items[ref.attrs['idref']];
    if (item == null || nav(item.node)) continue;
    final path = item.path;
    final tree = zip.markup(path);
    if (tree == null) continue;
    for (final node in tree.all) {
      if (node.tag == 'style') style(node.children.map((c) => c.text).join());
      if (node.tag == 'link' &&
          (node.attrs['href'] ?? '').toLowerCase().endsWith('.css')) {
        final sheet = resolveBookPath(path, node.attrs['href']!);
        if (styles.add(sheet)) style(zip.text(sheet) ?? '');
      }
      for (final name in const ['src', 'href']) {
        final value = node.attrs[name];
        if (value == null) continue;
        if (node.tag == 'img' || node.tag == 'image') {
          final target = resolveBookPath(path, value);
          node.attrs[name] = target;
          picture(target);
        } else if (node.tag == 'a' && !_outside.hasMatch(value)) {
          node.attrs[name] = resolveBookPlace(path, value);
        }
      }
    }
    final body = tree.all.where((node) => node.tag == 'body').firstOrNull;
    docs.add((name: path, body: body ?? tree));
  }
  if (docs.isEmpty) throw const BookProblem('This book has no chapters');

  // The cover: EPUB 3 marks the item, EPUB 2 names it in a meta.
  final coverId = opf.all
      .where((node) => node.tag == 'meta' && node.attrs['name'] == 'cover')
      .map((node) => node.attrs['content'])
      .firstOrNull;
  final cover =
      items.values
          .where(
            (item) =>
                (item.node.attrs['properties'] ?? '').contains('cover-image'),
          )
          .firstOrNull ??
      items[coverId];
  if (cover != null) picture(cover.path);

  return BookSource(
    title: meta('title'),
    author: authors.join(', '),
    language: meta('language'),
    docs: docs,
    toc: _toc(zip, items.values, nav),
    pictures: pictures,
    tooLarge: tooLarge,
    cover: cover != null && pictures.containsKey(cover.path)
        ? cover.path
        : null,
    italic: italic,
    bold: bold,
    hidden: hidden,
  );
}

final _outside = RegExp(r'^[a-z][a-z0-9+.-]*:', caseSensitive: false);

/// Fonts are often scrambled in books that are otherwise open; anything else
/// that is encrypted means a shop's copy protection.
void _refuseLocked(_Zip zip) {
  final list = zip.markup('META-INF/encryption.xml');
  if (list == null) return;
  for (final data in list.all.where((n) => n.tag == 'encrypteddata')) {
    final method = data.all
        .where((node) => node.tag == 'encryptionmethod')
        .map((node) => node.attrs['algorithm'] ?? '')
        .firstOrNull;
    if (method == null || !method.contains('font')) {
      throw const BookProblem(
        'This book is copy-protected, so it can\'t be read here',
      );
    }
  }
}

List<BookTocEntry> _toc(
  _Zip zip,
  Iterable<({String path, BookNode node})> items,
  bool Function(BookNode) isNav,
) {
  final out = <BookTocEntry>[];
  final navItem = items.where((item) => isNav(item.node)).firstOrNull;
  final navTree = navItem == null ? null : zip.markup(navItem.path);
  if (navTree != null) {
    final navs = navTree.all.where((node) => node.tag == 'nav');
    final list =
        navs
            .where((n) => (n.attrs['epub:type'] ?? '').contains('toc'))
            .firstOrNull ??
        navs.firstOrNull;
    void walk(BookNode node, int depth) {
      for (final child in node.children) {
        if (child.tag != 'li') {
          walk(child, child.tag == 'ol' ? depth + 1 : depth);
          continue;
        }
        final link = child.children
            .where((node) => node.tag != 'ol')
            .expand((node) => node.all)
            .where((node) => node.tag == 'a' && node.attrs['href'] != null)
            .firstOrNull;
        if (link != null) {
          out.add((
            title: link.plain,
            target: resolveBookPlace(navItem!.path, link.attrs['href']!),
            depth: depth,
          ));
        }
        walk(child, depth);
      }
    }

    if (list != null) walk(list, 0);
    if (out.isNotEmpty) return out;
  }
  final ncxItem = items
      .where((item) => item.path.toLowerCase().endsWith('.ncx'))
      .firstOrNull;
  final ncx = ncxItem == null ? null : zip.markup(ncxItem.path);
  void walk(BookNode node, int depth) {
    for (final child in node.children) {
      if (child.tag != 'navpoint') {
        walk(child, depth);
        continue;
      }
      final label = child.children
          .where((n) => n.tag == 'navlabel')
          .firstOrNull;
      final target = child.children
          .where((n) => n.tag == 'content')
          .map((n) => n.attrs['src'])
          .firstOrNull;
      if (label != null && target != null) {
        out.add((
          title: label.plain,
          target: resolveBookPlace(ncxItem!.path, target),
          depth: depth,
        ));
      }
      walk(child, depth + 1);
    }
  }

  if (ncx != null) walk(ncx, 0);
  return out;
}

/// The file [href] names, seen from the file [from].
String resolveBookPath(String from, String href) {
  var path = href.split('#').first;
  try {
    path = Uri.decodeComponent(path);
  } catch (_) {
    // A bare % or a byte that is not UTF-8: take the name as it is.
  }
  if (path.isEmpty) return from;
  final parts = path.startsWith('/')
      ? <String>[]
      : (from.split('/')..removeLast());
  for (final part in path.split('/')) {
    if (part == '..') {
      if (parts.isNotEmpty) parts.removeLast();
    } else if (part != '.' && part.isNotEmpty) {
      parts.add(part);
    }
  }
  return parts.join('/');
}

String resolveBookPlace(String from, String href) {
  final at = href.indexOf('#');
  final path = resolveBookPath(from, href);
  return at < 0 || at == href.length - 1 ? path : '$path${href.substring(at)}';
}

/// Classes of a style sheet that say italic, bold or hidden.
void readBookStyle(
  String css,
  Set<String> italic,
  Set<String> bold,
  Set<String> hidden,
) {
  final clean = css.replaceAll(RegExp(r'/\*.*?\*/', dotAll: true), '');
  for (final rule in RegExp(r'([^{}]+)\{([^{}]*)\}').allMatches(clean)) {
    final body = rule[2]!.toLowerCase();
    final slanted = RegExp(
      r'font-style\s*:\s*(?:italic|oblique)',
    ).hasMatch(body);
    final heavy = RegExp(r'font-weight\s*:\s*(?:bold|[6-9]00)').hasMatch(body);
    final away = RegExp(r'display\s*:\s*none').hasMatch(body);
    if (!slanted && !heavy && !away) continue;
    for (final selector in rule[1]!.split(',')) {
      // `.name` or `span.name`: a longer selector is about a special place.
      final name = RegExp(r'^\w*\.([\w-]+)$').firstMatch(selector.trim())?[1];
      if (name == null) continue;
      if (slanted) italic.add(name);
      if (heavy) bold.add(name);
      if (away) hidden.add(name);
    }
  }
}

/// The files of the book, found also when a link differs in case.
class _Zip {
  _Zip(Archive archive) {
    for (final file in archive.files) {
      if (file.isFile) _files[file.name] = file;
    }
    for (final name in _files.keys) {
      _lower.putIfAbsent(name.toLowerCase(), () => name);
    }
  }

  final _files = <String, ArchiveFile>{};
  final _lower = <String, String>{};

  Iterable<String> get names => _files.keys;

  ArchiveFile? _file(String path) =>
      _files[path] ?? _files[_lower[path.toLowerCase()]];

  int size(String path) => _file(path)?.size ?? 0;

  Uint8List? bytes(String path) => _file(path)?.readBytes();

  String? text(String path) => switch (bytes(path)) {
    final data? => decodeBookText(data),
    null => null,
  };

  BookNode? markup(String path) => switch (text(path)) {
    final text? => parseMarkup(text),
    null => null,
  };
}
