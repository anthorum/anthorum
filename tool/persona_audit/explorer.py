#!/usr/bin/env python3
"""Explorer (test/personas/team/explorer.yaml): press every button, menu entry and list item the
app shows, long-press what can be long-pressed, and in every text field type, select and apply
each formatting button, until nothing reachable is left untried. Coverage is kept between runs,
so a night of rounds goes on where the last one stopped.

  uv run --no-project python tool/persona_audit/explorer.py <adb-serial> <out-dir> \
      [--minutes 45 | full] [--repeats | --unpressed] [--stall 10] [--features devices,notes] [--max-depth 6] [--settle 0.6] [--fast-dump]

Windows desktop (--desktop, tool/app_audit/desktop.py): serial is the word `desktop` and the
app is a test copy of Anthorum beside the real one, with its own app folder and made-up vault:

  uv run --no-project --with pywinauto --with pillow python tool/persona_audit/explorer.py \
      desktop <out-dir> --exe <Anthorum.exe> --home <test app folder> --vault <test vault> [--minutes 30]

The app is reopened only when the explorer is lost or the app is gone; it then starts on the seed
vault again (desktop: --vault; phone: --phone-vault /sdcard/.../TyLogPersonaVault).

Long-press is a right-click there, Back is Escape, and a crash is the test copy's process ending.

Only the .profiletest app is touched (crawl.py's guard): when a tap leaves the app the explorer
presses Back, then relaunches it. Run it on the made-up seed vault (night.py --vault resets it
before and after: the explorer deletes and edits whatever it finds). Writes in <out-dir>:
  coverage.json   every screen state and every element on it: tried or not, and what happened
  states/         screenshot + element tree of each new state (fed to the lens reviewers)
  steps.jsonl     every press in order: from, button, to, how, where
  progress.log    one line per step (a page, up to 30 presses): expected and real time, what is left, ETA
  routes.json     the presses that lead from the start to every screen
  explore.md      coverage %, crashes, dead buttons, taps that left the app, skipped elements
A state is a page: its heading, selected tabs and fixed controls. List rows, typed text and the text
selection menu are its content, not another state (identity()). A button that gave the same result
on two screens (a tab, Search) is not pressed on every other one (alike()).

--minutes full (a full round, owner 2026-12-21): no time limit. With --repeats known buttons (a tab, a row
like the others) are pressed on every page too, after everything new. It ends when every reachable element
was tried and one more try of the given-up screens finds nothing; after --stall minutes with
nothing new it stops with exit code 3. explore.md lists everything not pressed with the reason.

Order: a page is finished while it is open, then the nearest one. Taps first, each page scrolled to
its end; the last third of the time is for long presses and typing, which changes the pages. The way to a screen is the shortest known row of presses, Back or tabs (route()).

Speed: use --fast-dump. Nothing Phone 3, 2026-12-21: a screen read took 2.2 s with `uiautomator dump`
(71% of the run, 2.3 presses a minute) and 0.04 s with it. Animations are off and the phone is held
upright while it runs; both are restored at the end, but not when the run is killed.
"""
import atexit
import shlex
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import explorer_device as device  # noqa: E402
import explorer_pages as pages  # noqa: E402
import explorer_report as report  # noqa: E402
import explorer_run as run  # noqa: E402
import explorer_ways as ways  # noqa: E402

MAX_PAGES = 6
# A run is a row of steps: go to one page and press up to STEP_PRESSES buttons there. Each has an
# expected time from the pace so far; a step that takes twice as long, or PROBE seconds with nothing
# new, is stuck: the explorer notes the page, leaves it alone and goes on from the start screen.
PROBE = 120


def escape(sig, phase, why, here, els):
    name = run.cov["states"][sig]["name"]
    run.cov.setdefault("stuck", []).append({"state": name, "why": why, "at": round(time.time() - run.timing["started"])})
    # the start page gets three tries: given up after one slow step, its More tab and with it all settings
    # stayed unpressed for 90 minutes (2026-12-23)
    first = sig == next(iter(run.cov["states"]))
    run.cov["states"][sig].setdefault("missed", {})[phase] = pages.misses(run.cov["states"][sig], phase) + 1 if first else 3
    print(f"explorer: stuck on {name}: {why}; going on from the start screen", flush=True)
    return ways.go(next(iter(run.cov["states"])), here, els)


def main(words):
    """One run; `words` is sys.argv."""
    run.start(words)
    pages.start()
    if not run.DESK:
        run.crawl.adb("logcat", "-c")
    rotate = device.auto_rotate()
    scales = device.animations(0)

    @atexit.register
    def put_back():
        """The phone's own settings, also after an error or Ctrl-C."""
        if not run.DESK:
            device.animations(scales)
            device.upright(rotate)

    device.relaunch()
    if run.PHONE_VAULT and not run.DESK:
        # The explorer once moved the vault to app storage and then refreshed a folder the app no longer used, for
        # two hours (2026-12-21). An open vault gets its _system/tylog.typ back within seconds.
        for _ in range(20):
            if "tylog.typ" in run.crawl.adb("shell", f"ls {shlex.quote(run.PHONE_VAULT)}/_system 2>/dev/null"):
                break
            time.sleep(1)
        else:
            sys.exit(f"the app does not have {run.PHONE_VAULT} open: choose it in More, Vaults, then start again")
    device.upright()  # after the app is open and the first dump is done, so nothing at the start can undo it
    here, els = device.look()
    run.cov["states"][here]["quits"] = True
    run.log_step("reopen", None, here)
    run.save()
    run.steps.update(n=0, actions=0, began=time.time())
    ended, last_pass, target_sig, target_phase = "the time was up", None, None, "tap"
    progress = {"n": report.gained(), "at": time.time(), "probe": time.time()}
    while time.time() < run.deadline:
        now = time.time()
        if report.gained() != progress["n"]:
            progress.update(n=report.gained(), at=now, probe=now)
        elif now - progress["at"] > run.STALL:
            ended = f"STALLED: nothing new for {run.STALL / 60:.0f} minutes"
            break
        try:
            if now - progress["probe"] > PROBE and target_sig:
                progress["probe"] = now
                here, els = escape(target_sig, target_phase, f"nothing new for {now - progress['at']:.0f} s", here, els)
                continue
            if run.targets and not run.flows_left():
                print(f"explorer: every flow of {', '.join(run.FEATURES)} seen", flush=True)
                ended = "every expected flow was seen"
                break
            run.content_turn = run.ONE_VISIT  # app controls first, wherever they are; note content after them
            # taps everywhere first, then long presses, then typing; nearest screen first
            near = ways.ways_from(here) if here else {}
            known = {**ways.ways_from(next(iter(run.cov["states"]), None)), **near}  # a page nobody knows the way to is not tried
            # not reached twice: left for the hand-written ways, listed as not reached in explore.md
            can = {k: s for k, s in run.cov["states"].items() if k in known and not (run.ONE_VISIT and s.get("fails", 0) >= 2)}
            phase = next((p for p in run.phases() if any(pages.todo(s, p) and pages.misses(s, p) < 3 for s in can.values())), None)
            unscrolled = [k for k, s in can.items() if not s.get("scrolled") and pages.misses(s, run.PHASES[0]) < 3]
            if run.ONE_VISIT and phase == "new" and not any(pages.new_buttons(s, "new") and pages.misses(s, "new") < 3 for s in can.values()):
                phase = "edit" if any(pages.todo(s, "edit") and pages.misses(s, "edit") < 3 for s in can.values()) else "new"
            if (phase is None or phase == "edit" and run.phases() is run.PHASES and not run.ONE_VISIT) and unscrolled:
                phase = run.PHASES[0]
            if phase is None and run.GROUP:
                run.content_turn = True
                phase = next((p for p in run.phases() if any(pages.todo(s, p) and pages.misses(s, p) < 3 for s in can.values())), None)
            if phase is None:
                if run.FULL and report.pressed_now() != last_pass and any(
                        s.get("missed") or pages.todo(s) or "gone" in s["tried"].values() for s in run.cov["states"].values()):
                    last_pass = report.pressed_now()  # a full round tries what it gave up again until that presses nothing
                    for s in run.cov["states"].values():
                        s.pop("missed", None)
                        s.pop("absent", None)
                        s["tried"] = {k: r for k, r in s["tried"].items() if r != "gone"}
                    run.UNPRESSED = not run.REPEATS
                    run.reset_at = -1  # on the seed vault again: pages the explorer's own edits replaced come back
                    device.relaunch()
                    here, els = device.look()
                    run.log_step("reopen", None, here)
                    continue
                if run.ONE_VISIT:
                    print("explorer: not reached twice:", ", ".join(s["name"][:4] for s in run.cov["states"].values() if s.get("fails", 0) >= 2), flush=True)
                ended = "nothing reachable was left"
                break
            best = None
            for k, st in can.items():
                if pages.misses(st, phase) >= 3 or not (pages.todo(st, phase) or (phase == run.PHASES[0] and not st.get("scrolled"))):
                    continue
                # pages whose last visit pressed nothing hold what is no longer on the screen: they come last. First where
                # the most buttons wait that were pressed nowhere yet, per step to get there: nearest first went round
                # the Library's many layouts while most of Settings was never opened (2026-12-23)
                steps_to = len(near[k]) if k in near else 15 + len(known[k])
                rank = (-pages.relevance(st) if run.keywords else 0, st.get("fails", 0), not pages.new_buttons(st, phase), pages.misses(st, phase), -pages.new_buttons(st, phase) / (steps_to + 2),
                        bool(st.get("scrolled")), steps_to)
                if run.ONE_VISIT:  # the open page first, then the most left per step of walking (a part never scrolled to: one)
                    value = pages.new_buttons(st, phase) + (0.05 if not st.get("scrolled") else 0)  # only to scroll: last
                    rank = (k != here, st.get("fails", 0), pages.misses(st, phase), -value / (steps_to + 2), steps_to)
                if best is None or rank < best[0]:
                    best = (rank, k)
            if run.WAYS_FILE:
                opened = ways.next_way(here)
                if opened:  # else none is open: the page picked above. The file is read again before the next page
                    here, els = opened
                    progress.update(at=time.time(), probe=time.time())
                    if not here or not ways.sweep["root"] or not ways.way_phase(here):
                        continue
                    phase, best = ways.way_phase(here), ((0,), here)
            sig = best[1]
            state = run.cov["states"][sig]
            target_sig, target_phase = sig, phase
            run.steps["n"] += 1
            began, pressed = time.time(), 0
            planned = min(run.STEP_PRESSES, len(pages.todo(state, phase)))
            expected = (planned + min(best[0][-1], 5) + 1) * max((began - run.steps["began"]) / max(run.steps["actions"], 1) if run.steps["actions"] > 20 else 1.5, 0.5)
            here, els = ways.go(sig, here, els)
            if here != sig:
                report.step_line(sig, 0, time.time() - began, expected, "; page not reached")
                # go() tried several ways and reopened the app; often it is an older version of a page that
                # the explorer's own edits changed. The last pass tries it once more on a fresh seed vault.
                state.setdefault("missed", {})[phase] = 3
                state["fails"] = state.get("fails", 0) + 1  # kept over restarts: such pages come after all others
                progress.update(at=time.time(), probe=time.time())  # one page less to look for: not stuck
                run.save()
                continue
            state.pop("fails", None)
            done = (len(state["tried"]), state.get("scrolled"))
            downs = 0
            stuck = None
            while time.time() < run.deadline and here == sig and pressed < run.STEP_PRESSES:
                if time.time() - began > max(2 * expected, 30):
                    stuck = f"step took {time.time() - began:.0f} s, expected {expected:.0f}"
                    break
                on_screen = {x["key"]: x for x in els}
                full = next((k for k in pages.todo(state, phase) if pages.base(k) in on_screen), None)
                if full is None:  # nothing left in view: one page down
                    before = run.content
                    if downs >= MAX_PAGES or not device.scroll():
                        downs = None
                    else:
                        downs += 1
                        here, els = device.look()
                        if run.content == before:
                            downs = None
                        elif here and here != sig:
                            ways.add_edge(sig, ways.SCROLL, "tap", here)
                    if downs is None:
                        state["scrolled"] = True
                        break
                    continue
                how, e = pages.how_of(full), on_screen[pages.base(full)]
                before = run.content
                run.timing["presses"] += 1
                pressed += 1
                device.press(e, how)
                crash = device.crashed()
                after, after_els = device.look()
                result = "changed in place" if run.content != before else "no change"
                if crash:
                    result = "crash"
                    run.cov["crashes"].append({"state": state["name"], "element": state["elements"][full], "log": crash[:5]})
                elif after is None:
                    result = "left app"
                    run.cov["left_app"].append({"state": state["name"], "element": state["elements"][full], "front": run.front_pkg})
                    if run.front_pkg != "com.android.systemui" and "launcher" not in run.front_pkg:  # a person at the phone
                        device.leaves_app(state["elements"][full])
                        device.close_other(run.front_pkg)
                elif after != sig:
                    result = f"-> {run.cov['states'][after]['name']}"
                    ways.add_edge(sig, pages.base(full), how, after)
                state["tried"][full] = result
                pages.kind_done[pages.kind_key(state, full)] = 1
                pages.note_example(sig, full, result)
                run.cov.setdefault("shared", {}).setdefault(f"{e['gid']}\t{how}", []).append(result)
                run.log_step("press", sig, after, e, how)
                run.save()
                here, els = after, after_els
                if here is None:
                    device.back_in_app()
                    here, els = device.look()
                    run.log_step("back", None, here)
                elif here != sig and not ways.quits(here):
                    if not run.cov["edges"].get(here, {}).get(f"{ways.BACK}\ttap"):
                        ways.add_edge(here, ways.BACK, "tap", sig)  # likely; learn_back() corrects it
                    if not (pages.todo(run.cov["states"][here], phase) and pages.misses(run.cov["states"][here], phase) < 3):
                        device.back()  # nothing left to press there: close the menu or page the press opened
                        here, els = device.look()
                        run.log_step("back", after, here)
                        ways.learn_back(after, here)
                    # otherwise it is finished first, while it is open (going back after every press and
                    # finding the way there again took 69% of the time, 2026-12-21)
            if here == sig:  # what is still untried was on the screen before and is not now
                for k in pages.todo(state, phase):
                    state.setdefault("absent", {})[k] = state.setdefault("absent", {}).get(k, 0) + 1
                    if state["absent"][k] >= 2:
                        state["tried"][k] = "gone"
            # Only a visit that got something done counts: a page that turns into another one when it scrolls was
            # reached and left 600 times in 36 minutes (2026-12-21).
            moved = (len(state["tried"]), state.get("scrolled")) != done
            state.setdefault("missed", {})[phase] = 0 if moved else pages.misses(state, phase) + 1
            report.step_line(sig, pressed, time.time() - began, expected, f"; STUCK: {stuck}" if stuck else "")
            if stuck and not moved:
                here, els = escape(sig, phase, stuck, here, els)
            run.save()

        except (SystemExit, subprocess.TimeoutExpired, *((Exception,) if run.DESK else ())) as error:
            # adb hung or no screen dump (on the desktop also a UI Automation error): start over
            print(f"explorer: {error}; relaunching", file=sys.stderr)
            here, els = None, []
            try:
                device.relaunch()
                here, els = device.look()
            except (SystemExit, subprocess.TimeoutExpired):
                time.sleep(10)
    if run.DESK:
        run.desktop.stop()
    else:
        put_back()
        run.crawl.u2_stop()
    report.write(ended)
    if ended.startswith("STALLED"):
        print(f"explorer: {ended}", file=sys.stderr)
        sys.exit(3)


if __name__ == "__main__":
    main(sys.argv)
