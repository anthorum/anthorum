import 'dart:convert';

/// A pairing code as shown on the Devices page: the node's one-time code plus
/// the vault it adds a device to, so the scanning device can say where it
/// joins before anything syncs (2026-12-17: a phone paired into the Mac's
/// main vault instead of a new empty one).
///
/// Written `<node code>~<base64url JSON>`. Only the node code reaches the
/// native pairing and the pair's secret, so a code without the vault part
/// (an older app, a live-share invite) still pairs.
class PairingCode {
  const PairingCode(
    this.node, {
    this.vaultName,
    this.noteCount,
    this.space,
    this.people = const [],
  });

  /// So many people fit in a code that a camera still reads easily.
  static const maxPeople = 8;

  /// The code the native node checks (starts with `TYLOG`).
  final String node;

  /// The vault on the showing device, when the code names it.
  final String? vaultName;

  /// How many notes that vault had when the code was shown.
  final int? noteCount;

  /// The id of the shared vault (`GroupSpace.id`) this code connects, and
  /// nothing else: null for a vault that is not shared that way, and from
  /// versions up to 0.51.0. Names can be equal, ids are not.
  final String? space;

  /// The people of [space], so that someone who joins with a second device can
  /// say which of them they are.
  final List<({String id, String name})> people;

  static const _separator = '~';

  String encode() {
    final name = vaultName;
    if (name == null) return node;
    final about = <String, Object>{
      'v': name,
      'n': ?noteCount,
      's': ?space,
      if (people.isNotEmpty)
        'p': {for (final p in people.take(maxPeople)) p.id: p.name},
    };
    final packed = base64Url.encode(utf8.encode(jsonEncode(about)));
    return '$node$_separator${packed.replaceAll('=', '')}';
  }

  /// Reads a code typed, pasted or scanned; a vault part that can't be read
  /// is dropped rather than refused, since the node code alone still pairs.
  static PairingCode parse(String text) {
    final trimmed = text.trim();
    final at = trimmed.indexOf(_separator);
    if (at < 0) return PairingCode(trimmed);
    final node = trimmed.substring(0, at);
    try {
      final packed = base64Url.normalize(trimmed.substring(at + 1));
      final about = jsonDecode(utf8.decode(base64Url.decode(packed)));
      if (about is! Map) return PairingCode(node);
      final name = about['v'];
      final count = about['n'];
      final space = about['s'];
      final people = about['p'];
      return PairingCode(
        node,
        vaultName: name is String && name.trim().isNotEmpty ? name : null,
        noteCount: count is int && count >= 0 ? count : null,
        space: space is String && space.isNotEmpty ? space : null,
        people: [
          if (people is Map)
            for (final MapEntry(:key, :value) in people.entries)
              if (key is String && value is String) (id: key, name: value),
        ],
      );
    } on FormatException {
      return PairingCode(node);
    }
  }
}
