import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:pointycastle/key_derivators/api.dart' show ScryptParameters;
import 'package:pointycastle/key_derivators/scrypt.dart' show Scrypt;

/// A small implementation of the age v1 file format
/// (https://age-encryption.org/v1) with its two native recipient types:
/// X25519 keys (`age1…` / `AGE-SECRET-KEY-1…`) and scrypt passphrases.
/// Files it writes open with the official `age` tool and the other way round.
///
/// Used to lock `.anthorumshare` packages (docs/sharing.md → Encryption).

const _intro = 'age-encryption.org/v1';
const _chunk = 64 * 1024;

/// Default scrypt work factor. age itself uses 18; 15 keeps a phone under a
/// second or two and 32 MiB of memory. Files with up to [ageMaxScryptLogN]
/// still open.
const ageDefaultScryptLogN = 15;
const ageMaxScryptLogN = 20;

/// The most a file from someone else may ask for: 256 MiB, what the age tool
/// itself uses. 20 takes 1 GiB, which ends the app on a phone.
const ageMaxReceivedScryptLogN = 18;

final _x25519 = X25519();
final _aead = Chacha20.poly1305Aead();
final _hmac = Hmac.sha256();

bool isAgeFile(List<int> bytes) =>
    bytes.length >= _intro.length &&
    ascii.decode(bytes.sublist(0, _intro.length), allowInvalid: true) == _intro;

class AgeIdentity {
  AgeIdentity._(this.secret, this.recipient);

  /// The 32-byte X25519 secret scalar.
  final Uint8List secret;

  /// The matching public key as `age1…`.
  final String recipient;

  static Future<AgeIdentity> generate({Random? random}) {
    final rng = random ?? Random.secure();
    return fromSecret(
      Uint8List.fromList([for (var i = 0; i < 32; i++) rng.nextInt(256)]),
    );
  }

  static Future<AgeIdentity> fromSecret(List<int> secret) async {
    if (secret.length != 32) {
      throw const FormatException('An age secret key has 32 bytes');
    }
    final pair = await _x25519.newKeyPairFromSeed(secret);
    final public = await pair.extractPublicKey();
    return AgeIdentity._(
      Uint8List.fromList(secret),
      _bech32Encode('age', public.bytes),
    );
  }

  /// Parses `AGE-SECRET-KEY-1…`.
  static Future<AgeIdentity> parse(String text) async {
    final (hrp, data) = _bech32Decode(text.trim());
    if (hrp != 'age-secret-key-') {
      throw const FormatException('Not an age secret key');
    }
    return fromSecret(data);
  }

  String get encoded => _bech32Encode('age-secret-key-', secret).toUpperCase();
}

/// The 32 public-key bytes of an `age1…` recipient. Throws [FormatException].
Uint8List ageRecipientKey(String recipient) {
  final (hrp, data) = _bech32Decode(recipient.trim());
  if (hrp != 'age' || data.length != 32) {
    throw const FormatException('Not an age X25519 recipient');
  }
  return Uint8List.fromList(data);
}

bool isAgeRecipient(String text) {
  try {
    ageRecipientKey(text);
    return true;
  } on FormatException {
    return false;
  }
}

class _Stanza {
  _Stanza(this.args, this.body);
  final List<String> args;
  final List<int> body;
}

Uint8List _random(Random rng, int n) =>
    Uint8List.fromList([for (var i = 0; i < n; i++) rng.nextInt(256)]);

String _b64(List<int> bytes) => base64.encode(bytes).replaceAll('=', '');

Uint8List _unb64(String text) {
  if (text.contains('=') || text.contains('\r')) {
    throw const FormatException('Bad base64 in age header');
  }
  final padded = text.padRight((text.length + 3) ~/ 4 * 4, '=');
  final bytes = base64.decode(padded);
  if (_b64(bytes) != text) {
    throw const FormatException('Non-canonical base64 in age header');
  }
  return bytes;
}

Future<Uint8List> _hkdf(List<int> ikm, List<int> salt, String info) async {
  final key = await Hkdf(
    hmac: _hmac,
    outputLength: 32,
  ).deriveKey(secretKey: SecretKey(ikm), nonce: salt, info: utf8.encode(info));
  return Uint8List.fromList(await key.extractBytes());
}

Future<Uint8List> _seal(List<int> key, List<int> nonce, List<int> plain) async {
  final box = await _aead.encrypt(
    plain,
    secretKey: SecretKey(key),
    nonce: nonce,
  );
  return Uint8List.fromList([...box.cipherText, ...box.mac.bytes]);
}

Future<Uint8List?> _open(
  List<int> key,
  List<int> nonce,
  List<int> sealed,
) async {
  if (sealed.length < 16) return null;
  try {
    final plain = await _aead.decrypt(
      SecretBox(
        sealed.sublist(0, sealed.length - 16),
        nonce: nonce,
        mac: Mac(sealed.sublist(sealed.length - 16)),
      ),
      secretKey: SecretKey(key),
    );
    return Uint8List.fromList(plain);
  } on SecretBoxAuthenticationError {
    return null;
  }
}

final _zeroNonce = Uint8List(12);

/// Off the calling isolate: it takes a phone a second or two.
Future<Uint8List> _scrypt(String passphrase, List<int> salt, int logN) =>
    Isolate.run(() => _scryptHere(passphrase, salt, logN));

Uint8List _scryptHere(String passphrase, List<int> salt, int logN) {
  final kdf = Scrypt()
    ..init(
      ScryptParameters(
        1 << logN,
        8,
        1,
        32,
        Uint8List.fromList([...utf8.encode('$_intro/scrypt'), ...salt]),
      ),
    );
  return kdf.process(Uint8List.fromList(utf8.encode(passphrase)));
}

/// Encrypts [plain] to X25519 [recipients] (`age1…`), or with [passphrase].
/// age allows a passphrase only on its own, so give one or the other.
Future<Uint8List> ageEncrypt(
  List<int> plain, {
  List<String> recipients = const [],
  String? passphrase,
  int scryptLogN = ageDefaultScryptLogN,
  Random? random,
}) async {
  final (header, payloadKey) = await _sealHeader(
    recipients,
    passphrase,
    scryptLogN,
    random ?? Random.secure(),
  );
  final out = BytesBuilder(copy: false)..add(header);
  var counter = 0;
  var offset = 0;
  do {
    final end = min(offset + _chunk, plain.length);
    final last = end == plain.length;
    out.add(
      await _seal(
        payloadKey,
        _chunkNonce(counter++, last),
        plain.sublist(offset, end),
      ),
    );
    offset = end;
  } while (offset < plain.length);
  return out.takeBytes();
}

/// [length] bytes, or what is left of the file: one read may give fewer.
Future<Uint8List> _readFull(RandomAccessFile file, int length) async {
  final bytes = BytesBuilder(copy: false);
  while (bytes.length < length) {
    final part = await file.read(length - bytes.length);
    if (part.isEmpty) break;
    bytes.add(part);
  }
  return bytes.takeBytes();
}

/// [ageEncrypt] for a file of any size: reads [input] and writes [output]
/// one 64 KiB chunk at a time, so a whole-folder backup never sits in
/// memory. [output] is written next to itself first and renamed when done.
Future<void> ageEncryptFile(
  File input,
  File output, {
  List<String> recipients = const [],
  String? passphrase,
  int scryptLogN = ageDefaultScryptLogN,
  Random? random,
}) async {
  final (header, payloadKey) = await _sealHeader(
    recipients,
    passphrase,
    scryptLogN,
    random ?? Random.secure(),
  );
  final temp = File('${output.path}.part');
  final reader = await input.open();
  final writer = await temp.open(mode: FileMode.write);
  try {
    await writer.writeFrom(header);
    final length = await reader.length();
    var counter = 0;
    var offset = 0;
    do {
      final plain = await _readFull(reader, min(_chunk, length - offset));
      offset += plain.length;
      final last = offset >= length;
      await writer.writeFrom(
        await _seal(payloadKey, _chunkNonce(counter++, last), plain),
      );
      if (plain.isEmpty && !last) {
        throw FileSystemException('File shrank while reading', input.path);
      }
    } while (offset < length);
  } catch (_) {
    await writer.close();
    await reader.close();
    if (await temp.exists()) await temp.delete();
    rethrow;
  }
  await writer.close();
  await reader.close();
  await temp.rename(output.path);
}

/// The age header plus payload nonce, and the payload key.
Future<(Uint8List, Uint8List)> _sealHeader(
  List<String> recipients,
  String? passphrase,
  int scryptLogN,
  Random rng,
) async {
  if ((passphrase == null) == recipients.isEmpty) {
    throw ArgumentError('Give recipients or a passphrase, not both');
  }
  final fileKey = _random(rng, 16);
  final stanzas = <_Stanza>[];
  if (passphrase != null) {
    if (passphrase.isEmpty) throw ArgumentError('Empty passphrase');
    final salt = _random(rng, 16);
    final key = await _scrypt(passphrase, salt, scryptLogN);
    stanzas.add(
      _Stanza([
        'scrypt',
        _b64(salt),
        '$scryptLogN',
      ], await _seal(key, _zeroNonce, fileKey)),
    );
  }
  for (final recipient in recipients) {
    final theirs = ageRecipientKey(recipient);
    final ephemeral = await _x25519.newKeyPairFromSeed(_random(rng, 32));
    final share = (await ephemeral.extractPublicKey()).bytes;
    final shared = await (await _x25519.sharedSecretKey(
      keyPair: ephemeral,
      remotePublicKey: SimplePublicKey(theirs, type: KeyPairType.x25519),
    )).extractBytes();
    final wrap = await _hkdf(shared, [...share, ...theirs], '$_intro/X25519');
    stanzas.add(
      _Stanza(['X25519', _b64(share)], await _seal(wrap, _zeroNonce, fileKey)),
    );
  }

  final header = StringBuffer('$_intro\n');
  for (final stanza in stanzas) {
    header.write('-> ${stanza.args.join(' ')}\n');
    final body = _b64(stanza.body);
    for (var i = 0; i <= body.length; i += 64) {
      header.write('${body.substring(i, min(i + 64, body.length))}\n');
    }
  }
  header.write('---');
  final macKey = await _hkdf(fileKey, const [], 'header');
  final mac = await _hmac.calculateMac(
    utf8.encode(header.toString()),
    secretKey: SecretKey(macKey),
  );
  final nonce = _random(rng, 16);
  final out = BytesBuilder(copy: false)
    ..add(utf8.encode('$header ${_b64(mac.bytes)}\n'))
    ..add(nonce);
  return (out.takeBytes(), await _hkdf(fileKey, nonce, 'payload'));
}

Uint8List _chunkNonce(int counter, bool last) {
  final nonce = Uint8List(12);
  var c = counter;
  for (var i = 10; i >= 0 && c > 0; i--) {
    nonce[i] = c & 0xff;
    c >>= 8;
  }
  nonce[11] = last ? 1 : 0;
  return nonce;
}

/// Thrown when no identity or passphrase opens the file.
class AgeNoMatch implements Exception {
  const AgeNoMatch(this.needsPassphrase);

  /// The file is locked with a passphrase.
  final bool needsPassphrase;

  @override
  String toString() => needsPassphrase
      ? 'This file needs its passphrase'
      : 'This file is locked to other devices';
}

/// True when [bytes] is an age file locked with a passphrase.
bool ageNeedsPassphrase(List<int> bytes) {
  try {
    return _parseHeader(bytes).$1.any((s) => s.args.first == 'scrypt');
  } on FormatException {
    return false;
  }
}

(List<_Stanza>, int headerEnd, String macLine, int macStart) _parseHeader(
  List<int> bytes,
) {
  // The header is ASCII; read lines until "--- ".
  final stanzas = <_Stanza>[];
  var pos = 0;
  String line() {
    final nl = bytes.indexOf(10, pos);
    if (nl < 0) throw const FormatException('Truncated age header');
    final text = ascii.decode(bytes.sublist(pos, nl), allowInvalid: false);
    pos = nl + 1;
    return text;
  }

  if (line() != _intro) throw const FormatException('Not an age file');
  while (true) {
    final start = pos;
    final l = line();
    if (l.startsWith('--- ')) {
      return (stanzas, pos, l.substring(4), start + 3);
    }
    if (!l.startsWith('-> ')) {
      throw const FormatException('Malformed age header');
    }
    final args = l.substring(3).split(' ');
    if (args.isEmpty || args.any((a) => a.isEmpty)) {
      throw const FormatException('Malformed age stanza');
    }
    final body = StringBuffer();
    while (true) {
      final b = line();
      if (b.length > 64) throw const FormatException('Long age body line');
      body.write(b);
      if (b.length < 64) break;
    }
    stanzas.add(_Stanza(args, _unb64(body.toString())));
  }
}

/// Decrypts an age file with [identities] or [passphrase].
/// Throws [AgeNoMatch] when neither opens it, [FormatException] when the file
/// is damaged or was changed.
Future<Uint8List> ageDecrypt(
  List<int> bytes, {
  List<AgeIdentity> identities = const [],
  String? passphrase,
  int maxScryptLogN = ageMaxScryptLogN,
}) async {
  final (payloadKey, start) = await _openHeader(
    bytes,
    identities,
    passphrase,
    maxScryptLogN,
  );
  final out = BytesBuilder(copy: false);
  var offset = start;
  var counter = 0;
  while (true) {
    final end = min(offset + _chunk + 16, bytes.length);
    final last = end == bytes.length;
    final chunk = bytes.sublist(offset, end);
    final plain = await _open(payloadKey, _chunkNonce(counter++, last), chunk);
    if (plain == null) {
      throw const FormatException('The age payload was changed or cut short');
    }
    if (last && plain.isEmpty && counter > 1) {
      throw const FormatException('Empty final age chunk');
    }
    out.add(plain);
    if (last) break;
    offset = end;
  }
  return out.takeBytes();
}

/// [ageDecrypt] for a file of any size, one chunk at a time. [output] is
/// written next to itself first and renamed only when every chunk checked
/// out, so a wrong password or a damaged file leaves nothing behind.
Future<void> ageDecryptFile(
  File input,
  File output, {
  List<AgeIdentity> identities = const [],
  String? passphrase,
}) async {
  final reader = await input.open();
  final temp = File('${output.path}.part');
  RandomAccessFile? writer;
  try {
    final length = await reader.length();
    // The header is a few hundred bytes; 64 KiB covers any sane one.
    final head = await _readFull(reader, min(length, _chunk));
    final (payloadKey, start) = await _openHeader(
      head,
      identities,
      passphrase,
      ageMaxScryptLogN,
    );
    writer = await temp.open(mode: FileMode.write);
    await reader.setPosition(start);
    var offset = start;
    var counter = 0;
    while (true) {
      final chunk = await _readFull(reader, min(_chunk + 16, length - offset));
      offset += chunk.length;
      final last = offset >= length;
      final plain = await _open(
        payloadKey,
        _chunkNonce(counter++, last),
        chunk,
      );
      if (plain == null) {
        throw const FormatException('The age payload was changed or cut short');
      }
      if (last && plain.isEmpty && counter > 1) {
        throw const FormatException('Empty final age chunk');
      }
      await writer.writeFrom(plain);
      if (last) break;
    }
  } catch (_) {
    await writer?.close();
    await reader.close();
    if (await temp.exists()) await temp.delete();
    rethrow;
  }
  await writer.close();
  await reader.close();
  await temp.rename(output.path);
}

/// Checks the header of [bytes] and returns the payload key and where the
/// first payload chunk starts.
Future<(Uint8List, int)> _openHeader(
  List<int> bytes,
  List<AgeIdentity> identities,
  String? passphrase,
  int maxScryptLogN,
) async {
  final (stanzas, headerEnd, macText, macStart) = _parseHeader(bytes);
  final hasScrypt = stanzas.any((s) => s.args.first == 'scrypt');
  if (hasScrypt && stanzas.length != 1) {
    throw const FormatException('scrypt must be the only age stanza');
  }
  Uint8List? fileKey;
  for (final stanza in stanzas) {
    if (fileKey != null) break;
    final args = stanza.args;
    if (args[0] == 'scrypt' && passphrase != null) {
      if (args.length != 3 || stanza.body.length != 32) {
        throw const FormatException('Malformed scrypt stanza');
      }
      final salt = _unb64(args[1]);
      final logN = int.tryParse(args[2]);
      if (salt.length != 16 || logN == null || logN < 1 || args[2] != '$logN') {
        throw const FormatException('Malformed scrypt stanza');
      }
      if (logN > maxScryptLogN) {
        throw const FormatException(
          'Opening it needs more memory than Anthorum allows',
        );
      }
      fileKey = await _open(
        await _scrypt(passphrase, salt, logN),
        _zeroNonce,
        stanza.body,
      );
    } else if (args[0] == 'X25519') {
      if (args.length != 2 || stanza.body.length != 32) {
        throw const FormatException('Malformed X25519 stanza');
      }
      final share = _unb64(args[1]);
      if (share.length != 32) throw const FormatException('Bad X25519 share');
      for (final identity in identities) {
        final pair = await _x25519.newKeyPairFromSeed(identity.secret);
        final ours = ageRecipientKey(identity.recipient);
        final shared = await (await _x25519.sharedSecretKey(
          keyPair: pair,
          remotePublicKey: SimplePublicKey(share, type: KeyPairType.x25519),
        )).extractBytes();
        if (shared.every((b) => b == 0)) continue;
        final wrap = await _hkdf(shared, [...share, ...ours], '$_intro/X25519');
        fileKey = await _open(wrap, _zeroNonce, stanza.body);
        if (fileKey != null) break;
      }
    }
  }
  if (fileKey == null || fileKey.length != 16) throw AgeNoMatch(hasScrypt);

  final macKey = await _hkdf(fileKey, const [], 'header');
  final expected = await _hmac.calculateMac(
    bytes.sublist(0, macStart),
    secretKey: SecretKey(macKey),
  );
  if (_b64(expected.bytes) != macText) {
    throw const FormatException('The age header was changed');
  }
  if (bytes.length < headerEnd + 16) {
    throw const FormatException('Truncated age payload');
  }
  final nonce = bytes.sublist(headerEnd, headerEnd + 16);
  return (await _hkdf(fileKey, nonce, 'payload'), headerEnd + 16);
}

// Bech32 (BIP 173), as age uses it for keys.
const _charset = 'qpzry9x8gf2tvdw0s3jn54khce6mua7l';

int _polymod(List<int> values) {
  const gen = [0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3];
  var chk = 1;
  for (final v in values) {
    final top = chk >> 25;
    chk = (chk & 0x1ffffff) << 5 ^ v;
    for (var i = 0; i < 5; i++) {
      if ((top >> i) & 1 == 1) chk ^= gen[i];
    }
  }
  return chk;
}

List<int> _hrpExpand(String hrp) => [
  for (final c in hrp.codeUnits) c >> 5,
  0,
  for (final c in hrp.codeUnits) c & 31,
];

List<int> _convertBits(List<int> data, int from, int to, bool pad) {
  var acc = 0, bits = 0;
  final out = <int>[];
  final maxv = (1 << to) - 1;
  for (final value in data) {
    if (value < 0 || value >> from != 0) {
      throw const FormatException('Bad bech32 data');
    }
    acc = acc << from | value;
    bits += from;
    while (bits >= to) {
      bits -= to;
      out.add(acc >> bits & maxv);
    }
  }
  if (pad) {
    if (bits > 0) out.add(acc << (to - bits) & maxv);
  } else if (bits >= from || (acc << (to - bits)) & maxv != 0) {
    throw const FormatException('Bad bech32 padding');
  }
  return out;
}

String _bech32Encode(String hrp, List<int> data) {
  final values = _convertBits(data, 8, 5, true);
  final poly = _polymod([..._hrpExpand(hrp), ...values, 0, 0, 0, 0, 0, 0]) ^ 1;
  final checksum = [for (var i = 0; i < 6; i++) (poly >> 5 * (5 - i)) & 31];
  return '${hrp}1${[
    for (final v in [...values, ...checksum]) _charset[v],
  ].join()}';
}

(String, List<int>) _bech32Decode(String text) {
  final lower = text.toLowerCase();
  if (text != lower && text != text.toUpperCase()) {
    throw const FormatException('Mixed-case bech32');
  }
  final sep = lower.lastIndexOf('1');
  if (sep < 1 || sep + 7 > lower.length) {
    throw const FormatException('Bad bech32');
  }
  final hrp = lower.substring(0, sep);
  final values = <int>[];
  for (final c in lower.substring(sep + 1).split('')) {
    final v = _charset.indexOf(c);
    if (v < 0) throw const FormatException('Bad bech32 character');
    values.add(v);
  }
  if (_polymod([..._hrpExpand(hrp), ...values]) != 1) {
    throw const FormatException('Bad bech32 checksum');
  }
  return (hrp, _convertBits(values.sublist(0, values.length - 6), 5, 8, false));
}
