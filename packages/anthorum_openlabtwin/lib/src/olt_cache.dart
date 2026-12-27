import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart' show corruptCopyOf;
import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/storage.dart' show writeFileAtomic;
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path_provider/path_provider.dart';

import 'lab_results.dart';
import 'olt_client.dart';

// shortcut: first occurrence only (rrule/exdates ignored), expand when
// recurring bookings matter.
List<CalendarItem> oltCalendarOnDay(Map<String, List> cache, String day) {
  DateTime? localDate(Object? value) => DateTime.tryParse('$value')?.toLocal();
  String time(DateTime? value) => value == null
      ? ''
      : '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';
  String localDay(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

  final places = {
    for (final row in cache['places'] ?? const [])
      '${row['id']}': '${row['name']}',
  };
  final result = <CalendarItem>[];
  for (final row in cache['activities'] ?? const []) {
    final start = localDate(row['starts_at']);
    if (row['status'] != 'approved' ||
        start == null ||
        localDay(start) != day) {
      continue;
    }
    final names = (row['place_ids'] as List? ?? const [])
        .map((value) => places['$value'])
        .whereType<String>()
        .join(', ');
    result.add(
      CalendarItem(
        date: day,
        start: time(start),
        end: time(localDate(row['ends_at'])),
        detail: names.isNotEmpty ? names : row['location_text']?.toString(),
        kind: CalendarItemKind.dateRef,
        title: '${row['title'] ?? ''}',
        notePath: 'olt:activities/${row['id']}',
        source: 'openlabtwin',
      ),
    );
  }
  return result;
}

Future<Directory> oltCacheDirectory() async =>
    Directory('${(await getApplicationSupportDirectory()).path}/olt');

Future<void> syncOltCache(OltClient client, Directory dir) async {
  final signOuts = client.signOuts.value;
  await dir.create(recursive: true);
  final today = DateTime.now().subtract(const Duration(days: 7));
  final from = DateTime(today.year, today.month, today.day).toUtc();
  final tables = <String, String>{
    'activities':
        'select=id,title,layer,kind,place_ids,location_text,starts_at,ends_at,status,requester_display&starts_at=gte.${Uri.encodeQueryComponent(from.toIso8601String())}',
    'ideas':
        'select=id,body,status,created_at,ai_title,ai_summary&status=eq.new',
    'places': 'select=id,name,kind,code,parent_id,tier',
  };
  final fetched = <String, dynamic>{};
  for (final entry in tables.entries) {
    final order = switch (entry.key) {
      _ => 'id',
    };
    const limit = 1000;
    final rows = <dynamic>[];
    while (true) {
      final page =
          await client.get(
                entry.key,
                '${entry.value}&order=$order&limit=$limit&offset=${rows.length}',
              )
              as List;
      rows.addAll(page);
      if (page.length < limit) break;
    }
    fetched[entry.key] = rows;
  }
  for (final entry in fetched.entries) {
    // Signed out meanwhile: keep nothing of the answers.
    if (client.signOuts.value != signOuts) break;
    await _writeJson(dir, entry.key, entry.value);
  }
  if (client.signOuts.value != signOuts) {
    // A write can have ended after the sign-out deleted its file.
    await _dropRows(dir);
    throw OltSignInNeeded();
  }
}

Future<void> _dropRows(Directory dir) async {
  for (final name in [..._oltTables, 'meta']) {
    final file = File('${dir.path}/$name.json');
    try {
      if (await file.exists()) await file.delete();
    } on PathNotFoundException {
      // A sign-out and a refresh it stopped both clear up.
    }
  }
}

Future<void> _writeJson(Directory dir, String name, Object? value) =>
    writeFileAtomic(
      File('${dir.path}/$name.json'),
      utf8.encode(jsonEncode(value)),
    );

/// Signs out and deletes the rows kept on this device: bookings and ideas
/// carry names of other people. What the person already decided stays (ids
/// only), so nothing they answered comes back at the next sign-in.
Future<void> signOutOfOlt(OltClient client, Directory dir) async {
  await client.signOut();
  await _dropRows(dir);
}

const _oltTables = ['activities', 'ideas', 'places'];

/// The rows kept on this device. A damaged file counts as no rows: the next
/// refresh fetches them again.
Future<Map<String, List>> loadOltCache(Directory dir) async {
  final result = <String, List>{};
  for (final table in _oltTables) {
    final file = File('${dir.path}/$table.json');
    if (!await file.exists()) continue;
    try {
      final rows = jsonDecode(await file.readAsString());
      if (rows is List) result[table] = rows;
    } catch (error) {
      debugPrint('OpenLabTwin: $table.json is fetched again: $error');
    }
  }
  return result;
}

class OltCacheMeta {
  const OltCacheMeta({this.lastSuccess, this.failedAt, this.error});
  final DateTime? lastSuccess;
  final DateTime? failedAt;
  final String? error;
}

Future<OltCacheMeta> loadOltCacheMeta(Directory dir) async {
  final file = File('${dir.path}/meta.json');
  if (!await file.exists()) return const OltCacheMeta();
  try {
    final data = jsonDecode(await file.readAsString()) as Map;
    return OltCacheMeta(
      lastSuccess: DateTime.tryParse('${data['lastSuccess']}'),
      failedAt: DateTime.tryParse('${data['failedAt']}'),
      error: data['error'] as String?,
    );
  } catch (_) {
    return const OltCacheMeta();
  }
}

Future<void> _writeOltMeta(Directory dir, OltCacheMeta meta) async {
  await _writeJson(dir, 'meta', {
    'lastSuccess': meta.lastSuccess?.toIso8601String(),
    'failedAt': meta.failedAt?.toIso8601String(),
    'error': meta.error,
  });
}

Future<({Map<String, List> cache, OltCacheMeta meta, bool signedOut})>
refreshOltCache(OltClient client, Directory dir) async {
  var cache = await loadOltCache(dir);
  var meta = await loadOltCacheMeta(dir);
  if (!openLabTwinOn.value || await client.session == null) {
    return (cache: cache, meta: meta, signedOut: true);
  }
  final signOuts = client.signOuts.value;
  var signedOut = false;
  try {
    await syncOltCache(client, dir);
    cache = await loadOltCache(dir);
    meta = OltCacheMeta(lastSuccess: DateTime.now());
  } catch (error) {
    // Signing out deleted the rows: a refresh under way writes nothing back.
    if (client.signOuts.value != signOuts) {
      return (cache: await loadOltCache(dir), meta: meta, signedOut: true);
    }
    signedOut = error is OltSignInNeeded;
    meta = OltCacheMeta(
      lastSuccess: meta.lastSuccess,
      failedAt: DateTime.now(),
      error: oltErrorText(error),
    );
  }
  await _writeOltMeta(dir, meta);
  if (client.signOuts.value != signOuts) {
    await _dropRows(dir);
    return (
      cache: const <String, List>{},
      meta: const OltCacheMeta(),
      signedOut: true,
    );
  }
  return (cache: cache, meta: meta, signedOut: signedOut);
}

String formatOltTime(DateTime time) {
  final local = time.toLocal();
  return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')} ${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}

Future<Set<String>> readDecidedOltIds(Directory dir) async {
  final file = File('${dir.path}/decided.json');
  if (!await file.exists()) return <String>{};
  try {
    return (jsonDecode(await file.readAsString()) as List)
        .cast<String>()
        .toSet();
  } catch (_) {
    return <String>{};
  }
}

Future<void> _decisions = Future.value();

/// One at a time: two decisions in a row must both stay.
Future<void> addDecidedOltId(Directory dir, String id) {
  final done = _decisions.then((_) => _addDecided(dir, id));
  _decisions = done.onError((_, _) {});
  return done;
}

Future<void> _addDecided(Directory dir, String id) async {
  final file = File('${dir.path}/decided.json');
  // Can't be read now: thrown, or the new file would hold this decision only.
  if (await file.exists()) await file.readAsBytes();
  final decided = await readDecidedOltIds(dir);
  // Nothing readable in a file that is there: keep it beside the new one.
  if (decided.isEmpty && await file.exists()) {
    await file.copy(corruptCopyOf(file).path);
  }
  await _writeJson(dir, 'decided', [...decided, id]);
}

List<NoteRef> oltIncomingOnDay(
  Map<String, List> cache,
  Set<String> decided,
  String day, {
  // Today's inbox: every pending request from today on and every new idea,
  // not only the ones dated today, so a booking for next week shows now.
  bool pending = false,
}) {
  String? localDay(Object? value) {
    final date = DateTime.tryParse('$value')?.toLocal();
    if (date == null) return null;
    return '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }

  final places = {
    for (final row in cache['places'] ?? const [])
      '${row['id']}': '${row['name']}',
  };
  final result = <NoteRef>[];
  for (final row in cache['activities'] ?? const []) {
    final starts = localDay(row['starts_at']);
    if (row['status'] != 'requested' ||
        starts == null ||
        (pending ? starts.compareTo(day) < 0 : starts != day)) {
      continue;
    }
    final id = 'olt-activity-${row['id']}';
    if (decided.contains(id)) continue;
    final names = (row['place_ids'] as List? ?? const [])
        .map((value) => places['$value'])
        .whereType<String>()
        .toList();
    result.add(
      NoteRef(
        id: id,
        path: 'olt:activities/${row['id']}',
        title: '${row['title'] ?? ''}',
        kind: 'booking',
        date: starts,
        outgoingLinks: const [],
        properties: {
          'source': 'openlabtwin',
          'starts_at': row['starts_at'],
          'ends_at': row['ends_at'],
          'places': names.join(', '),
        },
      ),
    );
  }
  for (final row in cache['ideas'] ?? const []) {
    if (!pending && localDay(row['created_at']) != day) continue;
    final id = 'olt-idea-${row['id']}';
    if (decided.contains(id)) continue;
    result.add(
      NoteRef(
        id: id,
        path: 'olt:ideas/${row['id']}',
        title: _oltIdeaTitle(row),
        kind: 'idea',
        date: day,
        outgoingLinks: const [],
        properties: {'source': 'openlabtwin', 'summary': row['ai_summary']},
      ),
    );
  }
  return result;
}

/// Every cached place, activity and idea as an external note, in that order and in cache order:
/// place `olt-place-<id>` (path `olt:places/<id>`, kind `place`, title `name`),
/// activity `olt-activity-<id>` (path `olt:activities/<id>`, kind `booking`, title `title`),
/// idea `olt-idea-<id>` (path `olt:ideas/<id>`, kind `idea`, title `ai_title`, else the first 60 characters of `body`).
/// All carry `properties['source'] == 'openlabtwin'` and no outgoing links. Rows without an id or with an empty title are skipped.
List<NoteRef> oltEntityNotes(Map<String, List> cache) {
  final result = <NoteRef>[];
  void add(String table, String slug, String kind, String Function(Map) title) {
    for (final row in cache[table] ?? const []) {
      if (row is! Map || row['id'] == null) continue;
      final text = title(row);
      if (text.isEmpty) continue;
      result.add(
        NoteRef(
          id: 'olt-$slug-${row['id']}',
          path: 'olt:$table/${row['id']}',
          title: text,
          kind: kind,
          outgoingLinks: const [],
          properties: {'source': 'openlabtwin'},
        ),
      );
    }
  }

  add('places', 'place', 'place', (row) => '${row['name'] ?? ''}');
  add('activities', 'activity', 'booking', (row) => '${row['title'] ?? ''}');
  add('ideas', 'idea', 'idea', _oltIdeaTitle);
  return result;
}

String _oltIdeaTitle(Map row) {
  final aiTitle = row['ai_title'] as String?;
  if (aiTitle != null) return aiTitle;
  final body = '${row['body'] ?? ''}';
  return body.length <= 60 ? body : body.substring(0, 60);
}
