// Feature: pages
// Changes to pages that the command line asks the open app for: only the app
// knows unsaved typing and the sync. A request is a file in
// [pageRequestsDir], which does not sync:
//   <name>.json     waits
//   <name>.running  the app has claimed it
//   <name>.done     the app's answer; the command removes it

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'storage.dart';

const pageRequestsDir = '.anthorum/page-requests';

class PageRequest {
  const PageRequest.rename({
    required this.id,
    required this.path,
    required String this.title,
  }) : removeId = null,
       removePath = null;

  /// Joins the page [removeId] into the page [id].
  const PageRequest.join({
    required this.id,
    required this.path,
    required String this.removeId,
    required String this.removePath,
  }) : title = null;

  final String id;
  final String path;
  final String? title;
  final String? removeId;
  final String? removePath;

  bool get isRename => title != null;

  Map<String, Object> toJson() => {
    'action': isRename ? 'rename' : 'join',
    'id': id,
    'path': path,
    'title': ?title,
    'removeId': ?removeId,
    'removePath': ?removePath,
  };

  /// Throws a [FormatException] for anything else.
  static PageRequest parse(String text) => switch (jsonDecode(text)) {
    {
      'action': 'rename',
      'id': final String id,
      'path': final String path,
      'title': final String title,
    } =>
      PageRequest.rename(id: id, path: path, title: title),
    {
      'action': 'join',
      'id': final String id,
      'path': final String path,
      'removeId': final String removeId,
      'removePath': final String removePath,
    } =>
      PageRequest.join(
        id: id,
        path: path,
        removeId: removeId,
        removePath: removePath,
      ),
    _ => throw const FormatException('Not a page request'),
  };
}

typedef PageAnswer = ({bool ok, String message, String? path});

/// A name that sorts by the time of the request.
String newPageRequestName() =>
    '${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(1 << 32)}';

/// Writes [request] below the vault at [root] and gives its file.
Future<File> writePageRequest(Directory root, PageRequest request) async {
  final file = File(
    '${root.path}/$pageRequestsDir/${newPageRequestName()}.json',
  );
  await writeFileAtomic(file, utf8.encode(jsonEncode(request.toJson())));
  return file;
}

Future<void> writePageAnswer(File file, PageAnswer answer) => writeFileAtomic(
  file,
  utf8.encode(
    jsonEncode({
      'ok': answer.ok,
      'message': answer.message,
      'path': ?answer.path,
    }),
  ),
);

PageAnswer parsePageAnswer(String text) => switch (jsonDecode(text)) {
  {'ok': final bool ok, 'message': final String message} && final Map json => (
    ok: ok,
    message: message,
    path: json['path'] as String?,
  ),
  _ => throw const FormatException('Not an answer'),
};
