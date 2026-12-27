import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

// SC.1 (ADR 0005): `/loan` read from lines as they are written.
void main() {
  const esp = NoteRef(
    id: 'TL-0100',
    path: 'esp.typ',
    title: 'ESP32 TL-0100',
    kind: 'equipment',
    aliases: ['esp32'],
    outgoingLinks: [],
  );
  const sonar = NoteRef(
    id: 'TL-0101',
    path: 'sonar.typ',
    title: 'Ultrasonic sensor TL-0101',
    kind: 'equipment',
    aliases: ['ultrasonic sensor'],
    outgoingLinks: [],
  );
  const petya = NoteRef(
    id: 'petya',
    path: 'petya.typ',
    title: 'Petya',
    kind: 'person',
    outgoingLinks: [],
  );
  const index = VaultIndex(
    notesByPath: {'esp.typ': esp, 'sonar.typ': sonar, 'petya.typ': petya},
    backlinksByTarget: {},
  );
  const line = '- 17:38 student Petya 20262033 /loan esp32, ultrasonic sensor';

  test('borrower before /loan, several items, no verb', () {
    final offer = typedLoanOffers(line, 'day', index).single;
    expect(offer.isReturn, isFalse);
    expect(offer.borrower, 'Petya');
    expect(offer.person?.id, 'petya');
    expect(offer.studentNumber, '20262033');
    expect(offer.equipment.map((e) => e.id), ['TL-0100', 'TL-0101']);
    expect(offer.missingEquipment, isEmpty);
    expect(offer.channel, 'typed');
  });

  test('an item not in the inventory is kept as a warning', () {
    final offer = typedLoanOffers(
      '- 09:10 Ana /loan esp32, arduino mega',
      'day',
      index,
    ).single;
    expect(offer.borrower, 'Ana');
    expect(offer.equipment.map((e) => e.id), ['TL-0100']);
    expect(offer.missingEquipment, ['arduino mega']);
    final card = enrichLineCards(
      decisions: const [],
      loans: [offer],
      lines: const ['- 09:10 Ana /loan esp32, arduino mega'],
    ).single;
    expect(card.warning, 'Not in inventory: arduino mega');
  });

  test('to and due still work after /loan in the middle of a line', () {
    final offer = typedLoanOffers(
      '- 10:00 /loan out esp32 to Petya due 2026-12-20',
      'day',
      index,
    ).single;
    expect(offer.person?.id, 'petya');
    expect(offer.due, '2026-12-20');
    expect(offer.equipment.single.id, 'TL-0100');
  });

  test('return with several items, after a time', () {
    final offer = typedLoanOffers(
      '- 18:02 /loan return esp32, ultrasonic sensor',
      'day',
      index,
    ).single;
    expect(offer.isReturn, isTrue);
    expect(offer.equipment.length, 2);
  });

  test('not a command: no borrower, a URL, a task line', () {
    expect(
      typedLoanOffers(
        '/loan esp32\n- see https://example.com/loan esp32\n'
            '#tylog.task(id: "t", text: "/loan out esp32 to Petya", status: "doing")',
        'day',
        index,
      ),
      isEmpty,
    );
  });

  test('the written task compiles', () {
    final offer = typedLoanOffers(line, 'day', index).single;
    final result = trackAsLoan(
      line,
      offer,
      'loan-line',
      DateTime.utc(2026, 12, 11),
    );
    expect(result, contains('"equipment": ("TL-0100", "TL-0101",)'));
    expect(result, contains('"borrower": "Petya"'));
    expect(result, contains('"student_number": "20262033"'));
    expect(
      loanRows(
        const VaultIndex(
          notesByPath: {},
          backlinksByTarget: {},
          tasks: [
            TaskRef(
              id: 'loan-line',
              notePath: 'day.typ',
              text: 'x',
              properties: {
                'loan': true,
                'equipment': ['TL-0100'],
                'borrower': 'Petya',
                'student_number': '20262033',
              },
            ),
          ],
        ),
      ).single['student_number'],
      '20262033',
    );
    if (Process.runSync('which', ['typst']).exitCode != 0) {
      markTestSkipped('typst not on PATH');
      return;
    }
    final repo = Directory.current.parent.parent.path;
    final dir = Directory('$repo/.dart_tool/typed_loan_line_test')
      ..createSync(recursive: true);
    try {
      final file = File('${dir.path}/loan.typ')
        ..writeAsStringSync('#import "/typst/tylog/lib.typ" as tylog\n$result');
      final compiled = Process.runSync('typst', [
        'compile',
        '--root',
        repo,
        file.path,
        '${file.path}.pdf',
      ]);
      expect(compiled.exitCode, 0, reason: '${compiled.stderr}');
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  test('a raw block on one line does not hide what follows', () {
    String day(String raw) => '= 2026-12-01\n\n$raw\n$line\n';
    expect(typedLoanOffers(day('```x```'), 'day', index), hasLength(1));
    expect(typedLoanOffers(day('```\n$line\n```'), 'day', index), hasLength(1));
    expect(
      typedLoanOffers(day('````\n```\n$line\n````'), 'day', index),
      hasLength(1),
    );
    expect(typedLoanOffers(day('```\n$line'), 'day', index), isEmpty);
  });
}
