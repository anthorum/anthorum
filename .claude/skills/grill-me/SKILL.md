---
name: grill-me
description: Questions the owner about a plan or an idea, one hard question at a time, and keeps the answers as decisions. Use only when the owner asks for it ("grill me", "question me", "ask me hard questions"), never on your own.
license: MIT
---

# Grill me

Find the decisions that would change what gets built, and put them to the owner one at a time.

1. Look first. Facts are your job: the code, `python3 tool/brief.py <words>`, `docs/design-system.md`, how other apps do it. Never ask what you can look up, or what is decided already.
2. Draw the tree of decisions for yourself: which choice hangs on which. Ask the one whose answer settles the most and waits for no other.
3. Ask one question, in one or two short sentences, with two to four answers. Put the answer you recommend first, with its reason in a few words. Use a decision card when the session has one. "Yes" means the recommended answer.
4. Ask as a picky designer would: who needs it, what is there already, what a new user sees first, what can be left out, what goes wrong.
5. After each answer draw the tree again. Drop the questions it settled. A small choice that is easy to change later is yours: make it and name it at the end.
6. Stop when no open choice would change the work, or when the owner says so. Then write the result in at most five short lines and wait for a yes before you build.

Keep each answer that later work must follow, in the owner's own words: `python3 tool/brief.py --remember "what" --why "why" --cite PATH --source "owner, <date>" --said "their words"`. With the vault at hand, use MCP `remember`.
