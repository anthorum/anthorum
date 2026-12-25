// The one-pass listing parser against the regular-expression one it replaced.
import 'dart:io';

import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/nextcloud_sync/nfc.dart';
import 'package:flutter_test/flutter_test.dart';

typedef _Args = ({String body, String rootPath, bool includeNonSyncable});

const _root = '/dav/Vault/';

String _outcome(
  ({String files, String folders, String? rootEtag}) Function() parse,
) {
  try {
    final result = parse();
    return 'files ${result.files}\nfolders ${result.folders}\n'
        'root ${result.rootEtag}';
  } on HttpException catch (error) {
    return 'error ${error.message}';
  }
}

String _entry(
  String href, {
  String p = 'd:',
  String attrs = '',
  String extra = '',
  String modified = 'Tue, 01 Dec 2026 10:00:00 GMT',
}) =>
    '<${p}response$attrs><${p}href$attrs>$href</${p}href>'
    '<${p}propstat><${p}prop>'
    '<${p}getlastmodified$attrs>$modified</${p}getlastmodified>'
    '<${p}getetag>&quot;e1&quot;</${p}getetag>'
    '$extra</${p}prop></${p}propstat></${p}response>';

String _body(String entries) =>
    '<?xml version="1.0"?><d:multistatus xmlns:d="DAV:">$entries'
    '</d:multistatus>';

void main() {
  final file = _entry('${_root}a.typ');
  final folder = _entry(
    '${_root}notes/',
    extra: '<d:resourcetype><d:collection/></d:resourcetype>',
  );
  String checksum(String value) => _entry(
    '${_root}a.typ',
    extra: '<oc:checksums><oc:checksum>$value</oc:checksum></oc:checksums>',
  );
  final bodies = <String, String>{
    'empty': _body(''),
    'no prefix': _body(_entry('${_root}a.typ', p: '')),
    'other prefix': _body(_entry('${_root}a.typ', p: 'ns0:')),
    'attributes': _body(_entry('${_root}a.typ', attrs: ' x="1"')),
    'self-closing tags': _body(
      _entry('${_root}a.typ', extra: '<d:resourcetype/><d:getcontentlength />'),
    ),
    'self-closing response': _body('<d:response/>'),
    'self-closing response first': _body('<d:response/>$file'),
    'entities': _body(_entry('${_root}a&amp;b &quot;c&quot;.typ')),
    'percent encoding and NFD': _body(_entry('${_root}Jos%65%CC%81.typ')),
    'folders and root': _body('${_entry(_root)}$folder$file'),
    'collection without slash': _body(
      _entry('${_root}notes', extra: '<d:collection></d:collection>'),
    ),
    'length': _body(
      _entry(
        '${_root}a.typ',
        extra: '<d:getcontentlength> 12 </d:getcontentlength>',
      ),
    ),
    'bad length': _body(
      _entry(
        '${_root}a.typ',
        extra: '<d:getcontentlength>x</d:getcontentlength>',
      ),
    ),
    'upper-case checksum': _body(checksum('SHA1:aa SHA256:BB')),
    'upper-case type': _body(checksum(' SHA256:ABcd ')),
    'lower-case type': _body(checksum('sha256:abcd')),
    'other checksum': _body(checksum('MD5:abcd')),
    'sync internal': _body(_entry('$_root.git/config')),
    'same name twice': _body('$file$file'),
    'missing href': _body('<d:response></d:response>'),
    'missing date': _body(
      '<d:response><d:href>${_root}a.typ</d:href></d:response>',
    ),
    'bad date': _body(_entry('${_root}a.typ', modified: 'yesterday')),
    'outside folder': _body(_entry('/other/a.typ')),
    'NUL in path': _body(_entry('${_root}a%00.typ')),
    'cut off in a value': '<d:multistatus>$file<d:response><d:href>/dav',
    'cut off in a tag': '<d:multistatus>$file<d:response',
    'cut off before the close': '<d:multistatus>$file<d:response>',
    'unclosed entry then a whole one': _body('<d:response>$file'),
    'space in the closing response': _body(
      file.replaceAll('</d:response>', '</d:response >'),
    ),
    'bad entry before a cut': '<d:response></d:response><d:response>',
  };

  for (final MapEntry(key: name, value: body) in bodies.entries) {
    test('same result as the old parser: $name', () {
      for (final all in [false, true]) {
        final args = (body: body, rootPath: _root, includeNonSyncable: all);
        expect(
          _outcome(() {
            final parsed = parsePropfindTextForTesting(args);
            return (
              files: parsed.files,
              folders: parsed.folders,
              rootEtag: parsed.rootEtag,
            );
          }),
          _outcome(() => _oldParse(args)),
        );
      }
    });
  }
}

// The parser as it was before SR.3h, writing the same text.
({String files, String folders, String? rootEtag}) _oldParse(_Args args) {
  final files = <String, List<Object?>>{};
  final folders = <String, String?>{};
  String? rootEtag;
  String? value(String xml, String name) =>
      RegExp('<[^:>]*:?$name[^>]*>(.*?)</[^:>]*:?$name>', dotAll: true)
          .firstMatch(xml)
          ?.group(1)
          ?.replaceAll('&quot;', '"')
          .replaceAll('&amp;', '&')
          .trim();
  String trimSlash(String path) =>
      path.endsWith('/') ? path.substring(0, path.length - 1) : path;
  bool isRoot(String href) =>
      trimSlash(href).endsWith(trimSlash(args.rootPath));
  String? relative(String href) {
    final start = href.indexOf(args.rootPath);
    if (start < 0) return null;
    final path = href.substring(start + args.rootPath.length);
    return path.isEmpty ? null : nfcPath(path);
  }

  String? normEtag(String? etag) {
    if (etag == null) return null;
    var tag = etag.trim();
    if (tag.toLowerCase().startsWith('w/')) tag = tag.substring(2);
    return tag.replaceAll('"', '').replaceFirst(RegExp(r'-gzip$'), '');
  }

  for (final match in RegExp(
    r'<[^:>]*:?response[^>]*>(.*?)</[^:>]*:?response>',
    dotAll: true,
  ).allMatches(args.body)) {
    final block = match.group(1)!;
    try {
      final hrefValue = value(block, 'href');
      if (hrefValue == null) throw const FormatException('missing href');
      final href = Uri.decodeComponent(hrefValue);
      if (href.endsWith('/') ||
          RegExp(r'<[^:>]*:?collection\b').hasMatch(block)) {
        final folder = isRoot(href) ? '' : relative(href);
        if (folder != null && !folder.contains('\u0000')) {
          folders[folder.endsWith('/') || folder.isEmpty
              ? folder
              : '$folder/'] = normEtag(
            value(block, 'getetag'),
          );
        }
        if (rootEtag == null && isRoot(href)) {
          rootEtag = value(block, 'getetag');
        }
        continue;
      }
      final modified = value(block, 'getlastmodified');
      if (modified == null) {
        throw const FormatException('missing getlastmodified');
      }
      final path = relative(href);
      if (path == null) {
        throw const FormatException('path is outside configured folder');
      }
      if (path.contains('\u0000')) {
        throw const FormatException('path contains NUL');
      }
      final lengthValue = value(block, 'getcontentlength');
      final length = lengthValue == null ? null : int.tryParse(lengthValue);
      if (lengthValue != null && length == null) {
        throw const FormatException('invalid getcontentlength');
      }
      if (args.includeNonSyncable ||
          !(isSyncInternalPath(path) || !isSyncableVaultPath(path))) {
        String? hash;
        var lowercase = false;
        for (final found in RegExp(
          r'<[^:>]*:?checksum[^>]*>\s*([^<]+)\s*</[^:>]*:?checksum>',
          caseSensitive: false,
        ).allMatches(block)) {
          final text = found.group(1)!.trim();
          if (text.toLowerCase().startsWith('sha256:')) {
            hash = text.substring(7).toLowerCase();
            lowercase = text.substring(0, 6) == 'sha256';
            break;
          }
        }
        if (files.containsKey(path)) {
          throw const FormatException('remote paths have the same NFC name');
        }
        final etag = value(block, 'getetag');
        files[path] = [
          path,
          HttpDate.parse(modified).millisecondsSinceEpoch,
          etag == null ? null : '=$etag',
          length,
          hash,
          lowercase ? '1' : '0',
        ];
      }
    } catch (error) {
      if (error is! FormatException && error is! HttpException) rethrow;
      final message = error is FormatException
          ? error.message
          : (error as HttpException).message;
      throw HttpException('PROPFIND invalid file metadata: $message');
    }
  }
  if (RegExp(r'<(?!/)[^:>]*:?response\b').allMatches(args.body).length !=
      RegExp(r'</[^:>]*:?response\s*>').allMatches(args.body).length) {
    throw const HttpException('PROPFIND incomplete response entries');
  }
  String joined(Iterable<Object?> parts) =>
      parts.map((part) => '${part ?? ''}\u0000').join();
  return (
    files: joined(files.values.expand((parts) => parts)),
    folders: joined(
      folders.entries.expand(
        (e) => [e.key, e.value == null ? null : '=${e.value}'],
      ),
    ),
    rootEtag: rootEtag,
  );
}
