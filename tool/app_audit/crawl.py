#!/usr/bin/env python3
"""adb crawl helper for the app audit. Guarded: acts only while the test app is in front.

  crawl.py see                 list labelled / clickable nodes of the current screen
  crawl.py cap <name> [note]   save screens/<name>.png + hierarchy/<name>.json, log to screens.tsv
  crawl.py tap <regex> [n]     tap the n-th (default 0) node whose label matches (clickable first)
  crawl.py xy <x> <y>          tap a point
  crawl.py long <x> <y>        long-press a point
  crawl.py back | home-app     system back | relaunch the test app
  crawl.py swipe up|down|left|right
  crawl.py text <ascii>        type text
"""
import json, os, re, shutil, subprocess, sys, time
import xml.etree.ElementTree as ET
from pathlib import Path

# adb from PATH (Windows/Linux) or the macOS SDK folder
_ADB = shutil.which("adb") or os.path.expanduser("~/Library/Android/sdk/platform-tools/adb")


def _phone():
    """ANDROID_SERIAL, else the only phone that is connected."""
    if os.environ.get("ANDROID_SERIAL"):
        return os.environ["ANDROID_SERIAL"]
    try:
        said = subprocess.run([_ADB, "devices"], capture_output=True, text=True, timeout=30).stdout
    except (OSError, subprocess.TimeoutExpired):
        return ""  # no adb here: a desktop run needs none
    phones = re.findall(r"^(\S+)\tdevice$", said, re.M)
    return phones[0] if len(phones) == 1 else "set-ANDROID_SERIAL"


ADB = [_ADB, "-s", _phone()]
PKG = "org.anthorum.app.profiletest"
RUN = Path(os.environ["RUN_DIR"])
# P30 by default; an emulator sets SCREEN_W / SCREEN_H (pixels)
W, H = int(os.environ.get("SCREEN_W", 1080)), int(os.environ.get("SCREEN_H", 2340))


def adb(*a, binary=False):
    r = subprocess.run(ADB + list(a), capture_output=True, timeout=60)
    return r.stdout if binary else r.stdout.decode(errors="replace")


def front():
    m = re.search(r"ResumedActivity: ActivityRecord\{\S+ \S+ (\S+)/", adb("shell", "dumpsys", "activity", "activities"))
    return m.group(1) if m else "?"


def guard():
    f = front()
    if f != PKG and not os.environ.get("ALLOW_FRONT"):
        sys.exit(f"REFUSED: front app is {f}, not {PKG}")


_u2 = None  # the uiautomator2 helper on the phone, when ANTHORUM_U2=1


def fast():
    return os.environ.get("ANTHORUM_U2") == "1"


def u2_device():
    """A uiautomator2 server kept running on the phone (pip uiautomator2; it installs its own small
    helper app there, never touching the app under test). It answers a screen dump in about
    0.2 s where `uiautomator dump` takes 1.4 s on the P30, because it doesn't start a new
    UiAutomation each time. While it runs, `uiautomator dump` can't: use one or the other."""
    global _u2
    if _u2 is None:
        import uiautomator2
        # its own push fails on Android 17 (Nothing Phone 3, 2026-12-21); plain adb push works, and it
        # then finds the file in place (it is a file in /data/local/tmp, not an installed app)
        adb("push", str(Path(uiautomator2.__file__).parent / "assets/u2.apk"), "/data/local/tmp/u2.apk")
        _u2 = uiautomator2.connect(ADB[-1])
    return _u2


def u2_stop():
    """Stop the helper so `uiautomator dump`, Maestro and other tools work again."""
    global _u2
    if _u2 is not None:
        stop = getattr(_u2, "stop_uiautomator", None) or getattr(getattr(_u2, "uiautomator", None), "stop", None)
        if stop:
            try:
                stop()
            except Exception:  # noqa: BLE001  best effort: the phone may be gone
                pass
        _u2 = None


def dump():
    if fast():
        for attempt in range(3):
            try:
                return ET.fromstring(u2_device().dump_hierarchy(compressed=False).encode("utf-8"))
            except Exception as error:  # noqa: BLE001  a restart of the helper usually clears it
                last = error
                u2_stop()
                time.sleep(1)
        sys.exit(f"dump failed (uiautomator2): {last}")
    for _ in range(3):
        out = adb("shell", "uiautomator", "dump", "/sdcard/audit_dump.xml")
        if "dumped" in out:
            xml = adb("exec-out", "cat", "/sdcard/audit_dump.xml", binary=True)
            return ET.fromstring(xml)
        time.sleep(1)
    sys.exit(f"dump failed: {out.strip()[:200]}")


def close_others():
    """Back out of another app's screen (the system file picker) left on top of the app's own task:
    it survives a force-stop of the app, and opening the app would only show it again."""
    for _ in range(6):
        if front() == PKG or "launcher" in front().lower():
            return
        adb("shell", "input", "keyevent", "4")
        time.sleep(1)


def open_cmd():
    """Not `monkey -p PKG 1`: its rotation event switched the screen's rotation lock off, and the
    app turned sideways in the middle of a run (Nothing Phone 3, 2026-12-21)."""
    return f"am start -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -n {PKG}/org.anthorum.app.MainActivity"


def indexed(seconds=120):
    """A vault with 50,000 files shows empty lists for the first 20 to 35 seconds after a start (P30, 2026-12-23).
    With ANTHORUM_WAIT_INDEX=1 a launch waits until the lists are filled, so nobody presses on half a page: from
    the saved index after about 20 seconds, else at the end of the scan (90 seconds after one changed note)."""
    end = time.time() + seconds
    while time.time() < end:
        if re.search("ANTHORUM_STARTUP (index-published|scan-done)", adb("logcat", "-d", "-b", "main", "-s", "flutter")):
            return True
        time.sleep(1)
    print(f"crawl: no index within {seconds} s, going on", flush=True)
    return False


def launch():
    """Open the app while a screen dump is already running. On the P30 (Android 10), once the home
    screen was the last window dumped, an app opened with no dump running gives "null root node" on
    every later dump, also after a restart (seen 2026-12-16)."""
    close_others()
    # an app that still runs only comes to the front: it doesn't scan again
    stopped = not adb("shell", "pidof", PKG).strip()
    # Android 10's permission dialog ignores Back and stays in the stopped app's task: opening the app
    # only showed the dialog again, forever (P30, 2026-12-23). A clean task leaves it behind.
    start = open_cmd() + (" --activity-clear-task" if stopped else "")
    wait = os.environ.get("ANTHORUM_WAIT_INDEX") == "1" and stopped
    if wait:
        adb("logcat", "-b", "main", "-c")
    if fast():  # the helper keeps its own UiAutomation, so a plain launch is enough
        adb("shell", start)
        time.sleep(2)
        if wait:
            indexed()
        return
    adb("shell", "(uiautomator dump /sdcard/audit_launch.xml >/dev/null 2>&1 &); sleep 0.4; "
              f"{start} >/dev/null 2>&1; sleep 2")
    if wait:
        indexed()


def to_json(n):
    a = n.attrib
    return {"attributes": {"bounds": a.get("bounds", ""), "text": a.get("text", ""),
                           "accessibilityText": a.get("content-desc", ""), "resource-id": a.get("resource-id", ""),
                           "class": a.get("class", ""), "clickable": a.get("clickable", "false"),
                           "enabled": a.get("enabled", "true"), "checked": a.get("checked", "false"),
                           "selected": a.get("selected", "false"), "scrollable": a.get("scrollable", "false"),
                           "focused": a.get("focused", "false")},
            "children": [to_json(c) for c in n]}


def nodes(root):
    out = []
    for n in root.iter("node"):
        a = n.attrib
        m = re.match(r"\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]", a.get("bounds", ""))
        if not m:
            continue
        x1, y1, x2, y2 = map(int, m.groups())
        label = a.get("text") or a.get("content-desc") or ""
        click = a.get("clickable") == "true"
        if (label or click) and x2 > x1 and y2 > y1:
            out.append({"label": label, "click": click, "cx": (x1 + x2) // 2, "cy": (y1 + y2) // 2,
                        "w": x2 - x1, "h": y2 - y1, "cls": a.get("class", "").split(".")[-1],
                        "sel": a.get("selected") == "true" or a.get("checked") == "true"})
    return out


def show(ns, limit=70):
    for n in ns[:limit]:
        lab = n["label"].replace("\n", " / ")[:56]
        print(f"{'*' if n['click'] else ' '}{'✓' if n['sel'] else ' '} {lab or '<' + n['cls'] + '>':56} @{n['cx']},{n['cy']} {n['w']}x{n['h']}")
    if len(ns) > limit:
        print(f"... +{len(ns) - limit} more")


def main():
    cmd, args = sys.argv[1], sys.argv[2:]
    if cmd == "home-app":
        f = front()
        if f != PKG and "launcher" not in f.lower() and "home" not in f.lower():
            sys.exit(f"REFUSED: front app is {f}; press home first")
        adb("shell", open_cmd())
        time.sleep(3)
        print("front:", front())
        return
    guard()
    if cmd == "see":
        print("front:", front())
        show(nodes(dump()))
    elif cmd == "cap":
        name = args[0]
        root = dump()
        prev = RUN / "hierarchy" / f"{os.environ.get('DEDUP', '')}.json"
        if prev.is_file() and prev.read_text() == json.dumps(to_json(root), ensure_ascii=False):
            print(f"skip {name}: same as {prev.stem}")
            return
        png = adb("exec-out", "screencap", "-p", binary=True)
        (RUN / "screens" / f"{name}.png").write_bytes(png)
        (RUN / "hierarchy" / f"{name}.json").write_text(json.dumps(to_json(root), ensure_ascii=False))
        with open(RUN / "screens.tsv", "a") as f:
            f.write(f"{name}\t{' '.join(args[1:])}\n")
        ns = nodes(root)
        print(f"saved {name}: png {len(png) // 1024} KB, {len(ns)} labelled/clickable nodes")
        if os.environ.get("SEE"):
            show(ns)
    elif cmd == "tap":
        rx = re.compile(args[0], re.I | re.S)
        idx = int(args[1]) if len(args) > 1 else 0
        hits = [n for n in nodes(dump()) if rx.search(n["label"])]
        hits.sort(key=lambda n: not n["click"])
        if len(hits) <= idx:
            sys.exit(f"no match for {args[0]!r} (found {len(hits)})")
        n = hits[idx]
        adb("shell", "input", "tap", str(n["cx"]), str(n["cy"]))
        print(f"tapped {n['label'][:50]!r} @{n['cx']},{n['cy']} ({len(hits)} matches)")
        time.sleep(1.2)
    elif cmd == "xy":
        adb("shell", "input", "tap", args[0], args[1]); time.sleep(1.2)
    elif cmd == "long":
        adb("shell", "input", "swipe", args[0], args[1], args[0], args[1], "900"); time.sleep(1.2)
    elif cmd == "back":
        adb("shell", "input", "keyevent", "4"); time.sleep(1.0)
        print("front:", front())
    elif cmd == "swipe":
        cx, cy = W // 2, H // 2
        low, high, near, far = H * 73 // 100, H * 30 // 100, W // 6, W * 5 // 6
        d = {"up": (cx, low, cx, high), "down": (cx, high, cx, low),
             "left": (far, cy, near, cy), "right": (near, cy, far, cy)}[args[0]]
        adb("shell", "input", "swipe", *map(str, d), "300"); time.sleep(1.0)
    elif cmd == "text":
        adb("shell", "input", "text", args[0].replace(" ", "%s")); time.sleep(0.8)
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
