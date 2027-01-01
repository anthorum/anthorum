// Feature: p2p
// One phone of the Bluetooth trial: the app's own device sync on a made-up
// vault, without the app's screens. tool/bluetooth_two_phones.py tells it what
// to do through files in its folder (.github/workflows/bluetooth.yml).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/p2p/bluetooth_sync.dart';
import 'package:anthorum/p2p/p2p_node.dart';
import 'package:anthorum/p2p/p2p_service.dart';
import 'package:anthorum/p2p/peer_entry.dart';
import 'package:anthorum/vault.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:typst_flutter/typst_flutter.dart' show PeerError, PeerErrorKind;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ColoredBox(color: Color(0xFF204060)));
  final root = Directory(
    '${(await getApplicationSupportDirectory()).path}/trial',
  );
  final phone = _Phone(await root.create(recursive: true));
  await phone.start();
}

class _Phone {
  _Phone(this.root);

  final Directory root;
  late final _vaultFolder = Directory('${root.path}/vault');
  late final Vault vault;
  late final P2pService service;
  var _peers = <PeerEntry>[];
  String? _fault;
  int _passes = 0;

  File _file(String name) => File('${root.path}/$name');

  Future<void> _put(String name, Object? value) async {
    final whole = _file('$name.new');
    await whole.writeAsString(jsonEncode(value), flush: true);
    await whole.rename(_file(name).path);
  }

  Future<void> start() async {
    vault = Vault(await _vaultFolder.create());
    await vault.ensureCreated();
    if (await _file('peers').exists()) {
      _peers = [
        for (final one
            in jsonDecode(await _file('peers').readAsString()) as List<Object?>)
          ?PeerEntry.fromJson(one! as Map<String, Object?>),
      ];
    }
    service = P2pService(
      vaultId: 'trial',
      vault: vault,
      peers: () => _peers,
      savePeers: (next) async {
        _peers = next;
        await _put('peers', [for (final one in next) one.toJson()]);
      },
      syncPeer: (config) async {
        try {
          await NextcloudSync(config).sync(vault);
          _passes++;
          return true;
        } on Object catch (error) {
          _fault = '$error';
          return false;
        }
      },
      onPeerAsked: (id) => unawaited(service.syncWith(id)),
    );
    await service.start();
    if (_peers.isNotEmpty) unawaited(_meet(_peers.first.nodeId));
    Timer.periodic(const Duration(seconds: 10), (_) => _sync());
    Timer.periodic(const Duration(seconds: 1), (_) => _tell());
    Timer.periodic(const Duration(milliseconds: 300), (_) => _listen());
  }

  int? _metAfter;

  /// How long this start needs to find [id] again, without a code's addresses.
  Future<void> _meet(String id) async {
    final since = Stopwatch()..start();
    while (_metAfter == null) {
      final route = await P2pNode.instance.peerRoute(id);
      if (route != 'offline' && route != 'refused') {
        _metAfter = since.elapsedMilliseconds;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }

  bool _syncing = false;
  Future<void> _sync() async {
    if (_syncing) return;
    _syncing = true;
    try {
      await service.syncAll();
    } finally {
      _syncing = false;
    }
  }

  bool _busy = false;
  Future<void> _listen() async {
    final order = _file('order');
    if (_busy || !await order.exists()) return;
    _busy = true;
    try {
      final words = (jsonDecode(await order.readAsString()) as List<Object?>)
          .cast<String>();
      await order.delete();
      Object? answer;
      try {
        answer = await _do(words);
      } on PeerError catch (error) {
        answer = 'fault: ${error.kind.name}, ${error.message}';
      } on Object catch (error) {
        answer = 'fault: $error';
      }
      await _put('answer', answer ?? 'done');
    } finally {
      _busy = false;
    }
  }

  Future<Object?> _do(List<String> words) async {
    switch (words) {
      case ['code']:
        return service.pairingCode();
      case ['pair', final code]:
        try {
          return (await service.pair(code)).nodeId;
        } on PeerError catch (error) {
          // A busy emulator can need longer than the app waits; the late
          // answer connects the two all the same.
          if (error.kind != PeerErrorKind.timeout) rethrow;
          await service.pairingEnds;
          if (_peers.isEmpty) rethrow;
          return _peers.first.nodeId;
        }
      case ['bluetooth', final on]:
        await BluetoothSync.instance.choose(on == 'on');
      case ['write', final path, final text]:
        await vault.saveNote(path, text);
        unawaited(_sync());
      case ['file', final path, final size]:
        final bytes = Uint8List(int.parse(size));
        for (var i = 0; i < bytes.length; i++) {
          bytes[i] = (i * 31 + (i >> 8) * 7) & 0xff;
        }
        await vault.storage.writeBytes(path, bytes);
        vault.restoreWriteMarkers(path, stale: true, pendingSync: true);
      case ['faster']:
        // Answers after the person's yes, which the driver taps meanwhile.
        unawaited(BluetoothSync.instance.faster(_peers.first.nodeId));
      default:
        throw ArgumentError('unknown order $words');
    }
    return null;
  }

  bool _telling = false;
  Future<void> _tell() async {
    if (_telling) return;
    _telling = true;
    try {
      final bluetooth = BluetoothSync.instance;
      final notes = <String, String>{};
      final files = <String, int>{};
      for (final folder in ['notes', 'assets']) {
        final place = Directory('${_vaultFolder.path}/$folder');
        if (!await place.exists()) continue;
        await for (final one in place.list(recursive: true)) {
          if (one is! File) continue;
          final path = one.path.substring(_vaultFolder.path.length + 1);
          if (path.startsWith('notes/trial')) {
            notes[path] = await one.readAsString();
          } else if (path.startsWith('assets/trial')) {
            files[path] = await one.length();
          }
        }
      }
      await _put('state', {
        'self': P2pNode.instance.nodeId,
        'unavailable': P2pNode.instance.unavailable,
        'route': _peers.isEmpty
            ? null
            : await P2pNode.instance.peerRoute(_peers.first.nodeId),
        'supported': bluetooth.supported,
        'chosen': bluetooth.chosen,
        'granted': bluetooth.granted,
        'on': bluetooth.radioOn,
        'link': switch (bluetooth.links.values.firstOrNull) {
          final link? => link.classic ? 'classic' : 'low energy',
          null => null,
        },
        'speed': bluetooth.speeds.values.firstOrNull?.speed,
        'passes': _passes,
        'metAfter': _metAfter,
        'fault': _fault,
        'conflicts': [
          for (final one in await loadSyncConflicts(vault)) one.path,
        ],
        'notes': notes,
        'files': files,
      });
    } on Object catch (error) {
      _fault = 'state: $error';
    } finally {
      _telling = false;
    }
  }
}
