import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// One message of typing together (docs/plans/2026-12-24-live-editing-plan.md).
class LiveMessage {
  const LiveMessage({
    required this.kind,
    required this.note,
    this.digest,
    this.bytes,
    this.data,
  });

  static const kinds = {'open', 'close', 'update', 'caret'};

  /// 'open' | 'close' | 'update' | 'caret' (sent from LV.4 on)
  final String kind;

  /// Vault path of the note.
  final String note;

  /// 'open': sha256 of the text the sender starts from.
  final String? digest;

  /// 'update'.
  final Uint8List? bytes;

  /// 'caret': {offset, name}
  final Map<String, Object?>? data;

  /// One binary WebSocket frame: the JSON header's length (4 bytes), the
  /// header, then [bytes].
  Uint8List toBytes() {
    final header = utf8.encode(
      jsonEncode({
        'kind': kind,
        'note': note,
        'digest': ?digest,
        'data': ?data,
        if (bytes != null) 'bytes': true,
      }),
    );
    final length = ByteData(4)..setUint32(0, header.length);
    return (BytesBuilder(copy: false)
          ..add(length.buffer.asUint8List())
          ..add(header)
          ..add(bytes ?? const []))
        .takeBytes();
  }

  /// Throws [FormatException] for a frame that is not a message.
  static LiveMessage fromBytes(Uint8List frame) {
    if (frame.length < 4) throw const FormatException('Short frame');
    final end = 4 + ByteData.sublistView(frame, 0, 4).getUint32(0);
    if (end > frame.length) throw const FormatException('Short header');
    final header = jsonDecode(utf8.decode(frame.sublist(4, end)));
    if (header is! Map) throw const FormatException('Not a header');
    final kind = header['kind'];
    final note = header['note'];
    final digest = header['digest'];
    final data = header['data'];
    if (kind is! String ||
        !kinds.contains(kind) ||
        note is! String ||
        digest is! String? ||
        data is! Map<String, dynamic>?) {
      throw const FormatException('Bad header');
    }
    return LiveMessage(
      kind: kind,
      note: note,
      digest: digest,
      data: data,
      bytes: header['bytes'] == true ? frame.sublist(end) : null,
    );
  }
}

/// The live sockets to the other devices of one vault, one per device. It
/// knows nothing about text.
class LiveLink {
  LiveLink({this.selfId, this.allowed, this.mayEdit});

  /// The largest frame a device may send.
  static const maxBytes = 2 * 1024 * 1024;

  /// This device's node id, to choose between two sockets to one device.
  final String? Function()? selfId;

  /// Whether messages still pass to and from a device; a socket to one that
  /// was removed or paused since it connected is closed.
  final bool Function(String peerId)? allowed;

  /// Whether what is typed on a device counts here, asked for each change. One
  /// whose person only reads a shared vault still gets what is typed here.
  final Future<bool> Function(String peerId)? mayEdit;

  final _sockets = <String, ({WebSocket socket, bool dialed})>{};
  final _messages =
      StreamController<(String from, LiveMessage message)>.broadcast();
  final _changes = StreamController<Set<String>>.broadcast();
  bool _closed = false;

  /// Sockets with a change that did not count.
  final _leftOut = <WebSocket>{};

  /// Messages from other devices, with the sender's node id.
  Stream<(String from, LiveMessage message)> get messages => _messages.stream;

  /// Devices connected right now.
  Set<String> get connected => Set.unmodifiable(_sockets.keys);
  Stream<Set<String>> get connectedChanges => _changes.stream;

  /// [to]: one device, default all.
  void send(LiveMessage message, {String? to}) {
    final frame = message.toBytes();
    for (final id in to == null ? _sockets.keys.toList() : [to]) {
      final entry = _sockets[id];
      if (entry == null) continue;
      if (!(allowed?.call(id) ?? true)) {
        _drop(id, entry.socket);
        continue;
      }
      entry.socket.add(frame);
    }
  }

  /// A socket the server accepted from [peerId], or one this device opened
  /// ([dialed]). Of two sockets to one device, the one opened by the device
  /// with the smaller node id stays.
  void attach(String peerId, WebSocket socket, {bool dialed = false}) {
    if (_closed) {
      unawaited(socket.close());
      return;
    }
    final old = _sockets[peerId];
    if (old != null) {
      final keepDialed = (selfId?.call() ?? '').compareTo(peerId) < 0;
      if (old.dialed == keepDialed && dialed != keepDialed) {
        // Read it out, so the closing handshake finishes.
        socket.listen((_) {}, onError: (_) {});
        unawaited(socket.close());
        return;
      }
    }
    _sockets[peerId] = (socket: socket, dialed: dialed);
    // A device that vanished without closing leaves [connected] too.
    socket.pingInterval = const Duration(seconds: 10);
    late final StreamSubscription<Object?> frames;
    frames = socket.listen(
      (frame) {
        // What comes after it waits: the order counts.
        if (_receive(peerId, socket, frame) case final asked?) {
          frames.pause(asked);
        }
      },
      onError: (_) => _drop(peerId, socket),
      onDone: () => _drop(peerId, socket),
    );
    if (old == null) {
      _changes.add(connected);
    } else {
      unawaited(old.socket.close());
    }
  }

  /// Takes one frame in; a future when the answer of [mayEdit] comes first.
  Future<void>? _receive(String peerId, WebSocket socket, Object? frame) {
    // A replaced socket may still deliver what was sent before it closed.
    if (_closed) return null;
    if (!(allowed?.call(peerId) ?? true) ||
        frame is! Uint8List ||
        frame.length > maxBytes) {
      _drop(peerId, socket);
      return null;
    }
    final LiveMessage message;
    try {
      message = LiveMessage.fromBytes(frame);
    } on FormatException {
      _drop(peerId, socket);
      return null;
    }
    final may = mayEdit;
    if (message.kind == 'update' && may != null) {
      return _receiveEdit(peerId, socket, message, may);
    }
    _messages.add((peerId, message));
    return null;
  }

  Future<void> _receiveEdit(
    String peerId,
    WebSocket socket,
    LiveMessage message,
    Future<bool> Function(String peerId) may,
  ) async {
    try {
      if (!await may(peerId)) {
        _leftOut.add(socket);
        return;
      }
    } on Exception catch (_) {
      // Nobody can say whether it counts.
      _drop(peerId, socket);
      return;
    }
    if (_leftOut.contains(socket)) {
      // It may edit again, but its text has more than was taken here. A new
      // connection compares the two texts first.
      _drop(peerId, socket);
      return;
    }
    if (_closed || !(allowed?.call(peerId) ?? true)) return;
    _messages.add((peerId, message));
  }

  void _drop(String peerId, WebSocket socket) {
    unawaited(socket.close());
    _leftOut.remove(socket);
    if (!identical(_sockets[peerId]?.socket, socket)) return;
    _sockets.remove(peerId);
    if (!_closed) _changes.add(connected);
  }

  /// Closes every socket; the link can be used again.
  void disconnect() {
    for (final entry in _sockets.entries.toList()) {
      _drop(entry.key, entry.value.socket);
    }
  }

  Future<void> close() async {
    if (_closed) return;
    disconnect();
    _closed = true;
    await _messages.close();
    await _changes.close();
  }
}
