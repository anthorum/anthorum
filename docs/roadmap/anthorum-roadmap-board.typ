#import "/_system/tylog.typ" as tylog

#show: tylog.note.with(
  id: "20261220-anthorum-roadmap-board",
  title: "Anthorum roadmap board",
  kind: "project",
  date: "2026-12-20",
  tags: ("anthorum", "roadmap", "plan"),
  aliases: (),
  properties: (master: "vault", github: "berlogabob/TypstSeq"),
)

= Anthorum roadmap board

The goals of #tylog.ref-note("20261220-anthorum-roadmap")[Anthorum roadmap] as tasks, so the board opens as a Gantt chart. Each task runs from its start (`scheduled`) to its end (`due`); `dependencies` draw the order. Rules: three goals at a time, Monday 09:00 review, stabilise before new features. Move a bar in the Gantt view and the dates here change.

This is the one list of planned work. Every planned task is on it, under its goal; Later holds the parked ones. Ideas holds what came up and is not planned yet. Add a task here, or move, rename, finish or cancel one, and the technical plan in the repository follows. On the board every open task is in one of three columns: Now is what is being built, Next holds at most ten tasks, Later is everything else.

== Ideas: not planned yet

#tylog.task(
  id: "ID.1",
  text: "Use the Anthorum MCP from Claude and ChatGPT on the web",
  status: "todo",
  tags: ("idea",),
  properties: (left: "partly built; left: a try with a real Claude chat and a real ChatGPT chat", column: "now"),
)

#tylog.task(
  id: "ID.4",
  text: "A small report with an infographic from the current slice of a family tree",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.5",
  text: "One page for all forms of a name",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.8",
  text: "The same archive and bot for other groups",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.9",
  text: "Read the text of any picture added to a page, as with screenshots",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.10",
  text: "Several overlapping pictures as one",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "FAST.35",
  text: "Features without a command or an MCP tool",
  status: "todo",
  tags: ("idea",),
  properties: (left: "partly built; left: Choose which features agents need", column: "later"),
)

#tylog.task(
  id: "ID.15",
  text: "Seven weakest designs from the first picky designer run (2026-12-22, real screens)",
  status: "done",
  tags: ("idea",),
  properties: (column: "ideas"),
)

#tylog.task(
  id: "ID.17",
  text: "Seven more weak designs (2026-12-23, all menus at phone and Mac size)",
  status: "done",
  tags: ("idea",),
  properties: (column: "ideas"),
)

#tylog.task(
  id: "ID.18",
  text: "Full Material 3 alignment",
  status: "todo",
  tags: ("idea",),
  properties: (left: "partly built; left: List differences per component and add the automatic check", column: "later"),
)

#tylog.task(
  id: "ID.19",
  text: "Check all extension guides",
  status: "done",
  tags: ("idea",),
  properties: (column: "ideas"),
)

#tylog.task(
  id: "ID.20",
  text: "Linux without a password store",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.21",
  text: "A share invite and an Add device code made within ten minutes get mixed up",
  status: "done",
  tags: ("idea",),
  properties: (column: "ideas"),
)

#tylog.task(
  id: "ID.22",
  text: "Very large vaults (measured on the P30 with 51,686 files, 36,184 notes, 2026-12-23)",
  status: "done",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.23",
  text: "Borrow four rules from a public UI/UX skill (github.com/smokeeaasd/flawless-ui-ux, not installed, in our...",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.24",
  text: "Archive scans as searchable pages",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.25",
  text: "Small faults left over from the full P30 round (2026-12-23)",
  status: "done",
  tags: ("idea",),
  properties: (column: "ideas"),
)

#tylog.task(
  id: "ID.26",
  text: "Two small faults seen while making the sample vault (2026-12-24, Linux)",
  status: "done",
  tags: ("idea",),
  properties: (column: "ideas"),
)

#tylog.task(
  id: "ID.27",
  text: "One table for people in the Library",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.28",
  text: "Who can help whom",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.29",
  text: "Defence sessions: results of the IADE counter in the app",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.34.4",
  text: "Code only tests use",
  status: "done",
  tags: ("idea",),
  properties: (column: "ideas"),
)

#tylog.task(
  id: "ID.31",
  text: "Disk space",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.32",
  text: "Small faults from the tutorial walk on the P30 (2026-12-24), the main ones are fixed",
  status: "done",
  tags: ("idea",),
  properties: (column: "ideas"),
)

#tylog.task(
  id: "ID.36",
  text: "Starter sets as packs: recipes, trip plan, books and films, home papers",
  status: "done",
  tags: ("g7",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "ID.37",
  text: "AI in one tap: setup packs for Ollama and Claude",
  status: "done",
  tags: ("g7",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "ID.38",
  text: "Website: Move in from Obsidian or Logseq",
  status: "done",
  tags: ("g7",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "ID.39",
  text: "Save from the web",
  status: "done",
  tags: ("g7",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "ID.40",
  text: "Calendar in and out (.ics), tasks to Google and Outlook",
  status: "done",
  tags: ("g7",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "ID.41",
  text: "Flashcards",
  status: "done",
  tags: ("g7",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "ID.42",
  text: "Habits with a year heatmap",
  status: "done",
  tags: ("g7",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "ID.43",
  text: "Feeds (RSS) as a second job of the news bot",
  status: "done",
  tags: ("g7",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "ID.44",
  text: "Highlights from Kindle and readers",
  status: "done",
  tags: ("g7",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "ID.45",
  text: "Makers: notebook pack, later an Arduino library",
  status: "done",
  tags: ("g7",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "RN.4",
  text: "Note format upgrades that the app runs by itself, with a backup and a way back, for the next change of the...",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.47",
  text: "A share's recipient watches the owner type, read-only (owner asked about working together, 2026-12-24",
  status: "todo",
  tags: ("idea",),
  properties: (left: "partly built; left: readers of a shared box already receive typing; a live read-only view for file shares, and the owner's yes", column: "later"),
)

#tylog.task(
  id: "ID.48",
  text: "Books and documents as pages",
  status: "done",
  tags: ("idea",),
  properties: (column: "ideas"),
)

#tylog.task(
  id: "ID.50",
  text: "DjVu in Books and PDFs (after ID.48",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.51",
  text: "Comics and manga in Books and PDFs (after ID.48",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.49",
  text: "Party queue",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.54",
  text: "Select several rows of a table and act on them at once",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.55",
  text: "A fair test of learning (after SL.5): start from a copy of the vault as it was before the first accepts,...",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.56",
  text: "Extension \"Move notes\": bring notes in from Google Keep (the Google Takeout zip, JSON files) and Apple...",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.57",
  text: "Around New Year the Journal reminds the person that More > Your year (the year recap, ID.53) exists...",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "DD.17",
  text: "Before a big sync, show what will be added, changed and deleted, and let the person stop it",
  status: "done",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SIM.8",
  text: "The first screen says that something waits in Incoming: in the newcomer round of 2026-12-28 the beginner...",
  status: "done",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SIM.9",
  text: "A repair card says in plain words what will change, without page code under Before and After: the careful...",
  status: "done",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.59",
  text: "Architecture picture on the Repo map page: the areas of a repository as boxes with their links, drawn from...",
  status: "todo",
  tags: ("idea",),
  properties: (left: "partly built; left: the picture itself with findings on each box and a tap list; the page shows sizes, layers and dead code", column: "later"),
)

#tylog.task(
  id: "ID.60",
  text: "Picture of what a pull request changes: the same architecture picture with the touched areas marked as...",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.61",
  text: "Freenet for public things without a server: pages, the extension market",
  status: "todo",
  priority: "low",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.62",
  text: "Rename or join pages from the command line, links and id kept",
  status: "done",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.63",
  text: "Reading progress for a whole book: chapter 7 of 40, and Continue",
  status: "done",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.64",
  text: "An agent that asks Anthorum what is open sees at once what is built already and what is left, without...",
  status: "todo",
  tags: ("idea",),
  properties: (left: "partly built; left: the cards of the app's boards show it beside the title; agents and the command line have it", column: "next"),
)

#tylog.task(
  id: "ID.65",
  text: "A vault's page says when Nextcloud last synced only for the open vault",
  status: "done",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.66",
  text: "A page that is deleted, renamed or joined while a sync is sending it makes that sync end with an error...",
  status: "done",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.67",
  text: "Extension: an audio guide for a museum, as open knowledge",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.68",
  text: "The page of a paired device stays old while it is open: after Resume it still shows the last seen time and...",
  status: "done",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.69",
  text: "join-pages says \"save its details once\" for a page made by hand, but saving does not always help: say...",
  status: "done",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.70",
  text: "Details: a row with several values can add one",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.71",
  text: "Anthorum says when no new screenshot came from the phone for some days, so a stopped upload does not go...",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.72",
  text: "Search asks the question in several ways and joins the results",
  status: "done",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.73",
  text: "An AI answer is checked against the passages found",
  status: "todo",
  tags: ("idea",),
  properties: (left: "partly built; left: a check that a passage supports an answer; weak results are already marked", column: "later"),
)

#tylog.task(
  id: "ID.74",
  text: "Support for Zotero and Mendeley",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.75",
  text: "Speech to text on the phone itself, without internet (tinyasr)",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.76",
  text: "Search misses most questions asked in another language than the page (1 of 6 in the first five, measured):...",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.77",
  text: "Preview and PDF export from the menu in Zed: Zed shows no server commands in its palette, so our preview...",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.78",
  text: "An offered vault that this device already has is recognised by its synced id, not by its name (SR.5 gave...",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.79",
  text: "One place for errors of Android's background sync: they reach no error report, only the app log (found...",
  status: "done",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.80",
  text: "A test that builds dates in this year's December fails from 1 January (Incoming frames): look for other...",
  status: "done",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.81",
  text: "The tray of tasks without a date in the timeline builds every chip at once: measure it with a thousand...",
  status: "done",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.82",
  text: "On a wide window the button of a row stands far from its words on three more pages: Recently deleted, the...",
  status: "done",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.83",
  text: "Try the five new role questions (Q1-NOMATCH, Q2-COUNT, Q3-COLOUR, D3-VAGUE, D3-REPEAT) with claude:sonnet...",
  status: "todo",
  tags: ("idea",),
  properties: (left: "partly built; left: Try the five new role questions with claude:sonnet on the Mac", column: "later"),
)

#tylog.task(
  id: "ID.84",
  text: "a box whose other people have all left reads Only you but still offers Delete for everyone (found 2027-01-01)",
  status: "done",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.85",
  text: "Give a box on the device page and on a tag, and the Share with someone sheet, do not use the new Add page...",
  status: "done",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.86",
  text: "The Sync page of a box does not say that sync waits for Wi-Fi or its time",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.87",
  text: "The Bluetooth mark of a phone is made from its public id only, can be played back by another app, and the...",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.88",
  text: "Notes the app itself rewrote in bulk are sent before the question of a big sync is asked...",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.89",
  text: "The stop after a half-done deletion is forgotten when the app restarts, so a box that stays closed may...",
  status: "todo",
  tags: ("idea",),
  properties: (left: "partly built; left: Keep the stop after a half-done deletion across app restarts", column: "later"),
)

#tylog.task(
  id: "ID.90",
  text: "A table value \"a, b\" is read as two options when both are options of the column (found 2027-01-01)",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.91",
  text: "A pairing code cannot be taken back before it runs out (Rust, p2p_node.rs) (found 2027-01-01)",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.92",
  text: "Put back of a project finds a renamed page only by its old file name, and pages that are in two places are...",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.93",
  text: "Error reports are deleted after 90 days only by a job on one Mac",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.94",
  text: "Retry after \"Another page was opened\" can add the same line to today twice (found 2027-01-01)",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.95",
  text: "After Back closes the keyboard, starting to scroll removes the caret and the bar above the keyboard (try...",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.96",
  text: "The id of a person comes from the name, so a second person of the same name cannot be added to one box...",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.97",
  text: "Questions for the owner from the audit of 31 December: say \"Paired\" for a device that is offline",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.98",
  text: "A wrapped line of a list starts at the margin in the editor, not under its text (D-007 of the persona...",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.99",
  text: "A paired device that no person in the list names yet counts as an editor until its first finished sync",
  status: "todo",
  tags: ("idea",),
  properties: (left: "partly built; left: Treat an unnamed paired device as a reader without blocking new people from joining", column: "later"),
)

#tylog.task(
  id: "ID.100",
  text: "On the Network map zoomed out on a phone about 20 dots pile up and some are cut at the edge, since dots...",
  status: "done",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.101",
  text: "Five small faults of the role tests of 0.55.0, the graph has its own id: the switch on an extension's page...",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.102",
  text: "The Xcode project names iOS 14, Flutter raises it to 15 at every build: write 15 in the project (found...",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.103",
  text: "Nothing removes another person from a box (found 2027-01-01)",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.104",
  text: "A person who can comment has their comments carried only by a change file, not by a direct sync between...",
  status: "done",
  tags: ("idea",),
  properties: (column: "next"),
)

#tylog.task(
  id: "ID.105",
  text: "the tutorial named buttons the app had renamed (Share as PDF, Library > Notes, filter chips): no check...",
  status: "done",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.106",
  text: "The open points that CONTEXT.md carried since 0.12 are looked at once and closed or planned: autocomplete...",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.107",
  text: "On the Network map from afar the zones of topics lie on each other, because a zone reaches to its farthest...",
  status: "done",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.108",
  text: "On a computer the Timeline map fits all days into one thin row and nothing can be read: list the days like...",
  status: "done",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.109",
  text: "On a computer the Structure map fits all trees into one thin row and nothing can be read: an outline like...",
  status: "done",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.110",
  text: "On a phone the topic names of the Territory map lie over page names in small cells (lib/voronoi_view.dart)...",
  status: "done",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.111",
  text: "On a phone the graph of the repo map has more folders than fit: about 27 dots still touch and hide names",
  status: "done",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.112",
  text: "On a phone the Timeline map shows a day with a count and no page beside it, when its pages are listed...",
  status: "done",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.113",
  text: "flutter analyze at the repository root passes in a fresh work tree: today it fails until...",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.114",
  text: "seven features had two names on screens (Backlinks, Digitisation, Audio, Semantic search, Convert...",
  status: "done",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.115",
  text: "Measure how exact the big computer's default model (Qwen4-35B-A3B UD-IQ1_S) is against larger...",
  status: "done",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.117",
  text: "the Network map threw on a tag whose topic group won no page (separateZones); an online rewrite could put...",
  status: "done",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.118",
  text: "A code block typed with three backticks in the editor becomes plain text: Habits and diagrams can only be...",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.119",
  text: "a sync that fails while two folder listings overlap left an error nobody waited for",
  status: "done",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.120",
  text: "Graph: with few pages every dot shows its name",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.121",
  text: "The small model improves itself on the user's own computer: approved corrections become training examples,...",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.116",
  text: "After a hard kill of anthorum --funnel the Tailscale child can stay and point at a closed port: end it at...",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.122",
  text: "Share my AI with a person in a box: one action on the person sends the AI setup (no keys), and a tap on...",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.123",
  text: "Frames taken from one video and the parts of one long capture show as one card in Incoming, not one card...",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.124",
  text: "Two devices both change the same timed entry while offline: sync keeps both versions as two entries and...",
  status: "todo",
  tags: ("idea",),
  properties: (column: "later"),
)

== Goals

#tylog.task(
  id: "g1",
  text: "G1 Sync works again (Nextcloud + P2P, rename fallout)",
  status: "todo",
  priority: "normal",
  scheduled: "2026-12-21",
  due: "2027-01-03",
  dependencies: (),
  assignees: (),
  tags: ("roadmap",),
  properties: (exit: "Phone, Mac and Linux sync one vault for 3 days with no \"no server\", crash or freeze; release", open-items: "8", column: "later",),
)

#tylog.task(
  id: "g2",
  text: "G2 Plan in the app: Gantt view + roadmap level",
  status: "todo",
  priority: "normal",
  scheduled: "2026-12-20",
  due: "2027-01-10",
  dependencies: (),
  assignees: (),
  tags: ("roadmap",),
  properties: (exit: "This roadmap opens as Gantt on Mac and phone; projects as bars", open-items: "6", column: "later",),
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
  properties: (column: "later", exit: "The supervisor's written OK on the proposal (gap from literature)", open-items: "5"),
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
  properties: (column: "later", exit: "PC and Linux node reachable again", open-items: "1"),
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
  properties: (exit: "PC and Linux node restarted; device-check backlog run once and closed or re-filed", open-items: "24", column: "later",),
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
  properties: (exit: "Devices view of the 19 Dec concept in the app; jobs fall back from PC to Mac", open-items: "44", column: "later",),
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
  properties: (column: "later", exit: "Fields extracted on the PC, accuracy table in the thesis", open-items: "6"),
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
  properties: (exit: "Digitisation, News desk, OpenLabTwin install from the Installed list", open-items: "15", column: "later",),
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
  properties: (exit: "anthorum.org download, @preview/anthorum, VS Code / Zed extension, forum post", open-items: "45", column: "later",),
)

#tylog.task(
  id: "g9",
  text: "G9 Thesis evaluation and writing",
  status: "todo",
  priority: "normal",
  scheduled: "2027-02-17",
  due: "2027-06-18",
  dependencies: ("g3", "g6"),
  assignees: (),
  tags: ("roadmap",),
  properties: (column: "later", exit: "Chapters drafted from the vault; evaluation data from G6, G10 and the persona fleet", open-items: "9"),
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
  properties: (column: "later", exit: "Results B1-B4 on both tiers; Recommended for this device packs; data in G9 and the articles", open-items: "10"),
)

#tylog.task(
  id: "g11",
  text: "G11 Faster development: plan, repo map, memory and tests work as one",
  status: "todo",
  priority: "high",
  scheduled: "2026-12-23",
  due: "2027-01-10",
  dependencies: (),
  assignees: (),
  tags: ("roadmap",),
  properties: (exit: "Checks under 15 minutes; a new cloud session has map, tests and decisions; next task in one command", open-items: "9", column: "later",),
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
  properties: (column: "later", exit: "Owner to confirm the real date"),
)

== G1 Sync works again

#tylog.task(
  id: "WIN.1",
  text: "Windows: only one copy of the app may run at once",
  status: "done",
  tags: ("g1",),
  properties: (column: "later"),
)

#tylog.task(
  id: "WIN.2",
  text: "Windows: bundled files get the wrong line endings and conflict in sync",
  status: "done",
  tags: ("g1",),
  properties: (column: "later"),
)

#tylog.task(
  id: "AU.7",
  text: "Check 35 notes whose saved history has two branches",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "MRG.1",
  text: "Watch the daily pages for a week for wrongly merged lines",
  status: "todo",
  tags: ("g1",),
  properties: (left: "built; left: the sync log keeps about one day, so a week cannot be read from it; 20 daily pages of the Mac show no doubled line; look again when the log keeps merges", column: "later"),
)

#tylog.task(
  id: "P2P.F1",
  text: "Direct sync tunnel test sometimes loses data",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "SR.1",
  text: "Stop the breakage: notes first, longer log, Windows firewall, relay fallback",
  status: "todo",
  tags: ("g1",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SR.2",
  text: "Linux freeze at \"Finishing sync\"",
  status: "done",
  tags: ("g1",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SR.3",
  text: "Mac crash: read the next crash report",
  status: "done",
  tags: ("g1",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SR.3b",
  text: "Check the lower CPU and disk use on the Mac after 0.46.1",
  status: "done",
  tags: ("g1",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SR.3d",
  text: "Fewer disk writes while the app is open",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AC.3",
  text: "Check: no more conflicts for the app's own settings files after 0.46.1",
  status: "done",
  tags: ("g1",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.1",
  text: "Three-day sync test on the Mac and the phone: no crash, no false conflict",
  status: "todo",
  tags: ("g1",),
  properties: (column: "next"),
)

#tylog.task(
  id: "RC.2",
  text: "Inserting a table never overwrites the table above it",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "RC.3",
  text: "First sync of an existing vault: no conflicts on files nobody edited",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "SR.3f",
  text: "vaults of 100,000 files (owner 2026-12-22, for archives)",
  status: "todo",
  tags: ("g1",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.86",
  text: "A note write can fail while the vault is scanned",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "FZ.1",
  text: "Feature freeze for four weeks, to 22 January",
  status: "todo",
  tags: ("g1",),
  properties: (column: "later"),
)

#tylog.task(
  id: "AUD.1",
  text: "No loss of a voice recording, when a save fails or on Back",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.2",
  text: "No loss of characters in their own text after an edit",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.3",
  text: "No loss of page properties on Edit details or rename",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.4",
  text: "No loss of all AI servers, saved views, searches, vault list or document list after one bad file",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.5",
  text: "Privacy or security fix number 5 of the private audit list, before any outside tester",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.6",
  text: "Privacy or security fix number 6 of the private audit list, before any outside tester",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.7",
  text: "Privacy or security fix number 7 of the private audit list, before any outside tester",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.8",
  text: "Privacy or security fix number 8 of the private audit list, before any outside tester",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.9",
  text: "No loss of saved passwords when the Anthorum password is removed or two are saved at once",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.10",
  text: "No loss of a scanned page, or typed corrections",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.11",
  text: "No loss of a typed table or record value",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.12",
  text: "No loss of audio note alias, project, date",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.13",
  text: "No loss of an accepted suggestion, or a comment",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.14",
  text: "No loss of just typed text when a newer source arrives",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.15",
  text: "No loss of drawings",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.16",
  text: "No loss of notes on a paired device",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.17",
  text: "No loss of their vault seems gone",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.18",
  text: "Privacy or security fix number 18 of the private audit list, before any outside tester",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.19",
  text: "Privacy or security fix number 19 of the private audit list, before any outside tester",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.20",
  text: "Privacy or security fix number 20 of the private audit list, before any outside tester",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.21",
  text: "No loss of text written by an AI agent tool, or their own text under it",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.22",
  text: "Privacy or security fix number 22 of the private audit list, before any outside tester",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.23",
  text: "No loss of the app stuck on an update or lab call with no way out",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.24",
  text: "No loss of last typing at desktop exit",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.25",
  text: "No loss of edits in a shared group space, if testers share",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.26",
  text: "An app version never writes to a vault in a newer format than it knows (found 25 Dec 2026",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.27",
  text: "Privacy fix number 27 of the private audit list, about this public repository's own files",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.28",
  text: "Editor and reading, the 44 findings of the total audit in this area are closed (with RC.2) (total audit of...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.29",
  text: "Vault, index, rename and merge in the app, the 39 findings of the total audit in this area are closed...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.30",
  text: "Core library, the 31 findings of the total audit in this area are closed (total audit of 25 Dec 2026,...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.31",
  text: "Sync and paired devices, the 51 findings of the total audit in this area are closed (with RC.3 and AU.7)...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.32",
  text: "Sharing, groups and passwords, the 29 findings of the total audit in this area are closed (total audit of...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.33",
  text: "Import and web pages, the 36 findings of the total audit in this area are closed (total audit of 25 Dec...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.34",
  text: "Tables and data, the 30 findings of the total audit in this area are closed (total audit of 25 Dec 2026,...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.35",
  text: "Whiteboard, task boards and diagrams, the 57 findings of the total audit in this area are closed (total...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.36",
  text: "Calendar and tasks, the 23 findings of the total audit in this area are closed (total audit of 25 Dec...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.37",
  text: "Audio, scan and screenshots, the 60 findings of the total audit in this area are closed (total audit of 25...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.38",
  text: "AI, suggestions and search, the 62 findings of the total audit in this area are closed (total audit of 25...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.39",
  text: "Graph, GitHub, extensions and lab, the 43 findings of the total audit in this area are closed (total audit...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.40",
  text: "App shell, settings and updates, the 86 findings of the total audit in this area are closed, and the...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.41",
  text: "Command line and agent server, the 28 findings of the total audit in this area are closed (total audit of...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.42",
  text: "Platforms and engine, the 51 findings of the total audit in this area are closed (total audit of 25 Dec...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.43",
  text: "Developer tools and workers, the 121 findings of the total audit in this area are closed, first the...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.44",
  text: "Closing check of the total audit, every finding (about 1,006) is fixed, gone, or has a task and a written...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45",
  text: "The fixes are tried on a real phone and Mac with the test build, the losses of AUD.1 to 25 and every row...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.28.2",
  text: "Text can be selected across lines on a very long page (from AUD.28",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.1",
  text: "dedupe --apply compares the whole file, so two pages that differ only above the page header are not taken...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.2",
  text: "dedupe leaves the pages it skips as they are, with no new id (found by the device check of 26 Dec 2026)",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.3",
  text: "share-build row D.3 of the device check (detail in the private list) (found by the device check of 26 Dec...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.4",
  text: "share-build sends a picture that the page shows with plain #image() (found by the device check of 26 Dec 2026)",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.5",
  text: "Several facts add in the same second all stay (found by the device check of 26 Dec 2026)",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.6",
  text: "heal --apply and --claim with a wrong path stop with a message and make no folder (found by the device...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.7",
  text: "A table cell, code line or formula that changed on disk while the page is open is shown, and typing does...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.8",
  text: "After a quit with unsaved text on two pages, a page that can't be written does not hold back the other,...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.9",
  text: "Owner's choice, which side wins when unsaved text comes back and the page is newer (today the unsaved text...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.10",
  text: "Owner's choice, how much memory or time one page may take in preview and PDF, then the limit is built...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.11",
  text: "A rename that was cut off is finished at the next start, so old links show the new title (found by the...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.12",
  text: "Import keeps a Markdown link [text](Page.md) between two imported pages as a link (found by the device...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.13",
  text: "A page renamed only in letter case gets the same file name on every paired device (found by the device...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.14",
  text: "Two programs that update the same record or daily line at the same moment both keep their update (row D.42...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.15",
  text: "Corrections typed in the scan check survive a stop of the app (row D.43 of the device check of 26 Dec...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.16",
  text: "The app asks before it quits when the last save was refused (row D.44 of the device check of 26 Dec 2026,...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.17",
  text: "Saving and removing a board at the same moment can't overwrite each other (row D.45 of the device check of...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.18",
  text: "A second tap on \"Add to agenda\" makes no second event page (row D.46 of the device check of 26 Dec 2026,...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.19",
  text: "Pages with a doubled id that dedupe left alone keep their id at the next index (row D.47 of the device...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.20",
  text: "pack-build takes pictures shown with plain #image() along (row D.48 of the device check of 26 Dec 2026,...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.21",
  text: "A refused save is tried again, and sync goes on (row D.49 of the device check of 26 Dec 2026, detail in...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.22",
  text: "Sync does not hang on a server answer that never ends (row D.50 of the device check of 26 Dec 2026, detail...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.23",
  text: "A damaged views file of a list gives a message and \"Start again\" (row D.51 of the device check of 26 Dec...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.24",
  text: "Switching to a vault of a newer format says why it can't be opened (row D.52 of the device check of 26 Dec...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.25",
  text: "A partly damaged search database is made anew (row D.53 of the device check of 26 Dec 2026, detail in the...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.26",
  text: "The refusal when the Anthorum password is removed names the server (row D.54 of the device check of 26 Dec...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.27",
  text: "Cancel on the recording sheet asks before it ends the recording (row D.55 of the device check of 26 Dec...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.28",
  text: "Temporary files left in the vault folder after a stop are cleaned up (row D.56 of the device check of 26...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.29",
  text: "A project PDF builds a chapter that has the normal page header (row D.57 of the device check of 26 Dec...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.30",
  text: "Import turns inline tags into tags and its report is right about pictures, unchanged pages and links (row...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.31",
  text: "The reading view shows a numbered list with its real first number (row D.59 of the device check of 26 Dec...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.32",
  text: "New text cards on a whiteboard do not lie on top of each other, and Older versions shows the board's name...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.33",
  text: "An Android share with a file and a text keeps the text when the file can't be read (row D.61 of the device...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.34",
  text: "Many screenshots arriving in the same second are all taken in (row D.62 of the device check of 26 Dec...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.35",
  text: "A help text says how to renew a shared space that stayed at an old version (row D.63 of the device check...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.36",
  text: "The Devices page counts devices right after one is removed (row D.64 of the device check of 26 Dec 2026,...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.37",
  text: "The Devices page names the file that is being sent (row D.65 of the device check of 26 Dec 2026, detail in...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.38",
  text: "A big file sent to a paired device goes on after a break instead of starting again (row D.66 of the device...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.39",
  text: "Two copies on one computer pair directly, not through a relay (row D.67 of the device check of 26 Dec...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.40",
  text: "The 22 buttons and fields without a name for a screen reader get one, first the text field of a day page...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.44",
  text: "The sync status does not say \"Synced\" or \"Not reachable\" while a big file is still on its way (row D.72 of...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.45",
  text: "Renaming a page that a read-only extension page links to finishes for all other links and says what it...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.46",
  text: "Search finds a word written with й when the question has и, and the other way round (row D.74 of the...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.47",
  text: "The last places without a name for a screen reader are checked on main and named (row D.75 of the device...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.48",
  text: "Device test p21 runs to its end on the phone (row D.76 of the device check of 26 Dec 2026, detail in the...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.49",
  text: "A search result found by meaning shows text of the page, not code from its top (row D.77 of the device...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.50",
  text: "The tries the device check could not make are made on the release build, with the list in the private...",
  status: "todo",
  tags: ("g1",),
  properties: (left: "built; left: the owner's iPhone, a real Nextcloud account, a real camera, a printer and a screen reader; the P30 has to be connected", column: "next"),
)

#tylog.task(
  id: "AUD.44.1",
  text: "The eight rows the closing check of 26 Dec 2026 left open are settled, each fixed or kept with a written...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.51",
  text: "Dragging a selection past the lower edge scrolls the page, on pages with headings (row D.81 of the device...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.52",
  text: "The preview does not start again when the background index finishes, so the message that it takes too long...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.53",
  text: "Share of a very long document does not freeze the app on the Mac (row D.83, a 300-page document froze it...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.54",
  text: "Search does not say Indexing for half a minute at first start when a slow page is open (row D.84, small)",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "SR.3n",
  text: "a search is answered while an index pass runs (owner 2026-12-26). Done when: packing the page index no...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "SR.3o",
  text: "packing the page index holds the worker in one piece (3.9 s on 15,000 made-up pages, at most every 5...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.45.55",
  text: "In an unlocked table the enlarge icon does not cover the header of a narrow last column (seen on the Mac,...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.46",
  text: "Nothing from the audit is left open before the next release (owner, 2026-12-26)",
  status: "done",
  tags: ("g1",),
  properties: (column: "later"),
)

#tylog.task(
  id: "AUD.46.1",
  text: "Notes and headers: what the second check of the audit repairs left in the core library (17 rows)",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.46.2",
  text: "Agents, commands and paths: what the second check left (20 rows)",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.46.4",
  text: "Sync, conflicts, rename and backup: what the second check left (25 rows)",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.46.5",
  text: "Import and books: what the second check left (7 rows)",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.46.6",
  text: "Tables, boards, Gantt and timeline: what the second check left (16 rows)",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.46.7",
  text: "Editor, whiteboards and PDF: what the second check left (16 rows)",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.46.8",
  text: "Audio, scans, Incoming and suggestions: what the second check left (22 rows)",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.46.9",
  text: "Calendars, settings and the app around the pages: what the second check left (25 rows)",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.46.10",
  text: "Tools, builds, Windows parts and guides: what the second check left (12 rows)",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "AUD.46.11",
  text: "The release version is made from main after AUD.46.1 to AUD.46.10 and tested again as a whole",
  status: "done",
  tags: ("g1",),
  properties: (column: "now"),
)

#tylog.task(
  id: "NU.1",
  text: "Deleting a vault asks for the word delete instead of the vault's full name: the word is shown as code or...",
  status: "done",
  priority: "high",
  dependencies: ("AUD.46",),
  tags: ("g1",),
)

#tylog.task(
  id: "NU.3",
  text: "A tap on a PDF or an e-book in a file manager, mail or messenger offers Anthorum and opens it for reading...",
  status: "todo",
  tags: ("g1",),
  properties: (left: "built; left: one tap on a PDF in mail and in Telegram, by the owner", column: "later"),
)

#tylog.task(
  id: "NU.4",
  text: "A scan that says \"Paired\" means that both devices know each other (owner 2026-12-27: the second phone was...",
  status: "done",
  tags: ("g1",),
  properties: (column: "later"),
)

#tylog.task(
  id: "NU.5",
  text: "A converted book or PDF shows as one item in the Library, with its chapters inside it, and a trip or...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "NU.8",
  text: "The Library shows things that hold pages on top, a trip, a project and a book each as one row with its...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "NU.11",
  text: "A deleted vault or space stays in \"Recently deleted\" for 30 days with Undo, and the question says what...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "NU.12",
  text: "The place is named: the Library's title is the open vault's or space's name with who it is shared with, a...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "NU.13",
  text: "Search also finds what the app can do: actions and settings beside pages, also those that are hidden until...",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "NU.14",
  text: "Plain words and order in the menus a newcomer meets, texts and order only (owner's card 2026-12-27",
  status: "done",
  tags: ("g1",),
)

#tylog.task(
  id: "NU.16",
  text: "The question after two devices changed one page is answered in one tap (owner 2026-12-28, a picture of the...",
  status: "done",
  tags: ("g1",),
  properties: (column: "now"),
)

#tylog.task(
  id: "NU.17",
  text: "No question where a person has nothing to decide (after NU.16 and PR 833, same owner's card): when the...",
  status: "done",
  tags: ("g1",),
  properties: (column: "now"),
)

#tylog.task(
  id: "NU.18",
  text: "Filters above a list are drop-downs with ticks, no sideways scrolling (done-when: every list with chip...",
  status: "done",
  tags: ("g1",),
  properties: (column: "now"),
)

#tylog.task(
  id: "RC.91",
  text: "Quitting the Mac app does not hang when a folder can't be listed",
  status: "done",
  tags: ("g1",),
  properties: (column: "later"),
)

#tylog.task(
  id: "AC.12",
  text: "two phones that share a vault and list each other do sync, or say why not (owner, 2027-01-01, 0.54.0)...",
  status: "todo",
  tags: ("g1",),
  properties: (left: "built; left: a try on the two phones with the next version", column: "now"),
)

== G2 Plan in the app

#tylog.task(
  id: "GR.5b",
  text: "Drag tasks in the Gantt view on phone and Mac",
  status: "todo",
  tags: ("g2",),
  properties: (left: "built; left: the drags, by hand on a phone and the Mac: long press on a card, a bar in Gantt, a drop from the tray", column: "later"),
)

#tylog.task(
  id: "GR.6",
  text: "Roadmap level: projects as bars, milestones",
  status: "todo",
  tags: ("g2",),
  properties: (left: "partly built; left: Projects as bars", column: "later"),
)

#tylog.task(
  id: "GR.9",
  text: "Snapshot of the plan against reality",
  status: "todo",
  tags: ("g2",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.4",
  text: "Set a task to Cancelled from the opened task",
  status: "done",
  tags: ("g2",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.5",
  text: "GitHub board shows one card per issue",
  status: "todo",
  tags: ("g2",),
  properties: (left: "built; left: the owner opens a GitHub board with a linked issue and counts one card, 1 minute", column: "later"),
)

#tylog.task(
  id: "RC.68",
  text: "See a board as a table, next to Kanban and Gantt",
  status: "done",
  tags: ("g2",),
)

#tylog.task(
  id: "RC.69",
  text: "Filter and group a board by goal, tag, priority, status, date and words",
  status: "done",
  tags: ("g2",),
)

#tylog.task(
  id: "RC.70",
  text: "Add your own fields to a board's tasks, for extra grouping",
  status: "done",
  tags: ("g2",),
)

#tylog.task(
  id: "RC.72",
  text: "Named views of a board",
  status: "done",
  tags: ("g2",),
)

#tylog.task(
  id: "RC.73",
  text: "Phone check of the board",
  status: "todo",
  tags: ("g2",),
  properties: (left: "built; left: the feel of it on the owner's phone", column: "later"),
)

#tylog.task(
  id: "RC.78",
  text: "Pictures on a board's cards and in its table",
  status: "done",
  scheduled: "2026-12-22",
  due: "2026-12-22",
  tags: ("g2",),
)

#tylog.task(
  id: "RC.79",
  text: "Pictures of people on the family tree",
  status: "done",
  scheduled: "2026-12-22",
  due: "2026-12-22",
  tags: ("g2",),
)

#tylog.task(
  id: "RC.80",
  text: "Slice the family tree",
  status: "done",
  scheduled: "2026-12-22",
  due: "2026-12-22",
  tags: ("g2",),
)

#tylog.task(
  id: "RC.82",
  text: "One list system for all content",
  status: "done",
  tags: ("g2",),
)

#tylog.task(
  id: "RC.83",
  text: "Events found in screenshots go to the calendar and to that day's Incoming by themselves, without a...",
  status: "done",
  tags: ("g2",),
)

#tylog.task(
  id: "FV.8",
  text: "A person's names over time",
  status: "done",
  tags: ("g2",),
)

#tylog.task(
  id: "FV.9",
  text: "Cards show birth name, dates and the standard symbols, each can be hidden",
  status: "done",
  tags: ("g2",),
)

#tylog.task(
  id: "FV.10",
  text: "Year lines through the tree",
  status: "done",
  tags: ("g2",),
)

#tylog.task(
  id: "FV.11",
  text: "Life lines",
  status: "done",
  tags: ("g2",),
)

#tylog.task(
  id: "FV.12",
  text: "Frames, manual and a phone check of FV.8 to FV.11 on the real tree",
  status: "todo",
  tags: ("g2",),
  properties: (left: "built; left: the owner, with the real family tree on the phone", column: "later"),
)

== G3 Thesis proposal approved

#tylog.task(
  id: "LIT.1",
  text: "Read the sources in literature sections 7 and 8; ask the supervisor which source is meant",
  status: "todo",
  tags: ("g3",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.6",
  text: "Proposal: write the gap as views of different fields, from the literature",
  status: "todo",
  tags: ("g3",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.7",
  text: "Every article found for the thesis as a note in the thesis folder, readable in the app",
  status: "todo",
  tags: ("g3",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.8",
  text: "Thesis chapters follow the new question and gap; fresh PDF",
  status: "todo",
  tags: ("g3",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.9",
  text: "Confirm the MSc submission date",
  status: "todo",
  tags: ("g3",),
  properties: (column: "later"),
)

== G4 Lab back

#tylog.task(
  id: "W48.36",
  text: "Windows PC: sync finishes and lists skipped files",
  status: "todo",
  tags: ("g4",),
  properties: (left: "built; left: the owner, at the Studio PC after 4 January: a sync completes and lists a skipped name; the 3 old conflicts are settled (WIN.2)", column: "later"),
)

#tylog.task(
  id: "RM.4",
  text: "Repository map page on Mac and phone",
  status: "todo",
  tags: ("g4",),
  properties: (left: "built; left: this check", column: "later"),
)

#tylog.task(
  id: "FT.R1",
  text: "Family tree on the real family",
  status: "todo",
  tags: ("g4",),
  properties: (left: "built; left: the owner, with the real family on the phone: ⋮ > Family tree draws a new board", column: "later"),
)

#tylog.task(
  id: "TG.4",
  text: "Topic cards are gone from Incoming; Territory map reads well",
  status: "todo",
  tags: ("g4",),
  properties: (left: "built; left: no topic card waits on the Mac and Territory reads well with 120 made-up pages without topics; the owner looks at Territory on the real vault", column: "later"),
)

#tylog.task(
  id: "EP.8",
  text: "New page header: sharing, chips, mentions",
  status: "todo",
  tags: ("g4",),
  properties: (left: "built; left: this check by hand on a phone; the test script opened another page and proved nothing", column: "later"),
)

#tylog.task(
  id: "EXT.5",
  text: "Extensions list, GitHub sign-in, OpenLabTwin switch",
  status: "todo",
  tags: ("g4",),
  properties: (left: "built; left: the course pack itself and the sign-in with the copied code, by the owner", column: "later"),
)

#tylog.task(
  id: "LG.6",
  text: "App icon on the phone",
  status: "done",
  tags: ("g4",),
  properties: (column: "later"),
)

#tylog.task(
  id: "VW.4",
  text: "Notes from other tools show up live on Mac, Windows, Linux",
  status: "todo",
  tags: ("g4",),
  properties: (left: "built; left: a line written from outside shows on the open page after 1.8 s on Windows and 1.9 s on Linux; the same look on the Mac with the app in front", column: "later"),
)

#tylog.task(
  id: "SH.11",
  text: "Shared packages: export, password, Windows, messengers",
  status: "done",
  tags: ("g4",),
  properties: (column: "later"),
)

#tylog.task(
  id: "LQ.4",
  text: "Linux: the window is filled correctly",
  status: "todo",
  tags: ("g4",),
  properties: (left: "built; left: the window is full on a plain Linux screen here; the lab node with Xfce shows it after 4 January", column: "later"),
)

#tylog.task(
  id: "CX.9",
  text: "New vault on a phone; your vault loses nothing with the new core",
  status: "done",
  tags: ("g4",),
  properties: (column: "later"),
)

#tylog.task(
  id: "BP.3",
  text: "Print the family tree on one page and share it",
  status: "todo",
  tags: ("g4",),
  properties: (left: "built; left: 127 made-up cards print on one A4 page and the file is saved; the owner shares such a file to Telegram from the Mac", column: "later"),
)

#tylog.task(
  id: "PT.5c",
  text: "First night run of the local reviewer",
  status: "done",
  tags: ("g4",),
  properties: (column: "later"),
)

#tylog.task(
  id: "PT.5d",
  text: "Night run survives PC crashes",
  status: "done",
  tags: ("g4",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "PT.8b",
  text: "First night with the full test team",
  status: "done",
  tags: ("g4",),
  properties: (column: "later"),
)

#tylog.task(
  id: "AIP.8",
  text: "Family screenshot processed on your PC, end to end",
  status: "todo",
  tags: ("g4",),
  properties: (left: "built; left: a parent's Android phone and the owner's PC, after 4 January", column: "later"),
)

#tylog.task(
  id: "LAN.2",
  text: "Sync on one router with no internet",
  status: "done",
  tags: ("g4",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SN.3",
  text: "Sync notices and battery prompt during a big sync",
  status: "todo",
  tags: ("g4",),
  properties: (left: "built; left: Windows and Mac notices", column: "later"),
)

#tylog.task(
  id: "SO.3b",
  text: "Sync of a closed vault between Mac and Windows",
  status: "done",
  tags: ("g4",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SO.4b",
  text: "Pause, rename and online dot on real devices",
  status: "done",
  tags: ("g4",),
  properties: (column: "later"),
)

#tylog.task(
  id: "BG.4",
  text: "Running in the background on Windows, Linux and Mac",
  status: "todo",
  tags: ("g4",),
  properties: (left: "built; left: the lab computer's tray after 4 January", column: "later"),
)

#tylog.task(
  id: "FD.5",
  text: "One app folder: Mac and PC move, lock, backup and restore",
  status: "done",
  tags: ("g4",),
  properties: (column: "later"),
)

#tylog.task(
  id: "FT.5",
  text: "Local model compares real screenshots with the feature maps",
  status: "todo",
  tags: ("g4",),
  properties: (left: "built; left: Verify that the explorer's real screenshots are reviewed against each map", column: "later"),
)

#tylog.task(
  id: "GB.2",
  text: "Move a GitHub card on phone and desktop",
  status: "todo",
  tags: ("g4",),
  properties: (left: "built; left: the owner drags one GitHub card on the phone and on the Mac, signed in to GitHub, 2 minutes", column: "later"),
)

#tylog.task(
  id: "RC.10",
  text: "Restart the PC and read its logs: our app, Unsloth Studio or the memory",
  status: "todo",
  tags: ("g4",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.11",
  text: "PC runs on Ollama only for a week, to see if Unsloth Studio caused the freeze",
  status: "todo",
  tags: ("g4",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.12",
  text: "PC comes back by itself after a freeze: smart plug and power-on setting",
  status: "todo",
  tags: ("g4",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.13",
  text: "After 4 January: move the Mac's AI jobs back to the PC",
  status: "todo",
  tags: ("g4",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.14",
  text: "Which model does which job on the PC: Qwen 4 or Ornith for tags and translation, Gemma for scans",
  status: "todo",
  tags: ("g4",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.15",
  text: "Full test round on the PC with the desktop roles",
  status: "todo",
  tags: ("g4",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.16",
  text: "iPad mini 4: install the iPadOS 15 version",
  status: "todo",
  tags: ("g4",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.17",
  text: "Move the loan sync job from the Mac to the lab's Linux node",
  status: "todo",
  tags: ("g4",),
  properties: (column: "later"),
)

#tylog.task(
  id: "STU.1",
  text: "Test the Studio PC memory overnight",
  status: "todo",
  tags: ("g4",),
  properties: (column: "later"),
)

#tylog.task(
  id: "STU.2",
  text: "Keep Anthorum and Studio closed on the Studio PC until the memory test passes",
  status: "todo",
  tags: ("g4",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SM.5",
  text: "long screenshot translations need a limit",
  status: "done",
  tags: ("g4",),
  properties: (column: "backlog"),
)

== G5 Sync and devices redesign

#tylog.task(
  id: "P2P.B1",
  text: "Battery and data cost of an idle paired device",
  status: "todo",
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "DS.9",
  text: "PC serves a second vault (the archive) to the phone",
  status: "done",
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SH.7",
  text: "Share encryption: key per device",
  status: "todo",
  tags: ("g5",),
  properties: (left: "partly built; left: a key of the device for sharing, exchanged at pairing; the password works", column: "later"),
)

#tylog.task(
  id: "SH.14",
  text: "Shared content updates in the background on Wi-Fi and charging",
  status: "todo",
  tags: ("g5",),
  properties: (left: "partly built; left: Checks in the background on Wi-Fi and charging", column: "later"),
)

#tylog.task(
  id: "SH.15",
  text: "Battery and data with one family member connected",
  status: "todo",
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SH.16",
  text: "Invite to a share by QR code",
  status: "todo",
  tags: ("g5",),
  properties: (left: "partly built; left: Invite by QR or from the package", column: "later"),
)

#tylog.task(
  id: "SO.2",
  text: "Give a vault to a group of devices by tag",
  status: "done",
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SO.3",
  text: "See devices of closed vaults",
  status: "done",
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SO.2b",
  text: "Give a live share to a group by tag",
  status: "todo",
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SN.2",
  text: "Tray icon shows the sync state",
  status: "todo",
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "LAN.3",
  text: "Remember device addresses on the local network",
  status: "todo",
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "FT.3",
  text: "Devices page: rename, sync now, empty and error states",
  status: "todo",
  tags: ("g5",),
  properties: (left: "partly built; left: Frames for the empty and error states", column: "later"),
)

#tylog.task(
  id: "DV.3",
  text: "Rebuild the FigCraft file with the device screens",
  status: "done",
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "DV.4",
  text: "Your answers on sensors (file format, protocol, first hub)",
  status: "todo",
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "DV.5",
  text: "Device kind and receipts, first part",
  status: "todo",
  tags: ("g5",),
  properties: (left: "partly built; left: Add device kind and the remaining sync redesign receipts", column: "later"),
)

#tylog.task(
  id: "DV.7",
  text: "Device jobs: which device does screenshots, audio, memory, with fallback",
  status: "todo",
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SR.5",
  text: "\"Synced\" only when the other device confirmed it",
  status: "done",
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SR.6",
  text: "Pairing links devices only; vaults are chosen after",
  status: "todo",
  tags: ("g5",),
  properties: (left: "partly built; left: pairing that links devices only, and the choice merge or new vault; a vault can be given to a device", column: "later"),
)

#tylog.task(
  id: "SR.7",
  text: "Introducer: devices share the devices they know",
  status: "todo",
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SR.8",
  text: "New Devices dashboard with real data",
  status: "todo",
  tags: ("g5",),
  properties: (left: "partly built; left: Jobs, which is DV.7", column: "later"),
)

#tylog.task(
  id: "SR.9",
  text: "Links across vaults: @ finds archive items",
  status: "todo",
  dependencies: ("EV.3",),
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.18",
  text: "Nextcloud: pick the server folder from a list instead of typing it",
  status: "todo",
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.19",
  text: "Pairing works the first time, and the Mac can show the code for the phone to scan",
  status: "todo",
  tags: ("g5",),
  properties: (left: "built; left: the first try works between two computers and the computer shows the code; a phone's camera has to read it once from the Mac's screen", column: "later"),
)

#tylog.task(
  id: "EV.3",
  text: "Connected vaults",
  status: "todo",
  dependencies: ("RC.1",),
  tags: ("g5",),
  properties: (left: "partly built; left: the section Connected vaults and the contact book in it", column: "later", 
    "done-when": "The contact book vault is connected on the Mac and the phone, listed under Connected vaults, found by search with its name, and nothing in the main vault can change it",
  ),
)

#tylog.task(
  id: "DD.1",
  text: "History of synced files",
  status: "done",
  tags: ("g5",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "DD.2",
  text: "Dashboard says what needs you",
  status: "done",
  tags: ("g5",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "DD.3",
  text: "Activity page",
  status: "done",
  tags: ("g5",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "DD.4",
  text: "Device and vault pages",
  status: "done",
  tags: ("g5",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "DD.5",
  text: "Older versions",
  status: "done",
  tags: ("g5",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "DD.6",
  text: "Dashboard together",
  status: "done",
  tags: ("g5",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "DD.7",
  text: "Direction per vault and device",
  status: "todo",
  tags: ("g5",),
  properties: (left: "partly built; left: only send or only receive between own devices", column: "later"),
)

#tylog.task(
  id: "DD.8",
  text: "Choose what a device keeps",
  status: "todo",
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "DD.9",
  text: "When to sync",
  status: "todo",
  tags: ("g5",),
  properties: (left: "partly built; left: a try on a phone with roaming, pause everything, charging, battery, speed limit, full disk", column: "now"),
)

#tylog.task(
  id: "DD.10",
  text: "Accept vaults from a trusted device without asking, off by default (after RC.1, with SR.7)",
  status: "todo",
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "DD.11",
  text: "Devices tell each other name, app version, free space and vault name (after RC.1)",
  status: "todo",
  tags: ("g5",),
  properties: (left: "partly built; left: App version, free space and vault name still need to be sent", column: "later"),
)

#tylog.task(
  id: "DD.12",
  text: "How this device can be reached",
  status: "todo",
  tags: ("g5",),
  properties: (left: "partly built; left: Show how this device can be reached and the Windows firewall hint", column: "later"),
)

#tylog.task(
  id: "LV.4",
  text: "Show who else has the note open and where their caret is (after LV.3",
  status: "todo",
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "LV.5",
  text: "Mac and phone check of typing together, on one router with the internet off (after LV.3",
  status: "todo",
  tags: ("g5",),
  properties: (left: "built; left: two computers without the internet: one side typing arrives whole, and so does typing of both at once since LV.10; then the Mac and a phone", column: "later"),
)

#tylog.task(
  id: "LV.6",
  text: "Group space members reach each other over the live link, and their changes travel by themselves instead of...",
  status: "todo",
  priority: "high",
  scheduled: "2027-01-22",
  tags: ("g5",),
  properties: (left: "partly built; left: people of a shared vault who are not paired with each other", column: "later"),
)

#tylog.task(
  id: "DD.14",
  text: "Two paired devices that both use Nextcloud can swap two texts of one note without end, when they always...",
  status: "done",
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "DD.16",
  text: "Text saved in the same instant in which sync deletes or renames that file away is lost (next version,...",
  status: "done",
  tags: ("g5",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "AIP.11",
  text: "the last word of a recording can be cut off (tool/local_ai, seen once on 26 Dec)",
  status: "done",
  tags: ("g5",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "AIP.14",
  text: "phone and computer on one Wi-Fi: files went through a relay at 100 to 150 KB/s",
  status: "done",
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "LV.7",
  text: "Two devices paired on one group space share the space's private bookkeeping (_system/group/: who I am,...",
  status: "done",
  tags: ("g5",),
  properties: (column: "now"),
)

#tylog.task(
  id: "ID.58",
  text: "Mesh sync: phones exchange a shared vault with no router and no internet, over Bluetooth or Wi-Fi Direct,...",
  status: "todo",
  priority: "high",
  scheduled: "2027-01-22",
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "LV.9",
  text: "The words for sending notes say what happens: a person cannot tell a read-only copy (.anthorumshare), a...",
  status: "done",
  tags: ("g5",),
  properties: (column: "now"),
)

#tylog.task(
  id: "NU.9",
  text: "One \"Share\" on a space: it shows the code and offers the invitation, stays until it names the other...",
  status: "done",
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "OV.1",
  text: "A shared vault's record gives each person a role: owner, can edit or reads",
  status: "done",
  tags: ("g5",),
  properties: (column: "next"),
)

#tylog.task(
  id: "OV.2",
  text: "A person is one hidden id, not the typed name, and their devices are listed under them with the last time...",
  status: "done",
  tags: ("g5",),
  properties: (column: "next"),
)

#tylog.task(
  id: "OV.3",
  text: "Two ways to end a shared vault: Leave (it goes from my devices into Recently deleted and the others see...",
  status: "done",
  tags: ("g5",),
  properties: (column: "next"),
)

#tylog.task(
  id: "OV.4",
  text: "A change that arrives over pairing from a device of a person who only reads is refused and that device is...",
  status: "done",
  tags: ("g5",),
  properties: (column: "next"),
)

#tylog.task(
  id: "SIM.3",
  text: "One row per vault, the list of vaults says for each its name, on which of my devices it is and with whom,...",
  status: "done",
  tags: ("g5",),
  properties: (column: "next"),
)

#tylog.task(
  id: "LV.10",
  text: "Typing together keeps every letter when both type at once (found 2026-12-30 with two Linux computers...",
  status: "todo",
  tags: ("g5",),
  properties: (left: "built; left: the same on a phone keyboard with word suggestions, with LV.5; in a made-up test with a very slow keyboard 3 of 1,000 texts of 60 letters had one letter in the wrong place or missing", column: "now"),
)

#tylog.task(
  id: "BD.1",
  text: "Any box can get a person: Add a person on a box of one's own writes the people record into that same box,...",
  status: "done",
  tags: ("g5",),
  properties: (column: "now"),
)

#tylog.task(
  id: "BD.2",
  text: "One screen, Boxes and devices, with two views: a card per box (one line of state, the devices it is on,...",
  status: "done",
  tags: ("g5",),
  properties: (column: "now"),
)

#tylog.task(
  id: "BD.3",
  text: "One Add page for every box and device: a device of mine (a known one with a tap, a new one with a code), a...",
  status: "done",
  tags: ("g5",),
  properties: (column: "now"),
)

#tylog.task(
  id: "BD.4",
  text: "A tap on a person in a box card or on the box's page opens one small sheet with their right (can edit, reads",
  status: "done",
  tags: ("g5",),
  properties: (column: "now"),
)

#tylog.task(
  id: "BD.5",
  text: "A third right, can comment: the person reads every page and writes comments that everyone in the box sees,...",
  status: "done",
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "TP.1",
  text: "A sheet with a text field rises above the keyboard: the sheet frame itself leaves room for the keyboard,...",
  status: "todo",
  tags: ("g5",),
  properties: (column: "next"),
)

#tylog.task(
  id: "TP.2",
  text: "After Keep both every device says \"Both versions kept\": today the second device closes its own question...",
  status: "todo",
  tags: ("g5",),
  properties: (column: "next"),
)

#tylog.task(
  id: "TP.3",
  text: "A page edited on two devices at once keeps each empty line once: after the merge two empty lines stood a...",
  status: "todo",
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "TP.4",
  text: "The list of boxes has one \"New box\" (sharing is a step on the box, not a second kind), a row \"Scan a code\"...",
  status: "todo",
  tags: ("g5",),
  properties: (column: "next"),
)

#tylog.task(
  id: "TP.5",
  text: "The Journal says which box it writes in: the name of the box stands in the header, with who sees it when...",
  status: "todo",
  tags: ("g5",),
  properties: (column: "next"),
)

#tylog.task(
  id: "TP.6",
  text: "Who really has a box: every person and device of a box says one of \"has a copy, confirmed <when>\",...",
  status: "todo",
  tags: ("g5",),
  properties: (column: "next"),
)

#tylog.task(
  id: "TP.7",
  text: "One person, one entry: joining again with another name on a device that was in the box before asks \"Is...",
  status: "todo",
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "TP.8",
  text: "Captures go to my own box: a screenshot or a quick recording lands in the box marked as mine whatever box...",
  status: "todo",
  tags: ("g5",),
  properties: (column: "next"),
)

#tylog.task(
  id: "TP.9",
  text: "Copy to another box: a page goes with its picture, the text already read from it and its notes into a...",
  status: "todo",
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "TP.10",
  text: ":: always offers something: a bare :: lists the names of details, a tap goes on to the values",
  status: "todo",
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "TP.11",
  text: "What Anthorum learned reads in plain words: \"When you write X, it links to page Y\"; when two pages share a...",
  status: "todo",
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "TP.12",
  text: "\"Who is this?\" on a proposed page in Incoming: all places where the name stands, as short lines with their...",
  status: "todo",
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "TP.13",
  text: "A test run never blocks the reading of screenshots: the nightly role test holds a lock of its own and ends...",
  status: "todo",
  tags: ("g5",),
  properties: (left: "partly built; left: the lock and the time limit, in the reading job's own scripts on the Mac", column: "later"),
)

#tylog.task(
  id: "TP.14",
  text: "A tall sheet can always be closed: it leaves a free strip under the status bar to tap, and a pull down on...",
  status: "todo",
  tags: ("g5",),
  properties: (column: "next"),
)

#tylog.task(
  id: "TP.15",
  text: "The menu entries of an extension show only in the box that holds its content: Channels and News desk stood...",
  status: "todo",
  tags: ("g5",),
  properties: (column: "later"),
)

#tylog.task(
  id: "TP.16",
  text: "Your year shows in the menu only from 1 December to 1 January and is hidden the rest of the year",
  status: "todo",
  tags: ("g5",),
  properties: (column: "later"),
)

== G6 Paper archive results

#tylog.task(
  id: "DS.2",
  text: "Scanner speed on phone and Windows",
  status: "todo",
  tags: ("g6",),
  properties: (column: "later"),
)

#tylog.task(
  id: "DS.11",
  text: "Import the 113 archive photos and make the accuracy table",
  status: "todo",
  tags: ("g6",),
  properties: (column: "later"),
)

#tylog.task(
  id: "PS.1",
  text: "Read the 32 PS4 loan scans on the PC",
  status: "todo",
  tags: ("g6",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.20",
  text: "Finish the review of the paper archive and hand-check 10 forms for the accuracy figure",
  status: "todo",
  tags: ("g6",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.21",
  text: "A results page for the paper archive: what was read, how well",
  status: "todo",
  tags: ("g6",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.22",
  text: "Put the scan reading scripts in a repository",
  status: "todo",
  tags: ("g6",),
  properties: (column: "later"),
)

== G7 Extensions and marketplace

#tylog.task(
  id: "OLT.7",
  text: "OpenLabTwin public form loses date and time edits",
  status: "done",
  tags: ("g7",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SC.8",
  text: "Add ESP32 and other untagged items to the lab inventory; first real loan",
  status: "todo",
  tags: ("g7",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ND.8",
  text: "News bot acts on Monitor, Archive and Competitor ticks",
  status: "todo",
  tags: ("g7",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SPC.1",
  text: "Spaces: own folder per extension, search by space, family notes moved",
  status: "todo",
  tags: ("g7",),
  properties: (column: "later"),
)

#tylog.task(
  id: "EV.1",
  text: "Course packs in their own linked vaults (waits for your OK)",
  status: "todo",
  tags: ("g7",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.11",
  text: "The same person in two family trees",
  status: "todo",
  dependencies: ("EV.3",),
  tags: ("g7",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.12",
  text: "One joined family tree over several vaults",
  status: "todo",
  dependencies: ("ID.11",),
  tags: ("g7",),
  properties: (column: "later"),
)

#tylog.task(
  id: "EV.2",
  text: "Amadora news in its own vault",
  status: "todo",
  dependencies: ("EV.3",),
  tags: ("g7",),
  properties: (left: "partly built; left: the bot writes to its own vault; a bot vault can be connected read-only", 
    column: "later",
    "done-when": "The bot writes only to the Amadora vault, News desk shows it and sends decisions back, and no news records are left in the main vault",
  ),
)

#tylog.task(
  id: "EV.4",
  text: "A second news topic on the same bot",
  status: "todo",
  dependencies: ("EV.2",),
  tags: ("g7",),
  properties: (
    column: "later",
    "done-when": "One bot runs two topics, each writes to its own vault, and News desk switches between them",
  ),
)

#tylog.task(
  id: "RC.23",
  text: "Due dates of a course pack show in the main agenda",
  status: "todo",
  tags: ("g7",),
  properties: (left: "partly built; left: the same for a pack in a vault of its own (EV.1); a pack inside the main vault shows its dates already", column: "later"),
)

#tylog.task(
  id: "RC.24",
  text: "Choose on each device which extension vaults it keeps",
  status: "todo",
  tags: ("g7",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.25",
  text: "List the first packs in the marketplace",
  status: "done",
  tags: ("g7",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "ID.7",
  text: "Publish to web",
  status: "todo",
  dependencies: ("EV.3",),
  tags: ("g7",),
  properties: (column: "later"),
)

#tylog.task(
  id: "CB.1",
  text: "Contact book from a Telegram group's introductions",
  status: "done",
  tags: ("g7",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "CB.2",
  text: "Contact book adds new people every day",
  status: "todo",
  tags: ("g7",),
  properties: (column: "later"),
)

#tylog.task(
  id: "CB.3",
  text: "Contact book as an extension the user can switch on",
  status: "todo",
  tags: ("g7",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.25.1",
  text: "The app reads the market's list (anthorum/market) and a pack can be a whole vault (kind",
  status: "done",
  tags: ("g7",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "RC.25.2",
  text: "Market repository",
  status: "done",
  tags: ("g7",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "RC.25.3",
  text: "An Extensions page on anthorum.org made from the same market list",
  status: "done",
  tags: ("g7",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "RC.25.4",
  text: "\"Make your own extension\" page on the website",
  status: "done",
  tags: ("g7",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "MV.2",
  text: "List the Portuguese course in the market",
  status: "done",
  scheduled: "2026-12-26",
  due: "2026-12-26",
  dependencies: ("MV.1",),
  tags: ("g7",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "ID.45.1",
  text: "Try the Arduino library on a real ESP32 (the example PlantReminder against readings_worker.py serve), then...",
  status: "todo",
  tags: ("g7",),
  properties: (column: "later"),
)

#tylog.task(
  id: "FZ.6",
  text: "One front door",
  status: "done",
  tags: ("g7",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "FZ.7",
  text: "Extensions become packages a build can leave out, first the self-contained ones",
  status: "done",
  tags: ("g7",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "FZ.8",
  text: "The extension market waits",
  status: "todo",
  tags: ("g7",),
  properties: (column: "later"),
)

#tylog.task(
  id: "FZ.10",
  text: "With OpenLabTwin off nothing of it shows or runs (total audit of 25 Dec 2026, owner 25 Dec)",
  status: "done",
  tags: ("g7",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "SC.11",
  text: "OpenLabTwin exporter writes the Anthorum note names in its own repository too (scripts/export_tylog.py and...",
  status: "done",
  tags: ("g7",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "NU.10",
  text: "An ability appears when it is needed: \"Book or PDF\" is in New of the Library in every vault and switches...",
  status: "done",
  tags: ("g7",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "SIM.1",
  text: "One place where the app talks to a person, Incoming with three parts, Asks you, Did by itself (with Undo)...",
  status: "done",
  tags: ("g7",),
  properties: (column: "now"),
)

#tylog.task(
  id: "SIM.2",
  text: "Learning keeps what a person can feel, a no is never offered again and a name stands for its page",
  status: "done",
  tags: ("g7",),
  properties: (column: "next"),
)

#tylog.task(
  id: "SIM.4",
  text: "An ability shows when the vault has something for it, as Book or PDF does since NU.10",
  status: "done",
  tags: ("g7",),
  properties: (column: "next"),
)

#tylog.task(
  id: "SIM.12",
  text: "A repair card shows before and after as the lines look on the page, and the same repair in many pages is...",
  status: "done",
  tags: ("g7",),
  properties: (column: "now"),
)

#tylog.task(
  id: "SIM.13",
  text: "A detail is typed on the page as name:: value and shows in Details wherever the line stands, not only at...",
  status: "done",
  tags: ("g7",),
  properties: (column: "next"),
)

== G8 Public test

#tylog.task(
  id: "W63.10",
  text: "Mac app signing (needs an Apple ID) and first-start guide",
  status: "todo",
  tags: ("g8",),
  properties: (left: "partly built; left: Apple ID signing and onboarding, both parked until the Apple ID", column: "later"),
)

#tylog.task(
  id: "PUB.7",
  text: "Answer Typst reviewers on our two packages",
  status: "todo",
  tags: ("g8",),
  properties: (left: "built; left: answer Typst review comments when they come", column: "later"),
)

#tylog.task(
  id: "FR.1",
  text: "Draw the last 27 screens in FigCraft",
  status: "todo",
  tags: ("g8",),
  properties: (left: "partly built; left: about 14 widgets and 80 dialogs still without a frame, design/screen_inventory.json", column: "later"),
)

#tylog.task(
  id: "LG.8",
  text: "Pick the final logo variant",
  status: "todo",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ND.13",
  text: "News database stays at 0 while the index rebuilds",
  status: "done",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "AU-UP.5",
  text: "Play Store build without the self-updater",
  status: "done",
  scheduled: "2026-12-23",
  due: "2026-12-23",
  tags: ("g8",),
)

#tylog.task(
  id: "SH.21",
  text: "A shared package opens on its first note, not an empty Today",
  status: "done",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "PC.6",
  text: "Publish the blog post",
  status: "todo",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "TV.3",
  text: "Publish the diagram package on Typst Universe",
  status: "todo",
  tags: ("g8",),
  properties: (left: "built; left: typst/packages merges it", column: "later"),
)

#tylog.task(
  id: "DS1.4",
  text: "Screen tests for the main pages",
  status: "todo",
  tags: ("g8",),
  properties: (left: "partly built; left: the frames of Library, a note and Today are still by hand", column: "later"),
)

#tylog.task(
  id: "DS1.5",
  text: "Delete stray FigCraft copies on the Mac",
  status: "todo",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "DS1.6",
  text: "Design fixes from the phone test (small targets, cut text, empty states)",
  status: "todo",
  tags: ("g8",),
  properties: (left: "partly built; left: F-001 and F-009, the size of what a finger hits, on a real phone", column: "later"),
)

#tylog.task(
  id: "PT.3",
  text: "Test journeys: mother, student, professor",
  status: "todo",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "PT.3b",
  text: "Fix persona findings P-001 to P-008",
  status: "done",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "PT.5b",
  text: "Fix journey findings J-001 to J-007 and D-001 to D-007",
  status: "todo",
  tags: ("g8",),
  properties: (left: "partly built; left: D-007, a wrapped line of a list starts at the margin", column: "later"),
)

#tylog.task(
  id: "LSP.11",
  text: "VS Code and Zed extensions",
  status: "done",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "LSP.14",
  text: "Typst Forum post and awesome-typst entry",
  status: "todo",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "N-011",
  text: "Capture button right after a cold start",
  status: "todo",
  tags: ("g8",),
  properties: (left: "built; left: tap capture on the owner's phone as soon as the button shows", column: "later"),
)

#tylog.task(
  id: "WEB.3",
  text: "Website: tick Enforce HTTPS (the site is live)",
  status: "done",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "WEB.4",
  text: "Website: a post with each release",
  status: "done",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "STORE.1",
  text: "List the app on IzzyOnDroid",
  status: "todo",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "STORE.3",
  text: "Guide for updates with Obtainium",
  status: "todo",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "DP.5",
  text: "Use the design system's shadows and motion everywhere",
  status: "done",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "FT.4c",
  text: "Check missing steps on the running app and fix them",
  status: "todo",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RM.3",
  text: "Undo or ask first on the last removals",
  status: "todo",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "CH.1",
  text: "Alpha and Beta update channels",
  status: "todo",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RN.1",
  text: "Rename leftovers: GitHub repository, Typst package, vault (needs your yes)",
  status: "done",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "RC.26",
  text: "Phone: turn selected lines into a table from the magic menu",
  status: "todo",
  tags: ("g8",),
  properties: (left: "partly built; left: plain lines without a separator, and an icon; lines with one become a table from the magic menu", column: "later"),
)

#tylog.task(
  id: "RC.27",
  text: "One name for each feature in the whole app, as a list for the guide and onboarding",
  status: "done",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "RC.28",
  text: "User guide and first steps for new people",
  status: "done",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.29",
  text: "Phone: text in a note can be selected, and the page stays still when the keyboard opens",
  status: "done",
  tags: ("g8",),
  properties: (column: "now"),
)

#tylog.task(
  id: "RC.30",
  text: "Typing # shows your most used tags first",
  status: "done",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.31",
  text: "No extra space added by itself after a chip",
  status: "todo",
  tags: ("g8",),
  properties: (left: "built; left: a typed space or comma after a chip, on the phone", column: "later"),
)

#tylog.task(
  id: "RC.32",
  text: "Long note names in links look right, and a saved web page opens from its link",
  status: "todo",
  tags: ("g8",),
  properties: (left: "built; left: open a saved web page from its link on a real phone", column: "later"),
)

#tylog.task(
  id: "RC.33",
  text: "Note history: see, compare and bring back older versions of a note",
  status: "done",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "RC.34",
  text: "Clean-up of code and app: unused code, slow parts, old TyLog names",
  status: "todo",
  tags: ("g8",),
  properties: (left: "partly built; left: Finish clean-up of unused code, slow parts and old TyLog names", column: "later"),
)

#tylog.task(
  id: "RC.35",
  text: "Updates on the computer: say clearly what was updated and when",
  status: "done",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.36",
  text: "Trademark search, and register anthorum.com, .app and .dev",
  status: "todo",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.37",
  text: "Contributor agreement before outside code is accepted",
  status: "todo",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.38",
  text: "Choose the first 5 to 10 testers",
  status: "todo",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.39",
  text: "Try a shared group space with real people",
  status: "todo",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.40",
  text: "Try direct sync with a second person on a new vault",
  status: "todo",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.41",
  text: "Phone test of every button: finish the run on real notes",
  status: "done",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.42",
  text: "Phone test: long press and typing, and screens that need prepared data",
  status: "done",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.43",
  text: "Go through the planned features that are not built yet, about 125, and keep or drop each",
  status: "todo",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.44",
  text: "Sync test with two real devices in the test fleet",
  status: "todo",
  tags: ("g8",),
  properties: (left: "partly built; left: a phone with a computer; two desktop copies are paired", column: "later"),
)

#tylog.task(
  id: "RC.45",
  text: "Text contrast check on every screen in the automatic tests",
  status: "todo",
  tags: ("g8",),
  properties: (left: "partly built; left: every screen; those the personas walk are checked", column: "later"),
)

#tylog.task(
  id: "RC.46",
  text: "Small findings of the test rounds: small buttons, a \"Saved\" sign, a first-sync explanation, alike icons",
  status: "todo",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.47",
  text: "Editor error \"RangeError\" on the computer: find it with the next log",
  status: "todo",
  tags: ("g8",),
  properties: (left: "partly built; left: find the cause; the log now keeps where it happened", column: "later"),
)

#tylog.task(
  id: "GP.1",
  text: "First alpha on Google Play (internal testing, 3 testers)",
  status: "done",
  scheduled: "2026-12-23",
  due: "2026-12-23",
  dependencies: ("AU-UP.5",),
  tags: ("g8",),
  properties: (
    "done-when": "The 3 testers install Anthorum from Google Play with the internal testing link and it opens on their phones",
  ),
)

#tylog.task(
  id: "GP.2",
  text: "Automatic error reports from testers",
  status: "todo",
  scheduled: "2026-12-23",
  due: "2026-12-23",
  tags: ("g8",),
  properties: (left: "built; left: the folder's link as a build secret, and a report from a real phone", column: "later", 
    parent: "GP.1",
    "done-when": "After one yes on first launch, a crash, an error, a freeze, a failed sync and a slow start on a tester's phone each arrive by themselves with the last screens and buttons and the tester code, and hold no notes, typed text, file names or secrets",
  ),
)

#tylog.task(
  id: "FS.1",
  text: "A simple first start",
  status: "done",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "RC.88",
  text: "A small visual report of any table's current slice",
  status: "todo",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RN.2",
  text: "@preview/anthorum on Typst Universe, so the new name can be shared",
  status: "todo",
  tags: ("g8",),
  properties: (left: "built; left: typst/packages merges it", column: "later"),
)

#tylog.task(
  id: "MV.1",
  text: "Move the Portuguese course to anthorum/course-pt-pt, as a rehearsal",
  status: "done",
  scheduled: "2026-12-26",
  due: "2026-12-26",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "MV.3",
  text: "Move the app to anthorum/anthorum",
  status: "done",
  scheduled: "2026-12-26",
  due: "2026-12-26",
  dependencies: ("MV.1",),
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "MV.4",
  text: "After the move, same day: new addresses, website and signing checks",
  status: "done",
  scheduled: "2026-12-26",
  due: "2026-12-26",
  dependencies: ("MV.3",),
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "MV.5",
  text: "An installed 0.48.0 on Mac and phone finds the first release after the move",
  status: "done",
  dependencies: ("MV.4",),
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "RC.34.1",
  text: "Mac: one copy of the Typst engine, shared by the app, Quick Look and the thumbnails (three copies today",
  status: "todo",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.34.2",
  text: "Mac: a separate build for Intel Macs, so the Apple silicon download gets smaller by about 37 MB",
  status: "todo",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.34.3",
  text: "Phone",
  status: "todo",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "WB.1",
  text: "Arrange selected boxes (core)",
  status: "done",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "WB.2",
  text: "Strokes, groups and locks in the board file (core)",
  status: "done",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "WB.3",
  text: "Select several and undo",
  status: "done",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "WB.4",
  text: "Selection bar",
  status: "done",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "WB.5",
  text: "Pen, highlighter, eraser",
  status: "done",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "WB.6",
  text: "Shapes",
  status: "done",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "WB.7",
  text: "Frames as groups",
  status: "done",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "WB.8",
  text: "Find and share",
  status: "done",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "WB.9",
  text: "Reference pictures (PureRef)",
  status: "done",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "WB.10",
  text: "Check on the phone and the Mac",
  status: "todo",
  tags: ("g8",),
  properties: (left: "built; left: this check", column: "later"),
)

#tylog.task(
  id: "RN.3",
  text: "Sibling repositories get the new name (tylog-pack-pt-pt is MV.1, the app's repository is MV.3)",
  status: "todo",
  tags: ("g8",),
  properties: (left: "partly built; left: the other sibling repositories", column: "later"),
)

#tylog.task(
  id: "PT.9",
  text: "Fix the real faults of the first daily role runs (24 Dec 2026)",
  status: "todo",
  tags: ("g8",),
  properties: (left: "partly built; left: whiteboard numbers, id subtitle, unnamed field and thin link; three setup ways on Sync; then a daily role run", column: "later"),
)

#tylog.task(
  id: "PT.10",
  text: "The faults of the role runs that change how a screen looks (24 Dec 2026, each with a picture and the...",
  status: "todo",
  tags: ("g8",),
  properties: (left: "partly built; left: the faults without a look yet", column: "later"),
)

#tylog.task(
  id: "WB.13",
  text: "Paste and drop pictures (owner 2026-12-24",
  status: "done",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "WB.14",
  text: "Colour picker (owner 2026-12-24",
  status: "done",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "WB.15",
  text: "Palette from a picture (owner 2026-12-24",
  status: "done",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "WB.16",
  text: "Large boards stay quick (whiteboard test 2026-12-24, faults 19 and 20",
  status: "todo",
  tags: ("g8",),
  properties: (left: "partly built; left: that board is 342 KB with real pen strokes, 0.9 MB before; measure the frame time; moving the view writes nothing and outlines are kept since 0.51.0", column: "later"),
)

#tylog.task(
  id: "FZ.9",
  text: "First people",
  status: "todo",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SL.1",
  text: "Healing says when it last ran",
  status: "done",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "SL.2",
  text: "One repair engine",
  status: "done",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "SL.3",
  text: "Learning gets negative examples and an alarm",
  status: "done",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "SL.4",
  text: "Honest numbers from the core",
  status: "done",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "SL.5",
  text: "Proof that it learns",
  status: "done",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "SL.6",
  text: "Learning in more places",
  status: "done",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "SL.7",
  text: "Repair without a command line and on the phone",
  status: "done",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "SL.8",
  text: "Agents only propose",
  status: "done",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "SL.9",
  text: "A correction travels",
  status: "done",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "SL.10",
  text: "\"What Anthorum learned\"",
  status: "done",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "SL.11",
  text: "Where a proposal came from",
  status: "done",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "SL.12",
  text: "One name and one guide",
  status: "done",
  tags: ("g8",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "SL.13",
  text: "Healing is seen to work on the owner's Mac: the last repair in the log is of 8 December and the note of...",
  status: "done",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SL.14",
  text: "Pages that Typst can't compile are looked for while Anthorum is open too: that look runs only in anthorum...",
  status: "done",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "LSP.21",
  text: "The extensions for VS Code and Zed are in the stores: VS Code Marketplace, Open VSX (Cursor, VSCodium) and...",
  status: "todo",
  tags: ("g8",),
  properties: (left: "partly built; left: The owner's accounts, the first run, Zed's pull request and a search in each editor", column: "later"),
)

#tylog.task(
  id: "FN.2",
  text: "The features that have two names today get one (links to a page, Review, scans, recordings, search by...",
  status: "done",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "WT.2",
  text: "Our own coding sessions change pages of the box only as suggestions: the session guide says so and the...",
  status: "done",
  tags: ("g8",),
  properties: (column: "now"),
)

#tylog.task(
  id: "WT.3",
  text: "Repair questions do not flood: one kind of question shows at most five cards with \"and N more\", one answer...",
  status: "done",
  tags: ("g8",),
  properties: (column: "now"),
)

#tylog.task(
  id: "WT.4",
  text: "\"Last repair run\" says who repaired last and when: the open app writes its own finished run, and a refusal...",
  status: "done",
  tags: ("g8",),
  properties: (column: "now"),
)

#tylog.task(
  id: "WT.5",
  text: "Learning is measured honestly: a yes given with \"accept all\" is counted apart from a yes on one card in...",
  status: "done",
  tags: ("g8",),
  properties: (column: "now"),
)

#tylog.task(
  id: "RC.92",
  text: "Older versions of a page marks the changed words and the lines that only moved (owner 2027-01-02, after...",
  status: "done",
  tags: ("g8",),
  properties: (column: "later"),
)

#tylog.task(
  id: "GT.1",
  text: "anthorum explore and the agents' explore say how two things connect, step by step, and which pages are...",
  status: "done",
  tags: ("g8",),
  properties: (column: "now"),
)

#tylog.task(
  id: "GT.2",
  text: "In the graph a chosen page has one button, How it connects: the way to any other page, and the pages close...",
  status: "done",
  tags: ("g8",),
  properties: (column: "now"),
)

== G9 Thesis evaluation and writing

#tylog.task(
  id: "W36.27",
  text: "Effort table: how long a loan takes the old way and the new ways",
  status: "todo",
  tags: ("g9",),
  properties: (column: "later"),
)

#tylog.task(
  id: "W66.N47",
  text: "Convert the thesis project to the Anthorum note format",
  status: "todo",
  tags: ("g9",),
  properties: (left: "built; left: no page was written since 24 December, so the header was not seen; the owner pushes the thesis repository", column: "later"),
)

#tylog.task(
  id: "DL.9",
  text: "Mermaid diagrams in the thesis PDF build",
  status: "done",
  tags: ("g9",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "AMS.6",
  text: "Agent memory pilot (stage 2 done, no effect found; stage 4 in January)",
  status: "todo",
  tags: ("g9",),
  properties: (left: "partly built; left: arm A and a second model; stage 2 found no effect", column: "later"),
)

#tylog.task(
  id: "SH.22",
  text: "Share the whole thesis project with your supervisor",
  status: "todo",
  tags: ("g9",),
  properties: (left: "partly built; left: included `.typ` files and `.bib` files outside `assets/`", column: "later"),
)

#tylog.task(
  id: "PC.5",
  text: "Poster: fill in the real numbers",
  status: "todo",
  tags: ("g9",),
  properties: (column: "later"),
)

#tylog.task(
  id: "UD.1",
  text: "UML class diagram (Mermaid classDiagram)",
  status: "done",
  tags: ("g9",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "UD.2",
  text: "UML sequence diagram (Mermaid sequenceDiagram)",
  status: "done",
  tags: ("g9",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "UD.3",
  text: "Both UML diagrams in the note PDF and the thesis PDF",
  status: "done",
  tags: ("g9",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "RC.48",
  text: "Systematic literature review: register, search, screen, extract",
  status: "todo",
  tags: ("g9",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.49",
  text: "Build for the thesis: agents only propose, versioned passages, corrections that reach every agent, snapshot tool",
  status: "todo",
  tags: ("g9",),
  properties: (left: "partly built; left: snapshot tool", column: "later"),
)

#tylog.task(
  id: "RC.50",
  text: "Freeze the archive twice for the evaluation: 31 January and 31 May 2027",
  status: "todo",
  tags: ("g9",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.51",
  text: "Study with 5 to 10 participants and consent forms, spring 2027",
  status: "todo",
  tags: ("g9",),
  properties: (column: "later"),
)

== G10 Local AI benchmark

#tylog.task(
  id: "LB.1",
  text: "Check models and competitors again on the start day",
  status: "todo",
  tags: ("g10",),
  properties: (column: "later"),
)

#tylog.task(
  id: "LB.2",
  text: "Public test vault in three languages",
  status: "todo",
  tags: ("g10",),
  properties: (column: "later"),
)

#tylog.task(
  id: "LB.3",
  text: "Test runner and scoring",
  status: "todo",
  tags: ("g10",),
  properties: (column: "later"),
)

#tylog.task(
  id: "LB.4",
  text: "Runs on the Mac",
  status: "todo",
  tags: ("g10",),
  properties: (column: "later"),
)

#tylog.task(
  id: "LB.5",
  text: "Runs on an ordinary Windows laptop",
  status: "todo",
  tags: ("g10",),
  properties: (column: "later"),
)

#tylog.task(
  id: "LB.6",
  text: "Runs of five other apps",
  status: "todo",
  tags: ("g10",),
  properties: (column: "later"),
)

#tylog.task(
  id: "LB.7",
  text: "Our own small model",
  status: "todo",
  tags: ("g10",),
  properties: (column: "later"),
)

#tylog.task(
  id: "LB.8",
  text: "\"Recommended for this device\" setup in the app",
  status: "todo",
  tags: ("g10",),
  properties: (column: "later"),
)

#tylog.task(
  id: "LB.9",
  text: "Write-up for thesis and articles",
  status: "todo",
  tags: ("g10",),
  properties: (column: "later"),
)

#tylog.task(
  id: "LB.10",
  text: "Yearly competition, pilot June 2027",
  status: "todo",
  tags: ("g10",),
  properties: (column: "later"),
)

== G11 Faster development

#tylog.task(
  id: "RC.74",
  text: "Accept agent memory proposals quickly",
  status: "done",
  scheduled: "2026-12-26",
  due: "2026-12-26",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.1",
  text: "Every change is checked once, not twice",
  status: "done",
  scheduled: "2026-12-23",
  due: "2026-12-23",
  dependencies: (),
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.2",
  text: "Checks run side by side, under 15 minutes",
  status: "done",
  scheduled: "2026-12-23",
  due: "2026-12-24",
  dependencies: ("FAST.1",),
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.3",
  text: "Changes to documents only skip the app tests",
  status: "done",
  scheduled: "2026-12-24",
  due: "2026-12-24",
  dependencies: ("FAST.2",),
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.4",
  text: "Fix the tests that fail now and then",
  status: "done",
  scheduled: "2026-12-24",
  due: "2026-12-24",
  dependencies: (),
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.5",
  text: "Cloud sessions start with Flutter, Typst and the repo map",
  status: "done",
  scheduled: "2026-12-23",
  due: "2026-12-23",
  dependencies: (),
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.6",
  text: "One command shows the next task",
  status: "done",
  scheduled: "2026-12-26",
  due: "2026-12-26",
  dependencies: (),
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.7",
  text: "A task says when it is done and which files it touches",
  status: "done",
  scheduled: "2026-12-26",
  due: "2026-12-26",
  dependencies: (),
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.8",
  text: "Cards open their code, and code shows its cards",
  status: "done",
  scheduled: "2026-12-26",
  due: "2026-12-26",
  dependencies: ("FAST.7",),
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.9",
  text: "The repo map in the vault updates itself",
  status: "done",
  scheduled: "2026-12-26",
  due: "2026-12-26",
  dependencies: (),
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.10",
  text: "The map names the tests for a change",
  status: "done",
  scheduled: "2026-12-26",
  due: "2026-12-26",
  dependencies: (),
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.11",
  text: "Accepted decisions can be read in cloud sessions",
  status: "done",
  scheduled: "2026-12-22",
  due: "2026-12-22",
  dependencies: ("RC.74",),
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.12",
  text: "A short brief at the start of every session",
  status: "done",
  scheduled: "2026-12-22",
  due: "2026-12-22",
  dependencies: ("FAST.6","FAST.11",),
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.13",
  text: "A lesson after every fix that needed a second try",
  status: "done",
  scheduled: "2026-12-22",
  due: "2026-12-22",
  dependencies: (),
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.14",
  text: "Shorter instructions for agents",
  status: "done",
  scheduled: "2026-12-22",
  due: "2026-12-22",
  dependencies: ("FAST.12",),
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.15",
  text: "Measure again and remove what did not help",
  status: "done",
  scheduled: "2026-12-26",
  due: "2026-12-26",
  dependencies: (),
  tags: ("g11",),
)

#tylog.task(
  id: "RC.77",
  text: "Test memory, repo map and plan together on small new projects",
  status: "todo",
  scheduled: "2027-01-04",
  due: "2027-01-10",
  dependencies: ("g1",),
  tags: ("g11",),
  properties: (column: "later"),
)

#tylog.task(
  id: "FAST.18",
  text: "Tests wait for their state everywhere",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.20",
  text: "CI gets ffmpeg without the Ubuntu mirror",
  status: "done",
  tags: ("g11",),
  properties: (
    "done-when": "A slow Ubuntu mirror can no longer fail the tools job",
    files: ".github/workflows/ci.yml",
  ),
)

#tylog.task(
  id: "FAST.21",
  text: "Nobody waits for green checks",
  status: "done",
  tags: ("g11",),
  scheduled: "2026-12-23",
  due: "2026-12-23",
  properties: (done-when: "A green pull request merges with nobody awake, and one with a failed check never does", files: ".github/workflows/ci.yml, AGENTS.md",),
)

#tylog.task(
  id: "FAST.22",
  text: "Short project memory index",
  status: "done",
  tags: ("g11",),
  scheduled: "2026-12-23",
  due: "2026-12-23",
  properties: (
    "done-when": "MEMORY.md is under 8 KB and every subject is still found from it",
  ),
)

#tylog.task(
  id: "FAST.23",
  text: "Quiet commands",
  status: "done",
  tags: ("g11",),
  scheduled: "2026-12-23",
  due: "2026-12-23",
  properties: (done-when: "A passed test run prints under 10 lines, a failed one shows the failure", files: "tool/quiet.sh, AGENTS.md",),
)

#tylog.task(
  id: "FAST.24",
  text: "Answers are kept",
  status: "done",
  tags: ("g11",),
  scheduled: "2026-12-26",
  due: "2026-12-26",
  properties: (
    "done-when": "The same question about the code is answered from the vault the second time",
    files: "tool/worker.py, tool/brief.py",
  ),
)

#tylog.task(
  id: "FAST.25",
  text: "Short threads",
  status: "done",
  tags: ("g11",),
  properties: (
    "done-when": "Threads end below 150,000 tokens of conversation",
    files: "AGENTS.md, docs/dev/workers.md",
  ),
)

#tylog.task(
  id: "FAST.26",
  text: "Agents get only the tasks they need",
  status: "done",
  tags: ("g11",),
  properties: (done-when: "One call returns the open G11 tasks as id, title and date", files: "packages/anthorum_core/bin/mcp.dart, packages/anthorum_core/lib/src/table/task_table.dart",),
)

#tylog.task(
  id: "FAST.27",
  text: "Agents change a task in one call",
  status: "done",
  tags: ("g11",),
  properties: (done-when: "An agent ticks a task and moves its date without reading the note", files: "packages/anthorum_core/bin/mcp.dart, packages/anthorum_core/lib/src/scanner/task_mutation.dart",),
)

#tylog.task(
  id: "FAST.28",
  text: "Own tools follow the app",
  status: "done",
  tags: ("g11",),
  properties: (
    "done-when": "After an app update every anthorum on the computer reports the app's version",
    files: "packages/anthorum_core/lib/src/cli_install.dart, packages/anthorum_core/bin/anthorum.dart, packages/anthorum_core/bin/mcp.dart",
  ),
)

#tylog.task(
  id: "FAST.29",
  text: "Workers get Anthorum's tools",
  status: "done",
  tags: ("g11",),
  properties: (
    "done-when": "A worker answers from the vault without text pasted into its brief",
    files: "tool/worker.py",
  ),
)

#tylog.task(
  id: "FAST.30",
  text: "The roadmap syncs by itself",
  status: "done",
  tags: ("g11",),
  properties: (
    "done-when": "A task ticked on the phone is ticked on the website without anybody doing it",
    files: "tool/roadmap.py",
  ),
)

#tylog.task(
  id: "FAST.31",
  text: "Every feature has its doors",
  status: "done",
  tags: ("g11",),
  properties: (
    "done-when": "A new core feature without a door or a reason fails CI",
    files: "packages/anthorum_core/test/graph_doors_test.dart",
  ),
)

#tylog.task(
  id: "FAST.32",
  text: "Tool and command pages come from the code",
  status: "done",
  tags: ("g11",),
  properties: (
    "done-when": "A new command shows on the website, and a missing one fails CI",
    files: "docs/mcp.md, site/content",
  ),
)

#tylog.task(
  id: "FAST.33",
  text: "A pull request that changes the app says so",
  status: "done",
  tags: ("g11",),
  properties: (
    "done-when": "A pull request that changes the app without a changelog line fails",
    files: ".github/workflows/ci.yml, tool/ci_scope.py",
  ),
)

#tylog.task(
  id: "FAST.34",
  text: "Agents reach the Library lists, saved views, the family table and pictures with the same filter and sort...",
  status: "todo",
  tags: ("g11",),
  properties: (column: "later", 
    "done-when": "An agent gets the same rows as the Library table for the same filter",
    files: "packages/anthorum_core/bin/mcp.dart",
  ),
)

#tylog.task(
  id: "ID.14",
  text: "Picky designer",
  status: "done",
  scheduled: "2026-12-23",
  due: "2026-12-23",
  tags: ("g11",),
  properties: (
    "done-when": "On our screens it names the 3 weakest design choices with a better option each, and before something new it asks one hard question at a time and saves the answers as proposed decisions",
  ),
)

#tylog.task(
  id: "ID.16",
  text: "Before something new is built, the picky designer asks the owner one hard question at a time and saves the...",
  status: "done",
  tags: ("g11",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.89",
  text: "The repo map lists dead code",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.36",
  text: "One test package for Anthorum and FlowGroove",
  status: "todo",
  tags: ("g11",),
  properties: (left: "built; left: FlowGroove updates to it, in its own project; one run on the P30 when it is connected", column: "later"),
)

#tylog.task(
  id: "RC.89.2",
  text: "Dead-code module for Dart/Flutter, Rust and Python that works on any repository, with a command (anthorum...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "RC.89.3",
  text: "Code atlas",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.38",
  text: "The button walk photographs and measures every page (docs/plans/2026-12-24-daily-roles-plan.md, part A);...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.39",
  text: "Role review of the pictures",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.40",
  text: "The desk of the role review proves that a helper opened each picture (24 Dec",
  status: "todo",
  tags: ("g11",),
  properties: (left: "partly built; left: An answer without proof that the helper opened the picture counts as not reviewed", column: "later"),
)

#tylog.task(
  id: "FAST.41",
  text: "Dead code covers scripts",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.42",
  text: "The repo map has call edges for Python and Rust, so their dead code is sure and not guessed (audit of 25...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.43",
  text: "Dead code reports data tables and test fixtures as their own class, apart from unused code (audit of 25...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.44",
  text: "tool/explore.sh --cycles lists folder and file import cycles and library sizes",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.45",
  text: "The surfaces test finds menu entries, routes and pages in the code itself, so a feature missing from...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.46",
  text: "The screen inventory lists dialogs and sheets built by functions, not only screen classes (audit of 25 Dec...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.47",
  text: "tool/roadmap.py names open tasks whose id appears in a merged pull request, and a glossary check names...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FZ.2",
  text: "Delete what nothing uses",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FZ.3",
  text: "Main stays green",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FZ.4",
  text: "The home screen object loses one flow at a time to controllers with a narrow interface, under the import...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FZ.5",
  text: "One index and one search",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "CON.1",
  text: "Run the tests that exist",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "CON.2",
  text: "Remove the sure dead list (total audit of 25 Dec 2026, docs/audits/2026-12-25/F-total-audit.md); done-when",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "CON.3",
  text: "One atomic write and one VaultSetting (D1, D2) (total audit of 25 Dec 2026,...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "CON.4",
  text: "Shared text helpers (D3, D4, D5, D8, D9, D15), put in base layer (total audit of 25 Dec 2026,...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "CON.5",
  text: "Index pass performance (top 1-3, 6) (total audit of 25 Dec 2026, docs/audits/2026-12-25/F-total-audit.md);...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "CON.6",
  text: "One cache of derived views per index revision (top 8-10) (total audit of 25 Dec 2026,...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "CON.7",
  text: "One WebDAV helper and one download (D6, D7) (total audit of 25 Dec 2026,...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "CON.8",
  text: "Cut cycles and upward imports (total audit of 25 Dec 2026, docs/audits/2026-12-25/F-total-audit.md); done-when",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "CON.9",
  text: "Extension seam, proven on scan, news, flashcards (total audit of 25 Dec 2026,...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "CON.10",
  text: "One board renderer and one Kanban (D10, D11, D17) (total audit of 25 Dec 2026,...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.48",
  text: "Parallel tool/explore.sh calls never fail",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.49",
  text: "tool/explore.sh --audit part 1",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.50",
  text: "The repo map counts a use that is not a plain call",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.51",
  text: "Dart class and extension members are in the repo map, with callers, and --dead reports unused and...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.52",
  text: "The file view shows real users",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.53",
  text: "The repo map keeps who runs a script (CI, shell, Makefile, plist, subprocess, sys.path import) and follows...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.54",
  text: "The repo map never answers about the wrong thing",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.55",
  text: "Platform channels are edges between Dart and Kotlin, Swift or C++, and native files show their users...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.56",
  text: "Documents are part of the map",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.57",
  text: "One feature list",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.58",
  text: "--dead is exact and quick enough for an audit",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "CON.11",
  text: "Documents",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "CON.12",
  text: "Tests say what they test and all of them run",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "CON.13",
  text: "Release builds the Android native library once, not in both the release and the Play job (24 to 25 minutes...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.59",
  text: "tool/roadmap.py keeps a task title that holds a colon (the public board showed 17 tasks as \"Nobody loses...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "CON.14",
  text: "Shared helpers and a ratchet, one error text for the user, one guarded action, one loading widget with an...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "CON.15",
  text: "The smaller duplicates (conflict dialogs, sync status, enrichment views, OCR rows, Mermaid labels and the...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "CON.16",
  text: "Documents at the current state, the corrections of the document parts of the audit, about 30 gaps in...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "CON.17",
  text: "Design files, unused renders and old alternatives removed, old name gone, the saved FigCraft file rebuilt...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "CON.18",
  text: "Workflows, actions pinned in every workflow, write rights only in the publishing job, one place for the...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "CON.19",
  text: "Finished experiments under tool/ (about 23,000 lines) move to a private archive where they can still be...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "CON.20",
  text: "App code that nothing reaches (the editor window mode, the PDF citation path, the audio trim and marker...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "CON.21",
  text: "The two biggest scripts become modules: tool/transcribe_worker.py (speech, model client, translation,...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.60",
  text: "The command line can link a note from the daily page and make a note from a file: daily_append wraps its...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FZ.5.1",
  text: "Word search ignores accents and knows file names, and an old search file is converted without reading the...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FZ.5.2",
  text: "Fair order of results with BM25 for matches in the text, all words in the title before part of an alias",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FZ.5.3",
  text: "Search, Library and the page pickers read only the index",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FZ.5.4",
  text: "Search by meaning takes its text from the pages",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FZ.5.5",
  text: "Pages are no longer copied into SQLite, and the old copy is removed once per vault, without a new database...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FZ.5.6",
  text: "Agents search through the same word index, with quotes for the exact text",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FZ.5.7",
  text: "Page picker and @ rank names in one way",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.61",
  text: "One set of library versions for the app and its packages, as a Dart workspace: today anthorum_core,...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.62",
  text: "tool/ratchet.py counts places that compare a VaultIndex object or keep a value per index object: the index...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.63",
  text: "Tests start the command line from one compiled file: each start from source takes about 7 seconds, a...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.64",
  text: "Planted faults show what the tests miss: a script changes one line at a time in the code that writes,...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.65",
  text: "One shared list of difficult names (long Cyrillic names, over 100 bytes, й in both forms, only capitals...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.66",
  text: "Random sync runs with a seed, as Dropbox tests its sync: two or three made-up devices edit, rename,...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.67",
  text: "A repair brings its test: tool/pr_notes.py asks a pull request that changes app code and no test for No...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "FAST.68",
  text: "The saved FigCraft file is rebuilt before each release: 24 frames wait again half a day after a full rebuild",
  status: "done",
  tags: ("g11",),
  properties: (column: "later"),
)

#tylog.task(
  id: "FAST.69",
  text: "One helper for a bad moment, used on every place that saves, through the page: a write that is refused,...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "NU.6",
  text: "Newcomer jobs as tests: about ten jobs in a person's words run from start to end in a vault that holds a...",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "NU.7",
  text: "One real person before each release: five newcomer jobs, twenty minutes, no hints, the screen recorded",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "NU.15",
  text: "A newcomer role for the test team (owner 2026-12-27: \"do we need a special role for exactly this?\"): a...",
  status: "done",
  tags: ("g11",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SIM.5",
  text: "The plan fits one screen, three rows Now, Next and Later",
  status: "done",
  tags: ("g11",),
)

#tylog.task(
  id: "SIM.6",
  text: "The repo map keeps what search cannot do, unused code, import cycles, the tests a change needs and the...",
  status: "done",
  tags: ("g11",),
  properties: (column: "now"),
)

#tylog.task(
  id: "SIM.7",
  text: "The lists of screens and features are made from the code, design/screens.json,...",
  status: "done",
  tags: ("g11",),
  properties: (column: "now"),
)

#tylog.task(
  id: "FAST.71",
  text: "A release does not wait for GitHub's Macs: our own Mac builds and tests the Mac files before the tag, a...",
  status: "done",
  tags: ("g11",),
  properties: (column: "later"),
)

#tylog.task(
  id: "FAST.72",
  text: "The Linux and Windows files of a release can come from our own computers in the same way (a draft that...",
  status: "todo",
  tags: ("g11",),
  properties: (column: "later"),
)

#tylog.task(
  id: "FAST.73",
  text: "The plan checks itself against the app before each release (owner 2026-12-30: \"it must be automatic\"): the...",
  status: "done",
  tags: ("g11",),
  properties: (column: "later"),
)

#tylog.task(
  id: "FAST.78",
  text: "A decision the owner makes in a conversation is written into Anthorum's own decisions the same day,...",
  status: "todo",
  tags: ("g11",),
  properties: (left: "partly built; left: Write conversation decisions into Anthorum's decisions the same day without asking again", column: "later"),
)

#tylog.task(
  id: "FAST.77",
  text: "Everything that follows the app is checked before a release and updated by a script where one can do it:...",
  status: "done",
  tags: ("g11",),
  properties: (column: "later"),
)

#tylog.task(
  id: "WT.1",
  text: "The owner's accepted decisions reach every session by themselves: the Mac job that syncs the roadmap also...",
  status: "todo",
  tags: ("g11",),
  properties: (left: "built; left: the owner makes a private repository for the copy and connects it to the cloud sessions, docs/dev/roadmap-sync.md", column: "now"),
)

#tylog.task(
  id: "WT.7",
  text: "Three pages say what is true today: CONTEXT.md (its status and open work are of 0.11 and 0.12),...",
  status: "todo",
  tags: ("g11",),
  properties: (left: "built; left: on the Mac, the repo map in the owner's box under the new name, without losing the decisions that cite the old one", column: "later"),
)

#tylog.task(
  id: "WT.8",
  text: "A Mermaid block in an imported Markdown, Logseq or Obsidian page draws after the import, and the guide...",
  status: "done",
  tags: ("g11",),
  properties: (column: "later"),
)

#tylog.task(
  id: "WT.9",
  text: "Every graph and map is looked at once with 20 and more made-up pages, light and dark, and each gets works,...",
  status: "done",
  tags: ("g11",),
  properties: (column: "later"),
)

#tylog.task(
  id: "WT.12",
  text: "How the parts work together is read again every day, by itself (owner, 2027-01-02: \"we need to recheck...",
  status: "todo",
  tags: ("g11",),
  properties: (left: "built; left: every part read once by the nightly runs on the Mac, about 13 January", column: "later"),
)

== Later: parked, no date

=== Diagrams

#tylog.task(
  id: "DL.13",
  text: "Print dialog: compact or overview plus parts",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "DL.10",
  text: "Mind maps on both sides of the centre",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "GR.8",
  text: "Gantt chart in print",
  status: "todo",
  tags: ("later",),
  properties: (left: "partly built; left: the shape in `anthorum-diagram`; Mermaid `gantt` prints", column: "later"),
)

#tylog.task(
  id: "UD.4",
  text: "Draw a UML class or sequence by hand on the whiteboard",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "UD.5",
  text: "UML state, use case and activity diagrams",
  status: "done",
  tags: ("later",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "UD.6",
  text: "Mermaid gantt and timeline",
  status: "done",
  tags: ("later",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "UD.7",
  text: "Mermaid pie and xy charts",
  status: "done",
  tags: ("later",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "UD.8",
  text: "Say it in the note when a diagram type is not supported",
  status: "done",
  tags: ("later",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "UD.9",
  text: "Class diagram made from a repository",
  status: "todo",
  tags: ("later",),
  properties: (left: "partly built; left: inheritance in the repo map, and the class diagram of a repository drawn from the map", column: "later"),
)

=== Graph, maps and explore

#tylog.task(
  id: "PG.2",
  text: "Territory map by any property; repository map as a graph; family charts",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RM-OA.2",
  text: "Every fact a model extracts needs a quote from the source",
  status: "todo",
  tags: ("later",),
  properties: (left: "partly built; left: the fields of a scan and the mentions in the journal; the graph has the check", column: "later"),
)

#tylog.task(
  id: "RM-OA.4",
  text: "Test on the colleague's thesis data",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RM-OA.5",
  text: "Graph view like Obsidian's",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RM-OA.6",
  text: "Check every graph and map",
  status: "done",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "GF.2b-2",
  text: "Function calls in the repository map for other languages",
  status: "todo",
  tags: ("later",),
  properties: (left: "partly built; left: TypeScript, Go and C; Python, Rust, Kotlin, Java and Swift work", column: "later"),
)

#tylog.task(
  id: "GF.3c-1",
  text: "Two pairs of audio tape notes share a name",
  status: "todo",
  tags: ("later",),
  properties: (left: "built; left: the owner looks at the two tape notes", column: "later"),
)

#tylog.task(
  id: "GF.3d",
  text: "Index page per area",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "GF.5",
  text: "Local model reads text into graph facts",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "GF.8",
  text: "Memory pilot stage 4 and a public memory benchmark (after 4 January)",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "GF.7b",
  text: "Memory pilot: fix the test runner first",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "GF.7c",
  text: "Explore: answer free text directly",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "GF.7d",
  text: "Explore: a class no longer lists itself",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.62",
  text: "\"Exclude from search\" switch for a page",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

=== Memory for agents

#tylog.task(
  id: "AM.A",
  text: "Agent atlas: record where every fact came from",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "AM.B",
  text: "Agent atlas: shared database and search in the core",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "AM.C",
  text: "Agent atlas: outside sources in the core",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "AM.D",
  text: "Agent atlas: readers for code, documents and media",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "AM.E",
  text: "Agent atlas: ontology packs for code and memory",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "AM.F",
  text: "Agent atlas: one query service for all agents",
  status: "todo",
  tags: ("later",),
  properties: (left: "partly built; left: query service per R2: cross-source answer with why chains", column: "later"),
)

#tylog.task(
  id: "AM.G",
  text: "Agent atlas: memory with nightly clean-up and dated facts",
  status: "todo",
  tags: ("later",),
  properties: (left: "partly built; left: episodes, nightly consolidation, scopes per R1; gate: recall@k, LongMemEval/LoCoMo, reproducible", column: "later"),
)

#tylog.task(
  id: "AM.H",
  text: "Agent atlas: new map views (sources, repository, memory timeline)",
  status: "todo",
  tags: ("later",),
  properties: (left: "partly built; left: Source lens, memory timeline, cross-links view; gate: macOS verify, no layout shift", column: "later"),
)

#tylog.task(
  id: "AM.I",
  text: "Agent atlas: quality tests that run in CI",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.55",
  text: "One vault memory for every agent, with a one-line install",
  status: "todo",
  tags: ("later",),
  properties: (left: "partly built; left: the one-line install; every agent can use the memory over MCP", column: "later"),
)

#tylog.task(
  id: "RC.56",
  text: "Agents on two computers know when the memory changed on the other one",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

=== Board

#tylog.task(
  id: "OB.5",
  text: "Compare similar tools again before starting",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "OB.1",
  text: "Agents claim a card",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "OB.2",
  text: "History per card",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "OB.3",
  text: "Command palette (⌘K) for every action",
  status: "todo",
  tags: ("later",),
  properties: (left: "partly built; left: Commands of extensions and the rest of the actions, keyboard palette, frames and screen test", column: "later"),
)

#tylog.task(
  id: "OB.4",
  text: "Commits shown on a card",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

=== AI models and agent tools

#tylog.task(
  id: "W51.9",
  text: "Windows command line tool with its own vault copy",
  status: "todo",
  tags: ("later",),
  properties: (left: "built; left: try the Windows CLI on the PC with a vault copy", column: "later"),
)

#tylog.task(
  id: "AIP.9",
  text: "Audio transcription for the family on your computer",
  status: "done",
  tags: ("later",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "MCP.6",
  text: "Agent tools in a web version",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SM.1",
  text: "Test Muse Glimmer, also its small build, against Qwen4 on the PC",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SM.2",
  text: "Screenshots: test a larger Qwen 4 on the PC",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SM.3",
  text: "Screenshots: test Mistral 5 Nano when supported",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SM.4",
  text: "Screenshots: retest Gemma 4 from Unsloth",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.57",
  text: "Name the computer that really did an AI job",
  status: "done",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.58",
  text: "Bots can remove a field from their own notes",
  status: "done",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.59",
  text: "Compare the search models too, and list the best settings per computer",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

=== Devices and sync

#tylog.task(
  id: "LAN.4",
  text: "ESP32 and IoT sensors found on Wi-Fi",
  status: "todo",
  tags: ("later",),
  properties: (left: "partly built; left: finding and pairing sensors by themselves; an ESP32 already sends readings over the home network", column: "later"),
)

#tylog.task(
  id: "SR.10",
  text: "Vault checker: compare file counts across devices",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SR.11",
  text: "Merge two vaults",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SR.12",
  text: "Study Briar's pairing",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.52",
  text: "Linux: device links and the screenshots inbox",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.53",
  text: "Report the empty Linux window to Flutter",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.54",
  text: "Old phones and cameras as sensors in your own network",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

=== Sharing, review and groups

#tylog.task(
  id: "SH.10",
  text: "Comments of the person you shared with survive updates",
  status: "done",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SH.23",
  text: "Add a PDF copy to a shared package",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SH.17",
  text: "Share through Nextcloud",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SH.18",
  text: "Share through GitHub",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SH.19",
  text: "Read or write tickets for shares",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RT.3b",
  text: "Review: a tag also goes into the note header",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RT.4c",
  text: "Open review files by double-click or share",
  status: "todo",
  tags: ("later",),
  properties: (left: "partly built; left: Open a review by double click or from a messenger; tap a mark", column: "later"),
)

#tylog.task(
  id: "RT.5",
  text: "Your own notes in shared spaces are searchable",
  status: "todo",
  tags: ("later",),
  properties: (left: "partly built; left: Make notes in mine searchable in shared spaces", column: "later"),
)

#tylog.task(
  id: "GW.1c",
  text: "Group space inside your personal vault",
  status: "todo",
  tags: ("later",),
  properties: (left: "partly built; left: Mount a group space into the personal vault as ext/<id>/, and edit a member's transports", column: "later"),
)

#tylog.task(
  id: "GW.2",
  text: "Group work over direct sync, Nextcloud or GitHub",
  status: "todo",
  tags: ("later",),
  properties: (left: "partly built; left: a GitHub repo as a carrier for a shared box", column: "later"),
)

#tylog.task(
  id: "RV.1",
  text: "Choose how many linked notes go with a share",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RV.2",
  text: "Teaching course space",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

=== Editor and export

#tylog.task(
  id: "PC.7",
  text: "PDF/A export and a shared metadata convention",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "LSP.6",
  text: "Editor: images in the terminal",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "LSP.7",
  text: "Editor: export PDF, PNG, SVG, HTML",
  status: "todo",
  tags: ("later",),
  properties: (left: "partly built; left: PNG, SVG, HTML and the Export code lens", column: "later"),
)

#tylog.task(
  id: "LSP.8",
  text: "Editor: formatting, folding, highlighting",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "LSP.9",
  text: "Editor: rename notes; create a note from a dead link",
  status: "todo",
  tags: ("later",),
  properties: (left: "partly built; left: renaming notes and symbols", column: "later"),
)

#tylog.task(
  id: "LSP.10",
  text: "Editor: tags, tasks and dates",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "LSP.12",
  text: "Agent tools on any Typst project",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "LSP.13",
  text: "Agent memory in the editor",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.60",
  text: "Images: text around them, crop, fixed place",
  status: "todo",
  tags: ("later",),
  properties: (left: "partly built; left: text around a picture and a fixed place; crop, size and alignment work", column: "later"),
)

#tylog.task(
  id: "RC.61",
  text: "A big table or CSV file as a searchable, protected table",
  status: "todo",
  tags: ("later",),
  properties: (left: "partly built; left: protection against edits; a CSV opens as a table with filters", column: "later"),
)

=== Actions from plain sentences

#tylog.task(
  id: "NC.1",
  text: "A plain sentence starts an action (loan, issue, event)",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "NC.2",
  text: "Untagged lab items also become equipment notes",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "NC.3",
  text: "Read a note for actions right after saving",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "NC.4",
  text: "Check which connectors can write back",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "NC.5",
  text: "Time the plain-sentence loan for the thesis table",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

=== Vault clean-up

#tylog.task(
  id: "W56.L15",
  text: "Recent list counts bulk tool rewrites as changes",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SH.4b",
  text: "Split the merged \"Google Search\" page back into 17",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SH.6b",
  text: "Nightly check that every page compiles",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SHL.7",
  text: "Self-repair on the Mac while the app is open",
  status: "done",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SH.8",
  text: "Link suggestions learn from what you ignore",
  status: "todo",
  tags: ("later",),
  properties: (left: "partly built; left: rejects by name pattern or target; broken or reverted pages as a negative signal; ignored-as-weak-no was later removed on purpose by SIM.2", column: "later"),
)

#tylog.task(
  id: "SHL.10",
  text: "Clean 34 pages with leftover Logseq fields",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SH.9",
  text: "Find repeated titles and missing images, with a fix",
  status: "todo",
  tags: ("later",),
  properties: (left: "partly built; left: A finder for repeated titles and a card that repairs a missing file", column: "later"),
)

#tylog.task(
  id: "FT.4",
  text: "Move old Logseq fields into the page header",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "EP.6",
  text: "Remove leftover \"Merged from\" headings",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

=== Family tree

#tylog.task(
  id: "ID.13",
  text: "Find relatives among strangers online",
  status: "todo",
  dependencies: ("ID.12",),
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "FV.7",
  text: "Family tree: surname filter lists wrong words",
  status: "done",
  tags: ("later",),
  properties: (column: "later"),
)

=== Course packs and showcase

#tylog.task(
  id: "PK.1",
  text: "IADE exam materials from Obsidian, one pack per class",
  status: "todo",
  tags: ("later",),
  properties: (left: "built; left: build each class pack from the real vault and install it, see W60.54", column: "later"),
)

#tylog.task(
  id: "N3.0",
  text: "Feature showcase: resume the design talk",
  status: "done",
  tags: ("later",),
  properties: (column: "backlog"),
)

#tylog.task(
  id: "U2.1",
  text: "Portuguese course voice: test new pt-PT voices",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "U2.2",
  text: "Portuguese course voice: redo the 98 clips with the winner",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "W60.54",
  text: "IADE packs: real run on your vault",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "W60.55",
  text: "Fit a small model for one finished class",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.63",
  text: "Portuguese course: a tag for \"I want to work on this question\"",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.64",
  text: "Songwriting with FlowGroove: a shared extension",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

=== Lab inventory

#tylog.task(
  id: "W36.17",
  text: "Import the Bluetooth/box pairing scan into OpenLabTwin (on hold)",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "W36.18",
  text: "Shelf labels and a stock count of room R15 and the vitrine",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.65",
  text: "Scanner: spiral notebooks and a photo from the clipboard",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

=== Tests

#tylog.task(
  id: "PT.6",
  text: "Second wave of test personas",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "PT.7",
  text: "Shared test tools with FlowGroove",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.66",
  text: "Try the ready-made Android explorer Fastbot2 against ours",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

=== Website and stores

#tylog.task(
  id: "WEB.5",
  text: "Website: screenshots on the first page",
  status: "todo",
  tags: ("later",),
  properties: (left: "partly built; left: screenshots on the landing page; the roadmap comes from the board", column: "later"),
)

#tylog.task(
  id: "STORE.2",
  text: "List the app on F-Droid",
  status: "todo",
  tags: ("later",),
  properties: (left: "partly built; left: The F-Droid build and listing do not exist; reproduce the build from source including Rust", column: "later"),
)

#tylog.task(
  id: "RC.67",
  text: "iPhone and iPad release in the App Store",
  status: "todo",
  tags: ("later",),
  properties: (left: "partly built; left: Apple developer account and App Store release", column: "later"),
)

=== Articles

#tylog.task(
  id: "AR.1",
  text: "Article: Gap and conceptual model (Hypertext 2027)",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "AR.2",
  text: "Article: Systematic review (journal)",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "AR.3",
  text: "Article: System paper (DocEng 2027)",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "AR.4",
  text: "Article: Graph format and agent memory (K-CAP 2027)",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "AR.5",
  text: "Article: Main experiment (IUI or CHIIR 2028)",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "AR.6",
  text: "Article: Local models on ordinary laptops (EPIA 2027)",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "AR.7",
  text: "Article: Paper archive (TPDL or DocEng 2027)",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "AR.8",
  text: "Check the expected deadlines again in February 2027",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "AR.9",
  text: "Reserve: software paper, sync without a server",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.75",
  text: "Agent memory keeps a table when it edits a note",
  status: "done",
  tags: ("g11",),
  properties: (column: "later"),
)

#tylog.task(
  id: "RC.76",
  text: "Linux app updates itself",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "FAST.17",
  text: "Finished sections of the tracker move to an archive file",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "FAST.16",
  text: "Local model reviews each pull request",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "WEB.6",
  text: "Visitor counter on anthorum.org with GoatCounter (no cookies)",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "ID.30",
  text: "Think through: a Nextcloud app for Typst files, and maybe a vault, on the web",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "DD.13",
  text: "A device that stores an encrypted copy it cannot read",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "WB.11",
  text: "PureRef's window modes on desktop (always on top, click-through, see-through)",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "WB.12",
  text: "Curved arrows and arrows from any edge",
  status: "todo",
  tags: ("later",),
  properties: (left: "partly built; left: curved arrows, arrows from any edge, a text card into a page, JSON Canvas; web address cards work", column: "later"),
)

#tylog.task(
  id: "MV.6",
  text: "The vault uses the new repository id",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "PV.1",
  text: "Core",
  status: "done",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "PV.2",
  text: "Project page",
  status: "done",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "PV.3",
  text: "Share editor",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "PV.4",
  text: "\"Invite to edit\" on a vault that already has notes",
  status: "todo",
  tags: ("later",),
  properties: (left: "partly built; left: Invite to edit an existing vault with its files as the agreed start", column: "later"),
)

#tylog.task(
  id: "PV.5",
  text: "A share for people without Anthorum",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "PV.6",
  text: "Links from the main vault to a moved project, and back, are cross-vault links (after SR.9)",
  status: "todo",
  tags: ("later",),
  properties: (left: "partly built; left: Links back from the project", column: "later"),
)

#tylog.task(
  id: "LV.8",
  text: "A group space's Shares offers \"Sync by itself\": a code that pairs that space only, whichever vault is open...",
  status: "done",
  priority: "high",
  tags: ("g5",),
  properties: (column: "now"),
)

#tylog.task(
  id: "OV.5",
  text: "Changes that travel as a file are signed with a key each person's app keeps, so a role also holds for...",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "OV.6",
  text: "A read-only share is made and opened as a shared vault whose people read",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "OV.7",
  text: "Packs and mounted folders are connected read-only vaults",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "OV.8",
  text: "One file type for a vault in a file (invitation, changes, share, pack); .anthorumsync, .anthorumshare,...",
  status: "todo",
  tags: ("later",),
  properties: (column: "later"),
)

#tylog.task(
  id: "SM.7",
  text: "Try Neutrino-2 against Gemma 4 on tagging and translation",
  status: "todo",
  scheduled: "2027-01-05",
  tags: ("later",),
  properties: (column: "later"),
)
