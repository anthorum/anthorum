/// Realistic sample diagrams for layout checks (test/audit) and the
/// layout audit screenshots. Each is what a user would type in a note.
const flowchartSamples = <String, String>{
  'flow_login': '''
flowchart TD
  Start([Open app]) --> Signed{Signed in?}
  Signed -->|Yes| Home[Show Today]
  Signed -->|No| Login[Login form]
  Login --> Check{Password ok?}
  Check -->|No| Login
  Check -->|Yes| Sync[Start sync]
  Sync --> Home
''',
  'flow_order': '''
flowchart TD
  A[Order received] --> B{In stock?}
  B -->|Yes| C[Pick items]
  B -->|No| D[Back-order]
  D --> E[Notify customer]
  E --> F[Wait for supplier]
  F --> C
  C --> G[Pack]
  G --> H[Ship]
  A --> I[Send receipt]
  I --> H
  H --> J([Done])
''',
  'flow_pipeline_lr': '''
flowchart LR
  Write[Write note] --> Save[Autosave]
  Save --> Index[Update index]
  Save --> Upload[Upload to Nextcloud]
  Index --> Search[Search ready]
  Upload --> Confirm{Listed again?}
  Confirm -->|No| Upload
  Confirm -->|Yes| Done[Synced]
''',
  'flow_triage': '''
flowchart TD
  Bug[Bug report] --> Repro{Reproducible?}
  Repro -->|No| Ask[Ask for steps]
  Ask --> Bug
  Repro -->|Yes| Sev{Severity}
  Sev -->|Crash| P0[Fix now]
  Sev -->|Wrong data| P1[Fix this week]
  Sev -->|Cosmetic| P2[Backlog]
  P0 --> Test[Write test]
  P1 --> Test
  Test --> Release[Release]
  P2 --> Release
''',
  'flow_sync_groups': '''
flowchart TD
  Edit[Edit note] --> Save[Autosave]
  subgraph Phone
    Save --> Outbox[Queue upload]
  end
  subgraph Server [Nextcloud]
    Inbox[Receive file] --> Store[Store version]
  end
  Outbox --> Inbox
  Store --> Notify[Notify other devices]
  subgraph Laptop
    Pull[Pull change] --> Merge{Conflict?}
    Merge -->|No| Show[Show note]
    Merge -->|Yes| Ask[Ask which to keep]
  end
  Notify --> Pull
''',
  'flow_thesis_nested_lr': '''
flowchart LR
  Sources[Read sources] --> Intro & Method
  subgraph Thesis [Thesis chapters]
    direction LR
    subgraph Draft
      Intro[Introduction] & Method[Method] --> Review[Supervisor review]
    end
    Review --> Final[Final text]
  end
  Final --> Submit([Submit])
''',
};

/// The FlowGroove "Waiting for the host" loop: two opposite arrows.
const flowLoopSample = <String, String>{
  'flow_host_loop': '''
flowchart TD
  Join([Join session]) --> Wait[Waiting for the host]
  Wait -->|Host starts| Live[Live session]
  Live -->|Host pauses| Wait
  Live --> Leave{Leave?}
  Leave -->|Yes| End([Done])
  Leave -->|No| Live
''',
};

const mindmapSamples = <String, String>{
  'mindmap_thesis': '''
mindmap
  root((Thesis))
    Research
      Literature review
      Interviews
      Survey
    Prototype
      TyLog app
      Sync
      Layout engine
    Writing
      Introduction
      Method
      Results
      Discussion
    Defence
      Slides
      Rehearsal
''',
};

const erSamples = <String, String>{
  'er_lab': '''
erDiagram
  STUDENT ||--o{ LOAN : borrows
  ITEM ||--o{ LOAN : "lent in"
  PLACE ||--o{ ITEM : stores
  STUDENT {
    int number
    string name
    string email
  }
  ITEM {
    int id
    string name
    string code
  }
  LOAN {
    date out
    date due
    date back
  }
  PLACE {
    string code
    string room
  }
''',
};

/// User journeys (Mermaid `journey`): sections of steps with a score each.
const journeySamples = {
  'journey_day': '''journey
  title My working day
  section Go to work
    Make tea: 5: Me
    Go upstairs: 3: Me
    Do work: 1: Me, Cat
  section Go home
    Go downstairs: 5: Me
    Sit down: 5: Me
''',
  'journey_loan': '''journey
  title Borrowing a camera from the lab
  section Find it
    Search the lab site: 4: Student
    Check it is free: 3: Student
  section Ask
    Write to the lab: 2: Student
    Approve the loan: 4: Technician
  section Pick up
    Wait at the counter: 1: Student
    Sign the form: 3: Student, Technician
    Take it home: 5: Student
''',
};

const allMermaidSamples = {
  ...flowchartSamples,
  ...flowLoopSample,
  ...mindmapSamples,
  ...erSamples,
};

/// A long process: six phases, each review with a decision, a fix loop and
/// a backlog branch that joins again. Too big for one page.
String longProcessSample() {
  final b = StringBuffer('flowchart TD\n  S([Start]) --> P0a\n');
  const phases = [
    'Apply',
    'Interview',
    'Offer',
    'Contract',
    'Equipment',
    'First week',
  ];
  for (var p = 0; p < phases.length; p++) {
    final n = phases[p];
    b
      ..writeln('  P${p}a[$n: collect papers] --> P${p}b[$n: review]')
      ..writeln('  P${p}b --> P${p}c{$n ok?}')
      ..writeln('  P${p}c -->|No| P${p}d[$n: fix and resend]')
      ..writeln('  P${p}d --> P${p}b')
      ..writeln('  P${p}c -->|Yes| P${p}e[$n: notify team]')
      ..writeln('  P${p}c -->|Later| P${p}f[$n: park in backlog]')
      ..writeln('  P${p}f --> P${p}e');
    if (p + 1 < phases.length) b.writeln('  P${p}e --> P${p + 1}a');
  }
  b.writeln('  P5e --> E([Done])');
  return b.toString();
}
