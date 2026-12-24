part of '../app_mobile.dart';

/// What the floating button of Library adds, where no other screen does it.
extension _LibraryAddFlow on _HomeScreenState {
  /// Articles > Save link: queued for the article worker, like a shared link.
  Future<void> _saveLink() async {
    final v = vault;
    if (v == null) return;
    final text = await askArticleLink(context);
    if (text == null || !mounted || !identical(vault, v)) return;
    final article = SharedArticle.parse(text);
    if (article == null) {
      showSnack(context, 'That is not a web link');
      return;
    }
    try {
      if (await v.storage.exists(article.path)) {
        if (mounted) showSnack(context, 'This link is saved already');
        return;
      }
      await article.enqueue(v.storage, device: _webSaver);
      _processingJobWritten(v, article.path);
      if (mounted) _showPageQueued();
    } catch (error) {
      if (mounted) showSnack(context, 'Could not save link: $error');
    }
  }

  /// Tasks > New task: a task line at the end of today's page.
  Future<void> _newTask() async {
    final v = vault;
    if (v == null) return;
    final text = await askNewTask(context);
    if (text == null || !mounted || !identical(vault, v)) return;
    try {
      final day = await workspace.ensureTodayNote();
      final id = await v.nextTaskId(
        text,
        knownIds: index?.tasks.map((task) => task.id).toSet(),
      );
      if (!mounted || !identical(vault, v)) return;
      String apply(String current) {
        final gap = current.isEmpty || current.endsWith('\n') ? '' : '\n';
        return '$current$gap${taskSnippet(id: id, text: text)}\n';
      }

      if (note == day) {
        _loadSource(apply(_currentSource()));
        if (!await _save()) throw StateError('today\'s page was not saved');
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
      if (mounted) showSnack(context, 'Task added to today\'s page');
    } catch (error) {
      if (mounted) showSnack(context, 'Could not add task: $error');
    }
  }

  /// Calendar > New event: an event page of its own, starting on [day].
  Future<void> _newEvent(DateTime day) async {
    final v = vault;
    if (v == null) return;
    final event = await askNewEvent(context, day: day);
    if (event == null || !mounted || !identical(vault, v)) return;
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
      if (mounted) {
        showSnack(context, 'Event added on ${humanDate(event.day)}');
      }
    } catch (error) {
      if (mounted) showSnack(context, 'Could not add event: $error');
    }
  }

  /// Screenshots > Import: each picture becomes a screenshot of the day the
  /// file was made. The same picture twice stays one screenshot.
  Future<void> _importScreenshots() async {
    final v = vault;
    if (v == null) return;
    final picked = await FilePicker.pickFiles(type: FileType.image);
    if (picked.isEmpty || !mounted || !identical(vault, v)) return;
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
    } catch (error) {
      if (mounted) showSnack(context, 'Could not import: $error');
      return;
    } finally {
      if (added > 0) {
        unawaited(workspace.refreshIndex(updateStatus: false, always: true));
      }
    }
    if (!mounted) return;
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
