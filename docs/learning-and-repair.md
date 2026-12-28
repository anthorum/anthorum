# How Anthorum learns and repairs

Anthorum does two things with your notes over time. It **learns**: your yes and no change what it suggests next. It **repairs**: it finds what broke in the notes and mends it, or asks you first. Both follow the same four rules.

1. **You decide.** A suggestion is only a suggestion until you accept it. Without asking, Anthorum does only what is exact and can be undone.
2. **Everything is written down first.** Each decision and each repair is a line in a log inside the vault (`_system/`), one file per device, and lines are only added. Sync carries the logs, so all your devices learn the same.
3. **It counts, it does not train.** What was learned is worked out from the logs again each time. No model is trained on your notes, and nothing learned leaves your vault.
4. **A no counts too.** What you reject, ignore or take out again is kept, and a correction reaches every reader of the note.

## The parts

| Part | What it does | Where you see it | Code |
|---|---|---|---|
| Link learning | Suggests which page a name means | Incoming, and under a note | `enrich.dart`, `enrich_signals.dart` |
| Repair engine | Mends broken links and formatting leftovers | Incoming: cards under Asks you, repairs with Undo under Did by itself | `heal_*.dart`, `lib/workspace_heal.dart` |
| Nightly health report | Lists what is wrong and changes nothing | Incoming; with Developer on, Settings > Maintenance | `page_format.dart`, `anthorum vault-health` |
| Agent memory | Keeps facts an AI proposed and you accepted | Incoming | `fact_store.dart`, `agent_facts.dart` |
| Agents only suggest | Turns an agent's edit into a suggestion | Settings > AI | `agent_edits.dart`, `anthorum proposals` |
| Corrections | Holds back a fact when its source changed | Incoming | `corrections.dart`, `held_facts.dart`, `passages.dart`, `standing_claims.dart`, `anthorum corrections` |
| Other repairs | Small fixes at fixed moments, listed below | Mostly silent | listed below |
| Numbers | Counts how often the suggestions were right | Command line, MCP | `learn_report.dart`, `anthorum learn-report` |

Code without a folder is in `packages/anthorum_core/lib/src/`.

## Learning

**What it learns.** Which page you mean by a name. "Ana" can be two people; after a few answers Anthorum knows which one goes with which other names, and puts that page first. The names themselves are found by a worker on the Mac with an AI model (`tool/enrich_worker.py`); the learning needs no AI. Of tags it only remembers which ones you took off, so they do not come back.

**What counts as an answer.**

| You do | Anthorum takes it as |
|---|---|
| Accept a link | Yes |
| Reject a link | No: this pair is not offered again |
| Leave a suggestion that was on your screen for 7 days while you answered others | A weak no |
| Take an accepted link out of the text again, a day or more later | A weak no |

A weak no forbids nothing. An ignored page only moves down the list; a link you took out is not made automatically again until you accept it once more. Only suggestions that were really on the screen count as ignored, and only when you answered another one later. Suggested new pages ("New pages?") are logged when Incoming loads them, seen or not, so they never count as ignored.

**Whose text it is.** Links, tags and calendar events are accepted automatically only in text from your own devices. Text from a share, an extension pack, a feed or an agent always waits for you (`proposal_origin.dart`). It goes by where the page is: text of someone else that you saved or imported into your own notes counts as yours.

**Checking itself.** If you accept more than 90% of at least 20 suggestions in four weeks, the report picks 10 of those links for a second look, because saying yes to everything teaches nothing.

## Repair

**One device repairs, all devices ask.** Incoming > Did by itself > Repair pages automatically says which device makes the automatic repairs, or turns them off. If you choose none, a phone may take the job; with sync set up it waits for one sync first, so that another device's claim can arrive. If the choice can't be read, repairs stay off until you choose again. The page also shows the last run, even when nothing needed fixing.

**What it checks.** Broken links in the whole vault, and formatting leftovers (such as Markdown headings or star bullets) on daily pages. Sure repairs are made; where Anthorum would have to guess, you get a card. A formatting problem whose card you rejected or put off stays in the list Vault health. In text from someone else every repair is a card.

**Safety.** The repair is logged before the file changes; when it can't be logged, it is not made. A run that leaves more broken links than before is taken back. Each automatic repair can be undone under "Recently auto-fixed" in Incoming > Did by itself. When the page changed since, the undo looks for the repaired line itself; if that line changed too, it still works as long as the words of that line are the same (another repair gave a link there a new target); otherwise it says so and changes nothing. An automatic repair also notes that a program wrote the page. If another device changed the same page meanwhile, sync keeps the copy a person typed, puts the other one under Older versions (Settings > Sync) and asks nobody.

**It learns to stop.** If you decline the same check three times in a row, that check is switched off until you turn it on again on the same page.

**Other repairs**, each at its own moment:

- a damaged note header is mended when the note is saved;
- two notes with the same id are told apart when the vault is read;
- sync merges changes line by line, and keeps the other version as a conflict for you to settle when it cannot;
- `anthorum repair-merges` cleans up notes that an old merge damaged;
- formatting fixes are offered as suggestions;
- on the Mac, scripts in `tool/` find duplicates and dead links.

## Corrections

An accepted fact points at a paragraph. When that paragraph changes or is deleted, the fact is held back from every reader: the app, the command line and each AI agent. Incoming then asks "Still holds" or "Drop". After a deletion only a receipt without the words is kept. `anthorum corrections check <vault>` lists what is left over. Facts accepted before this was built are not checked until you decide on them again. See [ADR 0013](adr/0013-corrections-reach-every-reader.md).

Agents can be limited to suggestions with the switch in Settings > AI; then you decide on each edit in Incoming. This is a rule for Anthorum's own tools, not a lock on the files. See [ADR 0012](adr/0012-agents-only-suggest.md), and [ADR 0009](adr/0009-agent-memory-verify-first.md) for facts.

## What Anthorum learned

Incoming > Remembers is one list in three groups: **Names** (words that stand for a page, except the page's own name), **Said no** (what you rejected, and links you took out of a page) and **Decisions** (what you accepted for agents; one that they do not get now says why). The repairs of the last 30 days are under Did by itself: those made without asking, then those you said yes to. A tap on a line opens its page.

**Forget** makes the next suggestion as if you had never answered; a forgotten decision is no longer given to agents. A name you forgot, and a link you took out of a page, no longer count as a mention in what agents read about your pages. Links already in your pages stay, and you can take the forgetting back at once. Nothing is deleted: a line is added to the log that cancels your earlier answers, so it reaches your other devices too. **Undo** puts back the text from before a repair, unless the page changed there since.

## The four steps

Research on systems that look after themselves describes a loop called MAPE-K: monitor, analyse, plan and execute, over shared knowledge. Anthorum has the same loop, with you in it:

| Step | Learning | Repair | Corrections |
|---|---|---|---|
| Monitor | What was shown, accepted, ignored | Links and formatting | Paragraphs that facts point at |
| Analyse | Count over the logs | Is there exactly one repair? | Did the paragraph change? |
| Plan | A suggestion | A repair or a card | Hold back, ask |
| Execute | You accept | Automatic, or you accept | You keep or drop |
| Knowledge | `_system/enrich/` | `_system/heal/` | `_system/decisions/`, `_system/corrections/` |

## What is not proven yet

- **That learning makes the suggestions better.** Measured on 25 December 2026 on the owner's vault, with each name's own answers held back: of 16,258 places where a name is mentioned, the decision log changes the first suggestion for 14, and it makes 3 more links by itself. The names mostly have one page or none to choose from, so there was little to learn. The test cannot say more than that: pages made by accepting a suggestion stay in the vault, so "without the log" already profits from earlier answers. `anthorum eval-links --ask` finds the names worth asking about; `anthorum learn-report <vault>` counts answers, which is not the same as being right.
- **That agent memory helps an agent.** Three test stages showed no effect.
- **That a correction changes what an AI answers.** The measurement used made-up notes and shows what an agent is given, not what it then says.

Where this came from: [the audit of 25 December 2026](audits/2026-12-25/E-learning-and-healing.md).
