#!/usr/bin/env bash
# Agent arena: Astra 6.2 and Fable 5.2 (both extra high), one pro + one con each,
# argue the Tylog-Agent-Memo in 3 rounds. Read-only agents; outputs are markdown files.
# Usage: tool/arena/run.sh [date]   (rounds already written are skipped, so a rerun resumes)
set -uo pipefail
# The memo and the research left the repository on 25 Dec 2026: point this at a checkout of an older commit.
REPO="${ARENA_REPO:?set ARENA_REPO to a checkout from before 25 December 2026}"
DAY="${1:-$(date +%F)}"
OUT="$REPO/docs/research/arena/$DAY"
MEMO="docs/plans/2026-12-09-tylog-agent-memo/README.md"
mkdir -p "$OUT"/{r1,r2,r3,logs}

CONTEXT="Context (read these files in the repo, read-only):
- $MEMO (the memo: decisions 1-9, research basis, blind spots, review findings, phases)
- docs/research/2026-12-09-agent-memory-systems.md
- docs/research/2026-12-09-code-atlas-tools.md
- docs/research/2026-12-09-second-brain-ux.md
- docs/research/2026-12-09-literature-and-vocabularies.md
- docs/research/2026-12-09-blind-*.md (5 blind-spot reviews)
- docs/thesis/conceptual-model.md (the thesis research question)
You may read code in the repo to check claims about what exists. Do not edit any file."

RULES="Rules: argue decision by decision (Decisions 1-9, then the 'Review summary: decisions that would change'). Every factual claim cites a file path (and section) or a source named in the research files; an unsupported claim is labelled (opinion). Be concrete: name the change, the risk, the evidence. Plain English, markdown, headings per decision, no preamble. End with a 5-line summary."

role() { # $1 = pro|con
  if [ "$1" = pro ]; then
    echo "You are the PRO side: defend the memo's design and decisions as the best path for TyLog and its thesis. Strengthen weak arguments with evidence; concede only what the evidence forces."
  else
    echo "You are the CON side: attack the memo's design and decisions. Find wrong assumptions, missing evidence, cheaper alternatives, scope that should be cut, risks to the thesis and to the app. Propose a concrete alternative for each attack."
  fi
}

prompt() { # $1 = agent  $2 = round
  local side="${1#*-}" other
  [ "$side" = pro ] && other=con || other=pro
  case "$2" in
    r1) printf '%s\n\n%s\n\n%s\n\nRound 1, OPENING. Write your opening argument.\n' "$(role "$side")" "$CONTEXT" "$RULES" ;;
    r2) printf '%s\n\n%s\n\n%s\n\nRound 2, REBUTTAL. Read the two openings of the %s side: docs/research/arena/%s/r1/astra-%s.md and docs/research/arena/%s/r1/fable-%s.md. Answer them point by point: what is wrong, what you concede, what new evidence you bring. Also note where the two %s agents disagree with each other.\n' \
          "$(role "$side")" "$CONTEXT" "$RULES" "$other" "$DAY" "$other" "$DAY" "$other" "$other" ;;
    r3) printf '%s\n\n%s\n\nRound 3, CLOSING. Read all four rebuttals in docs/research/arena/%s/r2/. For each decision state: what you concede, what you still hold, and your final verdict (keep / change / cut / open). Then name the ONE change to the memo you consider most important, with its justification.\n' \
          "$(role "$side")" "$RULES" "$DAY" ;;
  esac
}

run_agent() { # $1 = agent  $2 = round
  local agent="$1" round="$2" file="$OUT/$2/$1.md" log="$OUT/logs/$2-$1.log" p
  [ -s "$file" ] && { echo "skip $round/$agent (exists)"; return 0; }
  p="$(prompt "$agent" "$round")"
  case "$agent" in
    astra-*) (cd "$REPO" && codex exec -m gpt-6.2-astra -c model_reasoning_effort='"xhigh"' \
               -s read-only -o "$file.tmp" "$p" < /dev/null > "$log" 2>&1) ;;
    fable-*) (cd "$REPO" && claude -p --model claude-fable-5-2 --effort xhigh \
               --tools "Read,Grep,Glob" -- "$p" < /dev/null > "$file.tmp" 2> "$log") ;;
  esac
  local rc=$?
  if [ $rc -eq 0 ] && [ -s "$file.tmp" ]; then mv "$file.tmp" "$file"; echo "done $round/$agent"
  else echo "FAIL $round/$agent rc=$rc (see $log)"; return 1; fi
}

for round in r1 r2 r3; do
  echo "== $round $(date +%T)"
  pids=()
  for agent in astra-pro astra-con fable-pro fable-con; do run_agent "$agent" "$round" & pids+=($!); done
  fail=0; for pid in "${pids[@]}"; do wait "$pid" || fail=1; done
  # shortcut: a failed agent stops the arena instead of debating with 3; rerun resumes
  [ $fail -eq 0 ] || { echo "== stopped after $round: an agent failed"; exit 1; }
done
echo "== arena complete $(date +%T): $OUT"
