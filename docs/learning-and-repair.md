# How Anthorum learns and repairs

Anthorum learns from your yes and no, and it mends what broke in your pages. There are four parts. In all of them you decide: Anthorum does by itself only what is exact and can be undone.

| Part | In short | Where you see it |
|---|---|---|
| 1. What it remembers | Your yes, your no, and which name means which page | Incoming > Remembers |
| 2. What it repairs by itself | Broken links and formatting that have exactly one fix | Incoming > Did by itself |
| 3. What it asks | Everything it would have to guess | Incoming > Asks you |
| 4. Corrections reach every agent | A fact is held back when its text changed | Incoming > Asks you |

It counts, it does not train: no model is trained on your pages, and nothing it learned leaves your box. Every answer and every repair is a line in a log inside the box (`_system/`). Lines are only added, and sync carries them, so all your devices know the same.

## 1. What it remembers

- **A yes.** The name stands for that page from now on. "Ana" can be two people; after a few answers Anthorum also knows which one goes with which project or place, and puts that page first.
- **A no.** That name and that page are never offered together again.

Only an answer counts. A suggestion you leave alone teaches nothing, and neither does a link you delete from the text: the name can be linked again by itself. To stop that, answer no. A tag you took off under Did by itself does not come back.

**Counting.** `anthorum learn-report <vault>` counts a yes given on one card (`accepted`) apart from a yes given with others in one tap (`accepted_bulk`): **Accept all**, or one new or chosen page linked in several places. Those rows carry `bulk: true`, single answers `bulk: false`. Rows from before that mark count as bulk when one device said yes on 5 or more pages within a minute (`enrichBulkPages`); an older Accept all on fewer pages is counted as single. The accept rate is that of single answers. The report also says how many names get another first suggestion because of answers, over the whole box. Bulk answers still teach like any other.

Incoming > **Remembers** is one list in three groups: **Names**, **Said no** and **Decisions** (what you accepted for agents; one that they do not get now says why). A tap on a line opens its page. **Forget** makes the next suggestion as if you had never answered; links already in your pages stay. Nothing is deleted, a line in the log cancels the earlier answers, and you can take that back.

Links, tags and calendar events are accepted without asking only in text from your own devices. Text from a share, an extension pack, a feed or an agent always waits for you. The names are found by a worker on the Mac with an AI model (`tool/enrich_worker.py`); remembering your answers needs no AI.

## 2. What it repairs by itself

Broken links in the whole box, and formatting leftovers (such as Markdown headings or star bullets) on daily pages, when there is exactly one right fix. Text from someone else is never repaired by itself.

- **One device repairs.** Incoming > Did by itself > Repair pages automatically says which one, and turns it off. If you choose none, a phone may take the job, after its first sync. The page shows the last finished run, even when nothing needed fixing: when, and whether the app or the background job made it. A later try that was refused, for example because Anthorum was open, is named after it and does not replace it. A computer looks at most every 15 minutes, after a page changed, also while Anthorum only stays open in the background. There it also looks for pages that Typst can't compile, if the Typst command line is installed: changed pages first, older ones a few each day. A phone doesn't.
- **Undo.** Did by itself lists the repairs of the last 30 days, each with Undo: first those made without asking ("Recently auto-fixed"), then those you said yes to. When the page changed since, Undo looks for the repaired line itself. If it can't put the text back, it says so and changes nothing. An Undo that could not be saved stays in the list, to try again. In a shared box that you may only read there are no repair cards and no Undo.
- **Safety.** A repair is written in the log before the page changes; when that fails, it is not made. A run that leaves more broken links than before is taken back. An automatic repair also notes that a program wrote the page. If another device changed the same page meanwhile, sync keeps the copy a person typed, puts the other one under Older versions (Settings > Sync) and asks nobody. Did by itself lists those pages too, each with Undo.

Some small repairs belong to other moments: a damaged page header is mended when the page is saved, two pages with one id are told apart when the box is read, and sync joins changes line by line and asks when it cannot. `anthorum repair-merges` cleans up pages that an old merge damaged.

## 3. What it asks

Tags found in your text are never asked. On a computer they are added to a day when you leave it; Did by itself lists each tag of the last 30 days, and Undo takes it off all those pages for good.

A card in Incoming, when Anthorum would have to guess:

- which page a name means, and whether to make a new page. **Add to page** makes the name another name of a page you have, and links it where it was found;
- a repair with more than one possible fix, and every repair in text from someone else;
- something only you can mend. Such a card has no fix, it opens the page: a page without a header, a password written in a page, an id that two pages share, leftovers of an old merge, a page that can't be read or that Typst can't compile, formatting without a sure fix. When the Mac worker found a fix for a page that doesn't compile, the card offers it.

The Journal says how many questions wait, for example "3 questions in Incoming". In a box with more than 1,000 pages this number leaves out the repairs until you open More or Incoming, because looking for them reads many pages.

A decision that an agent wrote down for you shows the whole decision, why, your own words when the agent passed them on, or the paragraph of your page it rests on (a tap opens it), and what Accept and Reject lead to: your AI agents follow it, or never get it.

A repair card shows the lines of your page now and after the repair, as the page shows them and not as page code. A line that goes away is crossed out. The same repair in many places is one card: Apply all or Reject all answers for all of them, and Show all lists the places, each with its own answer. When Anthorum only guesses which page a link means, each link is a question of its own. A repair suggested by an AI model has "Show the code", because it can be wrong. What you apply is listed under Did by itself, with Undo. A repair that could not be saved is offered again. When the page changed since the card was made and the repair no longer fits, the card says so and leaves; what is still broken gets a new card.

Questions of one kind (one check) show at most five cards; "and 12 more" opens the rest.

**Reject** means never ask this again. **Later** asks again after a week. When you reject the same check three times in a row (Reject all counts once), Anthorum stops asking until you turn it on again under Repair pages automatically. **Never ask this here**, in the ⋯ menu of a card, ends its whole kind at once: every waiting question of that kind goes, and no new one is made in this box. The answer is stored in the box, so your other devices follow it after a sync. Sure fixes that are made by themselves go on. To be asked again, press Turn on under Repair pages automatically.

The cards that open a page are found once a day by the computer that runs `anthorum heal --apply`, or when you run `anthorum vault-health` or an agent calls `health_report` with `refresh`. That call stops after a minute; the next one goes on from there, and the daily look stays due. Those two only look: they make no repair. A card goes away when the page is mended. There is no separate health report any more; reports of older versions stay in `_system/health/`, and nothing reads them.

## 4. Corrections reach every agent

A fact that you accepted points at a paragraph. When that paragraph changes or is deleted, the fact is held back from every reader: the app, the command line and each AI agent. Incoming then asks "Still holds" or "Drop". After a deletion only a receipt without the words is kept. `anthorum corrections check <vault>` lists what is left over. Facts accepted before this was built are not checked until you decide on them again. See [ADR 0013](adr/0013-corrections-reach-every-reader.md).

With the switch in Settings > AI agents only suggest, and you decide on each edit in Incoming. This is a rule for Anthorum's own tools, not a lock on the files. See [ADR 0012](adr/0012-agents-only-suggest.md), and [ADR 0009](adr/0009-agent-memory-verify-first.md) for facts.

## What is not proven yet

- **That learning makes the suggestions better.** Measured on 25 December 2026 on the owner's box, with each name's own answers held back: of 16,258 places where a name is mentioned, the log changes the first suggestion for 14, and it makes 3 more links by itself. That is why the weak signals of older versions (a suggestion ignored for seven days, a link taken out again, the log of what was shown) are gone. Their lines stay in the box and are skipped. The test cannot say more: pages made by accepting a suggestion stay in the box, so "without the log" already profits from earlier answers. `anthorum eval-links --ask` finds the names worth asking about; `anthorum learn-report <vault>` counts answers and the names they move, which is not the same as being right.
- **That agent memory helps an agent.** Three test stages showed no effect.
- **That a correction changes what an AI answers.** The measurement used made-up notes and shows what an agent is given, not what it then says.

Where this came from: [the audit of 25 December 2026](audits/2026-12-25/E-learning-and-healing.md).

## For developers

In `packages/anthorum_core/lib/src/`: `enrich.dart`, `enrich_feedback.dart` and `lessons.dart` (1); `heal_*.dart` (2 and 3), with `lib/workspace_heal.dart` in the app; `corrections.dart`, `held_facts.dart`, `passages.dart`, `standing_claims.dart` and `agent_edits.dart` (4). `learn_report.dart` counts the answers.
