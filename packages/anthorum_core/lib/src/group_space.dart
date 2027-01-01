/// Group spaces (GW.1): a small vault that several people edit, each member
/// reaching the others by the transport they have (P2P, an offline file,
/// Nextcloud, GitHub; owner's choice 2026-12-15). Every transport carries the
/// same thing: a `.anthorumsync` bundle of changes. A change names its file,
/// the digest it was made from (`base`) and the digest it makes, and has an
/// id built from those, so the same change arriving by two routes is applied
/// once. The same edit made again counts up (`n`), which gives it an id of its
/// own. A change whose base is not the file's current content keeps both:
/// the incoming text lands beside the file as `<name> (from <member>).typ`
/// and is listed in the conflicts record.
///
/// Files: `_system/group.json` (id, name, members), `_system/group/state.json`
/// (the last agreed digest of every file), `_system/group/roles.json` (the
/// newest roles this device saw), `_system/group/seen.json` (when each
/// member's last file was made), `_system/group/applied.json`
/// (change ids seen), `_system/group/conflicts.json` (keep-both copies),
/// `_system/group/last.anthorumsync` (the last changes sent, to send again).
library;

import 'dart:convert';
import 'dart:math' show max;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

import 'storage.dart';
import 'values.dart' show foldAccents, slugify;
import 'write_turns.dart';

/// Bundles made before 0.49.1 say `tylogsync`.
const _groupBundleKinds = {'anthorumsync', 'tylogsync'};

const groupSpacePath = '_system/group.json';
const groupStatePath = '_system/group/state.json';
const groupAppliedPath = '_system/group/applied.json';
const groupConflictsPath = '_system/group/conflicts.json';

/// The last bundle this member sent: a share that did not arrive, or another
/// member who needs it too.
const groupLastSentPath = '_system/group/last.anthorumsync';

/// This device's member id (`{"id": …}`); never sent.
const groupMePath = '_system/group/me.json';

/// The newest roles this device saw, for a record that an app without roles
/// wrote over.
const groupRolesPath = '_system/group/roles.json';

/// When the last file of changes that came from each member was made.
const groupSeenPath = '_system/group/seen.json';

/// Transports a member can use; a member may list several.
const groupTransports = {'p2p', 'file', 'nextcloud', 'github'};

final _id = RegExp(r'^[a-z0-9][a-z0-9-]{0,40}$');

/// What a member may do. Nobody signs the record: roles keep friends from
/// mistakes, they are no lock against someone who edits the file by hand.
enum GroupRole { owner, edit, read }

class GroupMember {
  const GroupMember({
    required this.id,
    required this.name,
    this.transports = const ['file'],
    this.role = GroupRole.edit,
    this.knowsRoles = false,
    this.comments = false,
    this.devices = const {},
    this.leftAt = 0,
    this.backAt = 0,
    this.more = const {},
  });

  /// The name typed when the person joined; [id] is made from it once and stays.
  final String id, name;
  final List<String> transports;
  final GroupRole role;

  /// With [GroupRole.read]: this person also comments. The stored role stays
  /// `read`, so an app without this mark (it keeps it in [more]) takes nothing
  /// from them.
  final bool comments;

  /// The names of the person's devices by [groupDeviceId]. Each device writes
  /// its own; when it was last seen stays out of the record, which would change
  /// with every sync.
  final Map<String, String> devices;

  /// When the person last left and last came back, in milliseconds, 0 for
  /// never. The entry stays: a list that still has the person would bring them
  /// back.
  final int leftAt, backAt;

  bool get left => leftAt > backAt;

  /// An app that knows roles wrote this member's entry. Apps up to 0.51.0 drop
  /// what they do not know, this mark too.
  final bool knowsRoles;

  /// Fields of a newer app, kept as they are.
  final Map<String, Object?> more;

  GroupMember copyWith({
    GroupRole? role,
    bool? knowsRoles,
    bool? comments,
    Map<String, String>? devices,
    int? leftAt,
    int? backAt,
  }) => GroupMember(
    id: id,
    name: name,
    transports: transports,
    role: role ?? this.role,
    knowsRoles: knowsRoles ?? this.knowsRoles,
    comments: comments ?? this.comments,
    devices: devices ?? this.devices,
    leftAt: leftAt ?? this.leftAt,
    backAt: backAt ?? this.backAt,
    more: more,
  );

  static GroupMember? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'], name = json['name'];
    if (id is! String || !_id.hasMatch(id) || name is! String) return null;
    final transports = [
      for (final t
          in (json['transports'] is List
              ? json['transports'] as List
              : const []))
        if (t is String && groupTransports.contains(t)) t,
    ];
    return GroupMember(
      id: id,
      name: name.trim().isEmpty ? id : name.trim(),
      transports: transports.isEmpty ? const ['file'] : transports,
      role: GroupRole.values.asNameMap()[json['role']] ?? GroupRole.edit,
      knowsRoles: json['knowsRoles'] == true,
      comments: json['comments'] == true,
      devices: {
        if (json['devices'] case final Map<Object?, Object?> devices)
          for (final MapEntry(:key, :value) in devices.entries)
            if (key is String && value is String) key: value,
      },
      leftAt: _millis(json['leftAt']),
      backAt: _millis(json['backAt']),
      more: _unknown(json, const {
        'id',
        'name',
        'transports',
        'role',
        'knowsRoles',
        'comments',
        'devices',
        'leftAt',
        'backAt',
      }),
    );
  }

  /// The entry in one form, whichever device was added first.
  String get _says => jsonEncode({
    ...toJson(),
    'devices': {for (final d in devices.keys.toList()..sort()) d: devices[d]},
  });

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'transports': transports,
    if (role != GroupRole.edit) 'role': role.name,
    if (knowsRoles) 'knowsRoles': true,
    if (comments) 'comments': true,
    if (devices.isNotEmpty) 'devices': devices,
    if (leftAt != 0) 'leftAt': leftAt,
    if (backAt != 0) 'backAt': backAt,
    ...more,
  };
}

int _millis(Object? json) => json is int && json > 0 ? json : 0;

/// This moment as [GroupMember.leftAt] writes it, after [other] also under a
/// clock that runs behind.
int _after(int other, DateTime now) {
  final at = now.millisecondsSinceEpoch;
  return at > other ? at : other + 1;
}

Map<String, Object?> _unknown(Map<Object?, Object?> json, Set<String> known) =>
    {
      for (final MapEntry(:key, :value) in json.entries)
        if (key is String && !known.contains(key)) key: value,
    };

class GroupSpace {
  const GroupSpace({
    required this.id,
    required this.name,
    required this.members,
    this.rolesAt = 0,
    this.endedAt = 0,
    this.more = const {},
  });

  /// A space that [creator] makes and owns.
  factory GroupSpace.ownedBy(
    GroupMember creator, {
    required String id,
    required String name,
    required DateTime now,
  }) => GroupSpace(
    id: id,
    name: name,
    members: [creator.copyWith(role: GroupRole.owner, knowsRoles: true)],
    rolesAt: now.millisecondsSinceEpoch,
  );

  /// [rolesAt] of a list made before the space's own list arrived: it says
  /// nothing about who owns the space.
  static const rolesUnknown = -1;

  final String id, name;
  final List<GroupMember> members;

  /// When the owner last changed a role, in milliseconds: of two lists the
  /// newer one says the roles. 0 in a record from before there were roles.
  final int rolesAt;

  /// When the owner ended the space for everyone, in milliseconds; 0 while it
  /// goes on. No list that lacks it brings the space back.
  final int endedAt;

  bool get ended => endedAt > 0;

  /// The members who did not leave.
  Iterable<GroupMember> get people => members.where((m) => !m.left);

  /// Fields of a newer app, kept as they are.
  final Map<String, Object?> more;

  /// The owner; in a space from before there were roles its first person.
  String? get ownerId {
    for (final m in members) {
      if (m.role == GroupRole.owner) return m.id;
    }
    return rolesAt == 0 ? members.firstOrNull?.id : null;
  }

  /// What member [id] may do; null for nobody of this space.
  GroupRole? roleOf(String id) =>
      id == ownerId ? GroupRole.owner : member(id)?.role;

  /// Whether the roles count: not while someone's app does not know them.
  bool get rolesOn => people.isNotEmpty && people.every((m) => m.knowsRoles);

  /// Whether member [id] only reads: what they change is not taken by others.
  bool readsOnly(String? id) =>
      id != null && rolesOn && roleOf(id) == GroupRole.read;

  /// Whether member [id] only reads and comments.
  bool commentsOnly(String? id) => readsOnly(id) && member(id!)!.comments;

  /// Whether a change [author] makes to [path] is taken: anything from someone
  /// who edits, from someone who comments only the notes of their own comment
  /// folder, nothing from someone who reads.
  bool takesChange(String author, String path) =>
      !readsOnly(author) || commentsOnly(author) && isCommentPath(author, path);

  /// Whose device [id] ([groupDeviceId]) is.
  GroupMember? personOf(String id) =>
      members.where((m) => m.devices.containsKey(id)).firstOrNull;

  /// Whether a list [next] from the device or file of [reader], who only reads,
  /// may take the place of this one: it says of that person which devices they
  /// have and whether they left, and leaves everyone else, the rights and the
  /// end of the space as they are here. A reader invites nobody, so it brings no
  /// new person either; such news comes from someone who edits.
  bool takesFromReader(GroupSpace next, String reader) =>
      next.id == id &&
      next.name == name &&
      jsonEncode(next.more) == jsonEncode(more) &&
      next.rolesAt == rolesAt &&
      next.endedAt == endedAt &&
      next.ownerId == ownerId &&
      // One person whose app knows no roles switches them off for everybody.
      next.rolesOn &&
      next.readsOnly(reader) &&
      next.members.length == members.length &&
      members.every((m) {
        final n = next.member(m.id);
        if (n == null ||
            next.roleOf(m.id) != roleOf(m.id) ||
            n.comments != m.comments) {
          return false;
        }
        if (m.id == reader) {
          return n.leftAt >= m.leftAt &&
              n.backAt >= m.backAt &&
              m.devices.keys.every(n.devices.containsKey) &&
              // A device under another person has the rights of that person.
              n.devices.keys.every(
                (d) => m.devices.containsKey(d) || personOf(d) == null,
              );
        }
        return n._says == m._says;
      });

  /// This list and that of [reader], who only reads. [joined] has the news of
  /// both and what is said here of everyone who is on both lists; [kept] is what
  /// this device may take of it: all, or only the devices, leaving and coming
  /// back of [reader] when the list brings news of others too.
  ({GroupSpace kept, GroupSpace joined}) joinReader(
    GroupSpace other,
    String reader,
  ) {
    final own = _withReadersNews(other, reader);
    final all = _everyoneOf(own, other);
    final joined = all._with(
      members: [
        // In the order from here, or an order alone would count as news.
        for (final o in own.members)
          if (all.member(o.id) case final m?)
            o.copyWith(
              role: m.role,
              comments: m.comments,
              knowsRoles: m.knowsRoles,
              devices: {...o.devices, ...m.devices, ...o.devices},
              leftAt: m.leftAt,
              backAt: m.backAt,
            ),
        for (final m in all.members)
          if (own.member(m.id) == null) m,
      ],
    );
    return (
      kept: takesFromReader(joined, reader) ? joined : own,
      joined: joined,
    );
  }

  GroupSpace _withReadersNews(GroupSpace other, String reader) {
    final n = other.member(reader);
    if (n == null) return this;
    final next = _with(
      members: [
        for (final m in members)
          if (m.id == reader)
            m.copyWith(
              knowsRoles: m.knowsRoles || n.knowsRoles,
              devices: {
                ...m.devices,
                for (final MapEntry(:key, :value) in n.devices.entries)
                  // A device under another person has the rights of that person.
                  if ((personOf(key)?.id ?? reader) == reader) key: value,
              },
              leftAt: max(m.leftAt, n.leftAt),
              backAt: max(m.backAt, n.backAt),
            )
          else
            m,
      ],
    );
    return next.readsOnly(reader) ? next : this;
  }

  GroupSpace _with({List<GroupMember>? members, int? rolesAt, int? endedAt}) =>
      GroupSpace(
        id: id,
        name: name,
        members: members ?? this.members,
        rolesAt: rolesAt ?? this.rolesAt,
        endedAt: endedAt ?? this.endedAt,
        more: more,
      );

  /// The owner gives member [id] another [role]. Throws [ArgumentError] for
  /// the owner's own: a space has one owner.
  GroupSpace withRole(
    String id,
    GroupRole role, {
    required DateTime now,
    bool comments = false,
  }) {
    final owner = ownerId;
    if (id == owner || role == GroupRole.owner) {
      throw ArgumentError('The owner of a shared box stays its owner');
    }
    return _with(
      members: [
        for (final m in members)
          if (m.id == id)
            m.copyWith(role: role, comments: comments && role == GroupRole.read)
          else if (m.id == owner)
            m.copyWith(role: GroupRole.owner)
          else
            m,
      ],
      rolesAt: _after(rolesAt, now),
    );
  }

  /// This list with everyone who left, came back or got a device in [other],
  /// and ended when that one is.
  GroupSpace _withNewsOf(GroupSpace other, {bool devices = true}) => _with(
    endedAt: max(endedAt, other.endedAt),
    members: [
      for (final m in members)
        if (other.member(m.id) case final o?)
          m.copyWith(
            devices: {...m.devices, if (devices) ...o.devices},
            leftAt: max(m.leftAt, o.leftAt),
            backAt: max(m.backAt, o.backAt),
          )
        else
          m,
    ],
  );

  /// This list with the roles of [from]; someone [from] lacks can edit.
  GroupSpace _rolesOf(GroupSpace from) => _with(
    members: [
      for (final m in members)
        m.copyWith(
          role: from.rolesAt == 0
              ? GroupRole.edit
              : from.member(m.id)?.role ?? GroupRole.edit,
          comments: from.rolesAt != 0 && (from.member(m.id)?.comments ?? false),
        ),
    ],
    rolesAt: from.rolesAt,
  );

  GroupMember? member(String id) {
    for (final m in members) {
      if (m.id == id) return m;
    }
    return null;
  }

  static GroupSpace? fromJson(Object? json) {
    if (json is! Map || json['schema'] != 1) return null;
    final id = json['id'], name = json['name'];
    if (id is! String || !_id.hasMatch(id) || name is! String) return null;
    final members = [
      for (final m
          in (json['members'] is List ? json['members'] as List : const []))
        ?GroupMember.fromJson(m),
    ];
    final rolesAt = json['rolesAt'];
    return GroupSpace(
      id: id,
      name: name,
      members: members,
      rolesAt: rolesAt is int ? rolesAt : 0,
      endedAt: _millis(json['endedAt']),
      more: _unknown(json, const {
        'schema',
        'id',
        'name',
        'members',
        'rolesAt',
        'endedAt',
      }),
    );
  }

  /// The contents of [groupSpacePath].
  Uint8List toBytes() =>
      utf8.encode('${const JsonEncoder.withIndent('  ').convert(toJson())}\n');

  Map<String, Object?> toJson() => {
    'schema': 1,
    'id': id,
    'name': name,
    if (rolesAt != 0) 'rolesAt': rolesAt,
    if (endedAt != 0) 'endedAt': endedAt,
    'members': [for (final m in members) m.toJson()],
    ...more,
  };
}

/// The folder of the box where the comments of member [memberId] live, one
/// review note per page. The dot keeps it apart from the folder of a review
/// that came back as a file.
String commentFolder(String memberId) =>
    'notes/reviews/from-$memberId.comments';

/// Whether [path] is a note right inside [commentFolder] of [memberId]. Only
/// the plain names the app writes: no subfolder, no other spelling.
bool isCommentPath(String memberId, String path) {
  final folder = '${commentFolder(memberId)}/';
  return _id.hasMatch(memberId) &&
      path.startsWith(folder) &&
      _commentNote.hasMatch(path.substring(folder.length));
}

final _commentNote = RegExp(r'^[a-z0-9][a-z0-9._-]*\.typ$');

/// The group record of [storage], or null when it is not a group space.
Future<GroupSpace?> readGroupSpace(VaultStorage storage) async {
  if (!await storage.exists(groupSpacePath)) return null;
  try {
    return GroupSpace.fromJson(
      jsonDecode(await storage.readText(groupSpacePath)),
    );
  } on FormatException {
    return null;
  }
}

/// The group record of [storage]. When it is gone or can't be read, the last one
/// this device saw: a list that got lost gives nobody more rights. Null for a
/// vault that never was shared.
Future<GroupSpace?> lastGroupSpace(VaultStorage storage) async =>
    await readGroupSpace(storage) ??
    GroupSpace.fromJson(await _readJson(storage, groupRolesPath));

/// Makes [storage] a group space: writes the record and takes the files
/// already there as the agreed state, so the first bundle carries only
/// later edits. Throws [StateError] when it already is one.
Future<GroupSpace> createGroupSpace(
  VaultStorage storage,
  GroupSpace space,
) async {
  if (await storage.exists(groupSpacePath)) {
    throw StateError('Already a group space');
  }
  await storage.writeText(
    groupSpacePath,
    '${const JsonEncoder.withIndent('  ').convert(space.toJson())}\n',
  );
  await _writeJson(storage, groupStatePath, await _digests(storage));
  return space;
}

/// One edit to one file. [digest] null means the file was deleted; [base]
/// null means it was new.
class GroupChange {
  const GroupChange({
    required this.path,
    required this.base,
    required this.digest,
    required this.author,
    required this.at,
    this.n = 1,
  });

  final String path;
  final String? base, digest;
  final String author;
  final String at;

  /// Which time the author makes this very edit: 2 after A to B, back to A,
  /// and to B again.
  final int n;

  /// Same file, same base, same result, same author, same time round: the
  /// same change, whichever route it took. The first round has the id that
  /// versions up to 0.50.1 give it; they refuse a file with a later round.
  String get id => sha256
      .convert(
        utf8.encode(
          '$path\n${base ?? '-'}\n${digest ?? '-'}\n$author'
          '${n == 1 ? '' : '\n$n'}',
        ),
      )
      .toString()
      .substring(0, 20);

  Map<String, Object?> toJson() => {
    'id': id,
    'path': path,
    'base': base,
    'digest': digest,
    'author': author,
    'at': at,
    if (n != 1) 'n': n,
  };

  GroupChange _round(int n) => GroupChange(
    path: path,
    base: base,
    digest: digest,
    author: author,
    at: at,
    n: n,
  );

  static GroupChange? fromJson(Object? json) {
    if (json is! Map) return null;
    final path = json['path'], author = json['author'], at = json['at'];
    final base = json['base'], digest = json['digest'];
    if (path is! String || !_groupPath(path)) return null;
    if (author is! String || !_id.hasMatch(author) || at is! String) {
      return null;
    }
    final n = json['n'] ?? 1;
    if (base is! String? || digest is! String? || n is! int || n < 1) {
      return null;
    }
    final change = GroupChange(
      path: path,
      base: base,
      digest: digest,
      author: author,
      at: at,
      n: n,
    );
    return json['id'] == change.id ? change : null;
  }
}

/// A built `.anthorumsync`.
class GroupBundle {
  const GroupBundle({required this.zip, required this.changes});
  final Uint8List zip;
  final List<GroupChange> changes;
}

/// Files that travel: everything but `_system/` and `_index/` (each member
/// keeps their own), build output and dot folders. The group record itself
/// travels.
bool _groupPath(String path) {
  if (!isSafeVaultPath(path)) return false;
  if (path == groupSpacePath) return true;
  if (const {'_SYSTEM', '_INDEX', 'OUTPUTS'}.contains(_topFolder(path))) {
    return false;
  }
  return !path.split('/').any((s) => s.startsWith('.') || s == 'build');
}

/// The first folder of [path] as a disk that ignores case sees it, so another
/// spelling can't reach `_system/`.
String _topFolder(String path) =>
    path.split('/').first.toUpperCase().replaceFirst(RegExp(r'[. ]+$'), '');

/// Versions up to 0.50.1 also sent the member's search index.
bool _isOldIndexChange(Object? change) =>
    change is Map &&
    change['path'] is String &&
    _topFolder(change['path'] as String) == '_INDEX';

String _digest(List<int> bytes) => sha256.convert(bytes).toString();

Future<Map<String, String>> _digests(VaultStorage storage) async {
  final result = <String, String>{};
  for (final entry in await storage.list(recursive: true)) {
    if (entry.isDirectory || !_groupPath(entry.path)) continue;
    result[entry.path] = _digest(await storage.readBytes(entry.path));
  }
  return result;
}

Future<Map<String, Object?>> _readJson(
  VaultStorage storage,
  String path,
) async {
  if (!await storage.exists(path)) return {};
  try {
    final value = jsonDecode(await storage.readText(path));
    return value is Map ? value.cast<String, Object?>() : {};
  } on FormatException {
    return {};
  }
}

Future<void> _writeJson(VaultStorage storage, String path, Object value) =>
    storage.writeText(
      path,
      '${const JsonEncoder.withIndent('  ').convert(value)}\n',
    );

/// The member's edits since the last agreed state, as changes.
Future<List<GroupChange>> pendingGroupChanges(
  VaultStorage storage, {
  required String memberId,
  required DateTime now,
}) async {
  final state = (await _readJson(
    storage,
    groupStatePath,
  )).cast<String, Object?>();
  final current = await _digests(storage);
  // Keep-both copies stay with the member who has to sort them out.
  final copies = (await _readJson(storage, groupConflictsPath)).keys.toSet();
  current.removeWhere((path, _) => copies.contains(path));
  final applied = await _appliedIds(storage);
  final at = now.toUtc().toIso8601String();
  final changes = <GroupChange>[];
  // What earlier versions sent and this one does not is no deletion.
  final sent = state.keys.where(_groupPath);
  for (final path in {...sent, ...current.keys}.toList()..sort()) {
    final base = state[path] as String?;
    final digest = current[path];
    if (base == digest) continue;
    changes.add(
      _unseen(
        GroupChange(
          path: path,
          base: base,
          digest: digest,
          author: memberId,
          at: at,
        ),
        applied,
      ),
    );
  }
  return changes;
}

/// [change] in the first round whose id was not used yet.
GroupChange _unseen(GroupChange change, Set<String> applied) {
  var next = change;
  while (applied.contains(next.id)) {
    next = next._round(next.n + 1);
  }
  return next;
}

/// Builds the `.anthorumsync` of [memberId]'s pending edits. They stay pending
/// until [markGroupBundleSent], so a share that was cancelled or failed loses
/// nothing. Throws [StateError] when [storage] is
/// not a group space, [memberId] is not a member, or nothing changed.
Future<GroupBundle> buildGroupBundle(
  VaultStorage storage, {
  required String memberId,
  required DateTime now,
}) async {
  // Not on its own: a mark is no change to ask someone to send.
  if ((await pendingGroupChanges(
    storage,
    memberId: memberId,
    now: now,
  )).isNotEmpty) {
    await settleGroupRoles(storage, mark: true);
  }
  final space = await readGroupSpace(storage);
  if (space == null) throw StateError('Not a group space');
  if (space.member(memberId) == null) {
    if (await readGroupMe(storage) != memberId) {
      throw StateError('$memberId is not a member of ${space.name}');
    }
    // "Take theirs" of versions up to 0.50.1 dropped you from your own list.
    final back = space._with(
      members: [
        ...space.members,
        GroupMember(id: memberId, name: memberId),
      ],
    );
    await _writeJson(storage, groupSpacePath, back.toJson());
  }
  final applied = await _appliedIds(storage);
  final changes = <GroupChange>[];
  final files = <String, Uint8List>{};
  for (final c in await pendingGroupChanges(
    storage,
    memberId: memberId,
    now: now,
  )) {
    if (c.digest == null) {
      changes.add(c);
      continue;
    }
    // The bytes that go are the ones the change names, also when the file was
    // saved again since it was listed.
    final bytes = await storage.readBytes(c.path);
    final digest = _digest(bytes);
    if (digest == c.base) continue;
    files[c.path] = bytes;
    changes.add(
      digest == c.digest
          ? c
          : _unseen(
              GroupChange(
                path: c.path,
                base: c.base,
                digest: digest,
                author: c.author,
                at: c.at,
              ),
              applied,
            ),
    );
  }
  if (changes.isEmpty) throw StateError('Nothing changed since the last sync');
  final archive = Archive();
  final manifest = {
    'schema': 1,
    'kind': 'anthorumsync',
    'space': space.id,
    'from': memberId,
    'builtAt': now.toUtc().toIso8601String(),
    'changes': [for (final c in changes) c.toJson()],
  };
  final manifestBytes = utf8.encode(jsonEncode(manifest));
  archive.addFile(
    ArchiveFile('manifest.json', manifestBytes.length, manifestBytes),
  );
  for (final MapEntry(key: path, value: bytes) in files.entries) {
    archive.addFile(ArchiveFile('files/$path', bytes.length, bytes));
  }
  return GroupBundle(
    zip: Uint8List.fromList(ZipEncoder().encode(archive)),
    changes: changes,
  );
}

/// Takes the changes of [bundle] as agreed, once the file is out of the app's
/// hands (saved, or handed to another app), and keeps it at
/// [groupLastSentPath] to send again.
Future<void> markGroupBundleSent(VaultStorage storage, GroupBundle bundle) =>
    inWriteTurn(storage, groupStatePath, () async {
      // First, so that a failure here leaves the changes pending.
      await storage.writeBytes(groupLastSentPath, bundle.zip);
      final state = (await _readJson(
        storage,
        groupStatePath,
      )).cast<String, Object?>();
      final applied = await _appliedIds(storage);
      for (final c in bundle.changes) {
        applied.add(c.id);
        // A member's file opened meanwhile moved this one on.
        if (state[c.path] != c.base) continue;
        if (c.digest == null) {
          state.remove(c.path);
        } else {
          state[c.path] = c.digest;
        }
      }
      await _writeJson(storage, groupStatePath, state);
      await _writeJson(storage, groupAppliedPath, applied.toList()..sort());
    });

/// The last changes this member sent, or null when none were sent yet.
Future<Uint8List?> lastSentGroupBundle(VaultStorage storage) async =>
    await storage.exists(groupLastSentPath)
    ? storage.readBytes(groupLastSentPath)
    : null;

Future<Set<String>> _appliedIds(VaultStorage storage) async {
  if (!await storage.exists(groupAppliedPath)) return {};
  try {
    final value = jsonDecode(await storage.readText(groupAppliedPath));
    return {if (value is List) ...value.whereType<String>()};
  } on FormatException {
    return {};
  }
}

/// What applying a bundle did.
class GroupApplyResult {
  const GroupApplyResult({
    required this.applied,
    required this.skipped,
    required this.kept,
    this.refused = const [],
  });

  /// Paths written or deleted.
  final List<String> applied;

  /// Change ids already seen (the same change by another route).
  final List<String> skipped;

  /// Keep-both copies written beside files that changed on both sides.
  final List<String> kept;

  /// Paths left as they are: the sender only reads this space.
  final List<String> refused;
}

/// Applies a `.anthorumsync` to the group space [storage]. Throws
/// [FormatException] for a broken bundle and [StateError] for a bundle of
/// another space.
Future<GroupApplyResult> applyGroupBundle(
  VaultStorage storage,
  List<int> bundle, {
  required DateTime now,
}) => inWriteTurn(
  storage,
  groupStatePath,
  () => _applyBundle(storage, bundle, now),
);

Future<GroupApplyResult> _applyBundle(
  VaultStorage storage,
  List<int> bundle,
  DateTime now,
) async {
  final space = await readGroupSpace(storage);
  if (space == null) throw StateError('Not a group space');
  final me = await readGroupMe(storage);
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bundle);
  } catch (_) {
    throw const FormatException('Not a .anthorumsync file');
  }
  final files = {
    for (final f in archive.files)
      if (f.isFile) f.name: f.content as List<int>,
  };
  final manifestBytes = files['manifest.json'];
  if (manifestBytes == null) throw const FormatException('No manifest');
  final Object? manifest;
  try {
    manifest = jsonDecode(utf8.decode(manifestBytes));
  } on FormatException {
    throw const FormatException('Broken manifest');
  }
  if (manifest is! Map ||
      !_groupBundleKinds.contains(manifest['kind']) ||
      manifest['schema'] != 1) {
    throw const FormatException('Not a .anthorumsync file');
  }
  if (manifest['space'] != space.id) {
    throw StateError('This file belongs to another group space');
  }
  final changes = <GroupChange>[];
  for (final raw
      in (manifest['changes'] is List
          ? manifest['changes'] as List
          : const [])) {
    if (_isOldIndexChange(raw)) continue;
    final change = GroupChange.fromJson(raw);
    if (change == null) throw const FormatException('Broken change');
    if (change.digest != null) {
      final bytes = files['files/${change.path}'];
      if (bytes == null || _digest(bytes) != change.digest) {
        throw FormatException('Missing or damaged file ${change.path}');
      }
    }
    changes.add(change);
  }
  final state = (await _readJson(
    storage,
    groupStatePath,
  )).cast<String, Object?>();
  final applied = await _appliedIds(storage);
  final conflicts = await _readJson(storage, groupConflictsPath);
  final written = <String>[], skipped = <String>[], kept = <String>[];
  final refused = <String>[];
  for (final c in changes) {
    final reads = space.readsOnly(c.author);
    // Not marked as seen: it counts once its author may edit.
    if (c.path != groupSpacePath && !space.takesChange(c.author, c.path)) {
      // A commenter's file also holds pages a sync brought them, unchanged.
      if (space.commentsOnly(c.author) &&
          await storage.exists(c.path) &&
          _digest(await storage.readBytes(c.path)) == c.digest) {
        continue;
      }
      refused.add(c.path);
      continue;
    }
    if (!applied.add(c.id)) {
      skipped.add(c.id);
      continue;
    }
    final agreed = await inWriteTurn(storage, c.path, () async {
      final exists = await storage.exists(c.path);
      final current = exists ? _digest(await storage.readBytes(c.path)) : null;
      if (current == c.digest) {
        // Already the same text here (both made the same edit).
      } else if (c.path == groupSpacePath && reads && c.author != me) {
        if (c.digest == null ||
            !await _mergeMembers(
              storage,
              files['files/${c.path}']!,
              reader: c.author,
            )) {
          // Not agreed: the file still counts once this device has the rest.
          if (exists && _digest(await storage.readBytes(c.path)) != current) {
            written.add(c.path);
          }
          applied.remove(c.id);
          refused.add(c.path);
          return false;
        }
        written.add(c.path);
      } else if (current == c.base) {
        if (c.digest == null) {
          await storage.delete(c.path);
        } else {
          await storage.writeBytes(c.path, files['files/${c.path}']!);
        }
        written.add(c.path);
      } else if (c.path == groupSpacePath &&
          c.digest != null &&
          await _mergeMembers(storage, files['files/${c.path}']!)) {
        written.add(c.path);
      } else {
        if (c.digest == null) {
          // Deleted there, edited here: keep ours, it is the newer work.
          return false;
        }
        // The copy is listed before it is written: one that nobody asks about
        // would go to the whole group as a page of its own. Opening the file
        // again after it was cut short finds the copy in the list.
        var copy = [
          for (final MapEntry(key: path, :value) in conflicts.entries)
            if (value case {'change': final id} when id == c.id) path,
        ].firstOrNull;
        if (copy == null) {
          final name = space.member(c.author)?.name ?? c.author;
          copy = await _freeCopyPath(storage, c.path, name);
          conflicts[copy] = {
            'of': c.path,
            'from': c.author,
            'change': c.id,
            'at': now.toUtc().toIso8601String(),
          };
          await _writeJson(storage, groupConflictsPath, conflicts);
        }
        if (!await storage.exists(copy)) {
          await storage.writeBytes(copy, files['files/${c.path}']!);
        }
        kept.add(copy);
        return false;
      }
      return true;
    });
    if (!agreed) continue;
    if (c.digest == null) {
      state.remove(c.path);
    } else {
      state[c.path] = c.digest;
    }
  }
  await _writeJson(storage, groupStatePath, state);
  await _writeJson(storage, groupAppliedPath, applied.toList()..sort());
  if (written.contains(groupSpacePath)) await settleGroupRoles(storage);
  final at = DateTime.tryParse('${manifest['builtAt']}');
  if (manifest['from'] case final String from when at != null) {
    final seen = await groupSeen(storage);
    if (seen[from]?.isBefore(at) ?? true) {
      await _writeJson(storage, groupSeenPath, {
        for (final MapEntry(:key, :value) in {...seen, from: at}.entries)
          key: value.toUtc().toIso8601String(),
      });
    }
  }
  return GroupApplyResult(
    applied: written,
    skipped: skipped,
    kept: kept,
    refused: refused,
  );
}

/// When the last file of changes that came from each member was made.
Future<Map<String, DateTime>> groupSeen(VaultStorage storage) async => {
  for (final MapEntry(:key, :value) in (await _readJson(
    storage,
    groupSeenPath,
  )).entries)
    key: ?DateTime.tryParse('$value'),
};

/// How the record names the device with network id [nodeId]: enough to know it
/// again, not to reach it.
String groupDeviceId(String nodeId) =>
    _digest(utf8.encode(nodeId)).substring(0, 16);

/// Who only reads, of this device and a connected one.
enum GroupSide { both, mineReads, theirsReads, neither }

/// Whose changes count between this device and the one with network id [nodeId]
/// in the vault [storage]. Two devices of one person share everything.
Future<GroupSide> groupSideOf(VaultStorage storage, String nodeId) async {
  final space = await lastGroupSpace(storage);
  if (space == null || !space.rolesOn) return GroupSide.both;
  final me = await readGroupMe(storage);
  final other = space.personOf(groupDeviceId(nodeId))?.id;
  if (me == other) return GroupSide.both;
  return switch ((space.readsOnly(me), space.readsOnly(other))) {
    (false, false) => GroupSide.both,
    (true, false) => GroupSide.mineReads,
    (false, true) => GroupSide.theirsReads,
    (true, true) => GroupSide.neither,
  };
}

/// This device's person and that of device [nodeId], each only when they read
/// and comment: their [isCommentPath] notes count, unlike the rest.
Future<({String? mine, String? theirs})> commentersOf(
  VaultStorage storage,
  String nodeId,
) async {
  final space = await lastGroupSpace(storage);
  if (space == null) return (mine: null, theirs: null);
  String? only(String? id) => space.commentsOnly(id) ? id : null;
  return (
    mine: only(await readGroupMe(storage)),
    theirs: only(space.personOf(groupDeviceId(nodeId))?.id),
  );
}

/// The people an invite lists; none when [bytes] is no invite.
List<GroupMember> groupBundlePeople(List<int> bytes) {
  try {
    final record = ZipDecoder()
        .decodeBytes(bytes)
        .findFile('files/$groupSpacePath');
    if (record == null) return const [];
    return GroupSpace.fromJson(
          jsonDecode(utf8.decode(record.content as List<int>)),
        )?.members ??
        const [];
  } on FormatException {
    return const [];
  }
}

/// Two copies of a group space's record as one with the members of both, or
/// null when one can't be read or they are different spaces.
Uint8List? mergeGroupRecords(List<int> mine, List<int> theirs) {
  GroupSpace? read(List<int> bytes) {
    try {
      return GroupSpace.fromJson(jsonDecode(utf8.decode(bytes)));
    } on FormatException {
      return null;
    }
  }

  final ours = read(mine), other = read(theirs);
  if (ours == null || other == null || ours.id != other.id) return null;
  return _everyoneOf(ours, other).toBytes();
}

/// Everyone of both lists, with the roles of the list whose owner changed them
/// last. With the same time ours: only the owner's app moves the time, so a
/// role that differs there was not given by the owner.
GroupSpace _everyoneOf(GroupSpace ours, GroupSpace other) {
  // The first person of a list without roles owns it, so that list goes first.
  final (first, second) = ours.rolesAt > other.rolesAt
      ? (ours, other)
      : (other, ours);
  return ours
      ._with(
        members: [
          for (final m in first.members)
            m.copyWith(
              knowsRoles:
                  m.knowsRoles || (second.member(m.id)?.knowsRoles ?? false),
            ),
          for (final m in second.members)
            if (first.member(m.id) == null) m,
        ],
      )
      ._rolesOf(other.rolesAt > ours.rolesAt ? other : ours)
      ._withNewsOf(ours)
      ._withNewsOf(other);
}

/// Puts the roles of the record right after another app wrote it: an app
/// without roles drops them, and only the owner gives them. This device keeps
/// the newest ones it saw at [groupRolesPath]. With [mark] the entry of this
/// device's member also says that its app knows roles, and with [device] that
/// this device is theirs and nobody else's. Returns the record.
Future<GroupSpace?> settleGroupRoles(
  VaultStorage storage, {
  bool mark = false,
  ({String id, String name})? device,
}) => inWriteTurn(storage, groupSpacePath, () async {
  final space = await readGroupSpace(storage);
  if (space == null) return null;
  final me = await readGroupMe(storage);
  final seen = GroupSpace.fromJson(await _readJson(storage, groupRolesPath));
  var next = seen != null && seen.id == space.id
      ? space._withNewsOf(seen, devices: false)
      : space;
  if (seen != null &&
      seen.id == space.id &&
      (seen.rolesAt > space.rolesAt ||
          // The same time and other roles: only the owner's device puts them
          // back, or two devices would correct each other for ever.
          (seen.rolesAt == space.rolesAt &&
              me != null &&
              me == seen.ownerId))) {
    next = next._rolesOf(seen);
  }
  if (me != null && next.member(me) != null) {
    next = next._with(
      members: [
        for (final m in next.members)
          m.id == me
              ? m.copyWith(
                  knowsRoles: mark || m.knowsRoles,
                  devices: {
                    ...m.devices,
                    if (device != null) device.id: device.name,
                  },
                )
              : m.devices.containsKey(device?.id)
              ? m.copyWith(devices: {...m.devices}..remove(device?.id))
              : m,
      ],
    );
  }
  if (!_sameJson(next, space)) {
    await _writeJson(storage, groupSpacePath, next.toJson());
  }
  if (seen == null || !_sameJson(next, seen)) {
    await _writeJson(storage, groupRolesPath, next.toJson());
  }
  return next;
});

bool _sameJson(GroupSpace a, GroupSpace b) =>
    jsonEncode(a.toJson()) == jsonEncode(b.toJson());

/// Whether both lists say the same, in whatever order.
bool _saySame(GroupSpace a, GroupSpace b) =>
    a.ownerId == b.ownerId &&
    a.members.length == b.members.length &&
    a.members.every((m) => b.member(m.id)?._says == m._says) &&
    jsonEncode({...a.toJson(), 'members': null}) ==
        jsonEncode({...b.toJson(), 'members': null});

/// Two people who joined from the same invite each send a list with only
/// themselves added: the list here gets everyone of both. The bytes [theirs]
/// are the agreed state afterwards, so what they lack goes out with the next
/// changes. False when one of the lists can't be read, or when they come from
/// [reader], who only reads, and say more than that person may: then only the
/// news of that person is taken.
Future<bool> _mergeMembers(
  VaultStorage storage,
  List<int> theirs, {
  String? reader,
}) async {
  final ours = await readGroupSpace(storage);
  final GroupSpace? other;
  try {
    other = GroupSpace.fromJson(jsonDecode(utf8.decode(theirs)));
  } on FormatException {
    return false;
  }
  if (ours == null || other == null || ours.id != other.id) return false;
  final GroupSpace merged;
  if (reader == null) {
    merged = _everyoneOf(ours, other);
  } else {
    final (:kept, :joined) = ours.joinReader(other, reader);
    if (!identical(kept, joined)) {
      if (!_sameJson(kept, ours)) {
        await _writeJson(storage, groupSpacePath, kept.toJson());
      }
      return false;
    }
    merged = joined;
  }
  if (_saySame(merged, other)) {
    await storage.writeBytes(groupSpacePath, theirs);
  } else {
    await _writeJson(storage, groupSpacePath, merged.toJson());
  }
  return true;
}

Future<String> _freeCopyPath(
  VaultStorage storage,
  String path,
  String who,
) async {
  final dot = path.lastIndexOf('.');
  final slash = path.lastIndexOf('/');
  final hasExt = dot > slash + 1;
  final stem = hasExt ? path.substring(0, dot) : path;
  final ext = hasExt ? path.substring(dot) : '';
  final safe = who.replaceAll(RegExp(r'[/\\:*?"<>|]'), '-');
  for (var n = 1; ; n++) {
    final candidate = n == 1
        ? '$stem (from $safe)$ext'
        : '$stem (from $safe $n)$ext';
    if (!await storage.exists(candidate)) return candidate;
  }
}

/// Builds an invite: a `.anthorumsync` with every file of the space as a new
/// file, so a member who has nothing yet starts from the whole space.
/// Changes no file of the space. Throws [StateError] for a member who only
/// reads: every page of their invite would be refused.
Future<GroupBundle> buildGroupInvite(
  VaultStorage storage, {
  required String memberId,
  required DateTime now,
}) async {
  final space = await readGroupSpace(storage);
  if (space == null) throw StateError('Not a group space');
  if (space.readsOnly(memberId)) {
    throw StateError(
      'You can only read this box. Ask someone who can edit to send the '
      'invitation',
    );
  }
  final at = now.toUtc().toIso8601String();
  final copies = (await _readJson(storage, groupConflictsPath)).keys.toSet();
  final archive = Archive();
  final changes = <GroupChange>[];
  final paths = [
    for (final entry in await storage.list(recursive: true))
      if (!entry.isDirectory && _groupPath(entry.path)) entry.path,
  ]..sort();
  for (final path in paths) {
    if (copies.contains(path)) continue;
    // Read once: a file saved in between must not come with another digest.
    final bytes = await storage.readBytes(path);
    changes.add(
      GroupChange(
        path: path,
        base: null,
        digest: _digest(bytes),
        author: memberId,
        at: at,
      ),
    );
    archive.addFile(ArchiveFile('files/$path', bytes.length, bytes));
  }
  // The new member has these ids seen. A file deleted later and made again with
  // the same text must not come under one of them.
  await inWriteTurn(storage, groupStatePath, () async {
    final state = await _readJson(storage, groupStatePath);
    final applied = await _appliedIds(storage);
    final seen = applied.length;
    applied.addAll([
      for (final c in changes)
        if (state[c.path] == c.digest) c.id,
    ]);
    if (applied.length > seen) {
      await _writeJson(storage, groupAppliedPath, applied.toList()..sort());
    }
  });
  final manifest = {
    'schema': 1,
    'kind': 'anthorumsync',
    'space': space.id,
    'name': space.name,
    'invite': true,
    'from': memberId,
    'builtAt': at,
    'changes': [for (final c in changes) c.toJson()],
  };
  final manifestBytes = utf8.encode(jsonEncode(manifest));
  archive.addFile(
    ArchiveFile('manifest.json', manifestBytes.length, manifestBytes),
  );
  return GroupBundle(
    zip: Uint8List.fromList(ZipEncoder().encode(archive)),
    changes: changes,
  );
}

/// What the manifest of a `.anthorumsync` says: its space, who sent it and
/// from when its pages are.
typedef GroupPeek = ({
  String space,
  String name,
  String from,
  bool invite,
  DateTime? builtAt,
});

/// The space a `.anthorumsync` belongs to, read from its manifest without
/// applying it; null when [bytes] is not one.
GroupPeek? peekGroupBundle(List<int> bytes) {
  try {
    final archive = ZipDecoder().decodeBytes(bytes);
    final file = archive.findFile('manifest.json');
    if (file == null) return null;
    final manifest = jsonDecode(utf8.decode(file.content as List<int>));
    if (manifest is! Map || !_groupBundleKinds.contains(manifest['kind'])) {
      return null;
    }
    final space = manifest['space'], from = manifest['from'];
    if (space is! String || from is! String) return null;
    final name = manifest['name'];
    return (
      space: space,
      name: name is String && name.isNotEmpty ? name : space,
      from: from,
      invite: manifest['invite'] == true,
      builtAt: DateTime.tryParse('${manifest['builtAt']}'),
    );
  } catch (_) {
    return null;
  }
}

/// Joins a group space from an invite into the empty [storage] and adds
/// [me] as a member (that change travels with the next bundle). Throws
/// [FormatException] when [bundle] is not an invite.
Future<GroupSpace> joinGroupSpace(
  VaultStorage storage,
  List<int> bundle, {
  required GroupMember me,
  required DateTime now,
}) async {
  final peek = peekGroupBundle(bundle);
  if (peek == null || !peek.invite) {
    throw const FormatException('Not an invite to a group space');
  }
  final archive = ZipDecoder().decodeBytes(bundle);
  final record = archive.findFile('files/$groupSpacePath');
  if (record == null) throw const FormatException('The invite has no record');
  final Object? json;
  try {
    json = jsonDecode(utf8.decode(record.content as List<int>));
  } on FormatException {
    throw const FormatException('The invite has a broken record');
  }
  final space = GroupSpace.fromJson(json);
  if (space == null || space.id != peek.space) {
    throw const FormatException('The invite has a broken record');
  }
  if (await storage.exists(groupSpacePath)) {
    throw StateError('Already a group space');
  }
  // The record exactly as sent, so its change applies as already here.
  await storage.writeBytes(groupSpacePath, record.content as List<int>);
  await _writeJson(storage, groupStatePath, <String, Object?>{});
  await applyGroupBundle(storage, bundle, now: now);
  // Someone the list names already joins as that member.
  final known =
      space.member(me.id) ??
      space.members
          .where((m) => _sameName(m.name) == _sameName(me.name))
          .firstOrNull;
  await writeGroupMe(storage, known?.id ?? me.id);
  if (known != null) {
    if (known.left) {
      await markGroupLeft(storage, known.id, now: now, back: true);
    }
    return (await readGroupSpace(storage))!;
  }
  final joined = space._with(
    members: [
      ...space.members,
      me.copyWith(role: GroupRole.edit, knowsRoles: true),
    ],
  );
  await storage.writeText(
    groupSpacePath,
    '${const JsonEncoder.withIndent('  ').convert(joined.toJson())}\n',
  );
  return joined;
}

/// Writes that member [id] left the space or, with [back], came back.
Future<void> markGroupLeft(
  VaultStorage storage,
  String id, {
  required DateTime now,
  bool back = false,
}) => _change(
  storage,
  (space) => space._with(
    members: [
      for (final m in space.members)
        m.id == id && m.left == back
            ? back
                  ? m.copyWith(backAt: _after(m.leftAt, now))
                  : m.copyWith(leftAt: _after(m.backAt, now))
            : m,
    ],
  ),
);

/// Ends the space for everyone. Only for its owner: throws [StateError] for
/// anyone else.
Future<void> endGroupSpace(
  VaultStorage storage, {
  required DateTime now,
}) async {
  final me = await readGroupMe(storage);
  await _change(storage, (space) {
    if (me == null || space.ownerId != me) {
      throw StateError('Only the owner can end ${space.name}');
    }
    return space.ended ? space : space._with(endedAt: _after(0, now));
  });
}

/// Lets member [id] edit the space or only read it, with [comments] read and
/// comment. Only for its owner: throws [StateError] for anyone else.
Future<void> setGroupRole(
  VaultStorage storage,
  String id,
  GroupRole role, {
  required DateTime now,
  bool comments = false,
}) async {
  final me = await readGroupMe(storage);
  await _change(storage, (space) {
    if (me == null || space.ownerId != me) {
      throw StateError('Only the owner of ${space.name} chooses who edits');
    }
    return space.roleOf(id) == role &&
            (space.member(id)?.comments ?? false) ==
                (comments && role == GroupRole.read)
        ? space
        : space.withRole(id, role, now: now, comments: comments);
  });
}

Future<void> _change(
  VaultStorage storage,
  GroupSpace Function(GroupSpace space) change,
) => inWriteTurn(storage, groupSpacePath, () async {
  final space = await readGroupSpace(storage);
  if (space == null) throw StateError('Not a group space');
  final next = change(space);
  if (!_sameJson(next, space)) {
    await _writeJson(storage, groupSpacePath, next.toJson());
    await _writeJson(storage, groupRolesPath, next.toJson());
  }
});

/// This device's member id in the space, or null before one is set.
Future<String?> readGroupMe(VaultStorage storage) async {
  final id = (await _readJson(storage, groupMePath))['id'];
  return id is String && _id.hasMatch(id) ? id : null;
}

/// Makes [me] this device's member and adds them to the list if it lacks them.
Future<void> joinMembers(VaultStorage storage, GroupMember me) =>
    inWriteTurn(storage, groupSpacePath, () async {
      final space = await readGroupSpace(storage);
      if (space == null) throw StateError('Not a group space');
      if (space.member(me.id) case final known?) {
        if (known.left) {
          await _writeJson(
            storage,
            groupSpacePath,
            space
                ._with(
                  members: [
                    for (final m in space.members)
                      m.id == me.id
                          ? m.copyWith(backAt: _after(m.leftAt, DateTime.now()))
                          : m,
                  ],
                )
                .toJson(),
          );
        }
      } else {
        await _writeJson(
          storage,
          groupSpacePath,
          space
              ._with(
                members: [
                  ...space.members,
                  me.copyWith(role: GroupRole.edit, knowsRoles: true),
                ],
              )
              .toJson(),
        );
      }
      await writeGroupMe(storage, me.id);
    });

Future<void> writeGroupMe(VaultStorage storage, String id) =>
    storage.writeText(groupMePath, '${jsonEncode({'id': id})}\n');

/// A member id from a display name: lowercase letters, digits and dashes. A
/// name in another alphabet ends in a short code made from it: without one
/// every such name was `member`, and two people shared one place in the list.
String groupMemberId(String name) {
  String id(int max) => slugify(name, max: max, fold: true, fallback: 'member');
  final folded = _sameName(name);
  if (!folded.codeUnits.any((code) => code > 127)) return id(40);
  // With the code no longer than an id may be ([_id]).
  return '${id(34)}-${_digest(utf8.encode(folded)).substring(0, 6)}';
}

/// [name] as it is compared: without capitals, accents and outer spaces.
String _sameName(String name) =>
    foldAccents(name.trim()).toLowerCase().replaceAll('ø', 'o');

/// A keep-both copy and the file it sits beside.
typedef GroupCopy = ({String copy, String of, String from});

/// The keep-both copies waiting for a choice, by path.
Future<List<GroupCopy>> groupCopies(VaultStorage storage) async {
  final conflicts = await _readJson(storage, groupConflictsPath);
  final result = <GroupCopy>[];
  for (final entry in conflicts.entries) {
    final value = entry.value;
    if (value is! Map || !await storage.exists(entry.key)) continue;
    result.add((
      copy: entry.key,
      of: value['of'] as String? ?? '',
      from: value['from'] as String? ?? '',
    ));
  }
  result.sort((a, b) => a.copy.compareTo(b.copy));
  return result;
}

/// Settles a keep-both copy: [takeTheirs] writes its text over the file
/// (an edit that travels with the next bundle), otherwise the copy goes.
/// [replacing] gets the text of the file just before it is written over.
Future<void> resolveGroupCopy(
  VaultStorage storage,
  String copy, {
  required bool takeTheirs,
  Future<void> Function(String path, List<int> mine)? replacing,
}) =>
    // Not beside a file being applied, which adds copies to the same list.
    inWriteTurn(
      storage,
      groupStatePath,
      () => _resolveCopy(storage, copy, takeTheirs, replacing),
    );

Future<void> _resolveCopy(
  VaultStorage storage,
  String copy,
  bool takeTheirs,
  Future<void> Function(String path, List<int> mine)? replacing,
) async {
  final conflicts = await _readJson(storage, groupConflictsPath);
  final entry = conflicts[copy];
  if (entry is! Map) throw StateError('Not a kept copy: $copy');
  final of = entry['of'];
  if (takeTheirs && of == groupSpacePath) {
    // The list of members is joined: theirs alone would drop you from it.
    await _mergeMembers(storage, await storage.readBytes(copy));
  } else if (takeTheirs && of is String && isSafeVaultPath(of)) {
    final theirs = await storage.readBytes(copy);
    await inWriteTurn(storage, of, () async {
      if (replacing != null && await storage.exists(of)) {
        await replacing(of, await storage.readBytes(of));
      }
      await storage.writeBytes(of, theirs);
    });
  }
  if (await storage.exists(copy)) await storage.delete(copy);
  conflicts.remove(copy);
  await _writeJson(storage, groupConflictsPath, conflicts);
}
