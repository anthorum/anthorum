import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Answers for the system during a walk: whatever would open another app, a
/// picker or a permission question is written down and answered as cancelled,
/// and logins are kept in memory, away from the app's own.
class SystemAnswers {
  SystemAnswers(
    this.messenger, {
    this.outside,
    this.outsideCalls = const {},
    this.answers = const {},
  }) {
    messenger.allMessagesHandler = _handle;
  }

  final TestDefaultBinaryMessenger messenger;

  /// Channels of this app that leave it, besides the usual plugins.
  final RegExp? outside;

  /// Single calls that leave the app, by the start of their channel's name.
  final Map<String, Set<String>> outsideCalls;

  /// Full answers for method channels, by name.
  final Map<String, Object? Function(MethodCall call)> answers;

  final _asked = <String>[];
  final _secrets = <String, String>{};

  static const _codec = StandardMethodCodec();
  static const _secure = 'plugins.it_nomads.com/flutter_secure_storage';
  static final _plugins = RegExp(
    'url_launcher|plus/share|filepicker|file_picker|image_picker'
    '|mobile_scanner|record|local_notifications',
  );

  /// Calls of Flutter itself that leave the app.
  static const _leaves = {
    'SystemNavigator.pop',
    'Share.invoke',
    'SearchWeb.invoke',
    'LookUp.invoke',
  };

  /// What was asked for since the last call.
  List<String> take() {
    final all = _asked.toSet().toList();
    _asked.clear();
    return all;
  }

  void release() => messenger.allMessagesHandler = null;

  bool _leavesApp(String channel) =>
      _plugins.hasMatch(channel) || (outside?.hasMatch(channel) ?? false);

  Future<ByteData?>? _handle(
    String channel,
    MessageHandler? handler,
    ByteData? message,
  ) {
    if (answers[channel] case final answer?) {
      return Future.value(
        _codec.encodeSuccessEnvelope(answer(_codec.decodeMethodCall(message))),
      );
    }
    if (channel == _secure) return Future.value(_secret(message));
    // The menu of a selected text lists other apps (a translator, a chat):
    // it gets none, because a press would hand them the text.
    if (channel == 'flutter/processtext') {
      return Future.value(_codec.encodeSuccessEnvelope(<Object?, Object?>{}));
    }
    if (channel == 'flutter/platform') {
      final method = const JSONMethodCodec().decodeMethodCall(message).method;
      if (_leaves.contains(method)) {
        _asked.add(method);
        return Future.value(
          const JSONMethodCodec().encodeSuccessEnvelope(null),
        );
      }
    }
    if (channel.contains('.pigeon.')) {
      if (channel.contains('camera_android') &&
          channel.endsWith('requestCameraPermissions')) {
        _asked.add('camera');
        // No answer: the page stays as it is while the question is open.
        return Completer<ByteData?>().future;
      }
      if (_leavesApp(channel)) {
        _asked.add(channel.split('.').last);
        // Pigeon: a list with the answer. True: it was opened.
        return Future.value(const StandardMessageCodec().encodeMessage([true]));
      }
    } else if (_leavesApp(channel) || _outsideCall(channel, message)) {
      _asked.add('${channel.split('/').last} ${_method(message)}');
      return Future.value(_codec.encodeSuccessEnvelope(null));
    }
    return handler != null
        ? handler(message)
        : messenger.delegate.send(channel, message);
  }

  bool _outsideCall(String channel, ByteData? message) =>
      outsideCalls.entries.any(
        (entry) =>
            channel.startsWith(entry.key) &&
            entry.value.contains(_method(message)),
      );

  String _method(ByteData? message) {
    try {
      return _codec.decodeMethodCall(message).method;
    } catch (_) {
      return '';
    }
  }

  ByteData _secret(ByteData? message) {
    final call = _codec.decodeMethodCall(message);
    final arguments = call.arguments as Map? ?? const {};
    final key = arguments['key'] as String?;
    Object? answer;
    switch (call.method) {
      case 'read':
        answer = _secrets[key];
      case 'write':
        _secrets[key!] = arguments['value'] as String;
      case 'delete':
        _secrets.remove(key);
      case 'deleteAll':
        _secrets.clear();
      case 'readAll':
        answer = {..._secrets};
      case 'containsKey':
        answer = _secrets.containsKey(key);
    }
    return _codec.encodeSuccessEnvelope(answer);
  }
}

/// No press reaches the internet: nothing is downloaded, published or sent.
/// Set as [HttpOverrides.global]. It stops Dart's own connections only; a
/// plugin with native networking (Firebase) needs made-up data instead.
class OfflineHttp extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..connectionFactory = (uri, proxyHost, proxyPort) =>
            throw SocketException('Offline in this test', port: uri.port);
}
