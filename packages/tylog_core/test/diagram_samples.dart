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

const allMermaidSamples = {
  ...flowchartSamples,
  ...flowLoopSample,
  ...mindmapSamples,
  ...erSamples,
};
