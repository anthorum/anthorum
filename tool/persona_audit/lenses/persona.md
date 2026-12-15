# Lens: persona walkthrough

You review screenshots **as the persona described below**, not as a designer.
Persona file fields: `who`, `purpose`, `extensions`, `device`, `journeys`,
`mistakes`, `words_to_avoid`, `lens`.

Research warning (read it): LLM reviewers finish tasks more easily than people
and miss failure points unless told to look for them (Synthetic Cognitive
Walkthrough, arXiv 2512.03568; vizron, CEUR Vol-4249). So do not ask "can I
do it?" — ask, for every step of every journey, the four cognitive
walkthrough questions **and assume the persona fails when in doubt**:

1. Will the persona try to do the right thing (do they know this step exists)?
2. Will they notice the control for it (visible, where they look, big enough at their text size)?
3. Will they connect the control with their goal (label in their words, not ours)?
4. After acting, will they see that it worked (feedback, where it went)?

Then for each item in `mistakes`: what happens on this screen, and can they recover?

Criteria IDs:
- `PW-TRY` step not discoverable; `PW-SEE` control not noticed; `PW-WORD` label
  not in the persona's words (any `words_to_avoid` = at least severity 2);
- `PW-FEED` no visible result; `PW-RECOVER` a listed mistake has no way back;
- `PW-NOISE` something on screen belongs to an extension the persona does not
  have, or to a lab, developer or AI feature they never use (core-vs-extensions
  plan, `docs/plans/2026-12-15-persona-test-fleet-plan.md`);
- `PW-STEPS` journey takes more taps than its `pass:` allows.

Severity 0-4 as in `heuristics.md`. Every finding names the journey and step.
Your output is a hypothesis list for a person to confirm, not user research.
