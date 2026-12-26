"""The explorer's hands and eyes: the app on a phone (crawl.py) or the Windows test copy (desktop.py)."""
import hashlib
import json
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import time
import xml.etree.ElementTree as ET
from pathlib import Path

import explorer_pages as pages
import explorer_run as run

# what it types: real words, a different line each time. One fixed test string made the reviewers
# report "duplicate entries" and took "äé Ж" for broken encoding (desktop round 2026-12-17).
LINES = ["Tea with Lena at five", "Café notes for Monday", "Привет из лаборатории", "Buy paper and ink",
         "Read chapter two again", "Ideias para o fim de semana", "Call the printer shop", "Plan the garden beds"]


def text():
    run.typed += 1
    return f"{LINES[run.typed % len(LINES)]} ({run.typed})"


def look():
    root = run.crawl.dump()
    if run.crawl.fast():  # reads take 0.04 s: read again until the screen has stopped changing
        for _ in range(8):
            time.sleep(0.15)
            again = run.crawl.dump()
            if ET.tostring(again) == ET.tostring(root):
                break
            root = again
    began = time.time()  # a list that is still loading has no rows to find: read it when they are there
    while pages.searching(root) and time.time() - began < 60:
        time.sleep(1)
        root = run.crawl.dump()
    if time.time() - began > 5:
        print(f"explorer: \"Searching…\" for {time.time() - began:.0f} s", flush=True)
    run.front_pkg = run.crawl.PKG if run.DESK else pages.front_of(root)
    if run.front_pkg != run.crawl.PKG:  # another app, the home screen, a system dialog: not a screen of the app
        run.content = ""
        return None, []
    run.content = "\n".join("|".join(n.get(k, "") for k in ("text", "content-desc", "selected", "checked", "bounds"))
                        for n in root.iter("node"))
    for n in root.iter("node"):
        for k in ("text", "content-desc"):
            if n.get(k):
                run.seen_labels.update(run._norm(part) for part in [n.get(k), *n.get(k).split("\n")] if part.strip())
    els = pages.elements(root)
    ident = pages.identity(root, els)
    sig = pages.match(ident)
    if sig is None:
        sig = hashlib.sha1(json.dumps(ident, sort_keys=True).encode()).hexdigest()[:12]
        name = f"s{len(run.cov['states']):03d}_{sig}"
        (run.out / "states" / f"{name}.png").write_bytes(
            run.desktop.screenshot() if run.DESK else run.crawl.adb("exec-out", "screencap", "-p", binary=True))
        (run.out / "states" / f"{name}.json").write_text(json.dumps(run.crawl.to_json(root), ensure_ascii=False))
        run.cov["states"][sig] = {"name": name, "path": None, "tried": {}, "elements": {}, "gids": {}, "ident": ident}
        run.save()
    state = run.cov["states"][sig]
    for e in els:  # a field is known by its page: all fields were one button, so two tries ended them (2026-12-23)
        if e["edit"]:
            e["gid"] = pages.field_gid(ident, e["key"])
    # rows of a list (same class, column and size) whose first SAME_KIND presses opened the same
    # kind of screen (a note, a person): the other rows are alike and skipped. A settings list,
    # where each row opens a different page, is pressed row by row.
    kinds = {}
    for e in els:
        kinds.setdefault(e["shape"], []).append(e["key"])
    similar = set(state.get("similar", []))
    for keys in kinds.values():
        results = [state["tried"][k] for k in keys if k in state["tried"]]
        if (len(keys) > run.SAME_KIND + 1 and len(results) >= run.SAME_KIND
                and len(set(results)) == 1 and results[0].startswith("->")):
            similar.update(k for k in keys if k not in state["tried"])
    state["similar"] = sorted(similar)
    for e in els:
        state["elements"].setdefault(e["key"], e["label"])
        state["gids"][e["key"]] = e["gid"]
        if e["long"]:
            state["elements"].setdefault(e["key"] + "|long", e["label"] + " (long-press)")
        if e["edit"]:
            state["elements"].setdefault(e["key"] + "|edit", e["label"] + " (type, select, format)")
    return sig, els


def crashed():
    if run.DESK:
        return run.desktop.crash_lines()
    log = run.crawl.adb("logcat", "-d", "-b", "crash", "*:E")
    lines = [l for l in log.splitlines() if "FATAL EXCEPTION" in l or "ANR in " + run.crawl.PKG in l]
    # killed because the phone had no memory left: nothing in the crash log, taken for "left the app" (2026-12-23)
    lines += [l for l in run.crawl.adb("logcat", "-d", "-b", "events", "am_proc_died:I", "*:S").splitlines() if run.crawl.PKG + "," in l]
    if lines:
        run.died = True
        run.crawl.adb("logcat", "-c")
    return lines


def ungroup():
    """A list grouped by a field with thousands of values closes the app, and the app opens that view again: only the
    saved grouping of the lists is taken out, so the run can go on (2026-12-23)."""
    raw = run.crawl.adb("shell", f"run-as {run.crawl.PKG} cat app_flutter/vaults.json")
    try:
        data = json.loads(raw)
    except ValueError:
        return print("explorer: cannot read the saved views", flush=True)

    def walk(o):
        for k, v in list(o.items() if isinstance(o, dict) else enumerate(o) if isinstance(o, list) else ()):
            if isinstance(k, str) and re.fullmatch(r"list\..+\.view", k):
                view = json.loads(v) if isinstance(v, str) else v
                view.pop("group", None)
                o[k] = json.dumps(view, separators=(",", ":")) if isinstance(v, str) else view
            else:
                walk(v)

    walk(data)
    (run.out / "views.json").write_text(json.dumps(data))
    run.crawl.adb("push", str(run.out / "views.json"), "/data/local/tmp/views.json")
    run.crawl.adb("shell", f"run-as {run.crawl.PKG} sh -c 'cat /data/local/tmp/views.json > app_flutter/vaults.json'; rm /data/local/tmp/views.json")
    print("explorer: the app closed by itself; saved grouping taken out", flush=True)


def launch():
    if run.DESK:
        run.desktop.launch()
    else:
        run.crawl.launch()


def reset_vault():
    """Reset point: the made-up seed vault again, every extension on, while the app is stopped.
    Without it the text the explorer typed changed Today, so the saved routes stopped matching
    and it relaunched over and over (P30 2026-12-17: 13 of 30 min, relaunches 53%)."""
    choices = json.dumps({"enabled": {e: True for e in run.EXTENSIONS}, "inferred": 1})
    if run.DESK:
        vault = Path(run.opt("--vault", ""))
        if vault.is_dir():
            if any(vault.iterdir()) and not any((vault / mark).is_file() for mark in (".test-copy", ".made-up")):
                sys.exit(f"{vault} is not a test vault (no .test-copy in it): it was not emptied")
            shutil.rmtree(vault)
            shutil.copytree(run.SEED, vault)
            (vault / ".test-copy").touch()
            (vault / "_system/settings").mkdir(parents=True, exist_ok=True)
            (vault / "_system/settings/extensions.json").write_text(choices, encoding="utf-8")
        return
    if not run.PHONE_VAULT or not run.PHONE_VAULT.endswith("/TyLogPersonaVault"):
        return  # never empty a folder that is not the test vault
    if run.opt("--phone-seed", None):
        run.phone_vault.reset(run.crawl.ADB, run.PHONE_VAULT, run.opt("--phone-seed", None))
    else:
        run.crawl.adb("shell", f"find {shlex.quote(run.PHONE_VAULT)} -mindepth 1 -delete")
        run.crawl.adb("push", str(run.SEED) + "/.", run.PHONE_VAULT + "/")
    with tempfile.TemporaryDirectory() as tmp:
        f = Path(tmp) / "extensions.json"
        f.write_text(choices)
        run.crawl.adb("shell", "mkdir", "-p", shlex.quote(f"{run.PHONE_VAULT}/_system/settings"))
        run.crawl.adb("push", str(f), f"{run.PHONE_VAULT}/_system/settings/extensions.json")


def _relaunch():
    if run.DESK:
        run.desktop.stop()
    else:
        run.crawl.adb("shell", "am", "force-stop", run.crawl.PKG)
    time.sleep(1)
    if not run.DESK and (crashed() or run.died):
        ungroup()
        run.died = False
    if run.reset_at < 0 or run.typed != run.reset_at and (not run.ONE_VISIT or run.typed - run.reset_at >= 15):  # only after typing: a reset makes the app index the vault again (slow on the P30)
        reset_vault()
        run.reset_at = run.typed
    launch()
    unreadable = 0
    for _ in range(30):  # until the app is in front and the vault is open ("Opening your notes..." gone)
        time.sleep(1)
        try:
            nodes = list(run.crawl.dump().iter("node"))
        except SystemExit:
            unreadable += 1
            if unreadable > 4:
                raise
            if run.DESK:
                continue
            run.crawl.adb("shell", "input", "keyevent", "3")  # home, then open the app again
            time.sleep(1)
            launch()
            continue
        said = " ".join((n.get("content-desc") or n.get("text") or "") for n in nodes)
        if (any(n.get("package") == run.crawl.PKG for n in nodes)
                and "No notes are open" not in said and "Opening your notes" not in said):
            return


def relaunch():
    """Timed, for "where the time went" in explore.md."""
    t = time.time()
    run.timing["relaunches"] += 1
    try:
        _relaunch()
    finally:
        run.timing["relaunch_s"] += time.time() - t


SCALES = ("window_animation_scale", "transition_animation_scale", "animator_duration_scale")


def animations():
    """Android's animation scales; Flutter skips its animations too when they are 0. On the desktop
    the Windows setting is the owner's: left alone (--settle covers the animations)."""
    if run.DESK:
        return None
    found = [run.crawl.adb("shell", "settings", "get", "global", k).strip() for k in SCALES]
    if not all(re.fullmatch(r"[\d.]+|null", v) for v in found):  # what is not known can't be put back
        sys.exit("the phone does not say how its animations are set; nothing was changed")
    return ["1" if v == "null" else v for v in found]


def animate(scales):
    if not run.DESK:
        for k, v in zip(SCALES, scales):
            run.crawl.adb("shell", "settings", "put", "global", k, v)


def put_back(scales, rotate):
    """The phone's own settings at the end of a run. adb says nothing when it fails, so they are read again."""
    if run.DESK:
        return
    for _ in range(3):
        try:
            animate(scales)
            upright(rotate)
            if animations() == scales:
                return
        except (OSError, subprocess.SubprocessError, SystemExit):
            pass
        time.sleep(2)
    print("explorer: the phone did not answer, so its animations are still off. Connect it, then:", *(
        f"  adb shell settings put global {k} {v}" for k, v in zip(SCALES, scales)),
        f"  adb shell settings put system accelerometer_rotation {1 if rotate == '1' else 0}",
        sep="\n", file=sys.stderr, flush=True)


def auto_rotate():
    """The phone's own setting, read before the run touches the phone, to put it back at the end."""
    return None if run.DESK else run.crawl.adb("shell", "settings", "get", "system", "accelerometer_rotation").strip()


def upright(auto="0"):
    """Hold the screen upright (lying on a charger it turned sideways, and the whole layout with it,
    2026-12-21). At the end `auto` is the phone's own setting from before the run."""
    if not run.DESK:
        run.crawl.adb("shell", "settings", "put", "system", "user_rotation", "0")
        run.crawl.adb("shell", "settings", "put", "system", "accelerometer_rotation", "1" if auto == "1" else "0")


def leaves_app(label):
    """A button that opened an Android screen (share sheet, file picker, permission dialog) once is
    not pressed again on other screens: on the P30 such presses and the relaunches after them took
    half of a 30 min run (2026-12-17 full round: 71 of 145 presses left the app)."""
    if label and label not in run.cov.setdefault("leaves_app", []):
        run.cov["leaves_app"].append(label)


def back():
    if run.DESK:
        run.desktop.back()
    else:
        run.crawl.adb("shell", "input", "keyevent", "4")
    time.sleep(run.settle)


def back_in_app():
    for _ in range(3):
        if run.crawl.front() == run.crawl.PKG:
            return True
        back()
    relaunch()
    return run.crawl.front() == run.crawl.PKG


# Android's own screens over the app; Back closes them
SYSTEM = re.compile(r"^android$|^com\.android\.|launcher|permissioncontroller|documentsui|intentresolver|^com\.google\.android\.gms$")


def close_other(pkg):
    """Another app that a press opened: stop its sound and close it. YouTube went on playing in a small
    floating window, which Back does not close, and the run took it for the app in front for 6 minutes."""
    if run.DESK or not pkg or pkg == run.crawl.PKG or SYSTEM.search(pkg):
        return
    run.crawl.adb("shell", "input", "keyevent", "127")  # KEYCODE_MEDIA_PAUSE
    back()
    if run.crawl.front() == pkg or pages.front_of(run.crawl.dump()) == pkg:
        run.crawl.adb("shell", "am", "force-stop", pkg)
        time.sleep(run.settle)


def touch(*args):
    """A tap or swipe, never while a pop-up notification or the pulled-down shade is over the app: a tap on
    one opened a chat in the owner's Telegram (2026-12-22). Checked and sent in one command, so that hardly
    any time is left for one to appear in between."""
    for _ in range(120):
        # Android 10 has no NotificationShade: there the status bar's own window grows over the whole screen
        said = run.crawl.adb("shell", r"dumpsys window StatusBar | grep -qE 'mFrame=\[0,0\]\[[0-9]+,[0-9]{4}\]' || "
                                  "dumpsys window NotificationShade | grep -q isVisible=true && echo covered || "
                                  f"input {' '.join(map(str, args))}")
        if "covered" not in said:
            return
        time.sleep(1)
    raise SystemExit("a notification covered the app for 2 minutes")  # the main loop starts over


def press(e, how):
    if run.DESK:
        if how == "long":
            run.desktop.right_click(e["x"], e["y"])
        elif how == "edit":
            run.desktop.tap(e["x"], e["y"])
            time.sleep(run.settle)
            run.desktop.type_text(text())
            time.sleep(0.3)
            run.desktop.double_click(e["x"], e["y"])  # select a word for the formatting buttons
        else:
            run.desktop.tap(e["x"], e["y"])
        time.sleep(run.settle)
        return
    if how == "long":
        touch("swipe", str(e["x"]), str(e["y"]), str(e["x"]), str(e["y"]), "900")
    elif how == "edit":
        touch("tap", str(e["x"]), str(e["y"]))
        time.sleep(run.settle)
        run.crawl.adb("shell", "input", "text", text().encode("ascii", "ignore").decode().replace(" ", "%s"))
        time.sleep(0.5)
        # long-press the field to select a word, so the formatting buttons that appear next act on it
        touch("swipe", str(e["x"]), str(e["y"]), str(e["x"]), str(e["y"]), "800")
    else:
        touch("tap", str(e["x"]), str(e["y"]))
    time.sleep(run.settle)


def scroll():
    """One page down in the largest scrolling area; True when the screen changed."""
    area = None
    for n in run.crawl.dump().iter("node"):
        m = re.match(r"\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]", n.get("bounds", ""))
        if m and n.get("scrollable") == "true" and n.get("package", run.crawl.PKG) == run.crawl.PKG:
            x1, y1, x2, y2 = map(int, m.groups())
            if y2 - y1 > 0.25 * run.crawl.H and (area is None or (x2 - x1) * (y2 - y1) > area[0]):
                area = ((x2 - x1) * (y2 - y1), (x1 + x2) // 2, y1, y2)
    if not area or run.DESK:
        return False
    _, x, y1, y2 = area
    touch("swipe", str(x), str(int(y2 - 0.15 * (y2 - y1))), str(x), str(int(y1 + 0.2 * (y2 - y1))), "500")
    time.sleep(run.settle)
    return True
