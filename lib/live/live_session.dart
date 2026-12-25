import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'live_link.dart';
import 'live_text.dart';

/// The way to the other devices of [vault], while it is open, the app is in
/// front and P2P runs.
class LivePeers {
  const LivePeers({
    required this.vault,
    required this.link,
    required this.connect,
    required this.disconnect,
    required this.sync,
  });

  final Object vault;
  final LiveLink link;
  final Future<void> Function() connect;
  final void Function() disconnect;

  /// An ordinary sync with every paired device, now.
  final Future<void> Function() sync;
}

/// Typing together in the note open in the editor
/// (docs/plans/2026-12-24-live-editing-plan.md). Lives in memory only.
///
/// Both devices must build their [LiveText] from the same text. Of two devices
/// the one with the larger node id offers its text and the other one answers,
/// so they can't settle on two different start texts. This is only for the
/// start: afterwards no device orders the changes.
class LiveSession {
  LiveSession({
    required this.note,
    required String text,
    required this.link,
    required this.onChange,
    required this.flush,
    required this.refresh,
    required this.sync,
    this.onStopped,
    this.retry = const Duration(seconds: 5),
    this.pause = const Duration(seconds: 1),
  }) : _text = text,
       _first = text {
    _had.add(_digestOf(text));
    _subscriptions = [
      link.messages.listen((event) => _receive(event.$1, event.$2)),
      link.connectedChanges.listen(_connectedChanged),
    ];
    _connectedChanged(link.connected);
  }

  /// Longer notes stay with ordinary sync: the merge library would take too
  /// long for each letter on a phone.
  static const maxText = 100000;
  static const maxTries = 5;

  /// Vault path of the note.
  final String note;
  final LiveLink link;

  /// Another device changed the text. Called at once, inside the message.
  final void Function(LiveTextChange change) onChange;

  /// Makes the editor hand over what it still holds back, by [textChanged].
  final void Function() flush;

  /// The texts stayed different after [maxTries]: this note goes on with the
  /// ordinary sync until the other device connects again.
  final void Function()? onStopped;

  /// Takes the text from the file when something else wrote it.
  final Future<void> Function() refresh;

  /// Saves the note and asks for an ordinary sync.
  final Future<void> Function() sync;

  /// When a note whose texts differ is offered again: after [retry], or
  /// [pause] after its text changed.
  final Duration retry;
  final Duration pause;

  late final List<StreamSubscription<Object?>> _subscriptions;
  bool _closed = false;

  /// What the editor holds.
  String _text;

  /// What it held when the note was opened.
  final String _first;

  /// Digests of every text the editor held.
  final _had = <String>{};

  LiveText? _live;

  /// The digest of the text [_live] was built from.
  String? _start;

  /// Every update since [_start], for a device that joins later.
  final _log = <Uint8List>[];
  final _seen = <String>{};

  Set<String> _connected = {};
  final _peers = <String>{};

  /// The last text offered to each device.
  final _offered = <String, String>{};

  /// Goes up with everything a device says about the start, so an answer that
  /// had to wait can tell that it is out of date.
  final _turn = <String, int>{};

  /// Devices whose text differs from this one, and how often it did.
  final _differs = <String>{};
  final _tries = <String, int>{};
  final _timers = <String, Timer>{};

  /// The devices this note is typed in together with.
  Set<String> get peers => Set.unmodifiable(_peers);

  /// Whether the editor held [text] during this session: a file with it is
  /// older than the editor, not a change from elsewhere.
  bool had(String text) => _had.contains(_digestOf(text));

  static String _digestOf(String text) =>
      sha256.convert(utf8.encode(text)).toString();

  /// Whether this device answers [peer]'s offers, or makes them.
  bool _answers(String peer) => (link.selfId?.call() ?? '').compareTo(peer) < 0;

  /// The editor's text is now [text], by typing or because the file changed.
  void textChanged(String text) {
    if (_closed || text == _text) return;
    _text = text;
    _had.add(_digestOf(text));
    if (_live != null) {
      _catchUp();
      return;
    }
    for (final peer in _differs) {
      _tryAgain(peer, pause);
    }
  }

  /// Brings [_live] to [_text] and sends the difference.
  void _catchUp() {
    final update = _live!.replace(_text);
    if (update == null) return;
    // A device closes the link on a message over the limit.
    if (update.length > LiveLink.maxBytes ~/ 2 || _text.length > maxText) {
      for (final peer in _peers.toList()) {
        link.send(
          LiveMessage(kind: 'close', note: note),
          to: peer,
        );
        _leave(peer);
      }
      _drop();
      return;
    }
    _log.add(update);
    _seen.add(sha256.convert(update).toString());
    for (final peer in _peers) {
      _send(peer, update);
    }
  }

  void _send(String peer, Uint8List update) => link.send(
    LiveMessage(kind: 'update', note: note, digest: _start, bytes: update),
    to: peer,
  );

  void _connectedChanged(Set<String> now) {
    if (_closed) return;
    final before = _connected;
    _connected = {...now};
    before.difference(now).forEach(_leave);
    now.difference(before).forEach(_hello);
  }

  /// Offers this note to [peer], or asks it for its offer.
  void _hello(String peer) {
    if (_text.length > maxText) return;
    if (_live == null) _offered[peer] ??= _text;
    link.send(
      LiveMessage(
        kind: 'open',
        note: note,
        digest: _start ?? _digestOf(_offered[peer]!),
      ),
      to: peer,
    );
  }

  /// The text with [digest], if this device holds it or did when it opened the
  /// note or last wrote to [peer]. A start from an earlier text is as good:
  /// what was typed since goes out as an update.
  String? _held(String peer, String? digest) => {
    _text,
    ?_offered[peer],
    _first,
  }.where((text) => _digestOf(text) == digest).firstOrNull;

  void _receive(String from, LiveMessage message) {
    if (_closed || message.note != note) return;
    final isAnswer = message.data?['answer'] == true;
    switch (message.kind) {
      case 'open' when _answers(from):
        unawaited(_answer(from, message.digest));
      case 'open' when isAnswer:
        _answered(from, message.digest);
      case 'open':
        // It asks for an offer. It may have opened the note anew, so it gets
        // every update again once it has answered.
        flush();
        _peers.remove(from);
        final held = _held(from, message.digest);
        // Without one, an offer still under way stays as it is.
        if (held != null) _offered[from] = held;
        _hello(from);
      case 'update' || 'state':
        _apply(from, message);
      case 'close':
        _leave(from);
    }
  }

  /// [from] offers to start from the text with [digest].
  Future<void> _answer(String from, String? digest) async {
    final turn = _turn[from] = (_turn[from] ?? 0) + 1;
    _peers.remove(from);
    flush();
    if (!_startFrom(from, digest)) {
      // The ordinary sync may have brought the same text into the file.
      await _quiet(refresh);
      if (_closed || _turn[from] != turn || !_connected.contains(from)) return;
      _startFrom(from, digest);
    }
    final same = _live != null && _start == digest;
    link.send(
      LiveMessage(
        kind: 'open',
        note: note,
        digest: _start ?? _digestOf(_text),
        data: const {'answer': true},
      ),
      to: from,
    );
    if (same) {
      _join(from);
    } else {
      _differ(from);
    }
  }

  bool _startFrom(String from, String? digest) {
    if (_live != null && _start == digest) return true;
    // Others still type from another start.
    if (_peers.isNotEmpty) return false;
    _drop();
    if (_text.length > maxText) return false;
    final text = _held(from, digest);
    if (text != null) _begin(text);
    return _live != null;
  }

  /// [from] says which text it starts from.
  void _answered(String from, String? digest) {
    final offered = _offered[from];
    if (_live == null && offered != null && _digestOf(offered) == digest) {
      _begin(offered);
    }
    if (_live != null && _start == digest) {
      _join(from);
      return;
    }
    _peers.remove(from);
    if (_peers.isEmpty) _drop();
    _differ(from);
  }

  void _begin(String text) {
    _live = LiveText(text);
    _start = _digestOf(text);
    // What was typed since [text] was offered.
    _catchUp();
  }

  void _drop() {
    _live = null;
    _start = null;
    _log.clear();
    _seen.clear();
  }

  void _join(String peer) {
    _forget(peer);
    if (!_peers.add(peer)) return;
    for (final update in _log) {
      _send(peer, update);
    }
  }

  void _leave(String peer) {
    _turn[peer] = (_turn[peer] ?? 0) + 1;
    _forget(peer);
    _offered.remove(peer);
    _peers.remove(peer);
    if (_peers.isEmpty) _drop();
  }

  void _forget(String peer) {
    _timers.remove(peer)?.cancel();
    _tries.remove(peer);
    _differs.remove(peer);
  }

  /// The texts differ: the ordinary sync has to bring them together first.
  void _differ(String peer) {
    _differs.add(peer);
    _offered.remove(peer);
    final tries = _tries[peer] = (_tries[peer] ?? 0) + 1;
    if (tries == maxTries) onStopped?.call();
    if (tries > maxTries) return;
    unawaited(_quiet(sync));
    if (!_answers(peer)) _tryAgain(peer, retry);
  }

  void _tryAgain(String peer, Duration wait) {
    if ((_tries[peer] ?? 0) >= maxTries) return;
    _timers[peer]?.cancel();
    _timers[peer] = Timer(wait, () async {
      _timers.remove(peer);
      await _quiet(refresh);
      if (_closed || !_connected.contains(peer) || _peers.contains(peer)) {
        return;
      }
      flush();
      _hello(peer);
    });
  }

  void _apply(String from, LiveMessage message) {
    final update = message.bytes;
    if (update == null || !_peers.contains(from) || message.digest != _start) {
      return;
    }
    // What is typed here goes in first: the change is worked out against it.
    flush();
    final live = _live;
    if (live == null || !_seen.add(sha256.convert(update).toString())) return;
    final LiveTextChange? change;
    try {
      change = live.apply(update);
    } catch (_) {
      // Nothing this version can read.
      link.send(
        LiveMessage(kind: 'close', note: note),
        to: from,
      );
      _leave(from);
      return;
    }
    _log.add(update);
    // A device that is paired only with this one gets it from here.
    for (final peer in _peers) {
      if (peer != from) _send(peer, update);
    }
    if (change == null) return;
    _text = change.text;
    _had.add(_digestOf(_text));
    onChange(change);
  }

  /// A failed save or sync shows its own error; here it only means that the
  /// texts still differ at the next try.
  Future<void> _quiet(Future<void> Function() step) async {
    try {
      await step();
    } catch (_) {}
  }

  void close() {
    if (_closed) return;
    flush();
    link.send(LiveMessage(kind: 'close', note: note));
    _closed = true;
    _peers.clear();
    for (final timer in _timers.values) {
      timer.cancel();
    }
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
  }
}
