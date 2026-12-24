// Who answers the questions: a local model, or the owner's personal Claude.
// The calls are those of tool/persona_audit/local_review.py. No Flutter here.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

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
      _ => throw FormatException('--model ollama:<model> or claude:<model>'),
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

const _timeout = Duration(minutes: 10);

class OllamaReviewer implements Reviewer {
  OllamaReviewer(this.model, {this.url = 'http://localhost:11434/v1'});
  final String model;
  final String url;

  @override
  String get name => 'ollama:$model';

  @override
  bool get uploads => false;

  @override
  Future<String> ask(String system, String user, File? picture) async {
    final client = HttpClient();
    try {
      final request = await client.postUrl(Uri.parse('$url/chat/completions'));
      request.headers.contentType = ContentType.json;
      request.add(
        utf8.encode(
          jsonEncode({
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
          }),
        ),
      );
      final response = await request.close().timeout(_timeout);
      final body = await utf8.decodeStream(response).timeout(_timeout);
      if (response.statusCode != 200) {
        throw HttpException('${response.statusCode}: $body');
      }
      final choice =
          ((jsonDecode(body) as Map)['choices'] as List).first as Map;
      // A cut-off reply is not an answer.
      if (choice['finish_reason'] == 'length') return '';
      return (choice['message'] as Map)['content'] as String? ?? '';
    } finally {
      client.close(force: true);
    }
  }
}

final _limit = RegExp(
  r'((hit|reached) your( [\w-]+)?|usage|session|weekly|rate)[ -]limit'
  r'|limit reached|too many requests',
  caseSensitive: false,
);

/// The text of the result line; throws when Claude failed or is at its limit.
String claudeAnswer(String stdout, [String stderr = '']) {
  Never fail(String text) => throw _limit.hasMatch(text)
      ? AtLimit(text)
      : ProcessException('claude', const [], text);
  for (final line in const LineSplitter().convert(stdout)) {
    Object? row;
    try {
      row = jsonDecode(line);
    } on FormatException {
      continue;
    }
    if (row is Map && row['type'] == 'result') {
      final text = '${row['result'] ?? ''}';
      if (row['is_error'] != true) return text;
      fail(text);
    }
  }
  final text = '$stdout$stderr'.trim();
  fail(text.isEmpty ? 'no answer' : text);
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
    final empty = Directory.systemTemp.createTempSync('review');
    try {
      final environment = {
        for (final MapEntry(:key, :value) in Platform.environment.entries)
          if (!RegExp('^(ANTHROPIC_|CLAUDE|OPENAI_|CODEX_)').hasMatch(key))
            key: value,
        'CLAUDE_CONFIG_DIR': '${Platform.environment['HOME']}/.claude-personal',
      };
      final process = await Process.start(
        'claude',
        [
          '-p', '--model', model, '--system-prompt', system, '--tools', '', //
          '--strict-mcp-config', '--setting-sources', '',
          '--disable-slash-commands', '--no-session-persistence',
          '--input-format', 'stream-json',
          '--output-format', 'stream-json', '--verbose',
        ],
        workingDirectory: empty.path,
        environment: environment,
        includeParentEnvironment: false,
      );
      final out = utf8.decodeStream(process.stdout);
      final err = utf8.decodeStream(process.stderr);
      process.stdin.add(
        utf8.encode(
          '${jsonEncode({
            'type': 'user',
            'message': {
              'role': 'user',
              'content': [
                {'type': 'text', 'text': user},
                if (picture != null) {
                    'type': 'image',
                    'source': {'type': 'base64', 'media_type': 'image/png', 'data': base64Encode(picture.readAsBytesSync())},
                  },
              ],
            },
          })}\n',
        ),
      );
      await process.stdin.close();
      await process.exitCode.timeout(
        _timeout,
        onTimeout: () {
          process.kill();
          throw TimeoutException('claude did not answer', _timeout);
        },
      );
      return claudeAnswer(await out, await err);
    } finally {
      empty.deleteSync(recursive: true);
    }
  }
}
