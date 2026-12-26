import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:html/dom.dart' show DocumentFragment, Element, Node;
import 'package:html/parser.dart' as html;
import 'package:html2md/html2md.dart' as html2md;
import 'package:html_readability/html_readability.dart';

import 'package:anthorum_ui/http_limits.dart';

/// A page that has no article in it, or that can't be read at all. The link
/// is kept; trying again would give the same answer.
class WebPageUnreadable implements Exception {
  const WebPageUnreadable(this.reason);

  final String reason;

  @override
  String toString() => reason;
}

/// A web page as it was served, or as a browser had it open.
typedef WebPage = ({String url, String html});

const kMaxWebPageBytes = 8 * 1024 * 1024;

/// Fetches [url] as a browser would. Throws [WebPageUnreadable] when the page
/// itself is the problem (not found, not a web page, too large), and the
/// network's own error when a later try can work.
Future<WebPage> fetchWebPage(
  String url, {
  HttpClient? client,
  Duration timeout = const Duration(seconds: 20),
  Duration total = const Duration(minutes: 2),
  int maxBytes = kMaxWebPageBytes,
}) async {
  final http = client ?? limitedClient();
  final clock = Stopwatch()..start();
  http.connectionTimeout = timeout;
  // Many sites answer Dart's own name with an error page.
  http.userAgent = 'Mozilla/5.0 (compatible; Anthorum)';
  try {
    final request = await http.getUrl(Uri.parse(url)).timeout(timeout);
    request.headers.set(HttpHeaders.acceptHeader, 'text/html,*/*;q=0.5');
    final response = await request.close().timeout(timeout);
    final status = response.statusCode;
    if (status != 200) {
      if (status == 429 || status >= 500) {
        throw HttpException('The site answered $status');
      }
      throw WebPageUnreadable('the site answered $status');
    }
    final type = response.headers.contentType;
    if (type != null &&
        type.mimeType != 'text/html' &&
        type.mimeType != 'application/xhtml+xml') {
      throw WebPageUnreadable('it is a file (${type.mimeType})');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(timeout)) {
      // A server that sends a little at a time never goes silent.
      if (clock.elapsed > total) {
        throw TimeoutException('The page took too long', total);
      }
      if (bytes.length + chunk.length > maxBytes) {
        throw const WebPageUnreadable('the page is too large');
      }
      bytes.add(chunk);
    }
    var address = Uri.parse(url);
    for (final hop in response.redirects) {
      address = address.resolveUri(hop.location);
    }
    return (
      url: address.toString(),
      html: decodeWebPage(bytes.takeBytes(), type?.charset),
    );
  } finally {
    if (client == null) http.close(force: true);
  }
}

final _metaCharset = RegExp(
  r'''<meta[^>]+charset\s*=\s*["']?\s*([a-z0-9_-]+)''',
  caseSensitive: false,
);

/// The page's text: by the character set the server names, else the one the
/// page names, else UTF-8.
String decodeWebPage(Uint8List bytes, [String? charset]) {
  final head = latin1.decode(
    Uint8List.sublistView(bytes, 0, bytes.length < 4096 ? bytes.length : 4096),
  );
  final name = (charset ?? _metaCharset.firstMatch(head)?[1] ?? 'utf-8')
      .toLowerCase();
  switch (name) {
    case 'utf-8' || 'utf8' || 'us-ascii' || 'ascii':
      return utf8.decode(bytes, allowMalformed: true);
    case 'windows-1251' || 'cp1251':
      return _decodeSingleByte(bytes, _upper1251);
    case 'iso-8859-1' || 'latin1' || 'windows-1252' || 'cp1252':
      return _decodeSingleByte(bytes, _upper1252);
  }
  try {
    return utf8.decode(bytes);
  } on FormatException {
    throw WebPageUnreadable('its text encoding ($name) is not supported');
  }
}

/// Bytes 0x80 to 0xBF; the rest of windows-1251 is the alphabet in order.
const _upper1251 =
    'ЂЃ‚ѓ„…†‡€‰Љ‹ЊЌЋЏђ‘’“”•–—\uFFFD™љ›њќћџ'
    '\u00A0ЎўЈ¤Ґ¦§Ё©Є«¬\u00AD®Ї°±Ііґµ¶·ё№є»јЅѕї';

/// Bytes 0x80 to 0x9F, the part where windows-1252 differs from Latin-1.
const _upper1252 = '€\uFFFD‚ƒ„…†‡ˆ‰Š‹Œ\uFFFDŽ\uFFFD\uFFFD‘’“”•–—˜™š›œ\uFFFDžŸ';

String _decodeSingleByte(Uint8List bytes, String upper) {
  final cyrillic = identical(upper, _upper1251);
  return String.fromCharCodes([
    for (final byte in bytes)
      if (byte < 0x80)
        byte
      else if (byte - 0x80 < upper.length)
        upper.codeUnitAt(byte - 0x80)
      else
        cyrillic ? byte - 0xC0 + 0x410 : byte,
  ]);
}

const _blocks = {
  'p', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'ul', 'ol', 'pre', //
  'table', 'blockquote', 'figure', 'hr', ..._wrappers,
};
const _wrappers = {'div', 'section', 'article', 'main'};

/// [body] as Markdown, a few blocks at a time: the converter's work grows with
/// the square of the text, so a book-long page would take minutes.
String _markdown(DocumentFragment body) {
  final parts = <String>[];
  var part = StringBuffer();
  void end() {
    final text = html2md
        .convert(
          '$part',
          styleOptions: const {
            'headingStyle': 'atx',
            'codeBlockStyle': 'fenced',
          },
        )
        .trim();
    if (text.isNotEmpty) parts.add(text);
    part = StringBuffer();
  }

  const long = 8000;
  void add(List<Node> nodes) {
    for (final node in nodes) {
      final block = node is Element && _blocks.contains(node.localName);
      if (block && part.length > long) end();
      final source = node is Element
          ? node.outerHtml
          : (DocumentFragment()..append(node.clone(true))).outerHtml;
      if (block && _wrappers.contains(node.localName) && source.length > long) {
        end();
        add(node.nodes);
        end();
      } else {
        part.write(source);
      }
    }
  }

  add(body.nodes);
  end();
  return parts.join('\n\n');
}

/// The article of [page] as Markdown with front matter, the form
/// `buildMarkdownArticleDraft` reads: its text, pictures and links without
/// menus, adverts and comments. It carries [day] as its date and is new in
/// Incoming on that day.
///
/// Throws [WebPageUnreadable] when the page has no readable text.
String webArticleMarkdown(
  WebPage page, {
  required String address,
  required String day,
  String? title,
}) {
  final uri = Uri.parse(page.url);
  final ReadabilityArticle<String>? article;
  try {
    article = Readability(page.html, documentUri: uri).parse();
  } on Exception {
    throw const WebPageUnreadable('the page could not be read');
  }
  final content = article?.content;
  if (article == null ||
      content == null ||
      article.textContent.trim().isEmpty) {
    throw const WebPageUnreadable('no article text was found');
  }
  final body = html.parseFragment(content);
  // Markdown keeps a link's address as it is; only web and mail addresses
  // may reach a note.
  for (final link in body.querySelectorAll('a[href]')) {
    final target = Uri.tryParse(link.attributes['href']!.trim());
    if (target == null ||
        !const {'http', 'https', 'mailto'}.contains(target.scheme)) {
      link.attributes.remove('href');
    }
  }
  for (final picture in body.querySelectorAll('img')) {
    final source = Uri.tryParse(picture.attributes['src']?.trim() ?? '');
    if (source == null || !const {'http', 'https'}.contains(source.scheme)) {
      picture.remove();
    }
  }
  final markdown = _markdown(body);
  if (markdown.isEmpty) {
    throw const WebPageUnreadable('no article text was found');
  }
  String? text(String? value) {
    final trimmed = value?.replaceAll(RegExp(r'\s+'), ' ').trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }

  final name = text(article.title) ?? text(title) ?? uri.host;
  // A JSON string is a valid YAML string, whatever the title holds.
  final fields = {
    'title': name,
    'date': day,
    'url': address,
    'author': ?text(article.byline),
    'site': ?text(article.siteName),
    'published': ?text(article.publishedTime),
    'status': 'unread',
    'attention': 'new',
  };
  return [
    '---',
    for (final field in fields.entries)
      '${field.key}: ${jsonEncode(field.value)}',
    '---',
    '',
    markdown,
    '',
  ].join('\n');
}
