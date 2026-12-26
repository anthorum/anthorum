---
title: Move in from Logseq or Obsidian
description: "How to bring a whole Logseq or Obsidian vault into Anthorum, and what to check afterwards."
---

You don't start from an empty page. Anthorum reads a whole Logseq graph or Obsidian vault and turns it into its own notes. This is part of the app, so there is nothing to install.

## Steps

1. Make a copy of your vault folder and work with the copy. Your old app keeps its own files.
2. In Anthorum, open Settings > Maintenance > Import vault and choose the copied folder.
3. Wait until it finishes. A large vault can take a while.
4. If the vault came from Logseq, run Settings > Maintenance > Clean up imported pages once. It removes empty drawers and trailing blank lines.

## What comes over

| From your vault | In Anthorum |
|---|---|
| Pages | notes |
| Journals and daily notes | the journal, one page per day |
| Tasks | tasks, with their state |
| Links between pages (`[[Page]]`) | links between notes |
| Links to a day | links to that day's journal page |
| Links to a heading | links to that heading |
| Pictures and other files | attachments |

Files the import can't read are skipped.

## Check afterwards

- Open a page you know well and compare it with the old one.
- Look at one day in the journal and at your open tasks.
- Plugins of the old app don't come over. Anything a plugin drew for you (queries, boards made by a plugin) arrives as the text it was stored as.

## Next

New to the app? The [Tutorial](/extensions/) vault in Settings > Extensions > Browse shows what it can do, with made-up notes.
