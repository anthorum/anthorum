#!/usr/bin/env python3
"""Play the persona flows over adb, for phones where the Maestro driver hangs
(Huawei P30, EMUI 10: every second tap times out after 120 s).

  uv run --with pyyaml .maestro/personas/adb_run.py <adb-serial> <out-dir> <persona-id> [flow-prefix]

Reads the same 0*.yaml files as run.sh and supports only the commands they use; an unknown
command fails the flow. Selectors are full-match regexes on text or description, as in Maestro.
Taps go to the .profiletest app only. Prints and appends to flows-results.json: result, taps,
wall time (a screen read costs about 2 s, so times are an upper bound), failing step.
"""
import atexit, json, os, re, sys, time
from pathlib import Path

import yaml

HERE = Path(__file__).resolve().parent
serial, out, persona = sys.argv[1], Path(sys.argv[2]).resolve(), sys.argv[3]
prefix = sys.argv[4] if len(sys.argv) > 4 else "0"
os.environ.update(ANDROID_SERIAL=serial, RUN_DIR=str(out))
sys.path.insert(0, str(HERE.parents[1] / "tool/app_audit"))
import crawl  # noqa: E402  adb, front, guard, dump, PKG
atexit.register(crawl.u2_stop)  # with ANTHORUM_U2=1

(out / "shots").mkdir(parents=True, exist_ok=True)


def hits(rx, keys=("text", "content-desc")):
    found = []
    for n in crawl.dump().iter("node"):
        a = n.attrib
        if any(re.fullmatch(rx, a.get(k, "").strip()) for k in keys):
            x1, y1, x2, y2 = map(int, re.findall(r"-?\d+", a["bounds"]))
            if x2 > x1 and y2 > y1:
                found.append((a.get("clickable") != "true", (x1 + x2) // 2, (y1 + y2) // 2))
    return sorted(found, key=lambda h: h[0])  # clickable first, screen order kept


def wait(rx, seconds, **keys):
    end = time.time() + seconds
    while True:
        if h := hits(rx, **keys):
            return h
        if time.time() > end:
            raise AssertionError(f"not visible: {rx}")


def gone(rx, seconds):
    """Wait until nothing matches. A screen that cannot be dumped (the system share sheet or file
    picker on the P30) counts as gone: another app's window is in front."""
    end = time.time() + seconds
    while True:
        try:
            if not hits(rx):
                return
        except SystemExit:
            return
        if time.time() > end:
            raise AssertionError(f"still visible: {rx}")
        time.sleep(1)


def keyboard():
    return "mInputShown=true" in crawl.adb("shell", "dumpsys", "input_method")


def step(cmd, arg, taps):
    if cmd == "extendedWaitUntil" and "notVisible" in arg:
        gone(arg["notVisible"], arg.get("timeout", 10000) / 1000)
    elif cmd == "extendedWaitUntil":
        wait(arg["visible"], arg.get("timeout", 10000) / 1000)
    elif cmd == "assertVisible":
        wait(arg, 7)
    elif cmd == "tapOn":
        if isinstance(arg, dict) and "id" in arg:  # Flutter's semantics identifier
            _, x, y = wait(arg["id"], 10, keys=("resource-id",))[0]
        elif isinstance(arg, dict):
            px, py = (int(v.strip(" %")) for v in arg["point"].split(","))
            x, y = crawl.W * px // 100, crawl.H * py // 100
        else:
            _, x, y = wait(arg, 10)[0]
        crawl.guard()
        crawl.adb("shell", "input", "tap", str(x), str(y))
        taps += 1
        time.sleep(1)
    elif cmd == "inputText":
        crawl.guard()
        crawl.adb("shell", "input", "text", arg.replace(" ", "%s"))
        time.sleep(1)
    elif cmd == "hideKeyboard":
        if keyboard():
            crawl.adb("shell", "input", "keyevent", "4")
            time.sleep(1)
    elif cmd == "back":
        crawl.adb("shell", "input", "keyevent", "4")
        time.sleep(1)
    elif cmd == "scrollUntilVisible":
        end = time.time() + arg.get("timeout", 20000) / 1000
        while not hits(arg["element"]):
            if time.time() > end:
                raise AssertionError(f"not visible after scrolling: {arg['element']}")
            crawl.guard()
            y = (1700, 700) if arg.get("direction", "DOWN") == "DOWN" else (700, 1700)
            crawl.adb("shell", "input", "swipe", "540", str(y[0]), "540", str(y[1]), "400")
            time.sleep(1)
    elif cmd == "swipe":  # "x%, y%" to "x%, y%", as in Maestro
        ends = [int(v.strip(" %")) * m // 100 for at in (arg["start"], arg["end"]) for v, m in zip(at.split(","), (crawl.W, crawl.H))]
        crawl.guard()
        crawl.adb("shell", "input", "swipe", *map(str, ends), str(arg.get("duration", 400)))
        time.sleep(1)
    elif cmd == "takeScreenshot":
        shot(arg)
    else:
        raise ValueError(f"unsupported command {cmd}")
    return taps


def shot(name):
    (out / "shots" / f"{name}.png").write_bytes(crawl.adb("exec-out", "screencap", "-p", binary=True))
    # the element tree next to it, for reviewers that read text (tool/persona_audit/local_review.py)
    (out / "hierarchy").mkdir(exist_ok=True)
    (out / "hierarchy" / f"{name}.json").write_text(
        json.dumps(crawl.to_json(crawl.dump()), ensure_ascii=False), encoding="utf-8")


results = out / "flows-results.json"
rows = json.loads(results.read_text()) if results.exists() else []
crawl.adb("shell", "am", "force-stop", "dev.mobile.maestro")  # its driver blocks uiautomator
for f in sorted((HERE / persona).glob(f"{prefix}*.yaml")):
    head, steps = yaml.safe_load_all(f.read_text(encoding="utf-8"))
    assert head["appId"] == crawl.PKG
    crawl.adb("shell", "am", "force-stop", crawl.PKG)
    time.sleep(3)
    crawl.close_others()
    if "launcher" not in crawl.front().lower():
        sys.exit(f"REFUSED: {crawl.front()} is in front; press home first")
    for attempt in range(4):  # until the screen can be read (crawl.launch)
        t0, taps, failed = time.time(), 0, None
        crawl.launch()
        try:
            crawl.dump()
            break
        except SystemExit:
            if attempt == 3:
                raise
            crawl.adb("shell", "input", "keyevent", "3")
            crawl.adb("shell", "am", "force-stop", crawl.PKG)
            time.sleep(3)
    for i, s in enumerate(steps, 1):
        cmd, arg = next(iter(s.items())) if isinstance(s, dict) else (s, None)
        try:
            taps = step(cmd, arg, taps)
        except (AssertionError, ValueError, SystemExit) as e:
            failed = f"step {i} {cmd}: {e}"
            try:
                shot(f"FAIL-{head['name']}")
            except SystemExit as unreadable:  # a blank or stalled screen has no element tree
                failed += f" ({unreadable})"
            break
    row = {"flow": head["name"], "result": "fail" if failed else "pass", "taps": taps,
           "seconds": round(time.time() - t0), "failing_step": failed}
    rows = [r for r in rows if r["flow"] != row["flow"]] + [row]
    results.write_text(json.dumps(rows, indent=1))
    print(json.dumps(row), flush=True)
