import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';

import '../article_jobs.dart';
import '../calendar_feeds.dart';
import '../controlled_editor.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/ds/snack.dart';
import '../screenshot_import.dart';
import '../vault.dart';
import '../widgets/library_add_dialogs.dart';
import 'home_flow.dart';

/// What [LibraryAddFlow] needs from the home screen besides [HomeHost].
abstract interface class LibraryAddHost implements HomeHost {
  void loadSource(String source);

  void processingJobWritten(Vault currentVault, String path);

  void showPageQueued();

  String? get webSaver;
}

/// What the floating button of Library adds, where no other screen does it.
class LibraryAddFlow extends HomeFlow<LibraryAddHost> {
  LibraryAddFlow(super.home);

  /// Articles > Save link: queued for the article worker, like a shared link.
  Future<void> saveLink() async {
    final v = vault;
    if (v == null) return;
    final text = await askArticleLink(context);
    if (text == null || !context.mounted || !identical(vault, v)) return;
    final article = SharedArticle.parse(text);
    if (article == null) {
      showSnack(context, 'That is not a web link');
      return;
    }
    try {
      if (await v.storage.exists(article.path)) {
        if (context.mounted) showSnack(context, 'This link is saved already');
        return;
      }
      await article.enqueue(v.storage, device: home.webSaver);
      home.processingJobWritten(v, article.path);
      if (context.mounted) home.showPageQueued();
    } catch (error, stack) {
      failed('save the link', error, stack);
    }
  }

  /// Tasks > New task: a task line at the end of today's page.
  Future<void> newTask() async {
    final v = vault;
    if (v == null) return;
    final text = await askNewTask(context);
    if (text == null || !context.mounted || !identical(vault, v)) return;
    try {
      final day = await workspace.ensureTodayNote();
      final id = await v.nextTaskId(
        text,
        knownIds: index?.tasks.map((task) => task.id).toSet(),
      );
      if (!context.mounted || !identical(vault, v)) return;
      String apply(String current) {
        final gap = current.isEmpty || current.endsWith('\n') ? '' : '\n';
        return '$current$gap${taskSnippet(id: id, text: text)}\n';
      }

      if (note == day) {
        home.loadSource(apply(currentSource()));
        if (!await save()) throw StateError('today\'s page was not saved');
      } else if (await v.storage.exists(day)) {
        if (!await workspace.mutateNote(day, apply)) {
          throw StateError('the vault changed');
        }
      } else {
        // Nothing was written today yet: the page starts with this task.
        await v.storage.createDirectory(day.substring(0, day.lastIndexOf('/')));
        final page = apply(emptyDailyTemplate(day)!);
        await v.storage.writeText(day, page);
        await workspace.persistCreatedNote(day);
        workspace.showWrittenTasks(day, page);
      }
      unawaited(workspace.refreshIndex(updateStatus: false, always: true));
      if (context.mounted) showSnack(context, 'Task added to today\'s page');
    } catch (error, stack) {
      failed('add the task', error, stack);
    }
  }

  /// Calendar > New event: an event page of its own, starting on [day].
  Future<void> newEvent(DateTime day) async {
    final v = vault;
    if (v == null) return;
    final event = await askNewEvent(context, day: day);
    if (event == null || !context.mounted || !identical(vault, v)) return;
    try {
      await workspace.createPage(
        event.title,
        kind: 'event',
        event: FeedEvent(
          'event-${DateTime.now().microsecondsSinceEpoch}',
          event.title,
          isoDay(event.day),
          const {'event_type': kOwnEventType},
        ),
      );
      unawaited(workspace.refreshIndex(updateStatus: false, always: true));
      if (context.mounted) {
        showSnack(context, 'Event added on ${humanDate(event.day)}');
      }
    } catch (error, stack) {
      failed('add the event', error, stack);
    }
  }

  /// Screenshots > Import: each picture becomes a screenshot of the day the
  /// file was made. The same picture twice stays one screenshot.
  Future<void> importScreenshots() async {
    final v = vault;
    if (v == null) return;
    final picked = await FilePicker.pickFiles(type: FileType.image);
    if (picked.isEmpty || !context.mounted || !identical(vault, v)) return;
    var added = 0, known = 0, refused = 0;
    try {
      for (final file in picked) {
        final dot = file.name.lastIndexOf('.');
        final extension = dot < 0
            ? ''
            : file.name.substring(dot + 1).toLowerCase();
        if (!const {'png', 'jpg', 'jpeg', 'webp'}.contains(extension)) {
          refused++;
          continue;
        }
        final bytes = await file.readAsBytes();
        final path = file.path;
        final made = path == null
            ? DateTime.now()
            : await File(path).lastModified();
        if (!identical(vault, v)) return;
        final saved = await saveScreenshot(
          workspace,
          v.storage,
          bytes: bytes,
          extension: extension,
          title: file.name.substring(0, dot),
          day: isoDay(made),
        );
        saved ? added++ : known++;
      }
    } catch (error, stack) {
      failed('import the file', error, stack);
      return;
    } finally {
      if (added > 0) {
        unawaited(workspace.refreshIndex(updateStatus: false, always: true));
      }
    }
    if (!context.mounted) return;
    showSnack(
      context,
      [
        'Imported $added',
        if (known > 0) '$known already here',
        if (refused > 0) '$refused not a PNG, JPEG or WebP picture',
      ].join(' · '),
    );
  }
}
