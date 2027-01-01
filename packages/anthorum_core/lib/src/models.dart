import 'values.dart';

enum PkmsSeverity { info, warning, error }

class PkmsProblem {
  const PkmsProblem({
    required this.code,
    required this.severity,
    required this.subject,
    required this.message,
    this.fix,
    this.detail,
    this.targets = const [],
  });

  final String code;
  final PkmsSeverity severity;
  final String subject;
  final String message;
  final String? fix;
  final String? detail;

  /// Vault paths this problem concerns beyond [subject] — e.g. every file that
  /// claims a duplicated id/date, so a fixer can open them all to merge.
  final List<String> targets;

  Map<String, Object?> toJson() => {
    'code': code,
    'severity': severity.name,
    'subject': subject,
    'message': message,
    if (fix != null) 'fix': fix,
    if (detail != null) 'detail': detail,
    if (targets.isNotEmpty) 'targets': targets,
  };

  factory PkmsProblem.fromJson(Map<String, Object?> json) => PkmsProblem(
    code: json['code'] as String,
    severity: PkmsSeverity.values.firstWhere(
      (value) => value.name == json['severity'],
      orElse: () => PkmsSeverity.warning,
    ),
    subject: json['subject'] as String,
    message: json['message'] as String,
    fix: json['fix'] as String?,
    detail: json['detail'] as String?,
    targets:
        (json['targets'] as List?)?.map((e) => e as String).toList() ??
        const [],
  );
}

/// The ISO day a daily note is for: its `date:` header, or the day in its
/// `daily/YYYY/MM/YYYY-MM-DD.typ` path when the header omits one.
///
/// Read-side, deliberately. The scanner fills `date` for daily notes now, but
/// entries cached by an earlier build still carry null — and re-deriving those
/// would mean bumping the index version, i.e. every device recompiling its
/// whole vault to repair a handful of notes. Five such notes on the real vault
/// were missing from the calendar and sorted above today in the journal.
String? dailyDayOf(NoteRef note) {
  if (note.date != null) return note.date;
  if (note.kind != 'daily') return null;
  return _dayInDailyPath.firstMatch(note.path)?.group(1);
}

final _dayInDailyPath = RegExp(r'(\d{4}-\d{2}-\d{2})\.typ$');

/// Index entry for one `.typ` note: identity, path, header fields and derived
/// facts. Rebuilt from the note source; the file stays authoritative.
class NoteRef {
  const NoteRef({
    required this.id,
    required this.path,
    required this.title,
    required this.outgoingLinks,
    this.kind = 'note',
    this.project,
    this.partOf = const [],
    this.date,
    this.tags = const [],
    this.aliases = const [],
    this.fileRefs = const [],
    this.citations = const [],
    this.dateRefs = const [],
    this.attachments = const [],
    this.properties = const {},
    this.fingerprint,
    this.contentHash,
    this.modifiedMillis,
    this.metadataSource = 'fallback',
    this.queryFacts,
    this.screenshotDescription = '',
  });

  final String id;
  final String path;
  final String title;
  final String kind;

  /// Plain text from the screenshot note's Description section.
  final String screenshotDescription;
  final String? project;

  /// Parent entity ids, titles, or aliases.
  final List<String> partOf;
  final String? date;
  final List<String> tags;
  final List<String> aliases;
  final List<String> outgoingLinks;
  final List<String> fileRefs;
  final List<String> citations;
  final List<DateRef> dateRefs;
  final List<AttachmentRef> attachments;
  final Map<String, Object?> properties;

  /// Cheap local staleness gate: `mtime:size`. Device-local by construction —
  /// SAF and APFS report different mtimes for the same bytes — so it can only
  /// decide "unchanged since *this* device last scanned".
  final String? fingerprint;

  /// sha256 of the note's bytes. Unlike [fingerprint] this identifies the
  /// content itself, so a scan can recognise a note another device already
  /// inspected and skip re-querying Typst for it. Null on entries written
  /// before index version 6; treated as a miss.
  final String? contentHash;

  final int? modifiedMillis;

  /// Where the metadata came from: 'typst-query', 'project-file', 'no-metadata',
  /// or a source parse: 'fallback', 'fallback-inspected', 'legacy', and
  /// 'deferred' (battery mode skipped the compile; re-queried later).
  final String metadataSource;

  /// The Typst query's own contribution to the fields that are unions of query
  /// output and source parsing: `tags`, `links`, `dates`.
  ///
  /// Those unions cannot be taken apart after the fact — once a source-derived
  /// tag is folded in by an old rule there is no way to tell it from a queried
  /// one — which is why a change to the folding rules used to invalidate every
  /// cached entry. Keeping the queried half lets the derivation be re-run
  /// against the note's current bytes without a compile.
  ///
  /// Deliberately not everything the query returns: `attachments` and
  /// `fileRefs` are pure functions of it and survive on this object already,
  /// and the scalars (`id`, `title`, `kind`, `date`, `aliases`, `properties`)
  /// are stored resolved. Null on entries written before index version 10.
  final Map<String, Object?>? queryFacts;

  /// Whether this note is a headerless file managed by a Typst project.
  bool get isProjectFile => metadataSource == 'project-file';

  NoteRef copyWith({
    String? id,
    String? title,
    String? kind,
    String? screenshotDescription,
    String? project,
    List<String>? partOf,
    String? date,
    List<String>? tags,
    List<String>? aliases,
    List<String>? outgoingLinks,
    List<String>? fileRefs,
    List<String>? citations,
    List<DateRef>? dateRefs,
    List<AttachmentRef>? attachments,
    Map<String, Object?>? properties,
    String? fingerprint,
    String? contentHash,
    int? modifiedMillis,
    String? metadataSource,
    Map<String, Object?>? queryFacts,
    bool clearQueryFacts = false,
  }) => NoteRef(
    id: id ?? this.id,
    path: path,
    title: title ?? this.title,
    kind: kind ?? this.kind,
    screenshotDescription: screenshotDescription ?? this.screenshotDescription,
    project: project ?? this.project,
    partOf: partOf ?? this.partOf,
    date: date ?? this.date,
    tags: tags ?? this.tags,
    aliases: aliases ?? this.aliases,
    outgoingLinks: outgoingLinks ?? this.outgoingLinks,
    fileRefs: fileRefs ?? this.fileRefs,
    citations: citations ?? this.citations,
    dateRefs: dateRefs ?? this.dateRefs,
    attachments: attachments ?? this.attachments,
    properties: properties ?? this.properties,
    fingerprint: fingerprint ?? this.fingerprint,
    contentHash: contentHash ?? this.contentHash,
    modifiedMillis: modifiedMillis ?? this.modifiedMillis,
    metadataSource: metadataSource ?? this.metadataSource,
    // Explicit, because `??` cannot express "drop this". A reused entry whose
    // query provenance we cannot vouch for must lose its facts rather than
    // carry them forward as current.
    queryFacts: clearQueryFacts ? null : (queryFacts ?? this.queryFacts),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'path': path,
    'title': title,
    'kind': kind,
    'project': project,
    'partOf': partOf,
    'date': date,
    'tags': tags,
    'aliases': aliases,
    'outgoingLinks': outgoingLinks,
    'fileRefs': fileRefs,
    'citations': citations,
    'dateRefs': dateRefs.map((item) => item.toJson()).toList(),
    'attachments': attachments.map((item) => item.toJson()).toList(),
    'properties': properties,
    if (screenshotDescription.isNotEmpty)
      'screenshotDescription': screenshotDescription,
    'fingerprint': fingerprint,
    'contentHash': contentHash,
    'modifiedMillis': modifiedMillis,
    'metadataSource': metadataSource,
    if (queryFacts != null) 'queryFacts': queryFacts,
  };

  factory NoteRef.fromJson(Map<String, Object?> json) => NoteRef(
    id:
        json['id'] as String? ??
        (json['path'] as String).split('/').last.replaceFirst('.typ', ''),
    path: json['path'] as String,
    title: json['title'] as String,
    kind: json['kind'] as String? ?? 'note',
    screenshotDescription: json['screenshotDescription'] as String? ?? '',
    project: json['project'] as String?,
    partOf: stringList(json['partOf']),
    date: json['date'] as String?,
    tags: stringList(json['tags']),
    aliases: stringList(json['aliases']),
    outgoingLinks: stringList(json['outgoingLinks']),
    fileRefs: stringList(json['fileRefs']),
    citations: stringList(json['citations']),
    dateRefs: (json['dateRefs'] as List? ?? const [])
        .cast<Map>()
        .map((item) => DateRef.fromJson(item.cast<String, Object?>()))
        .toList(),
    attachments: (json['attachments'] as List? ?? const [])
        .cast<Map>()
        .map((item) => AttachmentRef.fromJson(item.cast<String, Object?>()))
        .toList(),
    properties: (json['properties'] as Map? ?? const {})
        .cast<String, Object?>(),
    fingerprint: json['fingerprint'] as String?,
    contentHash: json['contentHash'] as String?,
    modifiedMillis: (json['modifiedMillis'] as num?)?.toInt(),
    metadataSource: json['metadataSource'] as String? ?? 'legacy',
    queryFacts: (json['queryFacts'] as Map?)?.cast<String, Object?>(),
  );
}

/// Groups children by resolved parent id; ids take priority over names.
Map<String, List<NoteRef>> childrenByParent(Iterable<NoteRef> notes) {
  final all = notes.toList();
  final byId = {for (final note in all) note.id: note};
  final byName = <String, NoteRef>{};
  for (final note in all) {
    for (final name in [note.title, ...note.aliases]) {
      byName.putIfAbsent(name.toLowerCase(), () => note);
    }
  }
  final children = <String, List<NoteRef>>{};
  for (final note in all) {
    final parents = <String>{};
    for (final entry in note.partOf) {
      final parent = byId[entry] ?? byName[entry.toLowerCase()];
      if (parent != null && parents.add(parent.id)) {
        (children[parent.id] ??= []).add(note);
      }
    }
  }
  return children;
}

class DateRef {
  const DateRef({required this.date, this.text});

  final String date;
  final String? text;

  Map<String, Object?> toJson() => {
    'date': date,
    if (text != null) 'text': text,
  };

  factory DateRef.fromJson(Map<String, Object?> json) =>
      DateRef(date: json['date'] as String, text: json['text'] as String?);
}

/// One tracked work session on a task: an ISO-8601 start, and an end that is
/// null while the clock is still running.
///
/// Kept as a value class rather than a record because a Dart record has no
/// JSON codec and the index round-trips through [VaultIndex.toJson].
class ClockEntry {
  const ClockEntry({required this.start, this.end});

  final String start;
  final String? end;

  /// Null while running, or when either stamp is unparseable.
  Duration? get elapsed {
    final from = DateTime.tryParse(start);
    final to = end == null ? null : DateTime.tryParse(end!);
    if (from == null || to == null) return null;
    final span = to.difference(from);
    return span.isNegative ? null : span;
  }

  bool get isRunning => end == null;

  static ClockEntry? latestRunning(Iterable<ClockEntry> entries) =>
      (entries.where((entry) => entry.isRunning).toList()..sort(
            (a, b) => (DateTime.tryParse(a.start) ?? DateTime(0)).compareTo(
              DateTime.tryParse(b.start) ?? DateTime(0),
            ),
          ))
          .lastOrNull;

  /// A session long enough to be real work. Logseq's own data is 41% start/stop
  /// misfires of five seconds or less, which would otherwise pad every total.
  static const minimumMeaningful = Duration(seconds: 30);

  /// Past this, a clock was almost certainly left running rather than worked.
  /// In the imported vault 37 such entries held 94% of all recorded time.
  static const runawayThreshold = Duration(hours: 24);

  /// Whether this session counts toward a total. Running, trivial and runaway
  /// sessions are kept in the file but excluded from sums.
  bool get isCountable {
    final span = elapsed;
    return span != null && span >= minimumMeaningful && span < runawayThreshold;
  }

  Map<String, Object?> toJson() => {
    'start': start,
    if (end != null) 'end': end,
  };

  factory ClockEntry.fromJson(Map<String, Object?> json) =>
      ClockEntry(start: json['start'] as String, end: json['end'] as String?);

  @override
  bool operator ==(Object other) =>
      other is ClockEntry && start == other.start && end == other.end;

  @override
  int get hashCode => Object.hash(start, end);
}

class AttachmentRef {
  const AttachmentRef({required this.path, this.kind = 'file', this.title});

  final String path;
  final String kind;
  final String? title;

  Map<String, Object?> toJson() => {
    'path': path,
    'kind': kind,
    if (title != null) 'title': title,
  };

  factory AttachmentRef.fromJson(Map<String, Object?> json) => AttachmentRef(
    path: (json['path'] as String).replaceFirst(RegExp(r'^/'), ''),
    kind: json['kind'] as String? ?? 'file',
    title: json['title'] as String?,
  );
}

enum CalendarItemKind { daily, task, dateRef }

class CalendarItem {
  const CalendarItem({
    required this.date,
    this.start,
    this.end,
    this.detail,
    this.source,
    required this.kind,
    required this.title,
    required this.notePath,
  });

  final String date;

  /// 'HH:MM' on [date], or an ISO date-time (feeds keep their own form).
  final String? start;
  final String? end;

  /// A short second line, e.g. the room.
  final String? detail;
  final String? source;
  final CalendarItemKind kind;
  final String title;
  final String notePath;
}

/// [DateTime.tryParse] without its roll-over: a day that does not exist, such
/// as 2026-02-30, is no date, not 2 March.
DateTime? tryParseRealDate(String? value) {
  if (value == null) return null;
  final match = RegExp(r'^(\d{4})-?(\d{2})-?(\d{2})').firstMatch(value);
  if (match != null) {
    final month = int.parse(match[2]!), day = int.parse(match[3]!);
    final date = DateTime.utc(int.parse(match[1]!), month, day);
    if (date.month != month || date.day != day) return null;
  }
  return DateTime.tryParse(value);
}

/// One task call found in a note, with its status, dates and owning note
/// path. Derived from note source by the scanner.
class TaskRef {
  const TaskRef({
    required this.id,
    required this.notePath,
    required this.text,
    this.status = 'todo',
    this.priority = 'normal',
    this.project,
    this.scheduled,
    this.due,
    this.remind,
    this.timezone,
    this.recurrence,
    this.dependencies = const [],
    this.assignees = const [],
    this.tags = const [],
    this.completed = const [],
    this.clocked = const [],
    this.properties = const {},
  });

  final String id;
  final String notePath;
  final String text;
  final String status;
  final String priority;
  final String? project;
  final String? scheduled;
  final String? due;
  final String? remind;
  final String? timezone;
  final String? recurrence;
  final List<String> dependencies;
  final List<String> assignees;
  final List<String> tags;
  final List<String> completed;

  /// Tracked work sessions, oldest first. See [ClockEntry].
  final List<ClockEntry> clocked;
  final Map<String, Object?> properties;

  /// [due], or null when it names a day that does not exist. The text in the
  /// page stays as written.
  String? get dueDate => tryParseRealDate(due) == null ? null : due;

  /// [scheduled], or null when it names a day that does not exist.
  String? get scheduledDate =>
      tryParseRealDate(scheduled) == null ? null : scheduled;

  Map<String, Object?> toJson() => {
    'id': id,
    'notePath': notePath,
    'text': text,
    'status': status,
    'priority': priority,
    'project': project,
    'scheduled': scheduled,
    'due': due,
    'remind': remind,
    'timezone': timezone,
    'recurrence': recurrence,
    'dependencies': dependencies,
    'assignees': assignees,
    'tags': tags,
    'completed': completed,
    'clocked': [for (final entry in clocked) entry.toJson()],
    'properties': properties,
  };

  factory TaskRef.fromJson(Map<String, Object?> json) => TaskRef(
    id: json['id'] as String,
    notePath: json['notePath'] as String,
    text: json['text'] as String,
    status: json['status'] as String? ?? 'todo',
    priority: json['priority'] as String? ?? 'normal',
    project: json['project'] as String?,
    scheduled: json['scheduled'] as String?,
    due: json['due'] as String?,
    remind: json['remind'] as String?,
    timezone: json['timezone'] as String?,
    recurrence: json['recurrence'] as String?,
    dependencies: stringList(json['dependencies']),
    assignees: stringList(json['assignees']),
    tags: stringList(json['tags']),
    completed: stringList(json['completed']),
    clocked: [
      for (final entry in (json['clocked'] as List? ?? const []).cast<Map>())
        ClockEntry.fromJson(entry.cast<String, Object?>()),
    ],
    properties: (json['properties'] as Map? ?? const {})
        .cast<String, Object?>(),
  );

  /// Time that counts: running, trivial and runaway sessions are excluded.
  /// See [ClockEntry.isCountable].
  Duration get clockedTotal => clocked
      .where((entry) => entry.isCountable)
      .fold(Duration.zero, (sum, entry) => sum + entry.elapsed!);

  /// The most recent open session, including out-of-order imported data.
  ClockEntry? get runningClock => ClockEntry.latestRunning(clocked);

  /// Countable time whose session *started* on [day] (an ISO `yyyy-MM-dd`).
  Duration clockedOn(String day) => clocked
      .where((entry) => entry.isCountable && entry.start.startsWith(day))
      .fold(Duration.zero, (sum, entry) => sum + entry.elapsed!);
}

/// Marks, in a page's properties, the page its vault opens on.
const firstPageField = 'first_page';

/// The single kind vocabulary (plan: "Kinds become tags", cleanup step).
/// Two lists used to drift apart — a 10-value `standardKinds` local to
/// validation and a 5-value `structuralNoteKinds` in the app's widget
/// constants. One source now; the app re-exports [structuralNoteKinds].
///
/// Structural kinds are the app's own taxonomy (journal, pages, …);
/// everything else — including any custom kind — renders as an entity page.
const structuralNoteKinds = {
  'daily',
  'note',
  'article',
  'research',
  'screenshot',
  'idea',
};

/// First-class entity-page kinds (knowledge graph): known, not "unknown".
const entityNoteKinds = {
  'person',
  'organization',
  'software',
  'place',
  'website',
  'event',
  'project',
  'trip',
};

/// Every kind validation accepts without an extension warning.
const standardNoteKinds = {...structuralNoteKinds, ...entityNoteKinds};

/// Schema version of `_index/index.json`. Bumping it invalidates every cached
/// [NoteRef] (see the version gate in `scanVaultStorage`), so raise it only
/// when a field the scanner reads back has changed shape.
///
/// Distinct from the vault marker version in `.anthorum/settings.json`, which
/// gates whether a build will open the vault at all — do not bump that one for
/// an index change.
///
/// 6: added [NoteRef.contentHash].
/// 7: tags are parsed from `tags:: #A #B` and folded to one canonical
///    spelling. Cached entries hold the old, unusable tag values, and no
///    fingerprint changes when only the parser does — so the version is the
///    only thing that can invalidate them.
/// 8: tag synonyms from `_system/tag-synonyms.json` are folded in. Same
///    reasoning as 7 — the mapping changes derived tags without touching a
///    single byte of any note. Editing the map *after* this ships invalidates
///    nothing on its own; use "Rebuild index" (force) then.
/// 9: non-default kinds alias into tags (`kind: article` → tag `article`), so
///    kind filtering rides the existing tag machinery. Same reasoning as 7/8:
///    derived tags change while note bytes don't.
/// 10: entries carry [NoteRef.queryFacts]. From here a derive-only bump costs
///    a re-derivation rather than a recompile — see [kVaultQueryVersion]. This
///    bump itself is the last one that has to be paid the old way, because
///    entries written before it have no facts to re-derive from.
/// 11: screenshot Description sections are cached for library card titles.
/// 12: queried envelope validation problems are part of the cached index.
/// 13: fallback task properties and canonical attachment paths are retained.
/// 14: parent entities are derived from properties.part_of and legacy project.
/// 18: Logseq-style `key:: value` lines at the top of a page add aliases,
///    part_of and properties (derive-only).
/// 20: `#cite(<key>)` labels count as citations (derive-only).
/// 21: a `//` in a URL or inside a skipped call's arguments no longer hides later calls (derive-only).
/// 22: `[[...]]` inside raw code is no longer indexed as a wikilink (derive-only).
/// 23: nor inside comments or the note header (dev build only: it also dropped
///    Logseq property links like `author:: [[X]]`).
/// 24: nor inside comments or the header's title / `import_*` strings (derive-only).
/// 25: cached project-file entries re-derive titles and partOf relationships.
/// 26: a `source::` value already written as `#tylog.ref-note(…)` links is not
///    also one page name (derive-only).
/// 27: the fallback property parser decodes string arrays for every key, not only part_of (derive-only).
/// 28: header `part_of` values in link form (`[[id|Title]]`, `[[Title]]`) are stored as their targets (derive-only).
/// 29: body `key:: value` lines whose key an import wrote as a link
///    (`#tylog.ref-note("…")[name]::`), below lines of links only, are
///    properties (derive-only).
/// 30: body `name:: value` lines are read wherever they stand, several lines of
///    one name are several values (derive-only).
const kVaultIndexVersion = 30;

/// Version of the *Typst query output* a cached entry was built from — the
/// expensive half.
///
/// [kVaultIndexVersion] covers everything the scanner reads back, so bumping it
/// invalidates every cached and donated entry. That is far too blunt: 6, 7, 8
/// and 9 were every bump this index has ever had, and **not one of them changed
/// the query**. They changed derivation — a pure Dart function over bytes the
/// device already has. Yet each one made every phone recompile the whole vault
/// (P30: 14.2 minutes for 5,086 notes) to recover data it was already holding.
///
/// So the two move independently. Raise this one only when the Typst query
/// itself changes shape — a new or renamed field in `typst/tylog/lib.typ`, or a
/// different meaning for an existing one. When only derivation changes, raise
/// [kVaultIndexVersion] alone: a cached entry carrying [NoteRef.queryFacts] is
/// then re-derived in place instead of recompiled.
///
/// 1: the query shape as of index version 6 — unchanged through 10.
///
/// ponytail: not bumped for the raw-envelope check added in 0.12.3. A bump
/// recompiles every note (30+ min with an empty Library on an 8,871-note
/// phone); the check applies to notes as they are next compiled. Bump only
/// once a stale index stays visible during the rebuild.
const kVaultQueryVersion = 1;

class IssueRef {
  const IssueRef({
    required this.notePath,
    required this.line,
    required this.text,
    required this.projectId,
    required this.marker,
    this.status = 'todo',
    this.githubNumber,
  });
  final String notePath;
  final int line;

  /// Exact source line, used to reject stale edits.
  final String text;
  final String projectId;
  final String marker;
  final String status;
  final int? githubNumber;
  Map<String, Object?> toJson() => {
    'notePath': notePath,
    'line': line,
    'text': text,
    'projectId': projectId,
    'marker': marker,
    'status': status,
    'githubNumber': githubNumber,
  };
  factory IssueRef.fromJson(Map<String, Object?> json) => IssueRef(
    notePath: json['notePath'] as String,
    line: json['line'] as int,
    text: json['text'] as String,
    projectId: json['projectId'] as String,
    marker: json['marker'] as String,
    status: json['status'] as String? ?? 'todo',
    githubNumber: json['githubNumber'] as int?,
  );
}

/// In-memory result of a vault scan: notes by path, backlinks, tasks, issues
/// and problems. A cache derived from the notes; safe to rebuild at any time.
class VaultIndex {
  const VaultIndex({
    this.version = kVaultIndexVersion,
    this.queryVersion = kVaultQueryVersion,
    required this.notesByPath,
    required this.backlinksByTarget,
    this.attachmentBacklinksByPath = const {},
    this.problems = const [],
    this.tasks = const [],
    this.issues = const [],
    this.issueLines = const {},
    this.synonymsStamp = '',
    this.supportStamps,
  });

  final int version;

  /// Which [kVaultQueryVersion] the cached entries' [NoteRef.queryFacts] came
  /// from. An index whose [version] is stale but whose queries are current can
  /// be re-derived rather than recompiled.
  final int queryVersion;
  final Map<String, NoteRef> notesByPath;
  final Map<String, List<String>> backlinksByTarget;
  final Map<String, List<String>> attachmentBacklinksByPath;
  final List<PkmsProblem> problems;
  final List<TaskRef> tasks;

  final List<IssueRef> issues;
  final Map<String, List<String>> issueLines;

  /// Which tag synonyms the notes' tags were folded with, '' for none. Notes
  /// from an index with another stamp are derived again.
  final String synonymsStamp;

  /// The Typst files pages can take a value from, each with the stamp it had
  /// at the scan. Null in an index that did not note them.
  final Map<String, String>? supportStamps;

  List<NoteRef> get notes =>
      notesByPath.values.toList()..sort((a, b) => a.path.compareTo(b.path));

  List<CalendarItem> get calendar {
    final items = <CalendarItem>[
      for (final note in notes)
        if (note.kind == 'daily' && dailyDayOf(note) != null)
          CalendarItem(
            date: dailyDayOf(note)!,
            kind: CalendarItemKind.daily,
            title: note.title,
            notePath: note.path,
          ),
      for (final note in notes)
        for (final ref in note.dateRefs)
          CalendarItem(
            date: ref.date,
            kind: CalendarItemKind.dateRef,
            title: ref.text ?? note.title,
            notePath: note.path,
          ),
      for (final task in tasks)
        if (task.dueDate case final due?)
          CalendarItem(
            date: due.split('T').first,
            kind: CalendarItemKind.task,
            title: task.text,
            notePath: task.notePath,
          ),
    ];
    items.sort((a, b) => a.date.compareTo(b.date));
    return items;
  }

  /// ISO days that carry calendar content, split by whether the day has its
  /// own journal file or only references pointing at it.
  ({Set<String> daily, Set<String> refs}) get calendarDayMarks {
    final daily = <String>{};
    final refs = <String>{};
    for (final item in calendar) {
      (item.kind == CalendarItemKind.daily ? daily : refs).add(item.date);
    }
    return (daily: daily, refs: refs);
  }

  Map<String, Object?> toJson() => jsonParts.map(
    (key, value) => MapEntry(
      key,
      value is Iterable && value is! List ? value.toList() : value,
    ),
  );

  /// [toJson] with each note, task, problem and issue turned into JSON only
  /// when it is asked for, from lists of its own: this index may change while
  /// the parts are read. For [writeJsonPieces].
  Map<String, Object?> get jsonParts => {
    'version': version,
    // Persisted, not defaulted on read. Without it a cached index written
    // before a query bump reads back as *current*, and its stale queryFacts
    // would be trusted for re-derivation — the exact silent wrong-index the
    // split exists to make impossible.
    'queryVersion': queryVersion,
    'notes': notes.map((note) => note.toJson()),
    'backlinksByTarget': _sortedLists(backlinksByTarget),
    'attachmentBacklinksByPath': _sortedLists(attachmentBacklinksByPath),
    'problems': List.of(problems).map((problem) => problem.toJson()),
    'tasks': List.of(tasks).map((task) => task.toJson()),
    'issues': List.of(issues).map((issue) => issue.toJson()),
    'issueLines': Map.of(issueLines),
    if (synonymsStamp.isNotEmpty) 'synonymsStamp': synonymsStamp,
    'supportStamps': ?supportStamps,
  };

  factory VaultIndex.fromJson(Map<String, Object?> json) {
    final notes = (json['notes'] as List? ?? const []).cast<Map>().map(
      (item) => NoteRef.fromJson(item.cast<String, Object?>()),
    );
    return VaultIndex(
      version: (json['version'] as num?)?.toInt() ?? 1,
      // 0, not the current version: an index written before this field existed
      // cannot vouch for which query produced it, so it must never be treated
      // as re-derivable.
      queryVersion: (json['queryVersion'] as num?)?.toInt() ?? 0,
      notesByPath: {for (final note in notes) note.path: note},
      backlinksByTarget: _stringLists(json['backlinksByTarget']),
      attachmentBacklinksByPath: _stringLists(
        json['attachmentBacklinksByPath'],
      ),
      problems: (json['problems'] as List? ?? const [])
          .cast<Map>()
          .map((item) => PkmsProblem.fromJson(item.cast<String, Object?>()))
          .toList(),
      issueLines: _stringLists(json['issueLines']),
      synonymsStamp: json['synonymsStamp'] as String? ?? '',
      supportStamps: (json['supportStamps'] as Map?)?.cast<String, String>(),
      issues: (json['issues'] as List? ?? const [])
          .cast<Map>()
          .map((item) => IssueRef.fromJson(item.cast<String, Object?>()))
          .toList(),
      tasks: (json['tasks'] as List? ?? const [])
          .cast<Map>()
          .map((item) => TaskRef.fromJson(item.cast<String, Object?>()))
          .toList(),
    );
  }
}

Map<String, List<String>> _stringLists(Object? value) => {
  for (final entry in (value as Map? ?? const {}).entries)
    entry.key.toString(): stringList(entry.value),
};

Map<String, List<String>> _sortedLists(Map<String, List<String>> value) => {
  for (final key in (value.keys.toList()..sort()))
    key: (value[key]!.toSet().toList()..sort()),
};
