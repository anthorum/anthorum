import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/review_queue.dart';
import 'package:anthorum_core/anthorum_core.dart';
import '../support/temp_dir.dart';

class _CountingStorage extends LocalVaultStorage {
  _CountingStorage(super.root);
  int sidecarReads = 0;
  int sidecarBytes = 0;

  @override
  Stream<List<int>> openRead(String path, [int? start, int? end]) {
    if (path.startsWith('_system/enrich/audio/')) {
      sidecarReads++;
      sidecarBytes += (end ?? 1024 * 1024) - (start ?? 0);
    }
    return super.openRead(path, start, end);
  }
}

void main() {
  Future<(Directory, LocalVaultStorage)> healthVault({
    required Map<String, Object?> issue,
    required String source,
    Map<String, Object?>? proposal,
  }) async {
    final dir = await Directory.systemTemp.createTemp('health-model-fix');
    final storage = LocalVaultStorage(dir);
    await storage.writeText('notes/a.typ', source);
    await storage.writeText(
      '_system/health/2026-11-29.json',
      jsonEncode({
        'issues': [issue],
      }),
    );
    if (proposal != null) {
      await storage.writeText(
        '_system/format/proposals/f461baa702a69ae6a2fed71a945358d78a294a41.json',
        jsonEncode(proposal),
      );
    }
    return (dir, storage);
  }

  Map<String, Object?> compileIssue() => {
    'path': 'notes/a.typ',
    'code': 'typst-compile-error',
    'line': 3,
    'message': 'unclosed delimiter',
  };

  Map<String, Object?> modelProposal({String original = '- broken'}) => {
    'schema': 1,
    'path': 'notes/a.typ',
    'line': 3,
    'original': original,
    'fix': '- fixed',
    'error': 'unclosed delimiter',
    'model': 'm',
    'content_sha': 'sha',
    'at': 'now',
  };

  test('compile errors use a current model proposal', () async {
    final (dir, storage) = await healthVault(
      issue: compileIssue(),
      source: 'first\nsecond\n- broken\n',
      proposal: modelProposal(),
    );
    addTearDown(() => deleteTempDir(dir));
    final finding = (await loadHealthFindings(storage)).single;
    expect(finding.format?.code, 'model-fix');
    expect(finding.label, 'Typst error: unclosed delimiter');
  });

  test('compile errors without a proposal retain the report label', () async {
    final (dir, storage) = await healthVault(
      issue: compileIssue(),
      source: 'first\nsecond\n- broken\n',
    );
    addTearDown(() => deleteTempDir(dir));
    final finding = (await loadHealthFindings(storage)).single;
    expect(finding.format, isNull);
    expect(finding.label, 'Typst cannot compile this page');
  });

  test('stale model proposals do not become format findings', () async {
    final (dir, storage) = await healthVault(
      issue: compileIssue(),
      source: 'first\nsecond\n- changed\n',
      proposal: modelProposal(),
    );
    addTearDown(() => deleteTempDir(dir));
    final finding = (await loadHealthFindings(storage)).single;
    expect(finding.format, isNull);
  });

  test('scripted format findings are unchanged', () async {
    final issue = {
      'path': 'notes/a.typ',
      'code': 'markdown-heading',
      'line': 1,
      'original': '## Heading',
      'fix': '= Heading',
      'message': 'A Markdown heading; Typst headings start with =',
    };
    final (dir, storage) = await healthVault(
      issue: issue,
      source: '## Heading\n',
      proposal: modelProposal(),
    );
    addTearDown(() => deleteTempDir(dir));
    final finding = (await loadHealthFindings(storage)).single;
    expect(finding.code, 'markdown-heading');
    expect(finding.format?.code, 'markdown-heading');
    expect(finding.format?.fix, '= Heading');
    expect(finding.label, 'A Markdown heading; Typst headings start with =');
  });

  test('Incoming registry lists each review section in display order', () {
    expect(reviewQueueTypes.map((type) => type.label), [
      'Enrich mentions',
      'Tasks and dates',
      'Fill info',
      'OCR rows',
      'OpenLabTwin bookings',
      'Vault health',
      'Repairs',
      'Small models',
    ]);
  });

  test('health queue reads only the latest dated report', () async {
    final dir = await Directory.systemTemp.createTemp('health-review');
    addTearDown(() => deleteTempDir(dir));
    final storage = LocalVaultStorage(dir);
    await storage.writeText(
      '_system/health/2026-11-03.json',
      '{"issues":[{"path":"notes/old.typ","code":"unreadable"}]}',
    );
    await storage.writeText(
      '_system/health/2026-11-04.json',
      '{"issues":[{"path":"notes/new.typ","code":"missing-note-header"},{"path":"../outside.typ","code":"unreadable"}]}',
    );
    await storage.writeText('_system/health/not-a-date.json', '{"issues":[]}');
    final issues = await loadHealthFindings(storage);
    expect(issues, hasLength(1));
    expect(issues.single.path, 'notes/new.typ');
    expect(issues.single.code, 'missing-note-header');
  });

  test('a half written report leaves the one before it', () async {
    final dir = await Directory.systemTemp.createTemp('health-half');
    addTearDown(() => deleteTempDir(dir));
    final storage = LocalVaultStorage(dir);
    await storage.writeText(
      '_system/health/2026-11-04.json',
      '{"issues":[{"pa',
    );
    // None that can be read: no findings, and the rest of the list still shows.
    expect(await loadHealthFindings(storage), isEmpty);
    await storage.writeText(
      '_system/health/2026-11-03.json',
      '{"issues":[{"path":"notes/old.typ","code":"unreadable"}]}',
    );
    expect((await loadHealthFindings(storage)).single.path, 'notes/old.typ');
  });

  test('health format findings carry their fix and drop when stale', () async {
    final dir = await Directory.systemTemp.createTemp('health-format');
    addTearDown(() => deleteTempDir(dir));
    final storage = LocalVaultStorage(dir);
    await storage.writeText('daily/a.typ', 'x\n## Plan\n');
    await storage.writeText('daily/b.typ', 'x\n## Changed since\n');
    Map<String, Object?> finding(String path) => {
      'path': path,
      'code': 'markdown-heading',
      'line': 2,
      'original': '## Plan',
      'fix': '== Plan',
      'message': 'A Markdown heading; Typst headings start with =',
    };
    await storage.writeText(
      '_system/health/2026-11-28.json',
      jsonEncode({
        'issues': [finding('daily/a.typ'), finding('daily/b.typ')],
      }),
    );
    final issues = await loadHealthFindings(storage);
    expect(issues.map((i) => i.path), ['daily/a.typ']);
    expect(issues.single.format!.fix, '== Plan');
    expect(
      issues.single.label,
      'A Markdown heading; Typst headings start with =',
    );
  });

  test('audio proposals load and decisions hide them', () async {
    final dir = await Directory.systemTemp.createTemp('audio-review');
    addTearDown(() => deleteTempDir(dir));
    final storage = LocalVaultStorage(dir);
    await storage.writeText(
      '_system/enrich/audio/a.json',
      '{"note":"notes/audio.typ","items":[{"id":"audio:abc","text":"Send notes","date":"2026-11-06","kind":"task"}]}',
    );
    final rows = await loadAudioProposals(storage, []);
    expect(rows.single.text, 'Send notes');
    expect(rows.single.note, 'notes/audio.typ');
    final decision = Decision(
      at: 'now',
      device: 'd',
      item: rows.single.id,
      source: 'audio',
      action: 'rejected',
    );
    expect(await loadAudioProposals(storage, [decision]), isEmpty);
  });

  test('screenshot actions are proposals under their own source', () async {
    final dir = await Directory.systemTemp.createTemp('review-shots');
    addTearDown(() => deleteTempDir(dir));
    final storage = _CountingStorage(dir);
    await storage.writeText(
      '_system/enrich/actions/shot-x.json',
      '{"schema":1,"note":"screenshots/2026/11/shot-x.typ","items":[{"id":"shot:shot-x:0","title":"Jantar","text":"Jantar 20:30 · Tomar","kind":"agenda","date":"2026-11-12","time":"20:30","place":"Tomar"}]}',
    );
    await storage.writeText(
      '_system/enrich/actions/bad.json',
      '{"note":"notes/a.typ","items":[{"id":"x","text":"wrong folder"}]}',
    );
    final rows = await loadAudioProposals(storage, [
      Decision(
        at: 'now',
        device: 'd',
        item: 'shot:shot-x:0',
        source: 'audio',
        action: 'rejected',
      ),
    ]);
    final row = rows.single;
    expect(row.source, 'screenshot');
    expect(row.kind, 'agenda');
    expect(row.title, 'Jantar');
    expect((row.date, row.time, row.place), ('2026-11-12', '20:30', 'Tomar'));
    expect(
      await loadAudioProposals(storage, [
        Decision(
          at: 'now',
          device: 'd',
          item: 'shot:shot-x:0',
          source: 'screenshot',
          action: 'accepted',
        ),
      ]),
      isEmpty,
    );
  });

  test(
    'actionable sidecar summary reuses unchanged reads and invalidates edits',
    () async {
      final dir = await Directory.systemTemp.createTemp('review-summary');
      addTearDown(() => deleteTempDir(dir));
      final storage = _CountingStorage(dir);
      final summary = ActionableSidecarSummary();
      await storage.writeText(
        '_system/enrich/audio/a.json',
        '{"note":"notes/a.typ","items":[{"id":"a1","text":"first"}]}',
      );
      expect((await summary.audio(storage, [])).single.text, 'first');
      final firstReads = storage.sidecarReads;
      await summary.audio(storage, []);
      expect(storage.sidecarReads, firstReads);
      expect(
        await summary.audio(storage, [
          Decision(
            at: 'now',
            device: 'd',
            item: 'a1',
            source: 'audio',
            action: 'accepted',
          ),
        ]),
        isEmpty,
      );
      expect(storage.sidecarReads, firstReads);
      await storage.writeText(
        '_system/enrich/audio/a.json',
        '{"note":"notes/a.typ","items":[{"id":"a2","text":"second"}]}',
      );
      expect((await summary.audio(storage, [])).single.id, 'a2');
      expect(storage.sidecarReads, firstReads + 1);
    },
  );

  test('actionable sidecar reads have a fixed byte ceiling', () async {
    final dir = await Directory.systemTemp.createTemp('review-bound');
    addTearDown(() => deleteTempDir(dir));
    final storage = _CountingStorage(dir);
    final summary = ActionableSidecarSummary();
    await storage.writeText(
      '_system/enrich/audio/large.json',
      '{"note":"notes/a.typ","items":[]}${' ' * (1024 * 1024 + 500)}',
    );
    expect(await summary.audio(storage, []), isEmpty);
    expect(storage.sidecarBytes, 1024 * 1024);
  });

  test('audio and OCR sidecars return bounded pages in stable order', () async {
    final dir = await Directory.systemTemp.createTemp('review-pages');
    addTearDown(() => deleteTempDir(dir));
    final storage = LocalVaultStorage(dir);
    await storage.writeText(
      '_system/enrich/audio/a.json',
      jsonEncode({
        'note': 'notes/audio.typ',
        'items': [
          for (var i = 0; i < 23; i++) {'id': 'audio:$i', 'text': 'item $i'},
        ],
      }),
    );
    await storage.writeText(
      'ext/forms/rows.jsonl',
      [
        for (var i = 0; i < 23; i++)
          jsonEncode({
            'source_photo_hash': 'hash$i',
            'review': true,
            'fields': {'name': 'row $i'},
          }),
      ].join('\n'),
    );

    final audioFirst = await loadAudioProposals(storage, [], limit: 20);
    final audioNext = await loadAudioProposals(storage, [], offset: 20);
    final ocrFirst = await loadOcrReviewRows(storage, ['forms'], [], limit: 20);
    final ocrNext = await loadOcrReviewRows(storage, ['forms'], [], offset: 20);
    expect(audioFirst, hasLength(20));
    expect(audioNext, hasLength(3));
    expect(ocrFirst, hasLength(20));
    expect(ocrNext, hasLength(3));
    expect(audioFirst.last.id, 'audio:19');
    expect(audioNext.first.id, 'audio:20');
    expect(ocrFirst.last.id, 'ocr:forms:hash19');
    expect(ocrNext.first.id, 'ocr:forms:hash20');
  });
  test(
    'OCR review rows are loaded from mounts and ledger decisions hide them',
    () async {
      final dir = await Directory.systemTemp.createTemp('review-queue');
      addTearDown(() => deleteTempDir(dir));
      final storage = LocalVaultStorage(dir);
      await storage.writeText(
        'ext/forms/manifest.json',
        '{"template_id":"student","created":"2026-11-04T00:00:00Z"}',
      );
      await storage.writeText(
        'ext/forms/rows.jsonl',
        '{"source_photo_hash":"abc","review":true,"fields":{"name":{"value":"Ana","confidence":0.4,"crop":"crops/1.png"}}}\n{"source_photo_hash":"def","review":false,"fields":{}}\ninvalid\n',
      );
      final rows = await loadOcrReviewRows(storage, ['forms'], []);
      expect(rows, hasLength(1));
      expect(rows.single.fields, contains('Ana'));
      final decision = Decision(
        at: '2026-11-04',
        device: 'd',
        item: rows.single.id,
        source: 'ocr',
        action: 'accepted',
      );
      expect(await loadOcrReviewRows(storage, ['forms'], [decision]), isEmpty);
    },
  );
  test('review rows work in a mounted dataset without a manifest', () async {
    final root = await Directory.systemTemp.createTemp('review-mount');
    addTearDown(() => deleteTempDir(root));
    final main = LocalVaultStorage(Directory('${root.path}/vault'));
    final dataset = LocalVaultStorage(Directory('${root.path}/dataset'));
    await dataset.writeText(
      'rows.jsonl',
      '{"source_photo_hash":"abc","review":true,"fields":{"name":"Ana"}}\n',
    );
    final storage = CompositeVaultStorage(main, {'forms': dataset});
    final rows = await loadOcrReviewRows(storage, ['forms'], []);
    expect(rows.single.dataset, 'forms');
    expect(rows.single.fields, contains('Ana'));
    final decision = Decision(
      at: '2026-11-04',
      device: 'd',
      item: rows.single.id,
      source: 'ocr',
      action: 'rejected',
    );
    expect(await loadOcrReviewRows(storage, ['forms'], [decision]), isEmpty);
  });

  test('cluster changes read as short topic lines with sample tags', () {
    expect(
      clusterChangeTitle({
        'kind': 'merge',
        'from': ['ai-assistant', 'tech-software'],
        'to': ['tech-software'],
      }),
      'ai-assistant + tech-software',
    );
    expect(
      clusterChangeTitle({
        'kind': 'merge',
        'from': ['a', 'b'],
        'to': ['c'],
      }),
      'a + b → c',
    );
    expect(
      clusterChangeTitle({
        'kind': 'split',
        'from': ['a'],
        'to': ['x', 'y', 'z'],
      }),
      'a → x, y, z',
    );
    expect(
      clusterChangeTitle({
        'kind': 'rename',
        'from': ['ai'],
        'to': ['agents'],
      }),
      'ai → agents',
    );
    expect(
      clusterChangeSubtitle(
        {
          'kind': 'merge',
          'from': ['ai', 'none'],
        },
        {
          'ai': ['ai', 'llm', 'agents', 'rag', 'ollama', 'extra'],
        },
      ),
      'Merge groups · llm, agents, rag, ollama +1',
    );
    expect(
      clusterChangeSubtitle(
        {
          'kind': 'merge',
          'from': ['chat', 'thesis'],
        },
        {
          'chat': ['chat'],
          'thesis': ['thesis'],
        },
      ),
      'Merge groups',
    );
  });

  test(
    'fill drafts load, hide once decided, and apply without overwriting',
    () async {
      final dir = await Directory.systemTemp.createTemp('fill-drafts');
      addTearDown(() => deleteTempDir(dir));
      final storage = _CountingStorage(dir);
      await storage.writeText(
        '_system/enrich/fill/castle.json',
        jsonEncode({
          'note': 'notes/castle.typ',
          'title': 'Castle',
          'generated_at': 't1',
          'properties': {'type': 'castle', 'address': 'new address'},
          'sections': {'Кратко': 'Замок #1 на холме [x].', 'История': ''},
          'sources': [
            'https://pt.wikipedia.org/wiki/Castelo_de_X',
            'javascript:x',
          ],
        }),
      );
      await storage.writeText(
        '_system/enrich/fill/requests/castle.json',
        '{"note":"notes/castle.typ"}',
      );
      final drafts = await loadFillDrafts(storage, []);
      final draft = drafts.single;
      expect(draft.item, 'castle@t1');
      expect(draft.sections.keys, ['Кратко']);
      expect(draft.sources, ['https://pt.wikipedia.org/wiki/Castelo_de_X']);
      expect(
        await loadFillDrafts(storage, [
          Decision(
            at: 'n',
            device: 'd',
            item: 'castle@t1',
            source: 'fill',
            action: 'rejected',
          ),
        ]),
        isEmpty,
      );

      const page =
          '#import "/_system/tylog.typ" as tylog\n\n#show: tylog.note.with(\n  id: "castle",\n  title: "Castle",\n  kind: "place",\n  properties: (address: "old",),\n)\n\n= Castle\n\nMy own notes.\n';
      final applied = applyFillDraft(page, draft);
      final note = scanNote('notes/castle.typ', applied);
      expect(note.properties['type'], 'castle');
      expect(note.properties['address'], 'old');
      expect(
        applied,
        contains('My own notes.\n\n== Кратко\n\nЗамок \\#1 на холме \\[x\\].'),
      );
      expect(
        applied,
        contains('#link("https://pt.wikipedia.org/wiki/Castelo_de_X")'),
      );
      expect(applyFillDraft(applied, draft), applied, reason: 'idempotent');
      final vaultDir = await Directory.systemTemp.createTemp('fill-compile');
      addTearDown(() => deleteTempDir(vaultDir));
      await Directory('${vaultDir.path}/_system').create();
      await File(
        'typst/tylog/lib.typ',
      ).copy('${vaultDir.path}/_system/tylog.typ');
      await File('${vaultDir.path}/c.typ').writeAsString(applied);
      final result = await Process.run('typst', [
        'compile',
        '--root',
        vaultDir.path,
        '${vaultDir.path}/c.typ',
        '${vaultDir.path}/c.pdf',
      ]);
      expect(result.exitCode, 0, reason: result.stderr.toString());
    },
  );

  test('only a formatting problem that a card asks about leaves the list', () {
    PageFormatFinding table(String text) => PageFormatFinding.fromJson({
      'code': 'markdown-table',
      'line': 1,
      'original': text,
      'fix': '#table()',
      'message': 'A Markdown table',
    });
    final asked = HealthFinding(
      'notes/a.typ',
      'markdown-table',
      format: table('| a |'),
    );
    final other = HealthFinding(
      'notes/b.typ',
      'markdown-table',
      format: table('| a |'),
    );
    const plain = HealthFinding('notes/a.typ', 'broken-link');
    final all = [asked, other, plain];
    final card = HealRecord.proposed(
      detector: 'markdown-table',
      tier: 2,
      at: '2026-12-25T10:00:00Z',
      device: 'mac',
      subject: 'notes/a.typ',
      edits: const [
        HealEdit(
          path: 'notes/a.typ',
          start: 0,
          before: '| a |',
          after: '#table()',
        ),
      ],
    );
    expect(withoutRepairCards(all, [card]), [other, plain]);
    // No card: not loaded, rejected, or put off with Later.
    expect(withoutRepairCards(all, const []), all);
  });

  test('one damaged file hides neither the others nor itself', () async {
    final dir = await Directory.systemTemp.createTemp('review-damaged');
    addTearDown(() => deleteTempDir(dir));
    final storage = LocalVaultStorage(dir);
    const folder = '_system/enrich/audio';
    await storage.writeBytes('$folder/a.json', [0x7B, 0xFF, 0xFE]);
    await storage.writeText(
      '$folder/b.json',
      '{"note":"notes/audio.typ","items":[{"id":"audio:abc","text":"Send notes","date":"2026-11-06","kind":"task"}]}',
    );
    expect(await loadAudioProposals(storage, const []), hasLength(1));

    await storage.writeText('_system/health/2026-11-29.json', '{"iss');
    var told = 0;
    await loadHealthFindings(storage, onUnreadable: () => told++);
    expect(told, 1);
  });
}
