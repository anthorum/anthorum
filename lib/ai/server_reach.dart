import 'dart:io';

/// Whether the server at [url] is outside this device and its own networks, so
/// that text sent to it reaches the internet. Local are: this device, names
/// without a dot, the names home networks use, Tailscale (`.ts.net`,
/// 100.64.0.0/10) and private or link-local addresses. Everything else is
/// public: a name cannot be trusted to point home.
bool isPublicServer(String url) {
  var host = Uri.tryParse(url.trim())?.host.toLowerCase() ?? '';
  if (host.endsWith('.')) host = host.substring(0, host.length - 1);
  if (host.isEmpty) return false;
  final address = InternetAddress.tryParse(host);
  if (address != null) return !_isPrivate(address.rawAddress);
  // An address written as one number (134744072, 0x08080808).
  if (RegExp(r'^(0x[0-9a-f]+|\d+)$').hasMatch(host)) return true;
  return host.contains('.') && !_localNames.any(host.endsWith);
}

const _localNames = [
  '.localhost',
  '.local',
  '.lan',
  '.home',
  '.internal',
  '.home.arpa',
  '.ts.net',
];

bool _isPrivate(List<int> raw) {
  var b = raw;
  if (b.length == 16) {
    final mapped =
        b.take(10).every((x) => x == 0) && b[10] == 0xff && b[11] == 0xff;
    if (!mapped) {
      return (b.take(15).every((x) => x == 0) && b[15] == 1) || // ::1
          b[0] & 0xfe == 0xfc || // fc00::/7
          (b[0] == 0xfe && b[1] & 0xc0 == 0x80); // fe80::/10
    }
    b = b.sublist(12);
  }
  return b[0] == 127 ||
      b[0] == 10 ||
      (b[0] == 172 && b[1] >= 16 && b[1] < 32) ||
      (b[0] == 192 && b[1] == 168) ||
      (b[0] == 169 && b[1] == 254) ||
      (b[0] == 100 && b[1] >= 64 && b[1] < 128);
}
