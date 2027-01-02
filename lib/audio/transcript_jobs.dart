import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:anthorum_core/storage.dart';

/// Queue for a local transcription worker. Same shape as article jobs
/// (`lib/article_jobs.dart`): one JSON file per audio file under the synced
/// `_system/` prefix, so a worker on another machine can claim it. Contract:
/// docs/audio-transcription.md.
String transcriptJobPath(String audioPath) =>
    '_system/jobs/transcripts/${sha1.convert(utf8.encode(audioPath))}.json';

/// Null for a job that is not there or is damaged, and for one that can't be
/// read now; with [toWrite] that throws, as a new job would take its place.
Future<Map<String, Object?>?> _readJob(
  VaultStorage storage,
  String path, {
  bool toWrite = false,
}) async {
  try {
    if (!await storage.exists(path)) return null;
    final data = jsonDecode(await storage.readText(path));
    return data is Map ? data.cast<String, Object?>() : null;
  } on FormatException {
    return null;
  } on Object {
    if (toWrite) rethrow;
    return null;
  }
}

Future<String?> transcriptJobStatus(
  VaultStorage storage,
  String audioPath,
) async =>
    (await _readJob(storage, transcriptJobPath(audioPath)))?['status']
        as String?;

/// ISO code the worker detected when it transcribed [audioPath], if any.
Future<String?> transcriptJobLang(
  VaultStorage storage,
  String audioPath,
) async =>
    (await _readJob(storage, transcriptJobPath(audioPath)))?['lang'] as String?;

/// Languages detected in the transcript, with support for older single-language jobs.
Future<List<String>> transcriptJobLangs(
  VaultStorage storage,
  String audioPath,
) async {
  final job = await _readJob(storage, transcriptJobPath(audioPath));
  final langs = job?['langs'];
  if (langs is List) return langs.whereType<String>().toList();
  final lang = job?['lang'];
  return lang is String ? [lang] : [];
}

/// One job per (audio, target language); see docs/audio-transcription.md.
String translationJobPath(String audioPath, String target) =>
    '_system/jobs/translations/${sha1.convert(utf8.encode('$audioPath\n$target'))}.json';

/// Screenshot translations use the note path as the key and store `lang` here.
Future<Map<String, Object?>?> readTranslationJob(
  VaultStorage storage,
  String sourcePath,
  String target,
) => _readJob(storage, translationJobPath(sourcePath, target));

/// Same key and payload as the worker's screenshot sweep, including old notes.
/// [retryDone] asks again after the translation was removed from the note.
Future<void> enqueueScreenshotTranslation(
  VaultStorage storage, {
  required String notePath,
  required String target,
  required String sourceLang,
  DateTime? now,
  bool retryDone = false,
}) async {
  final previous = await _readJob(
    storage,
    translationJobPath(notePath, target),
    toWrite: true,
  );
  final status = previous?['status'];
  if (status != null &&
      status != 'failed' &&
      !(retryDone && status == 'done')) {
    return;
  }
  final job = {
    ...?previous,
    'note': notePath,
    'target': target,
    'lang': sourceLang,
    'screenshot': true,
    'requested_at': (now ?? DateTime.now()).toUtc().toIso8601String(),
    'status': 'queued',
  };
  // Keep worker line provenance for merging user edits, but make this manual.
  for (final key in [
    'auto',
    'error',
    'finished_at',
    'processing_at',
    'started_at',
  ]) {
    job.remove(key);
  }
  await storage.createDirectory('_system/jobs/translations');
  await storage.writeText(
    translationJobPath(notePath, target),
    jsonEncode(job),
  );
}

Future<String?> translationJobStatus(
  VaultStorage storage,
  String audioPath,
  String target,
) async =>
    (await _readJob(storage, translationJobPath(audioPath, target)))?['status']
        as String?;

/// Same re-request rule as [enqueueTranscript]: only a failed job re-queues.
Future<void> enqueueTranslation(
  VaultStorage storage, {
  required String audioPath,
  required String notePath,
  required String target,
  required String sourceLang,
  List<String> sourceLangs = const [],
  DateTime? now,
}) async {
  final job = await _readJob(
    storage,
    translationJobPath(audioPath, target),
    toWrite: true,
  );
  final status = job?['status'];
  if (status != null && status != 'failed') return;
  await storage.createDirectory('_system/jobs/translations');
  await storage.writeText(
    translationJobPath(audioPath, target),
    jsonEncode({
      'audio': audioPath,
      'note': notePath,
      'target': target,
      'source_lang': sourceLang,
      if (sourceLangs.isNotEmpty) 'source_langs': sourceLangs,
      'requested_at': (now ?? DateTime.now()).toUtc().toIso8601String(),
      'status': 'queued',
    }),
  );
}

/// Re-requesting never resets a claimed or finished job; only a failed one is
/// queued again. [retryDone] also re-queues a finished job for Re-process or a
/// transcript that came back empty. Only the job is written; note edits and
/// worker sidecars stay intact.
Future<void> enqueueTranscript(
  VaultStorage storage, {
  required String audioPath,
  required String notePath,
  DateTime? now,
  bool retryDone = false,
}) async {
  final job = await _readJob(
    storage,
    transcriptJobPath(audioPath),
    toWrite: true,
  );
  final status = job?['status'];
  if (status != null &&
      status != 'failed' &&
      !(retryDone && status == 'done')) {
    return;
  }
  await storage.createDirectory('_system/jobs/transcripts');
  await storage.writeText(
    transcriptJobPath(audioPath),
    jsonEncode({
      'audio': audioPath,
      'note': notePath,
      'requested_at': (now ?? DateTime.now()).toUtc().toIso8601String(),
      'status': 'queued',
    }),
  );
}
