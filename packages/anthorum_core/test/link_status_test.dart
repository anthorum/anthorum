import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  const index = VaultIndex(
    notesByPath: {
      'daily/a.typ': NoteRef(
        id: 'a',
        path: 'daily/a.typ',
        title: 'A',
        outgoingLinks: [],
      ),
      'notes/b.typ': NoteRef(
        id: 'b1',
        path: 'notes/b.typ',
        title: 'Berta',
        outgoingLinks: [],
      ),
    },
    backlinksByTarget: {},
  );

  EnrichFeedback feedback({
    String note = 'daily/a.typ',
    String entity = 'b1',
    bool accepted = true,
    bool shown = false,
    String? proposedBy = 'auto',
    String at = '2026-01-01T10:00:00Z',
  }) => EnrichFeedback(
    surface: 'Berta',
    entity: entity,
    accepted: accepted,
    note: note,
    at: at,
    proposedBy: proposedBy,
    shown: shown,
  );

  Decision decision({
    String item = 'daily/a.typ',
    String source = 'incoming',
    String action = 'accepted',
    String? target = 'b1',
    String at = '2026-01-01T10:00:00Z',
  }) => Decision(
    at: at,
    device: 'device',
    item: item,
    source: source,
    action: action,
    target: target,
  );

  LinkStatus status({
    String path = 'daily/a.typ',
    String target = 'b1',
    List<Decision> ledger = const [],
    List<EnrichFeedback> feedbackRows = const [],
    VaultIndex vault = index,
  }) => linkStatus(path, target, ledger, vault, feedbackRows);

  test('no feedback and no ledger rows is source', () {
    expect(status(), LinkStatus.source);
  });

  test('accepted automatic feedback is machine', () {
    expect(status(feedbackRows: [feedback()]), LinkStatus.machine);
  });

  for (final proposedBy in [null, 'llm', 'llm:m']) {
    test('accepted feedback proposed by $proposedBy is user', () {
      expect(
        status(feedbackRows: [feedback(proposedBy: proposedBy)]),
        LinkStatus.user,
      );
    });
  }

  test('later rejection after automatic acceptance is outdated', () {
    expect(
      status(
        feedbackRows: [
          feedback(at: '2026-01-01T10:00:00Z'),
          feedback(
            accepted: false,
            proposedBy: null,
            at: '2026-01-01T11:00:00Z',
          ),
        ],
      ),
      LinkStatus.outdated,
    );
  });

  test('later automatic acceptance after rejection is machine', () {
    expect(
      status(
        feedbackRows: [
          feedback(accepted: false, at: '2026-01-01T10:00:00Z'),
          feedback(at: '2026-01-01T11:00:00Z'),
        ],
      ),
      LinkStatus.machine,
    );
  });

  test('later list entry wins equal timestamps', () {
    expect(
      status(
        feedbackRows: [
          feedback(),
          feedback(accepted: false, at: '2026-01-01T10:00:00Z'),
        ],
      ),
      LinkStatus.outdated,
    );
  });

  test('feedback for another path or entity is ignored', () {
    expect(
      status(feedbackRows: [feedback(note: 'daily/other.typ')]),
      LinkStatus.source,
    );
    expect(
      status(feedbackRows: [feedback(entity: 'other')]),
      LinkStatus.source,
    );
  });

  test('shown feedback is ignored', () {
    expect(status(feedbackRows: [feedback(shown: true)]), LinkStatus.source);
  });

  test('missing target is outdated regardless of events', () {
    expect(status(target: 'missing'), LinkStatus.outdated);
    expect(
      status(target: 'missing', feedbackRows: [feedback()]),
      LinkStatus.outdated,
    );
    expect(
      status(target: 'missing', ledger: [decision()]),
      LinkStatus.outdated,
    );
  });

  test('accepted ledger row is user and rejected row is outdated', () {
    expect(status(ledger: [decision()]), LinkStatus.user);
    expect(status(ledger: [decision(action: 'rejected')]), LinkStatus.outdated);
  });

  test('enrichment ledger row and other item are ignored', () {
    expect(status(ledger: [decision(source: 'enrich')]), LinkStatus.source);
    expect(
      status(ledger: [decision(item: 'daily/other.typ')]),
      LinkStatus.source,
    );
  });

  test('ledger and feedback events are ordered together by at', () {
    expect(
      status(
        ledger: [decision(action: 'rejected', at: '2026-01-01T11:00:00Z')],
        feedbackRows: [feedback(at: '2026-01-01T10:00:00Z')],
      ),
      LinkStatus.outdated,
    );
    expect(
      status(
        ledger: [decision(action: 'rejected', at: '2026-01-01T10:00:00Z')],
        feedbackRows: [feedback(at: '2026-01-01T11:00:00Z')],
      ),
      LinkStatus.machine,
    );
  });
}
