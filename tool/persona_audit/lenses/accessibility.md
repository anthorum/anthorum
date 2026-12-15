# Lens: accessibility (WCAG 2.2 AA, mobile)

Layer 1 already checks, per persona screen (`test/personas/persona_screens_test.dart`):
48 dp tap targets, labelled tap targets, WCAG text contrast, overflow at the
persona's text scale. This lens covers what tests cannot see:

| ID | WCAG | Check |
|---|---|---|
| A11Y-SCALE | 1.4.4 | text at 200% stays readable, nothing clipped or overlapped |
| A11Y-REFLOW | 1.4.10 | 360 dp width at large text needs no horizontal scrolling for reading |
| A11Y-NONTEXT | 1.4.11 | icons, borders, focus rings at 3:1 against their background |
| A11Y-ORDER | 1.3.2, 2.4.3 | screen-reader order follows the visual order |
| A11Y-NAME | 4.1.2 | every control has a name that says what it does ("Record", not "mic") |
| A11Y-MOTION | 2.3.3 | no motion needed to understand state |
| A11Y-TARGET | 2.5.8 | targets at least 24 px CSS (AA) and 48 dp for older users (Android guideline) |
| A11Y-DRAG | 2.5.7 | every drag has a tap alternative |
| A11Y-AUTH | 3.3.8 | sign-in (Nextcloud, GitHub) does not need memorising or transcribing |
