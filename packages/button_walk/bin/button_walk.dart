// The runner, started in the app's folder: dart run button_walk <command>.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:button_walk/src/newcomer.dart';
import 'package:button_walk/src/phone.dart';
import 'package:button_walk/src/results.dart';
import 'package:button_walk/src/review.dart';
import 'package:button_walk/src/reviewer.dart';
import 'package:button_walk/src/roles.dart';

const _usage = '''
Presses every button of the app in this folder (settings: button_walk.json).

  dart run button_walk test <out-dir>             without a phone
  dart run button_walk build                      the test app for a phone
  dart run button_walk phone <serial> <out-dir>   on a phone, installed over the test app
  dart run button_walk report <out-dir>           write the report again
  dart run button_walk roles <out-dir>            the roles review the pictures
  dart run button_walk trial <out-dir>            the reviewer against planted faults
  dart run button_walk daily <folder>             walk, review, one report for the day
  dart run button_walk newcomer <job> <out-dir>   a model tries one job, seeing only the screen
  dart run button_walk newcomer report <folder>   a table of all runs in it

  --minutes 10            stop after that time (then the run is not full)
  --shots                 a picture and measurements of every new page
  --desktop               test: the window and the ways of a computer
  --repeats               press known buttons (a tab) on every page again
  --against <out-dir>     say what is new since that run
  --pages A,B --from <out-dir>   only these page classes of an earlier run
  --rest --from <out-dir>        only what an earlier run left
  --give name=<path>      phone: hand this file or folder to the test
  --apk <file>            phone: this test app instead of the one just built
  --put-back <file>       phone: install this app at the end
  --model ollama:gemma4:12b   who reviews, claude:sonnet or
                         agents:sonnet; a list with commas, cheapest first
  --again                daily: go on with the review of the last day, no walk
  --all                  trial: ask every model every question
  --questions 12          most questions in one request
  --as careful           newcomer: which kind of person (the role file lists them)
  --by-hand              newcomer: wait for moves from outside,
                         dart run button_walk move <out-dir> [tap 3]''';

const _maxStarts = 20;
const _compiling = Duration(minutes: 10);
const _silent = Duration(minutes: 1);

Future<void> main(List<String> arguments) async {
  final words = <String>[];
  final options = <String, List<String>>{};
  for (var i = 0; i < arguments.length; i++) {
    final word = arguments[i];
    if (const {
      '--repeats',
      '--rest',
      '--desktop',
      '--shots',
      '--all',
      '--again',
      '--by-hand',
    }.contains(word)) {
      options[word] = [];
    } else if (word.startsWith('--')) {
      if (++i == arguments.length) _stop('$word needs a value');
      (options[word] ??= []).add(arguments[i]);
    } else {
      words.add(word);
    }
  }
  const known = {
    '--minutes', '--repeats', '--against', '--pages', '--from', '--give', //
    '--apk', '--put-back', '--rest', '--shots', '--model', '--questions', //
    '--all', '--again', '--by-hand', '--desktop', '--as',
  };
  final strange = options.keys.where((name) => !known.contains(name));
  if (strange.isNotEmpty) _stop('unknown option ${strange.first}\n\n$_usage');
  final settingsFile = File('button_walk.json');
  final settings = settingsFile.existsSync()
      ? jsonDecode(settingsFile.readAsStringSync()) as Map<String, Object?>
      : const <String, Object?>{};

  switch (words) {
    case ['test', final out]:
      final test = settings['test'] as String?;
      if (test == null) _stop('button_walk.json has no "test"');
      await _withoutPhone(Directory(out), test, _config(options, settings));
      _report(out, options, settings);
    case ['build']:
      await PhoneRun.fromSettings(settings).build();
    case ['phone', final serial, final out]:
      final phone = PhoneRun.fromSettings(settings);
      await phone.run(
        serial,
        Directory(out),
        _config(options, settings),
        give: {
          for (final pair in options['--give'] ?? const <String>[])
            if (pair.split('=') case [final name, ...final path])
              name: path.join('='),
        },
        apk: options['--apk']?.last,
        putBack: options['--put-back']?.last,
      );
      _report(out, options, settings);
    case ['report', final out]:
      _report(out, options, settings);
    case ['roles', final out]:
      final against = options['--against']?.last;
      await _roles(
        Directory(out),
        options,
        settings,
        against: against == null ? null : Directory(against),
      );
    case ['trial', final out]:
      await _trial(Directory(out), options, settings);
    case ['daily', final folder]:
      await _daily(Directory(folder), options, settings);
    case ['newcomer', 'report', final folder]:
      stdout.write(newcomerReport(Directory(folder)));
    case ['newcomer', final job, final out]:
      await _newcomer(job, Directory(out), options, settings);
    case ['move', final out, ...final move]:
      await _move(Directory(out), move.join(' '));
    default:
      _stop(_usage);
  }
}

/// One run of the newcomer role ("newcomer" in the settings: test, jobs and
/// app; "role" is the old name of "jobs").
Future<void> _newcomer(
  String job,
  Directory out,
  Map<String, List<String>> options,
  Map<String, Object?> settings,
) async {
  final newcomer = settings['newcomer'];
  if (newcomer
      case {'test': final String test, 'jobs': final String file} ||
          {'test': final String test, 'role': final String file}) {
    final shared = await packageRoles();
    final role = readNewcomer(
      File(file),
      shared: shared == null
          ? null
          : File.fromUri(shared.uri.resolve('newcomer.yaml')),
      app: (newcomer as Map)['app'] as String? ?? 'the app',
    );
    final wanted = role.jobs.where((j) => j.id == job).firstOrNull;
    if (wanted == null) {
      _stop('jobs: ${role.jobs.map((j) => j.id).join(', ')}');
    }
    final type = switch (options['--as']?.last) {
      null => role.types.first,
      final id => role.types.where((t) => t.id == id).firstOrNull,
    };
    if (type == null) {
      _stop('kinds of people: ${role.types.map((t) => t.id).join(', ')}');
    }
    final byHand = options.containsKey('--by-hand');
    final player = byHand
        ? null
        : Reviewer.of(options['--model']?.last ?? 'claude:sonnet');
    if (out.existsSync() && out.listSync().isNotEmpty) {
      _stop('${out.path} is not empty: one folder per run');
    }
    out.createSync(recursive: true);
    writeWhole(File('${out.path}/config.json'), {
      'newcomer': job,
      'steps': type.steps,
      'type': type.id,
      'who': type.who,
      'goal': wanted.goal,
      'sees': type.sees,
    });
    final log = File('${out.path}/flutter.log').openWrite();
    final process = await Process.start(
      'flutter',
      ['test', '--no-pub', test],
      environment: {'BUTTON_WALK': out.absolute.path},
      runInShell: Platform.isWindows,
    );
    final written = [
      for (final output in [process.stdout, process.stderr])
        output.listen(log.add).asFuture<void>(),
    ];
    if (player != null) {
      try {
        await playNewcomer(
          out,
          player,
          who: type.who,
          goal: wanted.goal,
          sees: type.sees,
          ended: process.exitCode,
        );
      } catch (_) {
        process.kill();
        rethrow;
      }
    }
    await process.exitCode;
    endedFile(out).writeAsStringSync('');
    await Future.wait(written);
    await log.close();
    if (!File('${out.path}/outcome.json').existsSync()) {
      stderr.writeln('The run did not end: see ${out.path}/flutter.log');
      exitCode = 1;
      return;
    }
    stdout.write(newcomerReport(out));
  } else {
    _stop('button_walk.json has no "newcomer"');
  }
}

/// A move from outside in a run started with --by-hand, and the next screen.
Future<void> _move(Directory run, String move) async {
  var step = currentStep(run);
  if (move.isNotEmpty) {
    if (step == 0 || moveFile(run, step).existsSync()) {
      _stop('the phone is busy or the run has ended');
    }
    final screen = jsonDecode(stepFile(run, step).readAsStringSync()) as Map;
    try {
      writeWhole(
        moveFile(run, step),
        parseMove(move, (screen['things'] as List).length),
      );
    } on FormatException catch (error) {
      _stop('${error.message}\n\n$newcomerMoves');
    }
    step++;
  }
  final next = await waitForStep(run, step == 0 ? 1 : step);
  final config =
      jsonDecode(File('${run.path}/config.json').readAsStringSync()) as Map;
  final sees = {...?(config['sees'] as Map?)}.cast<String, Object?>();
  stdout.writeln(
    next == null
        ? 'The end. Put the phone away.'
        : '${sees['hears'] == true ? '' : 'Picture: ${run.absolute.path}/${stepPicture(step == 0 ? 1 : step)}\n'}'
              '${screenText(next, sees: sees)}',
  );
}

Never _stop(String why) {
  stderr.writeln(why);
  exit(64);
}

/// "pages" in the settings: a pattern for the class names in lib/, or a JSON
/// file that lists them: {"file": path, "keys": [the maps in it]}.
Set<String> _pageClasses(Map<String, Object?> settings) =>
    switch (settings['pages']) {
      final String pattern => pageClassesIn(Directory('lib'), RegExp(pattern)),
      {'file': final String file, 'keys': final List<Object?> keys} => {
        for (final key in keys)
          ...((jsonDecode(File(file).readAsStringSync()) as Map)[key] as Map)
              .keys
              .cast<String>(),
      },
      _ => const {},
    };

Map<String, Object?> _config(
  Map<String, List<String>> options,
  Map<String, Object?> settings,
) {
  final pages = options['--pages']?.last;
  final from = options['--from']?.last;
  final rest = options.containsKey('--rest');
  if ((pages != null || rest) != (from != null) || (pages != null && rest)) {
    _stop('--from goes with --pages or --rest');
  }
  final words = wordsIn(Directory('lib'));
  List<Object?>? starts;
  List<String>? finished;
  if (from != null) {
    final events = readEvents(File('$from/results.jsonl'));
    if (pages != null) {
      starts = waysTo(events, pages.split(','));
    } else {
      final seen = RunResult(events).classes;
      (:starts, :finished) = restOf(
        events,
        unseen: _pageClasses(settings).difference(seen),
        words: words,
      );
    }
    if (starts.isEmpty) _stop('nothing of ${pages ?? 'the rest'} in $from');
  }
  return {
    if (options['--minutes'] case [..., final value])
      'minutes': num.tryParse(value) ?? _stop('--minutes $value'),
    'repeats': options.containsKey('--repeats'),
    'shots': options.containsKey('--shots'),
    'desktop': options.containsKey('--desktop'),
    'starts': ?starts,
    'finished': ?finished,
    'pageClasses': _pageClasses(settings).toList(),
    'words': words.toList(),
  };
}

/// `flutter test`, started again as long as a press breaks the app and the run
/// still gets further.
Future<void> _withoutPhone(
  Directory out,
  String test,
  Map<String, Object?> config,
) async {
  out.createSync(recursive: true);
  final results = File('${out.path}/results.jsonl');
  if (results.existsSync()) results.deleteSync();
  final shots = Directory('${out.path}/shots');
  if (shots.existsSync()) shots.deleteSync(recursive: true);
  final log = File('${out.path}/flutter.log')..writeAsStringSync('');
  for (var start = 0; start < _maxStarts; start++) {
    final before = readEvents(results).length;
    File(
      '${out.path}/config.json',
    ).writeAsStringSync(jsonEncode({...config, 'resume': start > 0}));
    final hung = await _flutterTest(test, out, results, log);
    final events = readEvents(results);
    if (events.length == before) {
      stderr.writeln('The walk did not start: see ${log.path}');
      exitCode = 1;
      return;
    }
    final last = events.last;
    if (last['event'] == 'report' && last['broken'] != true) return;
    if (openPages(events).isEmpty) return;
    stdout.writeln(
      'A press ${hung ? 'hung' : 'broke'} the app after ${events.length} lines; '
      'going on after it',
    );
  }
}

/// One start. True when it was stopped because nothing happened any more.
Future<bool> _flutterTest(
  String test,
  Directory out,
  File results,
  File log,
) async {
  final process = await Process.start(
    'flutter',
    ['test', '--no-pub', test],
    environment: {'BUTTON_WALK': out.absolute.path},
    runInShell: Platform.isWindows,
  );
  final sink = log.openWrite(mode: FileMode.append);
  final written = [
    for (final output in [process.stdout, process.stderr])
      output.listen(sink.add).asFuture<void>(),
  ];
  int length() => results.existsSync() ? results.lengthSync() : 0;
  // A start after a broken press finds the lines of the ones before it.
  final start = length();
  var size = -1;
  var changed = DateTime.now();
  var hung = false;
  final watch = Timer.periodic(const Duration(seconds: 2), (_) {
    final now = length();
    if (now != size) {
      size = now;
      changed = DateTime.now();
      // Before the first line the app is still being compiled.
    } else if (DateTime.now().difference(changed) >
        (now == start ? _compiling : _silent)) {
      hung = true;
      process.kill(); // flutter ends its test process itself
    }
  });
  await process.exitCode;
  watch.cancel();
  await Future.wait(written);
  await sink.close();
  return hung;
}

/// The app's own words at the time of the run in [folder].
Set<String> _words(String folder) {
  final file = File('$folder/config.json');
  if (!file.existsSync()) return const {};
  final config = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
  return {...?(config['words'] as List<Object?>?)?.cast<String>()};
}

void _report(
  String out,
  Map<String, List<String>> options,
  Map<String, Object?> settings,
) {
  // A run of only the rest is reported together with the run it goes on from.
  final events = [
    if (options.containsKey('--rest'))
      ...readEvents(File('${options['--from']!.last}/results.jsonl')),
    ...readEvents(File('$out/results.jsonl')),
  ];
  if (events.isEmpty) {
    exitCode = 1;
    return;
  }
  final result = RunResult(events);
  final against = options['--against']?.last;
  final text = result.report(
    before: against == null
        ? null
        : RunResult(readEvents(File('$against/results.jsonl'))),
    allPages: _pageClasses(settings),
    // A button that got other words is still known by those of the earlier run.
    words: against == null ? const {} : {..._words(against), ..._words(out)},
  );
  File('$out/report.md').writeAsStringSync(text);
  File('$out/buttons.tsv').writeAsStringSync(result.buttonList());
  File('$out/numbers.json').writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert(result.numbers)}\n',
  );
  stdout.write(text);
}

List<Reviewer> _reviewers(Map<String, List<String>> options) {
  final names = options['--model']?.last ?? 'ollama:gemma4:12b';
  try {
    return [
      for (final name in {...names.split(',')}) Reviewer.of(name.trim()),
    ];
  } on FormatException catch (error) {
    _stop(error.message);
  }
}

Map<String, int>? _questions(
  Map<String, List<String>> options,
  List<Reviewer> reviewers,
) {
  final value = options['--questions']?.last;
  if (value == null) return null;
  final numbers = value.split(',').map(int.tryParse).toList();
  if ((numbers.length != 1 && numbers.length != reviewers.length) ||
      numbers.any((n) => n == null || n < 1)) {
    _stop('--questions $value');
  }
  return {
    for (var i = 0; i < reviewers.length; i++)
      reviewers[i].name: numbers[numbers.length == 1 ? 0 : i]!,
  };
}

Future<RoleBook> _book(Map<String, Object?> settings) async {
  final book = readRoles(
    settings,
    app: Directory.current,
    shared: await packageRoles(),
  );
  if (book.roles.isEmpty) _stop('no roles: see "roles" in button_walk.json');
  return book;
}

/// Exit code 1 when the review did not finish.
Future<void> _roles(
  Directory out,
  Map<String, List<String>> options,
  Map<String, Object?> settings, {
  Directory? against,
}) async {
  final reviewers = _reviewers(options);
  if (reviewers.any((r) => r.uploads) && isPrivate(out)) {
    _stop('${out.path} shows real notes: local models only');
  }
  final report = await reviewRun(
    out,
    book: await _book(settings),
    reviewers: reviewers,
    against: against,
    questionCounts: _questions(options, reviewers),
    shipped: File.fromUri(
      (await packageRoles())!.uri.resolve('../trial/trial.json'),
    ),
  );
  if (report == null) {
    stderr.writeln('No pictures in ${out.path}/shots');
    exitCode = 1;
    return;
  }
  stdout.write(rolesText(report));
  if (report['finished'] != true) exitCode = 1;
}

Future<void> _trial(
  Directory out,
  Map<String, List<String>> options,
  Map<String, Object?> settings,
) async {
  final reviewers = _reviewers(options);
  final roles = await packageRoles();
  final pages = File.fromUri(roles!.uri.resolve('../trial/trial.jsonl'));
  if (!pages.existsSync()) _stop('no ${pages.path}');
  final limitText = options['--pages']?.last;
  final limit = limitText == null ? null : int.tryParse(limitText);
  if (limitText != null && (limit == null || limit < 1)) {
    _stop('--pages must be a positive number');
  }
  final trial = await runTrial(
    out,
    pages: pages,
    book: await _book(settings),
    reviewers: reviewers,
    questionCounts: _questions(options, reviewers),
    all: options.containsKey('--all'),
    pageLimit: limit,
  );
  stdout.write(trialText(trial));
  if (trial['finished'] != true) exitCode = 1;
}

Future<void> _daily(
  Directory runs,
  Map<String, List<String>> options,
  Map<String, Object?> settings,
) async {
  final test = settings['test'] as String?;
  if (test == null) _stop('button_walk.json has no "test"');
  // A wrong --model or no roles stops before the long walk.
  final reviewers = _reviewers(options);
  _questions(options, reviewers);
  await _book(settings);
  final again = options.containsKey('--again');
  final last = dayFolders(runs).lastOrNull;
  if (again && last == null) _stop('no day in ${runs.path}');
  final today = again ? last! : newDayFolder(runs, DateTime.now());
  final before = lastFinished(runs, today);
  if (!again) {
    await _withoutPhone(today, test, {
      ..._config(options, settings),
      'shots': true,
    });
    _report(today.path, options, settings);
  }
  await _roles(today, options, settings, against: before);
  final text = dailyText(today, before);
  File('${today.path}/daily.md').writeAsStringSync(text);
  stdout.write(text);
}
