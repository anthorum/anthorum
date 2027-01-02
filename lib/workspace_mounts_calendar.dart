part of 'workspace_controller.dart';

/// Why a check did not reach an answer.
typedef FailedCheck = ({Object error, StackTrace stack});

extension _WorkspaceMountsCalendar on WorkspaceController {
  Future<FailedCheck?> _checkModuleUpdates({required bool automatic}) async {
    final opened = vault;
    if (opened == null) return null;
    FailedCheck? failed;
    try {
      final modules = await listInstalledModules(opened.storage);
      for (final module in modules.where((m) => m.github != null)) {
        if (vault != opened) return null;
        final path = moduleRecordPath(module.id);
        final due = await changeModuleRecord(opened.storage, path, (record) {
          final last =
              DateTime.tryParse(record['updateAttemptedAt'] as String? ?? '') ??
              module.updateCheckedAt;
          if (automatic &&
              last != null &&
              _now().difference(last) < const Duration(days: 7)) {
            return false;
          }
          record['updateAttemptedAt'] = _now().toIso8601String();
          return true;
        });
        if (!due) continue;
        try {
          final pack = await checkModuleUpdate(await githubClient(), module);
          if (vault != opened) return null;
          final same = await changeModuleRecord(opened.storage, path, (now) {
            if ((now['source'] as Map?)?['github'] != module.github ||
                (now['version'] ?? '0') != module.version) {
              return false;
            }
            now['updateAvailableVersion'] = pack?.version;
            now['updateCheckedAt'] = _now().toIso8601String();
            return true;
          });
          if (!same) continue;
          if (pack == null) {
            moduleUpdates.remove(module.id);
          } else {
            moduleUpdates[module.id] = pack;
          }
        } catch (error, stack) {
          // The next pack may answer; a check nobody asked for stays silent.
          failed ??= (error: error, stack: stack);
        }
      }
      if (vault == opened) notifyListeners();
    } catch (error, stack) {
      // A background check must never block opening a vault.
      failed ??= (error: error, stack: stack);
    }
    return failed;
  }

  Future<T> _withMountLock<T>(String id, Future<T> Function() action) async {
    final previous = _mountOperations[id];
    final done = Completer<void>();
    _mountOperations[id] = done.future;
    try {
      if (previous != null) await previous;
      return await action();
    } finally {
      done.complete();
      if (identical(_mountOperations[id], done.future)) {
        _mountOperations.remove(id);
      }
    }
  }

  Future<void> _pushPending() async {
    final opened = vault!;
    final generation = _vaultGeneration;
    final client = await githubClient();
    final outbox = await githubOutbox;
    final cache = await mountCache;
    for (final mount in List<Mount>.of(mounts.where((m) => m.push))) {
      if (!_owns(opened, generation) || _vaultOpens.isNotEmpty) return;
      await _withMountLock(
        mount.id,
        () => outbox.pushAll(
          client,
          mount,
          File('${cache.path}/${mountCacheName(mount)}/.tylog-mount.json'),
        ),
      );
    }
    if (_owns(opened, generation)) await loadGitHubConflicts();
  }

  Mount? _pushMountFor(String path) {
    final parts = path.split('/');
    if (parts.length < 3 || parts.first != 'ext') return null;
    return mounts
        .where((mount) => mount.id == parts[1] && mount.push)
        .firstOrNull;
  }

  Future<void> _writeSettings(
    Vault opened,
    FutureOr<void> Function(Map<String, dynamic>) transform,
  ) {
    final generation = _vaultGeneration;
    final operation = _settingsWriteTail.then((_) async {
      if (!_owns(opened, generation)) return;
      final settings = await readSettingsMap(
        opened.storage,
        Vault.settingsPath,
      );
      if (settings == null) throw StateError('The box has no settings file');
      final before = jsonEncode(settings);
      if (!_owns(opened, generation)) return;
      await transform(settings);
      if (!_owns(opened, generation)) return;
      final after = jsonEncode(settings);
      // Each write is a moment in which an app that is killed loses the file.
      if (after == before) return;
      await opened.storage.writeText(Vault.settingsPath, after);
    });
    _settingsWriteTail = operation.then<void>((_) {}, onError: (_, _) {});
    return operation;
  }

  /// Changes the list in the file, which a sync may have replaced since the
  /// last reload. A damaged file throws and stays as it is.
  Future<void> _writeMounts(List<Mount> Function(List<Mount>) change) async {
    final opened = vault;
    if (opened == null) throw StateError('No box is open');
    await inSettingsTurn(opened.storage, mountsSettingsPath, (path) async {
      final updated = change(await readMounts(opened.storage, path));
      await opened.storage.createDirectory('_system/settings');
      await opened.storage.writeText(path, encodeMounts(updated));
    });
    await reloadMounts();
  }

  Future<void> _reloadMounts({bool rescan = true}) async {
    final opened = vault;
    final generation = _vaultGeneration;
    if (opened == null) return;
    final storage = opened.storage as CompositeVaultStorage;
    final loadGeneration = ++_mountLoadGeneration;
    shareSpace = await readShareSpace(storage);
    await reloadGroupRole();
    if (groupAsksWho) onGroupChanged?.call();
    try {
      final path = await settingsPathFor(storage, mountsSettingsPath);
      final loaded = await readMounts(storage, path);
      final paths = <String, String>{};
      final unavailable = <String>[];
      for (final mount in loaded) {
        try {
          final String? root;
          if (isProjectVault(mount)) {
            // Each device has it somewhere else, or not at all.
            final folder = await projectVaultFolder?.call(mount.id);
            if (folder != null) paths[mount.id] = folder;
            continue;
          } else if (mount.source.kind == 'folder') {
            root = mount.source.path;
          } else if (mount.source.kind == 'github') {
            root = '${(await mountCache).path}/${mountCacheName(mount)}';
          } else {
            root = null;
          }
          if (root == null ||
              !await Directory(
                root,
              ).exists().timeout(const Duration(seconds: 2))) {
            unavailable.add(mount.name);
          } else {
            await Directory(
              root,
            ).list().isEmpty.timeout(const Duration(seconds: 2));
            if (mount.source.extra['botVault'] == true) {
              await checkBotManifest(root);
            }
            paths[mount.id] = root;
          }
        } catch (error) {
          unavailable.add(
            mount.source.extra['botVault'] == true
                ? failedLine(mount.name, error)
                : mount.name,
          );
        }
      }
      if (!_owns(opened, generation) ||
          loadGeneration != _mountLoadGeneration) {
        return;
      }
      mounts = loaded;
      _mountPaths = paths;
      storage.replaceMounts(
        {
          for (final e in paths.entries)
            e.key: LocalVaultStorage(Directory(e.value)),
        },
        writableMounts: {
          for (final mount in loaded)
            if (mount.push) mount.id,
        },
      );
      _mountWarning = unavailable.isEmpty
          ? null
          : 'Unavailable extensions: ${unavailable.join(', ')}';
      if (rescan) await _scan(opened, generation: generation);
      if (_owns(opened, generation)) {
        await loadGitHubConflicts();
        if (_mountWarning != null) status = _mountWarning!;
      }
    } catch (error) {
      if (!_owns(opened, generation) ||
          loadGeneration != _mountLoadGeneration) {
        return;
      }
      _mountWarning = failedLine('Could not read extensions', error);
      status = _mountWarning!;
    }
    if (_owns(opened, generation)) notifyListeners();
  }

  /// The list as saved: with a [before], only what [feeds] changed in it.
  Future<List<Object?>> _writeSharedCalendars(
    Vault opened,
    List<Object?> feeds,
    List<Object?>? before,
  ) => inSettingsTurn(opened.storage, WorkspaceController.calendarsSyncPath, (
    path,
  ) async {
    // A damaged file throws: this device shows its own list then, and
    // saving that would replace the calendars of every device.
    final all = await readSettingsMap(opened.storage, path) ?? {};
    final now = all['feeds'];
    final saved = before != null && now is List
        ? _changedFeeds(now, before, feeds)
        : feeds;
    await opened.storage.writeText(
      path,
      const JsonEncoder.withIndent('  ').convert({...all, 'feeds': saved}),
    );
    return saved;
  });

  /// [now] with what the person changed between [before] and [after].
  static List<Object?> _changedFeeds(
    List<Object?> now,
    List<Object?> before,
    List<Object?> after,
  ) {
    if (jsonEncode(now) == jsonEncode(before)) return after;
    Object? id(Object? feed) => feed is Map ? feed['id'] : null;
    final old = {for (final feed in before) id(feed): jsonEncode(feed)};
    final mine = {for (final feed in after) id(feed): feed};
    final here = {for (final feed in now) id(feed)};
    bool changed(Object? feed) => old[id(feed)] != jsonEncode(feed);
    return [
      for (final feed in now)
        if (mine[id(feed)] case final own? when changed(own))
          own
        else if (mine.containsKey(id(feed)) || !old.containsKey(id(feed)))
          feed,
      for (final feed in after)
        if (!here.contains(id(feed)) && changed(feed)) feed,
    ];
  }

  /// Own events and dated tasks, without what became private since the scan.
  Future<String> _ownCalendar(Vault opened, VaultIndex current) async {
    final storage = opened.storage;
    return exportIcsCalendarNow(
      current,
      now: _now(),
      feedPaths: {for (final event in feedEvents) event.path},
      synonyms: await loadTagSynonyms(storage),
      read: (path) async {
        // What was typed counts before it is saved.
        if (path == note && dirty) return source;
        try {
          return utf8.decode(
            await storage.readBytes(path),
            allowMalformed: true,
          );
        } catch (_) {
          if (!await storage.exists(path)) return null;
          throw StateError('A page could not be read');
        }
      },
    );
  }

  Future<bool> _setCalendarLink(bool on, {bool forget = false}) {
    var clean = true;
    final operation = _calendarLinkTail.then((_) async {
      final opened = vault;
      final generation = _vaultGeneration;
      final config = cloud;
      final current = index;
      if (opened == null || (calendarLink != null) == on) return;
      if (!on && forget) {
        await _saveCalendarLink(opened, null);
        if (!_owns(opened, generation)) return;
        calendarLink = null;
        calendarLinkError = null;
        notifyListeners();
        return;
      }
      if (config == null || !CalendarLinkServer.canUse(config)) {
        throw StateError('Connect Nextcloud first');
      }
      final server = CalendarLinkServer(config);
      if (on) {
        if (current == null) throw StateError('Notes are still loading');
        final ics = await _ownCalendar(opened, current);
        if (!_owns(opened, generation)) throw StateError('The box closed');
        final link = (await server.create(ics)).sent(_calendarDigest(ics));
        try {
          if (!_owns(opened, generation)) throw StateError('The box closed');
          await _saveCalendarLink(opened, link);
          if (!_owns(opened, generation)) throw StateError('The box closed');
        } catch (_) {
          // A link this device can't remember could never be switched off.
          await server.remove(link);
          rethrow;
        }
        calendarLink = link;
      } else {
        clean = await server.remove(calendarLink!);
        if (!_owns(opened, generation)) return;
        await _saveCalendarLink(opened, null);
        calendarLink = null;
      }
      calendarLinkError = null;
      notifyListeners();
    });
    _calendarLinkTail = operation.then<void>((_) {}, onError: (_, _) {});
    return operation.then((_) => clean);
  }

  Future<void> _saveCalendarLink(Vault opened, CalendarLink? link) =>
      _writeSettings(opened, (settings) {
        if (link == null) {
          settings.remove('calendarLink');
        } else {
          settings['calendarLink'] = link.toJson();
        }
      });

  String _calendarDigest(String ics) =>
      sha256.convert(utf8.encode(ics)).toString();

  /// Sends a changed calendar a little later, so a run of edits is one upload.
  void _queueCalendarLink() {
    if (calendarLink == null || _disposed) return;
    _calendarLinkTimer?.cancel();
    _calendarLinkTimer = Timer(calendarLinkDelay, () {
      _calendarLinkTail = _calendarLinkTail.then((_) => _sendCalendar());
    });
  }

  Future<void> _sendCalendar() async {
    final opened = vault;
    final generation = _vaultGeneration;
    final config = cloud;
    final current = index;
    final link = calendarLink;
    if (opened == null || current == null || link == null) return;
    String? failed;
    try {
      if (config == null || !CalendarLinkServer.canUse(config)) {
        throw StateError('Nextcloud is not connected');
      }
      final ics = await _ownCalendar(opened, current);
      if (!_owns(opened, generation)) return;
      final digest = _calendarDigest(ics);
      if (digest != link.digest) {
        await CalendarLinkServer(config).update(link, ics);
        if (!_owns(opened, generation)) return;
        final sent = link.sent(digest);
        await _saveCalendarLink(opened, sent);
        if (!_owns(opened, generation)) return;
        calendarLink = sent;
      }
    } catch (error) {
      failed = calendarLinkReason(error);
    }
    if (!_owns(opened, generation) || calendarLinkError == failed) return;
    calendarLinkError = failed;
    notifyListeners();
  }

  Future<List<Map<String, dynamic>>?> _readSharedCalendars(Vault opened) async {
    try {
      final path = await settingsPathFor(
        opened.storage,
        WorkspaceController.calendarsSyncPath,
      );
      final json = await _WorkspaceVaultOpen._again(
        () => readSettingsMap(opened.storage, path, now: true),
      );
      _calendarsDamaged = false;
      if (json == null || json['feeds'] is! List) return null;
      return _calendarFeeds({'feeds': json['feeds']});
    } on UnreadableSettings {
      _calendarsDamaged = true;
      return null;
    } // A read that fails stops the refresh: the cached events stay.
  }

  Future<void> _refreshCalendarFeeds(bool force) async {
    final opened = vault;
    final generation = _vaultGeneration;
    if (opened == null) return;
    try {
      final savesBefore = _calendarSavesDone;
      final settings =
          await readSettingsMap(opened.storage, Vault.settingsPath) ?? {};
      if (!_owns(opened, generation)) return;
      calendarLink ??= CalendarLink.fromJson(settings['calendarLink']);
      var config = Map<String, dynamic>.from(
        settings['calendars'] as Map? ?? {},
      );
      // The synced list wins. Without one this device uses its own (or the
      // old two-feed settings) and publishes only when the user saves: an
      // automatic publish could race the first sync and overwrite another
      // device's list.
      final feeds =
          await _readSharedCalendars(opened) ?? _calendarFeeds(config);
      config = {...config, 'feeds': feeds};
      if (!_owns(opened, generation)) return;
      // Saved while this read it: that list is newer. Its own refresh follows.
      if (savesBefore != _calendarSavesDone) return;
      _calendarsUnread = false;
      _calendars = config;
      final previous = <String, dynamic>{
        for (final feed in feeds)
          if ((config['cache'] as Map?)?[feed['id']] != null)
            feed['id'] as String: (config['cache'] as Map)[feed['id']],
      };
      // Event ids stay stable: the migrated IADE feeds ('classes', 'lab')
      // keep their original ids; every other ICS feed prefixes its own id,
      // so two calendars can never collide (event notes are keyed by id).
      // One `now` for all, or a repeat's window could move between two reads.
      final now = _now();
      List<FeedEvent> parse(Map<String, dynamic> feed, String body) =>
          feed['kind'] == 'iade-timetable'
          ? parseTimetable(
              body,
              group: feed['group'] as String? ?? '',
              programme: feed['programme'] as String? ?? '',
              degree: feed['degree'] as String? ?? '',
            )
          : parseIcsCalendar(
              body,
              idPrefix: feed['id'] == 'lab' ? '' : '${feed['id']}:',
              now: now,
            );

      final cached = <FeedEvent>[];
      for (final feed in feeds) {
        final entry = previous[feed['id']] as Map?;
        if (entry?['body'] is String) {
          try {
            cached.addAll(parse(feed, entry!['body'] as String));
          } catch (_) {}
        }
      }
      feedEvents = cached;
      _publishCalendar(index);
      notifyListeners();
      final events = <FeedEvent>[];
      for (final feed in feeds) {
        final key = feed['id'] as String;
        final old = previous[key] as Map?;
        final url = (feed['url'] as String? ?? '').trim();
        if (!isValidFeedUrl(url) || url.isEmpty) continue;
        final fetched = DateTime.tryParse(old?['fetched'] as String? ?? '');
        final hours = (feed['hours'] as num?)?.toInt() ?? 6;
        if (force ||
            old?['url'] != url ||
            fetched == null ||
            _now().difference(fetched) >= Duration(hours: hours)) {
          try {
            final body = await fetchFeed(url);
            final next = parse(feed, body);
            if (!_owns(opened, generation)) return;
            final byId = {for (final e in next) e.id: e};
            // Without a body the last fetch failed: there is nothing to compare.
            if (old?['body'] case final String body when old!['url'] == url) {
              for (final before in parse(feed, body)) {
                final after = byId[before.id];
                final status = after == null
                    ? 'cancelled'
                    : jsonEncode(before.properties) !=
                              jsonEncode(after.properties) ||
                          before.title != after.title
                    ? 'changed'
                    : null;
                if (status != null &&
                    await opened.storage.exists(before.path)) {
                  if (!_owns(opened, generation)) return;
                  final marked = await mutateNote(
                    before.path,
                    (source) =>
                        replaceNoteProperty(source, 'source_status', status),
                    program: 'calendar',
                  );
                  if (!_owns(opened, generation)) return;
                  // Not saved, or saved and typed on since: the file knows.
                  if (!marked) {
                    final there = await opened.storage.readText(before.path);
                    if (replaceNoteProperty(there, 'source_status', status) !=
                        there) {
                      throw StateError('${before.path} was not saved');
                    }
                    if (!_owns(opened, generation)) return;
                  }
                }
              }
            }
            // After the marks: when one fails, the next refresh still sees
            // what changed and marks it then.
            previous[key] = {
              'url': url,
              'body': body,
              'fetched': _now().toIso8601String(),
            };
          } catch (error, stack) {
            unawaited(
              AppLog.instance?.record('refresh a calendar', error, stack),
            );
            previous[key] = {
              // Kept only for the same address: the events of another one are not
              // cancelled because this one does not have them.
              if ((previous[key] as Map?)?['url'] == url)
                ...previous[key] as Map,
              'url': url,
              // The page is tried again with the next refresh, not hours later.
              if (error is StateError) 'fetched': null,
              'error': error is FormatException
                  ? 'The link gives no calendar.'
                  : error is StateError
                  ? 'A page of a changed event could not be saved.'
                  : errorCause(error) ?? 'It could not be refreshed.',
            };
          }
        }
        final entry = previous[key] as Map?;
        if (entry?['body'] is String) {
          try {
            events.addAll(parse(feed, entry!['body'] as String));
          } catch (_) {}
        }
      }
      if (!_owns(opened, generation)) return;
      config['cache'] = previous;
      await _writeSettings(opened, (settings) {
        settings['calendars'] = {
          ...?settings['calendars'] as Map?,
          'cache': previous,
        };
      });
      if (!_owns(opened, generation)) return;
      feedEvents = events;
      _calendars = savesBefore == _calendarSavesDone
          ? config
          : {...config, 'feeds': _calendars['feeds']};
      _publishCalendar(index);
      notifyListeners();
    } catch (error, stack) {
      // A broken cache must not prevent opening the vault.
      unawaited(AppLog.instance?.record('refresh the calendars', error, stack));
    }
  }

  List<Map<String, dynamic>> _calendarFeeds(Map<String, dynamic> config) {
    final raw = config['feeds'];
    if (raw is List) {
      return [
        for (final value in raw)
          if (value is Map) Map<String, dynamic>.from(value),
      ];
    }
    final cache = config['cache'] is Map
        ? Map<String, dynamic>.from(config['cache'] as Map)
        : <String, dynamic>{};
    Map<String, dynamic>? legacy(String id, String kind, String name) {
      // A saved URL wins even when blank (the feed was turned off); only a
      // vault that never saved one falls back to the URL in the feed cache.
      final url = config.containsKey('${id}Url')
          ? config['${id}Url']?.toString().trim() ?? ''
          : (cache[id] as Map?)?['url']?.toString().trim() ?? '';
      if (url.isEmpty) return null;
      return {
        'id': id,
        'kind': kind,
        'name': name,
        'url': url,
        'hours': (config['${id}Hours'] as num?)?.toInt() ?? 6,
        if (id == 'classes') ...{
          'group': config['group']?.toString() ?? '',
          'programme': config['programme']?.toString() ?? '',
          'degree': config['degree']?.toString() ?? '',
        },
      };
    }

    final migrated = [
      legacy('classes', 'iade-timetable', 'IADE classes'),
      legacy('lab', 'ics', 'IADE lab schedule'),
    ].whereType<Map<String, dynamic>>().toList();
    return migrated;
  }
}
