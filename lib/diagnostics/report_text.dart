// Feature: vaults
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// What a report may say about an error. The words of an error can hold a file
/// name or a line of a note, so they stay on the device: the kind of error, its
/// numbers and the place in our code go, and the few sentences of Dart and
/// Flutter that can only name code.
({String type, String value}) describeError(Object error) {
  final thrown = error is AsyncError ? error.error : error;
  return (type: typeName(thrown), value: _known(thrown));
}

/// The name of an object's class: always from the code, never from a person.
String typeName(Object object) =>
    object.runtimeType.toString().split('<').first;

String _known(Object error) {
  if (error is FileSystemException) return _os(error.osError);
  if (error is SocketException) return _os(error.osError);
  if (error is TlsException) return _os(error.osError);
  if (error is TimeoutException) {
    return switch (error.duration) {
      final after? => 'after ${after.inMilliseconds} ms',
      null => '',
    };
  }
  if (error is IndexError) return 'index out of range';
  if (error is TypeError) return _sentence(error, _typeErrors);
  if (error is NoSuchMethodError) return _sentence(error, _noMethod);
  if (error is FlutterError) return _sentence(error, _flutter);
  try {
    // Exceptions of ours and of packages carry the server's answer like this.
    final status = (error as dynamic).statusCode;
    if (status is int) return 'status $status';
  } on NoSuchMethodError {
    // It has no such number.
  }
  return '';
}

String _os(OSError? error) =>
    error == null ? '' : 'system error ${error.errorCode}';

final _typeErrors = [
  RegExp(
    r"^type '[\w<>?, ]+' is not a subtype of type '[\w<>?, ]+'( in type cast)?",
  ),
  RegExp(r'^Null check operator used on a null value'),
];
final _noMethod = [
  RegExp(r"^NoSuchMethodError\W The \w+ '[\w=\[\]+*/<>-]+' was called on null"),
  RegExp(
    r"^NoSuchMethodError\W Class '[\w<>?, ]+' has no instance \w+ '\w+=?'",
  ),
];
final _flutter = [
  RegExp(r'^A Render\w+ overflowed by [\d.]+ pixels on the \w+'),
  RegExp(r'^setState\(\) (or markNeedsBuild\(\) )?called \w+ \w+'),
  RegExp(r'^RenderBox was not laid out'),
  RegExp(r'^Incorrect use of ParentDataWidget'),
  RegExp(r'^Multiple widgets used the same GlobalKey'),
  RegExp(r"^Looking up a deactivated widget's ancestor is unsafe"),
  RegExp(r'^No \w+ widget (found|ancestor found)'),
  RegExp(r'^Vertical viewport was given unbounded height'),
];

String _sentence(Object error, List<RegExp> allowed) {
  final said = '$error';
  for (final sentence in allowed) {
    if (sentence.firstMatch(said)?[0] case final found?) return found;
  }
  return '';
}

/// What the code was doing, such as "read": the first word only, for a page or
/// a vault can be named behind it. A test holds that no caller puts a value
/// first.
String doing(String source) =>
    RegExp(r'^[A-Za-z][A-Za-z-]*').firstMatch(source)?[0]?.toLowerCase() ?? '';

final _frame = RegExp(
  r'^#\d+\s+(.+?) \(((?:package|dart):[\w./-]+?\.?\w*)(?::(\d+))?(?::(\d+))?\)$',
);
final _bareFrame = RegExp(
  r'^\s*#\d+ abs [0-9a-f]+(?: virt [0-9a-f]+)? (_kDart\w+\+0x[0-9a-f]+)$',
);
final _buildId = RegExp(r"^build_id: '([0-9a-f]+)'$");

/// The places in the code, outermost first as Sentry wants them. A line that is
/// not plainly a place in a package or in Dart is left out: a file of the
/// computer the app was built on, say.
({List<Map<String, Object?>> frames, String? buildId}) cleanStack(
  StackTrace? stack,
) {
  final frames = <Map<String, Object?>>[];
  String? buildId;
  for (final line in '${stack ?? ''}'.split('\n').take(120)) {
    if (_frame.firstMatch(line.trimRight()) case final m?) {
      frames.add({
        'function': m[1],
        'filename': m[2],
        if (m[3] != null) 'lineno': int.parse(m[3]!),
        if (m[4] != null) 'colno': int.parse(m[4]!),
        'in_app': m[2]!.startsWith('package:anthorum'),
      });
    } else if (_bareFrame.firstMatch(line.trimRight()) case final m?) {
      // A build without names in it (macOS): docs/crash-symbols.md.
      frames.add({'function': m[1], 'in_app': true});
    } else if (_buildId.firstMatch(line.trim()) case final m?) {
      buildId = m[1];
    }
  }
  return (frames: frames.take(60).toList().reversed.toList(), buildId: buildId);
}
