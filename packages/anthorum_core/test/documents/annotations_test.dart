import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

Future<LocalVaultStorage> _vault(String name) async {
  final dir = await Directory.systemTemp.createTemp(name);
  addTearDown(() => dir.delete(recursive: true));
  return LocalVaultStorage(dir);
}

Future<void> _makeSharedSpace(VaultStorage space) => space.writeText(
  '_system/share.json',
  jsonEncode(
    const ShareSpaceRecord(
      id: 'thesis',
      name: 'Thesis',
      owner: 'Ana',
      ownerId: 'owner1',
      version: 3,
      builtAt: '2026-12-15T10:00:00.000Z',
      files: {},
    ).toJson(),
  ),
);

const _chapter =
    'Memory is kept in notes. The archive keeps everything. '
    'Later, the archive keeps everything again, in a second place.';

void main() {
  group('anchoring', () {
    test('selection keeps 32 characters of context and anchors back', () {
      final start = _chapter.indexOf('archive');
      final a = annotationFromSelection(
        text: _chapter,
        start: start,
        end: start + 'archive'.length,
        id: 'a-1',
        target: 'chapters/01-intro',
        kind: AnnotationKind.highlight,
      );
      expect(a.quote, 'archive');
      expect(a.prefix, _chapter.substring(max(0, start - 32), start));
      expect(anchorAnnotation(_chapter, a), (start: start, end: start + 7));
    });

    test('a repeated quote is told apart by its context', () {
      final second = _chapter.lastIndexOf('archive keeps everything');
      final a = annotationFromSelection(
        text: _chapter,
        start: second,
        end: second + 'archive keeps everything'.length,
        id: 'a-2',
        target: 't',
        kind: AnnotationKind.comment,
        comment: 'Repeated on purpose?',
      );
      expect(anchorAnnotation(_chapter, a)?.start, second);
      // Text edited before the span: still found by its context.
      final edited = 'New first line. $_chapter';
      expect(anchorAnnotation(edited, a)?.start, second + 16);
    });

    test('a vanished quote or an exact tie gives null', () {
      const a = Annotation(
        id: 'a',
        target: 't',
        kind: AnnotationKind.highlight,
        quote: 'archive keeps everything',
      );
      expect(anchorAnnotation(_chapter, a), isNull);
      expect(anchorAnnotation('nothing here', a), isNull);
    });

    test('an empty selection is refused', () {
      expect(
        () => annotationFromSelection(
          text: 'abc',
          start: 1,
          end: 1,
          id: 'a',
          target: 't',
          kind: AnnotationKind.highlight,
        ),
        throwsRangeError,
      );
    });

    test('ids are readable and dated', () {
      final id = newAnnotationId(DateTime(2026, 12, 15), Random(1));
      expect(id, matches(RegExp(r'^a-20261215-[a-z0-9]{6}$')));
    });
  });

  group('review note', () {
    final annotations = [
      const Annotation(
        id: 'a-1',
        target: 'chapter-01',
        kind: AnnotationKind.comment,
        quote: 'He said "yes"\nand left',
        prefix: 'before ',
        suffix: ' after',
        comment: 'Cite this [source]? #1',
        author: 'Prof',
        created: '2026-12-15T12:00:00Z',
      ),
      const Annotation(
        id: 'a-2',
        target: 'chapter-01',
        kind: AnnotationKind.tag,
        quote: 'archive',
        tag: 'archive',
      ),
      const Annotation(
        id: 'a-3',
        target: 'chapter-01',
        kind: AnnotationKind.entity,
        quote: 'Warburg',
        entity: 'aby-warburg',
        resolved: true,
      ),
    ];

    test('resolves and reopens one annotation in place', () {
      final source = renderReviewNote(
        target: 'chapter-01',
        targetTitle: 'Chapter 1',
        annotations: annotations,
      );
      final resolved = setAnnotationResolved(source, 'a-1', true);
      final parsed = {for (final a in parseAnnotations(resolved)) a.id: a};
      expect(parsed['a-1']!.resolved, isTrue);
      expect(parsed['a-2']!.resolved, isFalse);
      expect(
        resolved,
        renderReviewNote(
          target: 'chapter-01',
          targetTitle: 'Chapter 1',
          annotations: [
            annotations[0].copyWith(resolved: true),
            ...annotations.skip(1),
          ],
        ),
      );
      final reopened = setAnnotationResolved(resolved, 'a-3', false);
      expect(
        {for (final a in parseAnnotations(reopened)) a.id: a}['a-3']!.resolved,
        isFalse,
      );
      expect(reopened, isNot(contains('- (resolved) #tylog.ref-note')));
      expect(setAnnotationResolved(source, 'missing', true), source);
    });

    test('reviewer ids are folder-safe', () {
      expect(reviewerIdFromName('Prof. Ana Lopes'), 'prof-ana-lopes');
      expect(reviewerIdFromName('João Álvares'), 'jo-o-lvares');
      final ids = [
        for (final name in ['Мария', 'Иван', 'Ana Мария', 'Ana Иван', 'Ana'])
          reviewerIdFromName(name),
      ];
      expect(ids.toSet(), hasLength(5));
      expect(ids.first, startsWith('reviewer-'));
      expect(ids.first, reviewerIdFromName(' мария '));
      expect(ids, everyElement(matches(RegExp(r'^[a-z0-9][a-z0-9-]{0,63}$'))));
      expect(reviewerIdFromName('  -X-  '), 'x');
    });

    test('round-trips every field through the rendered note', () {
      final source = renderReviewNote(
        target: 'chapter-01',
        targetTitle: 'Introduction',
        annotations: annotations,
        date: '2026-12-15',
      );
      expect(source, contains('kind: "review"'));
      expect(source, contains('"target": "chapter-01"'));
      final parsed = parseAnnotations(source);
      expect(
        [for (final a in parsed) a.toJson()],
        [for (final a in annotations) a.toJson()],
      );
      expect(source, contains('#tylog.tag("archive")'));
      expect(
        source,
        contains('#tylog.ref-note("aby-warburg")[#emph("Warburg")]'),
      );
      expect(source, contains('(resolved)'));
    });

    test('malformed lines are skipped; a repeated id keeps the last', () {
      final good = annotationLine(annotations.first);
      final newer = annotationLine(annotations.first.copyWith(resolved: true));
      final source = [
        '#metadata("not json") <tylog-annotation>',
        '#metadata("{\\"schema\\": 2}") <tylog-annotation>',
        good,
        newer,
      ].join('\n');
      final parsed = parseAnnotations(source);
      expect(parsed, hasLength(1));
      expect(parsed.single.resolved, isTrue);
    });

    test('upsert replaces by id and appends new ones', () {
      final changed = annotations[1].copyWith(comment: 'ok');
      final list = upsertAnnotation(annotations, changed);
      expect(list.map((a) => a.id), ['a-1', 'a-3', 'a-2']);
      expect(list.last.comment, 'ok');
    });

    test('paths are safe, one folder deep', () {
      expect(
        reviewNotePath('chapters/01 Intro'),
        'notes/reviews/chapters-01-intro.typ',
      );
      expect(reviewNotePath('x', inShare: true), 'mine/reviews/x.typ');
      // Signs that no file name takes still tell two pages apart.
      expect({
        for (final name in ['C++', 'C#', 'C']) reviewNotePath('pages/$name'),
      }, hasLength(3));
      expect(reviewNotePaths('pages/C#').first, 'notes/reviews/pages-c.typ');
      expect(reviewNoteId('Chapter 1'), 'review-chapter-1');
      expect(isReviewNotePath('mine/reviews/x.typ'), isTrue);
      expect(isReviewNotePath('mine/reviews/a/x.typ'), isFalse);
      expect(isReviewNotePath('mine/notes/x.typ'), isFalse);
      expect(isReviewNotePath('mine/reviews/../x.typ'), isFalse);
    });
  });

  group('review package', () {
    Future<VaultStorage> spaceWithReview() async {
      final space = await _vault('review-space-');
      await _makeSharedSpace(space);
      await space.writeText(
        reviewNotePath('chapter-01', inShare: true),
        renderReviewNote(
          target: 'chapter-01',
          targetTitle: 'Introduction',
          annotations: const [
            Annotation(
              id: 'a-1',
              target: 'chapter-01',
              kind: AnnotationKind.comment,
              quote: 'archive',
              comment: 'Define it.',
            ),
          ],
        ),
      );
      await space.writeText('mine/notes/private.typ', 'not sent');
      return space;
    }

    test(
      'carries only mine/reviews and installs under reviews/from-',
      () async {
        final space = await spaceWithReview();
        final package = await buildReviewPackage(
          space,
          reviewer: 'Prof. B',
          reviewerId: 'prof-b',
          builtAt: DateTime.utc(2026, 12, 16),
        );
        expect(package.paths, ['mine/reviews/chapter-01.typ']);
        final contents = parseReviewPackage(package.zip);
        expect(contents.folder, 'notes/reviews/from-prof-b-thesis');

        final vault = await _vault('review-owner-');
        final result = await installReview(vault, contents, ownerId: 'owner1');
        expect(result.written, [
          'notes/reviews/from-prof-b-thesis/chapter-01.typ',
        ]);
        expect(result.annotations, 1);
        final installed = parseAnnotations(
          await vault.readText(
            'notes/reviews/from-prof-b-thesis/chapter-01.typ',
          ),
        );
        expect(installed.single.comment, 'Define it.');
        expect(
          await vault.readText(
            'notes/reviews/from-prof-b-thesis/chapter-01.typ',
          ),
          contains('id: "review-chapter-01-from-prof-b-thesis",'),
        );
        expect(await vault.exists('mine/notes/private.typ'), isFalse);
      },
    );

    test('older or equal packages and other owners are refused', () async {
      final space = await spaceWithReview();
      Future<ReviewPackageContents> build(DateTime when) async =>
          parseReviewPackage(
            (await buildReviewPackage(
              space,
              reviewer: 'P',
              reviewerId: 'p',
              builtAt: when,
            )).zip,
          );
      final vault = await _vault('review-owner-');
      final first = await build(DateTime.utc(2026, 12, 16));
      await installReview(vault, first, ownerId: 'owner1');
      expect(
        () => installReview(vault, first, ownerId: 'owner1'),
        throwsStateError,
      );
      expect(
        () => installReview(vault, first, ownerId: 'someone-else'),
        throwsStateError,
      );
    });

    test('a newer package removes notes the reviewer dropped', () async {
      final space = await spaceWithReview();
      await space.writeText(
        reviewNotePath('chapter-02', inShare: true),
        renderReviewNote(
          target: 'chapter-02',
          targetTitle: 'Method',
          annotations: const [],
        ),
      );
      final vault = await _vault('review-owner-');
      Future<void> send(DateTime when) async => installReview(
        vault,
        parseReviewPackage(
          (await buildReviewPackage(
            space,
            reviewer: 'P',
            reviewerId: 'p',
            builtAt: when,
          )).zip,
        ),
        ownerId: 'owner1',
      );
      await send(DateTime.utc(2026, 12, 16));
      expect(
        await vault.exists('notes/reviews/from-p-thesis/chapter-02.typ'),
        isTrue,
      );
      await space.delete(reviewNotePath('chapter-02', inShare: true));
      await send(DateTime.utc(2026, 12, 17));
      expect(
        await vault.exists('notes/reviews/from-p-thesis/chapter-02.typ'),
        isFalse,
      );
      expect(
        await vault.exists('notes/reviews/from-p-thesis/chapter-01.typ'),
        isTrue,
      );
    });

    test('a non-shared vault or no review notes cannot build', () async {
      final plain = await _vault('review-plain-');
      expect(
        () => buildReviewPackage(
          plain,
          reviewer: 'P',
          reviewerId: 'p',
          builtAt: DateTime.utc(2026),
        ),
        throwsStateError,
      );
      final empty = await _vault('review-empty-');
      await _makeSharedSpace(empty);
      expect(
        () => buildReviewPackage(
          empty,
          reviewer: 'P',
          reviewerId: 'p',
          builtAt: DateTime.utc(2026),
        ),
        throwsStateError,
      );
    });

    test('a tampered or foreign file is refused', () async {
      final space = await spaceWithReview();
      final package = await buildReviewPackage(
        space,
        reviewer: 'P',
        reviewerId: 'p',
        builtAt: DateTime.utc(2026, 12, 16),
      );
      expect(
        () => parseReviewPackage(package.zip.sublist(0, 20)),
        throwsFormatException,
      );
    });
  });
}
