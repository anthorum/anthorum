#!/usr/bin/env python3
"""Persona fleet overnight: play every persona's journeys on a phone or emulator in a matrix of
font sizes, then review the screens with a local model (local_review.py). No Codex, nothing
leaves the machines.

  uv run --no-project --with pyyaml python tool/persona_audit/night.py <adb-serial> <out-dir> \
      [--until HH:MM] [--fonts 1.0,1.5] [--personas mama,student_light,student_full] \
      [--vault /sdcard/Documents/TyLogPersonaVault] [--avd <name> [--gpu host]] \
      [--team [--roles explorer,...] [--explore-minutes full] [--explore-lenses accessibility,design-system]]   (--personas none: team roles only)

Each round = every font x every persona; rounds repeat until --until (local time; default one
round). The phone's font scale is restored at the end, also after Ctrl-C. Only the .profiletest
app is touched (adb_run.py refuses otherwise). Use the made-up seed vault
(test/personas/seed/README.md) unless the reviewer runs on this machine only.
--vault: before each persona that folder on the phone is emptied, filled from the seed vault and
given the persona's extensions, so a later round cannot pass on text an earlier one wrote (it must
be named TyLogPersonaVault and be the vault open in the app). --avd: start that emulator when it is
not running, and afresh when its Android crashes or the app stalls; the persona is then played once
more (emulator from ANDROID_HOME or PATH, log in <out-dir>/emulator.log). If it no longer boots, its
disk is put back from <name>.clean beside <name>.avd, a copy made after setup with the emulator off.
Resumable: run the same command again after a crash or reboot and it carries on (finished steps are
skipped, a half-done review resumes at the next screen); night_task.ps1 does that on Windows.
Output: <out-dir>/r<round>-f<font>/<persona>/ with shots/, hierarchy/, flows-results.json,
findings-*.json; <out-dir>/night.md sums up journey results and finding counts per round.
"""
import datetime as dt, json, os, re, shutil, subprocess, sys, tempfile, time
from pathlib import Path

import yaml

import phone_vault
import role_files

ROOT = Path(__file__).resolve().parents[2]
LENSES = ["heuristics", "ux-laws", "visual-design", "design-system", "flows-states", "accessibility"]


def opt(name, default):
    return sys.argv[sys.argv.index(name) + 1] if name in sys.argv else default


serial, out = sys.argv[1], Path(sys.argv[2]).resolve()
until = opt("--until", None)
fonts = opt("--fonts", "1.0,1.5").split(",")
personas = [p for p in opt("--personas", "mama,student_light,student_full").split(",") if p not in ("", "none")]
vault = opt("--vault", None)
if vault and not (vault.startswith("/sdcard/") and vault.endswith("/TyLogPersonaVault")):
    sys.exit("--vault must be a /sdcard/... folder named TyLogPersonaVault: it is emptied before each persona")
avd, gpu = opt("--avd", None), opt("--gpu", "host")
PKG = "org.anthorum.app.profiletest"
# ANTHORUM_SEED_VAULT: the explorer's own local test vault; the journeys need the made-up one
explorer_seed = Path(os.environ.get("ANTHORUM_SEED_VAULT") or ROOT / "test/personas/seed").expanduser().resolve()
if not explorer_seed.is_dir():
    sys.exit(f"ANTHORUM_SEED_VAULT={explorer_seed} does not exist")
# --team: the team roles (role_files.py) join the night: lens roles review the
# personas' screens, the chaos monkey and the performance engineer run once per round, and the
# product owner writes triage.md at the end
team = []
if "--team" in sys.argv:
    team = [r for r in (yaml.safe_load(f.read_text(encoding="utf-8"))
                        for f in role_files.files())
            if "phone" in r.get("runs_on", ["phone"])]  # desktop-only roles run in desktop_round.py
    if "--roles" in sys.argv:  # e.g. --roles explorer --personas none: only the explorer
        team = [r for r in team if r["id"] in opt("--roles", "").split(",")]
    if any(r["run"] == "monkey" for r in team) and not vault:
        sys.exit("--team needs --vault: the chaos monkey types into the vault, which is reset afterwards")
adb = [os.environ.get("ADB", "adb"), "-s", serial]
py = [sys.executable]


def run(cmd, **kw):
    print("+", " ".join(map(str, cmd)), flush=True)
    return subprocess.run(cmd, cwd=ROOT, **kw)


def review_explored() -> int:
    """The local model reviews every state the explorer reached (menus and sheets no journey
    visits), with each --explore-lenses lens. Reviews are kept per screen, so a
    later round only sends new states. Returns the failed lenses."""
    ex = out / "explore"
    (ex / "hierarchy").mkdir(parents=True, exist_ok=True)
    names = sorted(s.stem for s in (ex / "states").glob("*.json") if (ex / "states" / f"{s.stem}.png").is_file())
    if not names:
        return 0
    for n in names:
        shutil.copyfile(ex / "states" / f"{n}.json", ex / "hierarchy" / f"{n}.json")
    (ex / "audit_set.txt").write_text("".join(f"states/{n}.png\n" for n in names), encoding="utf-8")
    failed = 0
    for lens in [l for l in opt("--explore-lenses", "accessibility,design-system").split(",") if l]:
        if run(py + [str(ROOT / "tool/persona_audit/local_review.py"), str(ex), lens, "--keep"]).returncode != 0:
            failed += 1
    return failed


font = None  # the size being tested, set again after a restart
EXTENSIONS = ["olt", "scan", "news", "family", "research", "web", "books", "highlights", "ai", "dev"]  # extension_settings.dart


SEED = ROOT / "test/personas/seed"


if opt("--phone-seed", None):
    os.environ["ANTHORUM_WAIT_INDEX"] = "1"  # for the journeys and the explorer: crawl.indexed()
if "--fast-dump" in sys.argv:  # the journeys too: `uiautomator dump` fails on the P30 after a slow start
    os.environ["ANTHORUM_U2"] = "1"


def reset_vault(persona, extensions=None, seed=SEED):
    run(adb + ["shell", "am", "force-stop", PKG], check=True)
    if opt("--phone-seed", None):  # a big vault stays on the phone; every role works in the same one
        phone_vault.reset(adb, vault, opt("--phone-seed", None))
    else:
        run(adb + ["shell", f"find {vault} -mindepth 1 -delete"], check=True, stdout=subprocess.DEVNULL)
        run(adb + ["push", f"{seed}/.", vault + "/"], check=True)
    on = extensions if extensions is not None else \
        yaml.safe_load((ROOT / f"test/personas/{persona}.yaml").read_text(encoding="utf-8"))["extensions"]
    with tempfile.TemporaryDirectory() as tmp:
        choices = Path(tmp) / "extensions.json"
        choices.write_text(json.dumps({"enabled": {e: e in on for e in EXTENSIONS}, "inferred": 1}))
        run(adb + ["shell", "mkdir", "-p", f"{vault}/_system/settings"], check=True)
        run(adb + ["push", str(choices), f"{vault}/_system/settings/extensions.json"], check=True)


def system_pid():
    """Changes when Android's system process crashes; "" while it is down."""
    try:
        return subprocess.run(adb + ["shell", "pidof", "system_server"], capture_output=True, text=True,
                              timeout=30).stdout.strip()
    except subprocess.TimeoutExpired:
        return ""


def start_emulator():
    home = os.environ.get("ANDROID_HOME")
    exe = shutil.which("emulator", path=str(Path(home) / "emulator") if home else None)
    if not exe:
        sys.exit("--avd: no emulator found; set ANDROID_HOME")
    out.mkdir(parents=True, exist_ok=True)
    with open(out / "emulator.log", "a") as log:
        subprocess.Popen([exe, "-avd", avd, "-port", serial.split("-")[1], "-no-window", "-no-audio",
                          "-no-boot-anim", "-no-snapshot", "-gpu", gpu], stdout=log, stderr=log)


def restore_clean_copy():
    """A bluescreen can leave the emulator's disk unbootable. Put back the copy made after its setup
    (the *.qcow2 and *.img files of <name>.avd, saved in <name>.clean beside it)."""
    home = Path(os.environ.get("ANDROID_AVD_HOME") or Path.home() / ".android/avd")
    clean = home / f"{avd}.clean"
    if not clean.is_dir():
        return False
    print(f"restoring the emulator disk from {clean}", file=sys.stderr, flush=True)
    for f in clean.iterdir():
        shutil.copy2(f, home / f"{avd}.avd" / f.name)
    return True


def reboot(restore=True):
    """Start the emulator afresh: the whole program with --avd, else only its Android."""
    if avd:
        subprocess.run(adb + ["shell", "sync"], capture_output=True, timeout=60)
        subprocess.run(adb + ["emu", "kill"], capture_output=True)
        time.sleep(15)
        start_emulator()
    else:
        run(adb + ["reboot"])
    stop = time.time() + 300
    time.sleep(10)
    while time.time() < stop:
        if system_pid() and subprocess.run(adb + ["shell", "getprop", "sys.boot_completed"],
                                           capture_output=True, text=True).stdout.strip() == "1":
            time.sleep(15)  # launcher and storage come up after the flag
            if font:
                run(adb + ["shell", "settings", "put", "system", "font_scale", font])
            return
        time.sleep(3)
    print("emulator did not come back in 5 minutes", file=sys.stderr, flush=True)
    if avd and restore:
        subprocess.run(adb + ["emu", "kill"], capture_output=True)
        time.sleep(15)
        if restore_clean_copy():
            reboot(restore=False)


def play(persona, d):
    """One persona's journeys. An emulator whose Android crashed is restarted and the persona
    played once more; a real phone is never restarted. True when the last try was undisturbed."""
    for attempt in (1, 2):
        if d.exists():
            shutil.rmtree(d)  # a half-played try must not count
        pid, ok = system_pid(), True
        try:
            if vault:
                reset_vault(persona)
            run(py + [str(ROOT / ".maestro/personas/adb_run.py"), serial, str(d), persona], timeout=1800)
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
            print(f"{persona}: {error}", file=sys.stderr)
            ok = False
        done = d / "flows-results.json"
        played = len(json.loads(done.read_text())) if done.exists() else 0
        expected = len(list((ROOT / ".maestro/personas" / persona).glob("0*.yaml")))
        if ok and played == expected and pid and system_pid() == pid:
            return True
        print(f"{persona}: Android crashed or only {played} of {expected} journeys ran (try {attempt})", file=sys.stderr, flush=True)
        if not serial.startswith("emulator-"):
            break
        reboot()
    return False


def steps_for(p):
    """(done-marker, local_review args) for one persona run."""
    roles = [f"team/{r['id']}" for r in team if r["run"] == "lens" and p in r.get("personas", [])]
    # all of a persona's team roles in one request per screen (local_review.py team/a+team/b):
    # about 5x fewer model calls than one request per role
    batch = [("team-batch", ["+".join(roles), p])] if roles else []
    return [(lens, [lens]) for lens in LENSES] + [("persona", ["persona", p])] + batch


def adb_out(*args, timeout=120):
    try:
        return subprocess.run(adb + list(args), capture_output=True, text=True, timeout=timeout).stdout
    except subprocess.TimeoutExpired:
        return ""


def coldstart(rnd):
    """Performance engineer: three cold starts, am start -W TotalTime in ms."""
    component = adb_out("shell", "cmd", "package", "resolve-activity", "--brief", PKG).strip().splitlines()
    if not component or "/" not in component[-1]:
        return {"summary": "launcher activity not found", "ms": []}
    times = []
    for _ in range(3):
        adb_out("shell", "am", "force-stop", PKG)
        time.sleep(5)
        m = re.search(r"TotalTime:\s*(\d+)", adb_out("shell", "am", "start", "-W", "-n", component[-1]))
        if m:
            times.append(int(m.group(1)))
    times.sort()
    median = times[len(times) // 2] if times else None
    before = [json.loads(f.read_text())["median_ms"] for f in sorted(out.glob("r*-perf.json"))
              if f.name != f"r{rnd}-perf.json" and json.loads(f.read_text()).get("median_ms")]
    slow = median is not None and (median > 2500 or (before and median > 1.2 * min(before)))
    return {"ms": times, "median_ms": median, "slow": bool(slow),
            "summary": f"cold start median {median} ms{' (P-COLD/P-DRIFT)' if slow else ''}"}


def monkey(rnd):
    """Chaos monkey: random input on the app only, fixed seed per round, then read the log."""
    adb_out("logcat", "-c")
    adb_out("shell", "am", "force-stop", PKG)
    seed = 1000 + rnd
    text = adb_out("shell", "monkey", "-p", PKG, "-s", str(seed), "--throttle", "250",
                   "--pct-syskeys", "0", "--pct-appswitch", "0", "-v", "1500", timeout=900)
    log = adb_out("logcat", "-d", "-b", "crash,main", "*:E", timeout=60)
    crashes = [l for l in log.splitlines() if "FATAL EXCEPTION" in l or f"ANR in {PKG}" in l]
    alive = PKG in adb_out("shell", "dumpsys", "activity", "activities")
    adb_out("shell", "am", "force-stop", PKG)
    return {"seed": seed, "crashes": crashes[:20], "alive": alive,
            "monkey_aborted": "Monkey aborted" in text or "** System appears to have crashed" in text,
            "summary": f"seed {seed}: {len(crashes)} crash lines, app {'alive' if alive else 'gone'}"}


def deadline():
    if not until:
        return None
    h, m = map(int, until.split(":"))
    now = dt.datetime.now()
    end = now.replace(hour=h, minute=m, second=0, microsecond=0)
    return end if end > now else end + dt.timedelta(days=1)


def done(d: Path, step: str) -> bool:
    return (d / ".done" / step).is_file()


def mark(d: Path, step: str):
    (d / ".done").mkdir(parents=True, exist_ok=True)
    (d / ".done" / step).write_text(dt.datetime.now().isoformat(), encoding="utf-8")


def row(rnd, font, p, d):
    flows = json.loads((d / "flows-results.json").read_text()) if (d / "flows-results.json").exists() else []
    n = sum(len(json.loads(f.read_text(encoding="utf-8"))) for f in d.glob("findings-*.json"))
    steps = [step for step, _ in steps_for(p)]
    reviewed = sum(done(d, s) for s in steps)
    return (f"| {rnd} | {font} | {p} | {sum(r['result'] == 'pass' for r in flows)}/{len(flows)}"
            f"{' (disturbed)' if done(d, 'disturbed') else ''} | {n} | "
            f"{reviewed}/{len(steps)} |")


def write_summary():
    rows = []
    for rd in sorted(out.glob("r*-f*"), key=lambda x: (int(x.name[1:].split("-")[0]), x.name)):
        rnd, font = rd.name[1:].split("-f")
        rows += [row(rnd, font, p, rd / p) for p in personas if (rd / p).is_dir()]
    (out / "night.md").write_text(
        "# Persona night run\n\n| Round | Font | Persona | Journeys passed | Findings (raw) | Reviews done |\n"
        "|---|---|---|---|---|---|\n" + "\n".join(rows) + "\n", encoding="utf-8")


# Resumable: a crash, bluescreen or reboot reruns this same command (night_task.ps1 does it). Finished
# steps are marked in <run>/.done/, a half-reviewed lens resumes per screen (local_review.py
# checkpoint), and state.json keeps the night's end time and the phone's original font scale.
out.mkdir(parents=True, exist_ok=True)
if avd and not system_pid():
    reboot()
state_file = out / "state.json"
state = json.loads(state_file.read_text(encoding="utf-8")) if state_file.is_file() else {}
if "font0" not in state:
    state["font0"] = subprocess.run(adb + ["shell", "settings", "get", "system", "font_scale"],
                                    capture_output=True, text=True).stdout.strip() or "1.0"
if "end" not in state:
    end0 = deadline()
    state["end"] = end0.isoformat() if end0 else None
state_file.write_text(json.dumps(state, indent=1), encoding="utf-8")
end = dt.datetime.fromisoformat(state["end"]) if state["end"] else None


def late():
    return end is not None and dt.datetime.now() >= end


rounds = [int(x.name[1:].split("-")[0]) for x in out.glob("r*-f*")]
rnd = max(rounds) if rounds else 1  # resume the last round: its finished steps are skipped
failures = 0
try:
    while True:
        for font in fonts:
            for p in personas:
                d = out / f"r{rnd}-f{font}" / p
                if all(done(d, s) for s in ["journeys", *[step for step, _ in steps_for(p)]]):
                    continue
                if rnd > 1 and late():  # round 1 always finishes; later ones stop at the end time
                    break
                if not done(d, "journeys"):
                    run(adb + ["shell", "settings", "put", "system", "font_scale", font])
                    time.sleep(2)
                    steady = play(p, d)
                    if not (d / "flows-results.json").exists():
                        failures += 1  # phone not ready or app not in front: the next start tries again
                        continue
                    if not steady:
                        mark(d, "disturbed")
                    # a failed step often saves the same screen again; review each screen once
                    def content(s):  # its element tree: the clock does not change that
                        tree = d / "hierarchy" / f"{s.stem}.json"
                        return tree.read_bytes()
                    unique = {}
                    for s in sorted((d / "shots").glob("*.png"), key=lambda s: (s.name.startswith("FAIL-"), s.name)):
                        if (d / "hierarchy" / f"{s.stem}.json").exists():  # none: a blank, stalled screen
                            unique.setdefault(content(s), s)
                    shots = sorted(unique.values())
                    (d / "audit_set.txt").write_text("".join(f"shots/{s.name}\n" for s in shots),
                                                     encoding="utf-8")
                    mark(d, "journeys")
        extra = out / f"r{rnd}-extra"
        if any(r["id"] == "explorer" for r in team) and not done(extra, "explorer") and not (rnd > 1 and late()):
            # every extension on, a fresh seed vault (its all-content page included); coverage
            # carries over between rounds in <out>/explore
            run(adb + ["shell", "settings", "put", "system", "font_scale", fonts[0]])
            reset_vault("explorer", extensions=EXTENSIONS, seed=explorer_seed)
            minutes = opt("--explore-minutes", "full") if end is None else str(max(5, min(45, int((end - dt.datetime.now()).total_seconds() // 60))))
            explorer = subprocess.Popen(py + [str(ROOT / "tool/persona_audit/explorer.py"), serial,
                                              str(out / "explore"), "--minutes", minutes]
                                             + (["--features", opt("--explore-features", "")] if opt("--explore-features", "") else [])
                                             + (["--phone-vault", vault] if vault else [])
                                             + (["--phone-seed", opt("--phone-seed", "")] if opt("--phone-seed", "") else [])
                                             + [f for f in ("--fast-dump", "--group-content", "--one-visit", "--by-page-kind") if f in sys.argv]
                                             + (["--ways", os.environ["PERSONA_WAYS"]] if os.environ.get("PERSONA_WAYS") else []), cwd=ROOT)
            if explorer.wait() == 0:
                mark(extra, "explorer")
            else:  # stalled or broken: the next start goes on from its coverage
                failures += 1
        for role, check in [("performance", coldstart), ("chaos_monkey", monkey)]:
            if any(r["id"] == role for r in team) and not done(extra, role) and not (rnd > 1 and late()):
                name = "perf" if role == "performance" else "monkey"
                (out / f"r{rnd}-{name}.json").write_text(json.dumps(check(rnd), indent=1), encoding="utf-8")
                mark(extra, role)
        # all phone work is done: now the model reviews what was captured
        for font in fonts:
            for p in personas:
                d = out / f"r{rnd}-f{font}" / p
                if not done(d, "journeys"):
                    continue
                review = py + [str(ROOT / "tool/persona_audit/local_review.py"), str(d)]
                for step, a in steps_for(p):
                    if not done(d, step):
                        if run(review + a).returncode == 0:
                            mark(d, step)
                        else:
                            failures += 1
                write_summary()
        if any(r["id"] == "explorer" for r in team) and (out / "explore" / "states").is_dir() \
                and not (rnd > 1 and late()):
            failures += review_explored()
        if late() or end is None:
            break
        rnd += 1
finally:
    subprocess.run(adb + ["shell", "settings", "put", "system", "font_scale", state["font0"]])
    print(f"font scale restored to {state['font0']}")
    write_summary()
    if (out / "explore" / "states").is_dir():  # feature-map flows seen on real screens
        run(py + [str(ROOT / "tool/persona_audit/flows.py"), str(out / "explore")])
    if team:  # the fix list, also when --roles left the product owner out
        run(py + [str(ROOT / "tool/persona_audit/triage.py"), str(out)])
# non-zero tells night_task.ps1 to start again; the steps that failed are retried, the rest skipped
sys.exit(1 if failures and not late() else 0)
