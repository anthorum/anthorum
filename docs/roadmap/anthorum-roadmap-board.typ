#import "/_system/tylog.typ" as tylog

#show: tylog.note.with(
  id: "20261220-anthorum-roadmap-board",
  title: "Anthorum roadmap board",
  kind: "project",
  date: "2026-12-20",
  tags: ("anthorum", "roadmap", "plan"),
  aliases: (),
  properties: (master: "vault"),
)

= Anthorum roadmap board

The goals of #tylog.ref-note("20261220-anthorum-roadmap")[Anthorum roadmap] as tasks, so the board opens as a Gantt chart. Each task runs from its start (`scheduled`) to its end (`due`); `dependencies` draw the order. Rules: three goals at a time, Monday 09:00 review, stabilise before new features. Move a bar in the Gantt view and the dates here change. Open tracker items per goal: #tylog.ref-note("20261220-roadmap-triage")[Roadmap triage] (66 more are parked as later).

Every task of each goal, and the parked ones: #tylog.ref-note("20261222-full-roadmap")[Full roadmap: every planned task].

== Goals

#tylog.task(
  id: "g1",
  text: "G1 Sync works again (Nextcloud + P2P, rename fallout)",
  status: "doing",
  priority: "normal",
  scheduled: "2026-12-21",
  due: "2027-01-03",
  dependencies: (),
  assignees: (),
  tags: ("roadmap",),
  properties: (exit: "Phone, Mac and Linux sync one vault for 3 days with no \"no server\", crash or freeze; release", open-items: "9"),
)

#tylog.task(
  id: "g2",
  text: "G2 Plan in the app: Gantt view + roadmap level",
  status: "doing",
  priority: "normal",
  scheduled: "2026-12-20",
  due: "2027-01-10",
  dependencies: (),
  assignees: (),
  tags: ("roadmap",),
  properties: (exit: "This roadmap opens as Gantt on Mac and phone; projects as bars", open-items: "3"),
)

#tylog.task(
  id: "g3",
  text: "G3 Thesis proposal approved",
  status: "todo",
  priority: "normal",
  scheduled: "2026-12-21",
  due: "2027-01-15",
  dependencies: (),
  assignees: (),
  tags: ("roadmap",),
  properties: (exit: "Fernando's written OK on the proposal (gap from literature)", open-items: "1"),
)

#tylog.task(
  id: "campus",
  text: "Campus opens",
  status: "todo",
  priority: "normal",
  scheduled: none,
  due: "2027-01-04",
  dependencies: (),
  assignees: (),
  tags: ("roadmap",),
  properties: (exit: "PC and Linux node reachable again", open-items: "1"),
)

#tylog.task(
  id: "g4",
  text: "G4 Lab back: device checks and PC jobs",
  status: "todo",
  priority: "normal",
  scheduled: "2027-01-05",
  due: "2027-01-31",
  dependencies: ("campus",),
  assignees: (),
  tags: ("roadmap",),
  properties: (exit: "PC and Linux node restarted; device-check backlog run once and closed or re-filed", open-items: "24"),
)

#tylog.task(
  id: "g5",
  text: "G5 Sync and devices redesign (dashboard, roles, jobs)",
  status: "todo",
  priority: "normal",
  scheduled: "2027-01-05",
  due: "2027-02-28",
  dependencies: ("g1",),
  assignees: (),
  tags: ("roadmap",),
  properties: (exit: "Devices view of the 19 Dec concept in the app; jobs fall back from PC to Mac", open-items: "21"),
)

#tylog.task(
  id: "g6",
  text: "G6 Paper archive results (113 photos + 32 PS4 scans)",
  status: "todo",
  priority: "normal",
  scheduled: "2027-02-01",
  due: "2027-02-28",
  dependencies: ("g4",),
  assignees: (),
  tags: ("roadmap",),
  properties: (exit: "Fields extracted on the PC, accuracy table in the thesis", open-items: "3"),
)

#tylog.task(
  id: "g7",
  text: "G7 Extensions and marketplace",
  status: "todo",
  priority: "normal",
  scheduled: "2027-02-01",
  due: "2027-03-31",
  dependencies: ("g5",),
  assignees: (),
  tags: ("roadmap",),
  properties: (exit: "Digitisation, News desk, OpenLabTwin install from the Installed list", open-items: "6"),
)

#tylog.task(
  id: "g8",
  text: "G8 Public test (website, stores, Universe, editor extensions)",
  status: "todo",
  priority: "normal",
  scheduled: "2027-03-01",
  due: "2027-04-30",
  dependencies: ("g7",),
  assignees: (),
  tags: ("roadmap",),
  properties: (exit: "anthorum.org download, @preview/anthorum, VS Code / Zed extension, forum post", open-items: "27"),
)

#tylog.task(
  id: "g9",
  text: "G9 Thesis evaluation and writing",
  status: "todo",
  priority: "normal",
  scheduled: "2027-03-01",
  due: "2027-06-30",
  dependencies: ("g3", "g6"),
  assignees: (),
  tags: ("roadmap",),
  properties: (exit: "Chapters drafted from the vault; evaluation data from G6, G10 and the persona fleet", open-items: "9"),
)

#tylog.task(
  id: "g10",
  text: "G10 Local AI benchmark (model alone vs Anthorum vs 5 apps, Mac + Windows laptop, own small model)",
  status: "todo",
  priority: "normal",
  scheduled: none,
  due: none,
  dependencies: ("g1",),
  assignees: (),
  tags: ("roadmap", "thesis", "later"),
  properties: (exit: "Results B1-B4 on both tiers; Recommended for this device packs; data in G9 and the articles", open-items: "10"),
)

#tylog.task(
  id: "msc",
  text: "MSc submission (date to confirm)",
  status: "todo",
  priority: "normal",
  scheduled: none,
  due: "2027-06-30",
  dependencies: ("g9",),
  assignees: (),
  tags: ("roadmap",),
  properties: (exit: "Owner to confirm the real date"),
)
