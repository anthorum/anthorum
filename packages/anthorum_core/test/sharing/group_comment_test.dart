import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

/// The right to comment in a shared vault (BD.5): a reader with a mark.
void main() {
  final now = DateTime.utc(2027, 1, 1, 10);
  const marco = GroupMember(id: 'marco', name: 'Marco', knowsRoles: true);
  const ana = GroupMember(id: 'ana', name: 'Ana', knowsRoles: true);
  const comment = 'notes/reviews/from-ana.comments/a.typ';

  List<int> bytes(GroupSpace space) => utf8.encode(jsonEncode(space.toJson()));

  GroupSpace trip({bool comments = true}) => GroupSpace.fromJson(
    GroupSpace.ownedBy(marco, id: 'trip', name: 'Trip', now: now).toJson()
      ..['members'] = [
        {...marco.toJson(), 'role': 'owner'},
        ana.toJson(),
      ],
  )!.withRole('ana', GroupRole.read, comments: comments, now: now);

  Future<VaultStorage> vault(GroupSpace space, String me) async {
    final dir = await Directory.systemTemp.createTemp('group-comment-');
    addTearDown(() => dir.delete(recursive: true));
    final storage = LocalVaultStorage(dir);
    await createGroupSpace(storage, space);
    await writeGroupMe(storage, me);
    return storage;
  }

  Future<GroupApplyResult> send(VaultStorage from, VaultStorage to) async {
    final sent = await buildGroupBundle(from, memberId: 'ana', now: now);
    return applyGroupBundle(to, sent.zip, now: now);
  }

  test('a comment is taken, the same person changes no page', () async {
    final owner = await vault(trip(), 'marco');
    final commenter = await vault(trip(), 'ana');
    await commenter.createDirectory('notes/reviews/from-ana.comments');
    await commenter.writeText(comment, 'At noon?');
    await commenter.writeText('notes/a.typ', 'From Ana');
    final result = await send(commenter, owner);
    expect(result.applied, [comment]);
    expect(result.refused, ['notes/a.typ']);
    expect(await owner.readText(comment), 'At noon?');
    expect(await owner.exists('notes/a.typ'), isFalse);
  });

  test('a page a sync brought them is not counted as refused', () async {
    final owner = await vault(trip(), 'marco');
    final commenter = await vault(trip(), 'ana');
    for (final storage in [owner, commenter]) {
      await storage.writeText('notes/a.typ', 'Lisbon');
    }
    expect((await send(commenter, owner)).refused, isEmpty);
  });

  test('an app from before the mark refuses both', () async {
    final space = trip();
    final json = space.member('ana')!.toJson();
    // What that app reads: someone who reads, with a field it keeps.
    expect(json['role'], 'read');
    expect(json['comments'], true);
    expect(
      GroupSpace.fromJson(space.toJson())!.commentsOnly('ana'),
      isTrue,
    );

    final owner = await vault(trip(comments: false), 'marco');
    final commenter = await vault(space, 'ana');
    await commenter.createDirectory('notes/reviews/from-ana.comments');
    await commenter.writeText(comment, 'At noon?');
    await commenter.writeText('notes/a.typ', 'From Ana');
    final result = await send(commenter, owner);
    expect(result.refused, containsAll([comment, 'notes/a.typ']));
    expect(await owner.exists(comment), isFalse);
    expect(await owner.exists('notes/a.typ'), isFalse);
  });

  test('who comments cannot raise themselves', () async {
    for (final key in ['role', 'comments']) {
      final owner = await vault(trip(), 'marco');
      final commenter = await vault(trip(), 'ana');
      final json = trip().toJson();
      ((json['members'] as List)[1] as Map).remove(key);
      json['rolesAt'] = 9000000000000;
      await commenter.writeBytes(
        groupSpacePath,
        bytes(GroupSpace.fromJson(json)!),
      );
      expect((await send(commenter, owner)).refused, [groupSpacePath]);
      expect((await readGroupSpace(owner))!.commentsOnly('ana'), isTrue);
    }
    final commenter = await vault(trip(), 'ana');
    await expectLater(
      setGroupRole(commenter, 'ana', GroupRole.edit, now: now),
      throwsStateError,
    );
  });

  test('a reader cannot give themselves the mark', () {
    final reads = trip(comments: false);
    expect(reads.takesFromReader(trip(), 'ana'), isFalse);
    expect(reads.joinReader(trip(), 'ana').kept.commentsOnly('ana'), isFalse);
  });

  test('the owner gives and takes the mark', () async {
    final owner = await vault(trip(comments: false), 'marco');
    for (final comments in [true, false]) {
      await setGroupRole(
        owner,
        'ana',
        GroupRole.read,
        comments: comments,
        now: now,
      );
      final space = (await readGroupSpace(owner))!;
      expect(space.commentsOnly('ana'), comments);
      expect(space.readsOnly('ana'), isTrue);
    }
    await setGroupRole(
      owner,
      'ana',
      GroupRole.edit,
      comments: true,
      now: now,
    );
    expect((await readGroupSpace(owner))!.commentsOnly('ana'), isFalse);
  });

  test('no path leaves the comment folder', () {
    expect(isCommentPath('ana', comment), isTrue);
    for (final path in [
      'notes/a.typ',
      'notes/reviews/a.typ',
      'notes/reviews/from-ana.comments',
      'notes/reviews/from-ana.comments/../a.typ',
      'notes/reviews/from-ana.comments/sub/a.typ',
      'notes/reviews/from-ana.comments/.a.typ',
      'notes/reviews/from-ana.comments/a.json',
      r'notes/reviews/from-ana.comments/..\a.typ',
      'notes/reviews/from-marco.comments/a.typ',
      'notes/reviews/from-ana-phone.comments/a.typ',
      'x/notes/reviews/from-ana.comments/a.typ',
      groupSpacePath,
    ]) {
      expect(isCommentPath('ana', path), isFalse, reason: path);
      expect(trip().takesChange('ana', path), isFalse, reason: path);
    }
    expect(isCommentPath('..', 'notes/reviews/from-...comments/a.typ'), isFalse);
  });
}
