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

/// UML diagrams as people write them in notes and theses.
const umlSamples = <String, String>{
  'class_vault': '''
classDiagram
  direction TB
  class VaultStorage {
    <<interface>>
    +readText(path) Future~String~
    +writeText(path, text) Future~void~
    +list(path) List~Entry~
  }
  class LocalVaultStorage {
    -Directory root
    +readText(path) Future~String~
  }
  class NextcloudStorage {
    -Uri server
    -String etag
    +upload(file)
  }
  class Note {
    +String id
    +String title
    +List~Tag~ tags
    +links() List~Note~
  }
  class Task {
    +String text
    +Date due
    +bool done
  }
  class Person
  VaultStorage <|.. LocalVaultStorage
  VaultStorage <|.. NextcloudStorage
  VaultStorage "1" o-- "0..*" Note : holds
  Note "1" *-- "0..*" Task : contains
  Task "0..*" --> "0..1" Person : assigned to
  Note ..> Person : mentions
''',
  'class_study': '''
classDiagram
  namespace Study {
    class Participant {
      +int age
      +consent() bool
    }
    class Session {
      +Date start
      +record()
    }
  }
  class Measurement {
    <<abstract>>
    +float value
    +unit()* String
  }
  class HeartRate
  class Questionnaire
  Participant "1" --> "1..*" Session : attends
  Session *-- Measurement
  Measurement <|-- HeartRate
  Measurement <|-- Questionnaire
  note for Measurement "One row per reading"
''',
  'state_article': '''
stateDiagram-v2
  [*] --> Draft
  Draft --> Submitted : send
  Submitted --> InReview : editor accepts
  Submitted --> Rejected : desk reject
  state InReview {
    [*] --> Reviewer1
    Reviewer1 --> Reviewer2
    Reviewer2 --> [*]
  }
  InReview --> Decision
  state Decision <<choice>>
  Decision --> Draft : major revision
  Decision --> Accepted : minor or none
  Accepted --> [*]
  Rejected --> [*]
  note right of Draft : Version 1 is shared with the supervisor
''',
  'sequence_sync': '''
sequenceDiagram
  autonumber
  actor Ana
  participant P as Phone
  participant N as Nextcloud
  participant M as Mac
  Ana->>P: Edit note
  P->>P: Save locally
  P->>+N: Upload (ETag 41)
  alt nobody else changed it
    N-->>P: 201 stored
  else changed on the Mac
    N-->>-P: 412 conflict
    P->>N: Get the other copy
    N-->>P: Text of the Mac
    Note over P,N: Both copies are merged line by line
  end
  loop every minute
    M->>N: Anything new?
    N-->>M: ETag 42
  end
  M-)Ana: Show the note
''',
  'usecase_library': '''
usecase
  actor Student
  actor Librarian
  systemBoundary Library
    Search(Search catalogue)
    Borrow(Borrow a book)
    Login(Sign in)
    Fine(Pay a fine)
    Add(Add a new book)
  end
  Student --> Search
  Student --> Borrow
  Librarian --> Add
  Borrow ..> Login : include
  Fine ..> Borrow : extend
''',
};

/// Mermaid types drawn along an axis.
const axisSamples = <String, String>{
  'gantt_thesis': '''
gantt
  title Thesis plan 2027
  dateFormat YYYY-MM-DD
  excludes weekends
  section Reading
    Literature review      :done, lit, 2027-01-04, 30d
    Research questions     :active, rq, after lit, 10d
  section Study
    Ethics approval        :crit, eth, 2027-02-01, 15d
    Pilot with 3 people    :pilot, after eth, 5d
    Main study             :main, after pilot, 25d
    Data complete          :milestone, after main, 0d
  section Writing
    Method chapter         :2027-03-01, 20d
    Final draft            :crit, after main, 30d
''',
  'timeline_typesetting': '''
timeline
  title Typesetting
  section Metal
    1450 : Gutenberg's press
    1886 : Linotype : Monotype
  section Digital
    1978 : TeX
    1985 : LaTeX : PostScript
    2023 : Typst
''',
};

/// Mermaid charts: drawn by Typst, no board.
const chartSamples = <String, String>{
  'pie_time': '''
pie showData
  title Where the week went
  "Writing" : 14
  "Reading" : 9.5
  "Interviews" : 6
  "Meetings" : 5
  "Email" : 1
  "Lab repairs" : 0.5
''',
  'xy_scores': '''
xychart-beta
  title "Recall by week"
  x-axis "Week" [w1, w2, w3, w4, w5, w6]
  y-axis "Correct answers (%)" 0 --> 100
  bar [42, 51, 58, 66, 71, 78]
  line [40, 47, 55, 60, 69, 74]
''',
};
