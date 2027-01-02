# The daily reading of how the parts work together

Each part of Anthorum has tests of its own. Faults hide where two parts meet: one writes what the other can't read, two change the same file at once, one is switched off. The owner asked on 2 January 2027 to check that every day.

The plain facts are checked in every pull request and need no AI: each file and screen has a feature (`features_test.dart`), no import goes up or in a circle (`tool/cycles.py`), the picture of the parts is as new as the code (`tool/parts_picture.py`, [../parts.md](../parts.md)). This reading adds what a script can't see: whether both sides mean the same.

## What happens each night

The roadmap job on the Mac ([roadmap-sync.md](roadmap-sync.md)) starts it once a day, from 4 in the morning.

1. `tool/parts_check.py` takes the parts from the code: a feature with everything it uses of other features, or a folder under `_system/` with every feature that names it. A big feature comes in pieces.
2. It chooses 24: first parts with an open fault whose code changed, then those that nobody read yet, then half changed ones and half those read longest ago.
3. Claude and Codex on the Mac read them side by side, four at once. They follow each joint from end to end: names and kinds, a bad moment, two writers, one side off or old, and what the guide says.
4. A second reader tries to disprove each fault. Only what it can't disprove counts.
5. New faults become one issue for the day, "Parts that do not fit together (date)". `tool/brief.py` shows it at the start of each session until one takes it. Nothing found: no issue and no message. The development note of the day in the owner's vault says how many parts were read.
6. After a repair the part is read again. When all faults of an issue are gone, for a second reader too, the issue closes by itself.

A fault that somebody could use against a user is only counted in the issue. Its words stay on the Mac: `python3 tool/parts_check.py faults`.

## For the session that takes an issue

Write on it that you take it. Check each fault yourself first: two readers can be wrong together. Repair it with a test that fails without the repair. When it is meant to be so, say why in a comment in the code at that place; the next reading sees it.

## By hand

| You want | Command |
|---|---|
| how two features are connected, file by file | `python3 tool/parts_check.py path search sync_dash` |
| what would be read now | `python3 tool/parts_check.py due` (on the Mac; elsewhere nothing counts as read) |
| some parts read now | `python3 tool/parts_check.py read search _system/favorites` (on the Mac) |
| the open faults | `python3 tool/parts_check.py faults` (on the Mac) |

## When it stops

Nobody answers (a limit, no sign-in): it tries again after an hour, four times a day. After three days without a reading it opens an issue that says so. Log: `~/Library/Logs/Anthorum/parts-check.log`. State: `parts.json` in the job's folder; its checkout is `parts/` there. Remove `parts.json` to start from the beginning.

## What we took from others

Compared on 2 January 2027 from their descriptions; no code was copied.

| Tool | Taken | Left out |
|---|---|---|
| [RepoAudit](https://arxiv.org/abs/2501.18160) | follow a value through the functions on demand, and a separate step that throws out false findings | its kinds of memory faults: not ours |
| [GitHub Security Lab's agent framework](https://github.blog/security/how-to-scan-for-vulnerabilities-with-github-security-labs-open-source-ai-powered-framework/) | small steps with a fresh reader each | looks only for security holes |
| mThreads | the way between two things, as `path` | its screens |
