// What a person who can comment on a shared box writes, and what a paired
// device of theirs may not.
import 'package:anthorum/p2p/reader_guard.dart';
import 'package:anthorum/review/review_store.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/memory_vault.dart';

const _target = 'notes/plan.typ';

GroupSpace _trip() => GroupSpace(
  id: 'trip',
  name: 'Trip',
  rolesAt: 1,
  members: [
    GroupMember(
      id: 'marco',
      name: 'Marco',
      role: GroupRole.owner,
      knowsRoles: true,
      devices: {groupDeviceId('m'): 'Mac'},
    ),
    GroupMember(
      id: 'ana',
      name: 'Ana',
      role: GroupRole.read,
      comments: true,
      knowsRoles: true,
      devices: {groupDeviceId('a'): 'Phone'},
    ),
  ],
);

Future<MemoryVault> _box(String me) async {
  final storage = MemoryVault();
  await createGroupSpace(storage, _trip());
  await writeGroupMe(storage, me);
  return storage;
}

Annotation _mark(String id, String text) => Annotation(
  id: id,
  target: _target,
  kind: AnnotationKind.comment,
  quote: 'noon',
  comment: text,
  created: '2027-01-01T10:00:00Z',
);

void main() {
  test('a comment goes to their own folder, under their name', () async {
    final storage = await _box('ana');
    await storage.createDirectory('notes/reviews');
    final box = renderReviewNote(
      target: _target,
      targetTitle: 'Plan',
      annotations: [_mark('of-marco', 'Yes')],
      date: '2027-01-01',
    );
    await storage.writeText(reviewNotePath(_target), box);
    await saveAnnotation(
      storage,
      target: _target,
      targetTitle: 'Plan',
      annotation: _mark('of-ana', 'At one?'),
      now: DateTime.utc(2027),
    );
    final path =
        '${commentFolder('ana')}/${reviewNotePath(_target).split('/').last}';
    expect(isCommentPath('ana', path), isTrue);
    final note = await storage.readText(path);
    expect(note, contains('id: "${reviewNoteId(_target)}-from-ana"'));
    // The box's note is as it was.
    expect(await storage.readText(reviewNotePath(_target)), box);

    final mine = await loadDocumentReview(storage, _target);
    expect(mine.ownOnly, isTrue);
    expect(mine.own.single.author, 'Ana');
    expect(mine.received['from-this box']!.single.id, 'of-marco');

    // Another's mark is not theirs to resolve.
    await resolveAnnotation(
      storage,
      target: _target,
      id: 'of-marco',
      resolved: true,
      from: 'from-this box',
    );
    expect(await storage.readText(reviewNotePath(_target)), box);
    await resolveAnnotation(
      storage,
      target: _target,
      id: 'of-ana',
      resolved: true,
    );
    expect(
      (await loadDocumentReview(storage, _target)).own.single.resolved,
      isTrue,
    );
  });

  test('the others see the comment on its page', () async {
    final commenter = await _box('ana'), owner = await _box('marco');
    await saveAnnotation(
      commenter,
      target: _target,
      targetTitle: 'Plan',
      annotation: _mark('of-ana', 'At one?'),
      now: DateTime.utc(2027),
    );
    final sent = await buildGroupBundle(
      commenter,
      memberId: 'ana',
      now: DateTime.utc(2027),
    );
    final result = await applyGroupBundle(
      owner,
      sent.zip,
      now: DateTime.utc(2027),
    );
    expect(result.refused, isEmpty);
    final seen = await loadDocumentReview(owner, _target);
    expect(seen.ownOnly, isFalse);
    expect(seen.received['from-ana.comments']!.single.comment, 'At one?');
  });

  test('a paired device of theirs is a reader there', () async {
    final storage = await _box('marco');
    expect(await peerOnlyReads(storage, 'a'), isTrue);
    final raised = _trip().toJson();
    ((raised['members'] as List)[1] as Map).remove('comments');
    expect(
      await peopleListFits(
        storage,
        'a',
        GroupSpace.fromJson(raised)!.toBytes(),
      ),
      isFalse,
    );
    expect(await peopleListFits(storage, 'a', _trip().toBytes()), isTrue);
  });
}
