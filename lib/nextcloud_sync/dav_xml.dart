// What a WebDAV server is asked in a PROPFIND and how its answer is read: the
// one reader for the vault sync and for the screenshots inbox.

/// The question of a PROPFIND: only [properties], such as `d:getetag`.
String propfindBody(List<String> properties) {
  final checksums = properties.any((name) => name.startsWith('oc:'))
      ? ' xmlns:oc="http://owncloud.org/ns"'
      : '';
  return '<?xml version="1.0"?><d:propfind xmlns:d="DAV:"$checksums><d:prop>'
      '${[for (final name in properties) '<$name/>'].join()}'
      '</d:prop></d:propfind>';
}

/// Whether [body] is a whole multistatus document, not an error page or an
/// answer that was cut off.
bool isWholeMultistatus(String body) => RegExp(
  r'<[^:>/]*:?multistatus\b[^>]*(?:/\s*>|>[\s\S]*</[^:>]*:?multistatus\s*>)\s*$',
).hasMatch(body);

/// One file or folder in a multistatus answer, as the server wrote it. A
/// property it did not name is null.
class DavEntry {
  const DavEntry({
    required this.href,
    required this.etag,
    required this.modified,
    required this.length,
    required this.isCollection,
    required this.sha256,
  });

  /// Still percent-encoded.
  final String? href;
  final String? etag;
  final String? modified;
  final String? length;
  final bool isCollection;

  /// The SHA-256 among its checksums. [lowercase]: its type is written
  /// `sha256:`. Nextcloud Desktop only recognizes `SHA256:` and otherwise
  /// refuses to sync the file, which is what files this app PUT before the
  /// header case fix look like server-side.
  final ({String hash, bool lowercase})? sha256;
}

/// Reads a multistatus [body] and gives each entry to [onEntry], in order.
/// [whole] is false when an entry was cut off.
///
/// One walk over the tags, by local name: a regular expression per entry made
/// large listings slow.
({int entries, bool whole}) readDavEntries(
  String body,
  void Function(DavEntry entry) onEntry,
) {
  // The entry being read: where each wanted tag's content starts, and the
  // values closed so far (the first of each name wins).
  final starts = <String, int>{};
  final values = <String, String>{};
  var collection = false;
  ({String hash, bool lowercase})? checksum;
  var opened = 0;
  var closed = 0;
  var inEntry = false;
  int? checksumStart;
  for (var lt = body.indexOf('<'); lt >= 0; lt = body.indexOf('<', lt + 1)) {
    final gt = body.indexOf('>', lt + 1);
    final end = gt < 0 ? body.length : gt;
    final closing = body.startsWith('/', lt + 1);
    var nameStart = lt + (closing ? 2 : 1);
    var nameEnd = nameStart;
    var prefixed = false;
    while (nameEnd < end) {
      final char = body.codeUnitAt(nameEnd);
      // Space, line ends, '/' and '<' end a tag name.
      if (char <= 0x20 || char == 0x2f || char == 0x3c) break;
      nameEnd++;
      if (char == 0x3a && !prefixed) {
        prefixed = true;
        nameStart = nameEnd;
      }
    }
    final name = body.substring(nameStart, nameEnd);
    if (gt < 0) {
      // A cut-off body: an unfinished opening tag still counts.
      if (!closing && name == 'response') opened++;
      continue;
    }
    final textStart = checksumStart;
    checksumStart = null;
    if (!closing) {
      if (name == 'response') {
        opened++;
        if (!inEntry) {
          inEntry = true;
          starts.clear();
          values.clear();
          collection = false;
          checksum = null;
        }
      } else if (name == 'collection') {
        collection = true;
      } else if (name.toLowerCase() == 'checksum') {
        checksumStart = gt + 1;
      } else if (name == 'href' ||
          name == 'getetag' ||
          name == 'getlastmodified' ||
          name == 'getcontentlength') {
        starts.putIfAbsent(name, () => gt + 1);
      }
    } else if (name == 'response') {
      if (body.substring(nameEnd, gt).trim().isEmpty) closed++;
      if (nameEnd == gt && inEntry) {
        inEntry = false;
        onEntry(
          DavEntry(
            href: values['href'],
            etag: values['getetag'],
            modified: values['getlastmodified'],
            length: values['getcontentlength'],
            isCollection: collection,
            sha256: checksum,
          ),
        );
      }
    } else if (nameEnd == gt) {
      final start = starts[name];
      if (start != null) {
        values[name] ??= _xmlText(body.substring(start, lt));
      } else if (textStart != null && name.toLowerCase() == 'checksum') {
        checksum ??= _sha256Checksum(body.substring(textStart, lt));
      }
    }
  }
  return (entries: opened, whole: opened == closed);
}

String _xmlText(String raw) =>
    raw.replaceAll('&quot;', '"').replaceAll('&amp;', '&').trim();

({String hash, bool lowercase})? _sha256Checksum(String text) {
  final value = text.trim();
  if (!value.toLowerCase().startsWith('sha256:')) return null;
  final colon = value.indexOf(':');
  return (
    hash: value.substring(colon + 1).toLowerCase(),
    lowercase: value.substring(0, colon) == 'sha256',
  );
}
