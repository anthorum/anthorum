#!/usr/bin/env python3
"""Press every button of the app from inside it, on a phone (docs/dev/every-button.md).

  python3 tool/every_button.py build
  python3 tool/every_button.py run <adb-serial> <out-dir> --seed <made-up vault> \\
      [--minutes 10] [--repeats] [--pages "SettingsSheet,DevicesPage" --from <out-dir>] [--put-back <app.apk>]
  python3 tool/every_button.py report <out-dir>

build makes the test app with integration_test/every_button_test.dart as its program. run installs it over
org.anthorum.app.profiletest (never an uninstall: the app's own data stays), hands over the vault, waits for the
end and collects results.jsonl. The vault is copied into a folder of the run; the vaults the test app has are not
touched. When the app dies, it is started again and goes on after the button that killed it. --put-back installs
the normal test app again at the end.
"""
import argparse
import json
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PKG = "org.anthorum.app.profiletest"
REAL = ("org.anthorum.app", "org.tylog.tylog")  # never touched; checked before and after
BOX = f"/sdcard/Android/data/{PKG}/files/every_button"
APK = ROOT / "build/app/outputs/flutter-apk/app-profile.apk"
MAX_DEATHS = 20
SILENT = 180  # seconds without a new line: the app hangs


def events(path):
    out = []
    for line in Path(path).read_text(encoding="utf-8").splitlines():
        try:
            out.append(json.loads(line))
        except ValueError:
            pass  # cut off when the app died
    return out


def deaths(rows):
    """Presses that were begun and never came back: the app died there."""
    open_, dead = None, []
    for row in rows:
        if row["event"] == "press":
            if open_:
                dead.append(open_)
            open_ = row
        elif row["event"] in ("done", "report"):
            open_ = None
    return dead + ([open_] if open_ else [])


def front_app(dump):
    """The app on top of the screen, from dumpsys activity activities."""
    found = re.search(r"mResumedActivity: \S+ \S+ ([\w.]+)/", dump)
    return found and found.group(1)


def starts(rows, names):
    """The ways to the pages of these classes, for a run of only what a fix changed."""
    return [r["path"] for r in rows if r["event"] == "page" and any(n in r["kind"].split("|")[0].split(">") for n in names)]


def problems(rows):
    """From every start of the run: the last report knows only its own."""
    out, checking = [], False
    for row in rows:
        if row["event"] in ("start", "checks", "report"):
            if row["event"] == "start" and checking:
                out.append("CHECK: the app died or hung in the checks before the walk")
            checking = row["event"] == "start" and row["checks"]
        if row["event"] == "checks":
            out += [f"CHECK {what}: {wrong}" for what, wrong in row["checks"].items() if wrong]
        if row["event"] == "done" and row["result"].startswith("PROBLEM"):
            out.append(f"{row['id'].split(chr(9))[0]}: {row['label']}: {row['result']}")
    return out + (["CHECK: the checks before the walk did not end"] if checking else [])


def lost(rows):
    """Pages that could not be opened again and were not finished later, with the reason."""
    run, kind, out = 0, {}, {}
    for row in rows:
        page = (run, row.get("page"))  # the names start again with the app
        if row["event"] == "start":
            run += 1
        elif row["event"] == "page":
            kind[page] = row["kind"]
        elif row["event"] == "done":
            out.pop(page, None)
        elif row["event"] == "unreached" and "page" in row:
            out[page] = f"{kind.get(page, page[1])}: {row.get('why') or 'no reason noted'}"
    return list(out.values())


def summary(rows):
    last = next((r for r in reversed(rows) if r["event"] == "report"), None)
    done = [r for r in rows if r["event"] == "done"]
    lines = []
    if last:
        lines.append(f"{'Finished' if last['finished'] else 'NOT finished'}: {last['pressed']} of {last['buttons']} different buttons "
                     f"and fields pressed, {last['presses']} presses in {last['seconds'] / 60:.1f} min "
                     f"({last['presses'] * 60 / max(last['seconds'], 1):.0f} a minute), {last['pages']} pages, "
                     f"{last['replays']} ways played back, {last['restarts']} restarts")
    else:
        lines.append(f"No report: the app did not get to the end. {len(done)} presses.")
    for title, items in [("The app died after", [f"{d['id'].split(chr(9))[0]}: {d['label']}" for d in deaths(rows)]),
                         ("Errors", [f"{e['error']} (after {e['after']})" for e in rows if e["event"] == "error"]),
                         ("Problems", problems(rows)), ("Not pressed", (last or {}).get("missing", [])),
                         ("Left out as like the others", (last or {}).get("alike", [])),
                         ("Pages not opened again", lost(rows))]:
        if items:
            lines += ["", f"{title} ({len(items)}):", *(f"- {i}" for i in items)]
    return "\n".join(lines)


def build(_):
    subprocess.run(["flutter", "build", "apk", "--profile", "--target-platform", "android-arm64", "-P",
                    "tylogProfileSuffix=.profiletest", "-t", "integration_test/every_button_test.dart"], cwd=ROOT, check=True)
    print(APK)


def run(args):
    adb_path = shutil.which("adb") or str(Path.home() / "Library/Android/sdk/platform-tools/adb")

    def adb(*command, check=True):
        return subprocess.run([adb_path, "-s", args.serial, *command], capture_output=True, text=True, check=check, timeout=600).stdout

    def installed(package):
        found = re.search(r"firstInstallTime=(.*)", adb("shell", "dumpsys", "package", package, check=False))
        return found and found.group(1).strip()

    if not (args.seed / "_system").is_dir():  # a made-up vault gets its tylog.typ from the app
        sys.exit(f"{args.seed} is not a vault")
    apk_id = subprocess.run(["unzip", "-p", str(args.apk), "AndroidManifest.xml"], capture_output=True, check=True).stdout
    if PKG.encode("utf-16-le") not in apk_id and PKG.encode() not in apk_id:
        sys.exit(f"{args.apk} is not {PKG}")
    config = {"minutes": args.minutes, "repeats": args.repeats}
    if args.pages:
        config["starts"] = starts(events(args.earlier / "results.jsonl"), args.pages.split(","))
        if not config["starts"]:
            sys.exit(f"no page of {args.pages} in {args.earlier}")
    out = args.out
    out.mkdir(parents=True, exist_ok=True)
    before = {p: installed(p) for p in REAL}
    own = installed(PKG)
    screen = adb("shell", "settings", "get", "system", "screen_off_timeout").strip()

    def hand_over(resume):
        (out / "config.json").write_text(json.dumps(config | {"resume": resume}))
        adb("push", str(out / "config.json"), f"{BOX}/config.json")

    def start():
        adb("shell", "am", "force-stop", PKG)
        time.sleep(1)
        # Not `monkey -p PKG 1`: its rotation event switches the phone's rotation lock off (crawl.py, launch).
        adb("shell", "am", "start", "-a", "android.intent.action.MAIN", "-c", "android.intent.category.LAUNCHER",
            "-n", f"{PKG}/org.anthorum.app.MainActivity")

    try:
        adb("shell", "settings", "put", "system", "screen_off_timeout", "1800000")
        adb("install", "-r", str(args.apk))
        adb("shell", f"rm -rf {BOX} && mkdir -p {BOX}")
        adb("push", str(args.seed), f"{BOX}/seed")
        adb("push", str(ROOT / "design/screen_inventory.json"), f"{BOX}/screen_inventory.json")
        hand_over(False)
        start()
        size, changed, died = -1, time.time(), 0
        while True:
            time.sleep(5)
            adb("pull", f"{BOX}/results.jsonl", str(out / "results.jsonl"), check=False)
            rows = events(out / "results.jsonl") if (out / "results.jsonl").is_file() else []
            if rows and rows[-1]["event"] == "report":
                break
            if len(rows) != size:
                size, changed = len(rows), time.time()
            alive = adb("shell", "pidof", PKG, check=False).strip()
            front = front_app(adb("shell", "dumpsys", "activity", "activities", check=False))
            if alive and rows and front not in (None, PKG):
                print(f"STOPPED: {front} is in front, not the test app: a press left the app, or somebody uses the phone", flush=True)
                break
            if alive and time.time() - changed < SILENT:
                continue
            died += 1
            (out / f"logcat-{died}.txt").write_text(adb("logcat", "-d", "-t", "3000", check=False), encoding="utf-8")
            print(f"the app {'hangs' if alive else 'died'} after {len(rows)} lines; starting it again", flush=True)
            if died > MAX_DEATHS or not rows:
                break
            hand_over(True)
            start()
            changed = time.time()
    finally:
        adb("shell", "am", "force-stop", PKG, check=False)
        if screen.isdigit():
            adb("shell", "settings", "put", "system", "screen_off_timeout", screen, check=False)
        if args.put_back:
            adb("install", "-r", str(args.put_back))
    (out / "logcat.txt").write_text(adb("logcat", "-d", "-t", "20000", "-s", "flutter", check=False), encoding="utf-8")
    if {p: installed(p) for p in REAL} != before or own and installed(PKG) != own:
        print("WARNING: an app was installed anew during the run")
    report(args)


def report(args):
    text = summary(events(args.out / "results.jsonl"))
    (args.out / "report.md").write_text(text + "\n", encoding="utf-8")
    print(text)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    commands = parser.add_subparsers(required=True)
    commands.add_parser("build").set_defaults(call=build)
    p = commands.add_parser("run")
    p.add_argument("serial")
    p.add_argument("out", type=Path)
    p.add_argument("--seed", type=Path, required=True)
    p.add_argument("--apk", type=Path, default=APK)
    p.add_argument("--minutes", type=float)
    p.add_argument("--repeats", action="store_true")
    p.add_argument("--pages")
    p.add_argument("--from", dest="earlier", type=Path)
    p.add_argument("--put-back", type=Path)
    p.set_defaults(call=run)
    p = commands.add_parser("report")
    p.add_argument("out", type=Path)
    p.set_defaults(call=report)
    arguments = parser.parse_args()
    if getattr(arguments, "pages", None) and not arguments.earlier:
        parser.error("--pages needs --from <out-dir of an earlier run>")
    arguments.call(arguments)
