import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/src/enrich_alias.dart';

void main() {
  EnrichMentions apply(String line, {String? person, EnrichLoanHint? hint}) =>
      applyAliasHits(
        EnrichMentions(
          note: 'day',
          contentSha: '',
          mentions: [
            if (person != null)
              EnrichMention(surface: person, type: 'person', line: 1),
          ],
          loans: [?hint],
        ),
        [
          const EnrichAliasHit(1, 'Quest 3', ['TL-0201']),
        ],
        [line],
      );

  test('synthesizes borrowers and purposes from lab lines', () {
    final cases = <(String, String?, String?, String)>[
      (
        'Student 20231234 booked an appointment and used Quest 3',
        null,
        'Student 20231234',
        'consultation',
      ),
      (
        'for José Traça class student asked to use the yellow Quest 3',
        'José Traça',
        'student',
        'class',
      ),
      (
        'Студент 20239876 взял QUEST 3 домой',
        null,
        'Студент 20239876',
        'take-home',
      ),
      (
        'para a aula de José Traça o aluno 123 levou a Quest 3 para casa',
        'José Traça',
        'aluno 123',
        'class',
      ),
      (
        'для занятия José Traça студент 20239876 взял QUEST 3 домой',
        'José Traça',
        'студент 20239876',
        'class',
      ),
      ('Андрей взял QUEST 3', 'Андрей', 'Андрей', 'lab'),
      ('for José Traça class Quest 3', 'José Traça', 'José Traça', 'class'),
      ('на пару José Traça Quest 3', 'José Traça', 'José Traça', 'class'),
      (
        'para a turma de José Traça aluno 2 Quest 3',
        'José Traça',
        'aluno 2',
        'class',
      ),
      (
        'José Traça took Quest 3 for the weekend',
        'José Traça',
        'José Traça',
        'take-home',
      ),
      (
        'José Traça uses Quest 3 for research in the lab',
        'José Traça',
        'José Traça',
        'research',
      ),
      ('Жозе взял Quest 3 на выходные', 'Жозе', 'Жозе', 'take-home'),
      ('José levou o Quest 3 para casa', 'José', 'José', 'take-home'),
      ('José usa Quest 3 para investigação', 'José', 'José', 'research'),
      ('José usa Quest 3 para pesquisa', 'José', 'José', 'research'),
      ('Жозе использует Quest 3 для исследования', 'Жозе', 'Жозе', 'research'),
    ];
    for (final (line, person, borrower, purpose) in cases) {
      final hint = apply(line, person: person).loans.single;
      expect((hint.borrower, hint.purpose), (borrower, purpose), reason: line);
    }
  });

  test('corrects only a teacher borrower in a sidecar hint on plain text', () {
    const line =
        'for #tylog.ref-note("teacher")[José Traça] class student 123 took Quest 3';
    final corrected = apply(
      line,
      person: 'José Traça',
      hint: const EnrichLoanHint(line: 1, borrower: 'José Traça', topic: 'VR'),
    ).loans.single;
    expect(
      (corrected.borrower, corrected.purpose, corrected.topic),
      ('student 123', 'class', 'VR'),
    );
    final kept = apply(
      line,
      person: 'José Traça',
      hint: const EnrichLoanHint(line: 1, borrower: 'student', purpose: 'lab'),
    ).loans.single;
    expect((kept.borrower, kept.purpose), ('student 123', 'class'));
    final alone = apply(
      'for José Traça class Quest 3',
      person: 'José Traça',
      hint: const EnrichLoanHint(
        line: 1,
        borrower: 'José Traça',
        purpose: 'lab',
      ),
    ).loans.single;
    expect((alone.borrower, alone.purpose), ('José Traça', 'class'));
    final subject = apply(
      'José Traça uses Quest 3 for research',
      person: 'José Traça',
      hint: const EnrichLoanHint(line: 1, purpose: 'research'),
    ).loans.single;
    expect((subject.borrower, subject.purpose), ('José Traça', 'research'));
  });

  test('writes and compiles a synthesized teacher-class loan', () {
    const line =
        '- for #tylog.ref-note("lab-person-7")[José Traça] class student asked to use the yellow Quest 3';
    const source =
        '#show: tylog.note.with(id: "day", title: "Day", kind: "daily")\n\n$line\n';
    const teacher = NoteRef(
      id: 'lab-person-7',
      path: 'teacher.typ',
      title: 'José Traça',
      kind: 'person',
      outgoingLinks: [],
    );
    const equipment = NoteRef(
      id: 'TL-0201',
      path: 'quest.typ',
      title: 'yellow Quest 3',
      kind: 'equipment',
      outgoingLinks: [],
    );
    const day = NoteRef(
      id: 'day',
      path: 'day.typ',
      title: 'Day',
      kind: 'daily',
      outgoingLinks: [],
    );
    final memory = EnrichMemory.build(
      VaultIndex(
        notesByPath: {teacher.path: teacher, equipment.path: equipment},
        backlinksByTarget: const {},
      ),
    );
    final hints = applyAliasHits(
      const EnrichMentions(
        note: 'day',
        contentSha: '',
        mentions: [
          EnrichMention(surface: 'José Traça', type: 'person', line: 3),
        ],
      ),
      const [
        EnrichAliasHit(3, 'yellow Quest 3', ['TL-0201']),
      ],
      source.split('\n'),
    );
    final offer = enrichLoanOffers(
      hints,
      source,
      memory,
      resolveMentions(hints, day, memory),
    ).single;
    final result = trackAsLoan(
      source,
      offer,
      'loan-class',
      DateTime.utc(2026, 11, 12, 10),
    );
    expect(
      result,
      '#show: tylog.note.with(id: "day", title: "Day", kind: "daily")\n\n'
      '#tylog.task(\n  id: "loan-class",\n  text: "for José Traça class student asked to use the yellow Quest 3",\n'
      '  assignees: ("lab-person-7",),\n'
      '  properties: ("loan": true, "purpose": "class", "equipment": ("TL-0201",), "borrower": "student", "clocked": (("2026-11-12T10:00:00.000Z", none),),),\n'
      '  status: "doing",\n)\n',
    );
    if (Process.runSync('which', ['typst']).exitCode != 0) return;
    final repo = Directory.current.parent.parent;
    final dir = Directory('${repo.path}/.dart_tool/loan_hint_test')
      ..createSync(recursive: true);
    try {
      final file = File('${dir.path}/loan.typ')
        ..writeAsStringSync('#import "/typst/tylog/lib.typ" as tylog\n$result');
      final compiled = Process.runSync('typst', [
        'compile',
        '--root',
        repo.path,
        file.path,
        '${file.path}.pdf',
      ]);
      expect(compiled.exitCode, 0, reason: '${compiled.stderr}');
    } finally {
      dir.deleteSync(recursive: true);
    }
  });
}
