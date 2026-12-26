// Who answers the questions: a local model, the owner's personal Claude, or
// the helpers of an agent that started the run.
// The model is asked by tool/persona_audit/model_client.py of this repository,
// which the persona audit uses too. No Flutter here.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

/// The account has no requests left for now.
class AtLimit implements Exception {
  AtLimit(this.why);
  final String why;
  @override
  String toString() => why;
}

abstract class Reviewer {
  /// "ollama:gemma4:12b" or "claude:sonnet".
  String get name;

  /// The pictures leave the machine.
  bool get uploads => false;

  Future<String> ask(String system, String user, File? picture);

  factory Reviewer.of(String name) {
    final colon = name.indexOf(':');
    final model = name.substring(colon + 1);
    return switch (colon < 0 ? '' : name.substring(0, colon)) {
      'ollama' => OllamaReviewer(model),
      'claude' => ClaudeReviewer(model),
      'agents' => DeskReviewer(model),
      _ => throw FormatException(
        '--model ollama:<model>, claude:<model> or agents:<model>',
      ),
    };
  }
}

/// A folder with a file PRIVATE in it or above it shows real notes.
bool isPrivate(Directory folder) {
  var at = folder.absolute;
  while (true) {
    if (File('${at.path}/PRIVATE').existsSync()) return true;
    if (at.parent.path == at.path) return false;
    at = at.parent;
  }
}

/// The client stops by itself after 10 minutes.
const _timeout = Duration(minutes: 11);

/// Sends [payload], a chat request, to [url] ("claude" is the owner's personal
/// Claude); empty when the reply was cut off. [client] is another script for
/// tests.
Future<String> askModel(
  String url,
  Map<String, Object?> payload, {
  File? client,
}) async {
  final process = await Process.start(
    Platform.isWindows ? 'python' : 'python3',
    [(client ?? await _client()).path],
  );
  final out = utf8.decodeStream(process.stdout);
  final err = utf8.decodeStream(process.stderr);
  try {
    process.stdin.add(
      utf8.encode(jsonEncode({'url': url, 'payload': payload})),
    );
    await process.stdin.close();
  } on IOException {
    // It ended before it read all: the exit code below says why.
  }
  final code = await process.exitCode.timeout(
    _timeout,
    onTimeout: () {
      process.kill();
      throw TimeoutException('$url did not answer', _timeout);
    },
  );
  if (code == 0) return (jsonDecode(await out) as Map)['text'] as String;
  final why = (await err).trim();
  throw code == 3
      ? AtLimit(why)
      : ProcessException('model_client.py', [url], why, code);
}

/// The package comes with its whole repository, also as a git dependency.
Future<File> _client() async {
  final lib = await Isolate.resolvePackageUri(
    Uri.parse('package:button_walk/'),
  );
  final file = File.fromUri(
    lib!.resolve('../../../tool/persona_audit/model_client.py'),
  );
  if (!file.existsSync()) throw FileSystemException('Not found', file.path);
  return file;
}

Map<String, Object?> _payload(
  String model,
  String system,
  String user,
  File? picture,
) => {
  'model': model,
  'temperature': 0,
  'reasoning_effort': 'none',
  'max_tokens': 4000,
  'messages': [
    {'role': 'system', 'content': system},
    {
      'role': 'user',
      'content': [
        {'type': 'text', 'text': user},
        if (picture != null)
          {
            'type': 'image_url',
            'image_url': {
              'url':
                  'data:image/png;base64,'
                  '${base64Encode(picture.readAsBytesSync())}',
            },
          },
      ],
    },
  ],
};

class OllamaReviewer implements Reviewer {
  OllamaReviewer(this.model, {this.url = 'http://localhost:11434/v1'});
  final String model;
  final String url;

  @override
  String get name => 'ollama:$model';

  @override
  bool get uploads => false;

  @override
  Future<String> ask(String system, String user, File? picture) =>
      askModel(url, _payload(model, system, user, picture));
}

/// One page to the owner's personal Claude: no tools, no project files,
/// nothing saved.
class ClaudeReviewer implements Reviewer {
  ClaudeReviewer(this.model);
  final String model;

  @override
  String get name => 'claude:$model';

  @override
  bool get uploads => true;

  @override
  Future<String> ask(String system, String user, File? picture) async {
    if (picture != null && isPrivate(picture.parent)) {
      throw StateError('${picture.path} shows real notes: local models only');
    }
    return askModel('claude', _payload(model, system, user, picture));
  }
}

/// The question is written down, the answer is not there yet.
class Waiting implements Exception {
  Waiting(this.folder);
  final String folder;
}

/// Questions as files, for an agent whose helpers read them: `<id>.md` with
/// its picture and the rules it names, answered in `<id>.json`. The same
/// command again picks the answers up. The names say nothing about the page.
class DeskReviewer implements Reviewer {
  DeskReviewer(this.model, {Directory? desk})
    : desk =
          desk ??
          Directory(
            Platform.environment['REVIEW_DESK'] ??
                '${Directory.systemTemp.path}/review-desk',
          );
  final String model;
  final Directory desk;

  @override
  String get name => 'agents:$model';

  @override
  bool get uploads => true;

  @override
  Future<String> ask(String system, String user, File? picture) async {
    if (picture != null && isPrivate(picture.parent)) {
      throw StateError('${picture.path} shows real notes: local models only');
    }
    final bytes = picture?.readAsBytesSync();
    final id = shortHash(
      '$model\n$system\n$user\n${bytes == null ? '' : base64Encode(bytes)}',
    );
    final answer = File('${desk.path}/$id.json');
    if (answer.existsSync()) return answer.readAsStringSync();
    desk.createSync(recursive: true);
    // Most pages share their questions: one file for all of them.
    final at = user.indexOf('Questions:\n');
    final rules = '$system\n\n${at < 0 ? '' : user.substring(at)}\n';
    final rulesName = 'rules-${shortHash(rules)}.md';
    File('${desk.path}/$rulesName').writeAsStringSync(rules);
    if (bytes != null) File('${desk.path}/$id.png').writeAsBytesSync(bytes);
    File('${desk.path}/$id.md').writeAsStringSync(
      'Rules and questions: $rulesName\n'
      '${bytes == null ? 'No picture' : 'Picture: $id.png'}\n'
      'Answer: $id.json\n\n${at < 0 ? user : user.substring(0, at)}',
    );
    throw Waiting(desk.path);
  }
}

/// FNV-1a: a short name for a long text.
String shortHash(String text) {
  var hash = 0xcbf29ce484222325;
  for (final byte in utf8.encode(text)) {
    hash = (hash ^ byte) * 0x100000001b3;
  }
  return '${hash.toUnsigned(32).toRadixString(16)}-'
      '${(hash >> 32).toUnsigned(32).toRadixString(16)}';
}
