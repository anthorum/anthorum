import os, base64, hashlib, json, re, subprocess, sys, time, xml.etree.ElementTree as ET
from pathlib import Path
APP = "org.anthorum.app.profiletest"
HOME = Path.home()
def sh(*a, **k): return subprocess.run(["adb", *a], capture_output=True, text=True, errors="replace", **k).stdout
def su(c): return sh("shell", c)
def nodes():
    for _ in range(8):
        su("uiautomator dump /sdcard/u.xml"); x = su("cat /sdcard/u.xml")
        try: root = ET.fromstring(x[x.index("<?xml"):])
        except Exception: time.sleep(1); continue
        out = []
        for n in root.iter("node"):
            t = " ".join(s for s in (n.get("text"), n.get("content-desc"), n.get("hint")) if s)
            b = [int(v) for v in re.findall(r"\d+", n.get("bounds"))]
            if t or n.get("class", "").endswith("EditText"): out.append((t.replace("\n", " / "), b, n.get("class").split(".")[-1]))
        return out
    return []
def show(tag, n=60):
    print(f"--- {tag}")
    for t, b, c in nodes()[:n]: print("   ", c, b, t[:140])
def find(rx, tries=15, cls=None, last=False):
    for _ in range(tries):
        hit = [x for x in nodes() if re.search(rx, x[0]) and (not cls or x[2] == cls)]
        if hit: return hit[-1 if last else 0]
        time.sleep(1)
def tapxy(x, y): su(f"input tap {x} {y}"); time.sleep(1.2)
def tap(rx, **k):
    h = find(rx, **k)
    if not h: print("NOT FOUND", rx); shot("missing"); show("missing"); return False
    b = h[1]; tapxy((b[0]+b[2])//2, (b[1]+b[3])//2); return True
def typ(s): su("input text '" + s.replace(" ", "%s") + "'"); time.sleep(.5)
def key(k): su(f"input keyevent {k}"); time.sleep(1)
def shot(tag):
    raw = subprocess.run(["adb", "exec-out", "screencap", "-p"], capture_output=True).stdout
    j = subprocess.run(["convert", "-", "-resize", "300x", "-quality", "55", "jpg:-"], input=raw, capture_output=True).stdout
    print(f"SHOT {tag} {base64.b64encode(j).decode()}")
def start():
    r = su(f"am start -W -n {APP}/org.anthorum.app.MainActivity"); print("start", re.findall(r"TotalTime: (\d+)", r)); time.sleep(6)
def pid(): return su(f"pidof {APP}").strip()
def stop(): su(f"am force-stop {APP}"); time.sleep(1)
def crashes():
    c = su("logcat -b crash -d"); n = c.count("Process: org.anthorum")+c.count(">>> org.anthorum"); print("CRASHES", n); print("\n".join(l[31:260] for l in c.splitlines() if re.search(r"FATAL|Exception|Error|Caused|org.anthorum|signal", l))[:3000] if n else "")
def files(root):
    out = {}
    for l in su(f"cd {root} && find . -type f -not -path './.anthorum/*' -not -path './_index/*' -exec sha256sum {{}} +").splitlines():
        if "  " in l: h, p = l.split("  ", 1); out[p] = h
    return out
def install(v): print("install", v, subprocess.run(["adb", "install", "-r", "-t", str(HOME/f"apks/{v}.apk")], capture_output=True, text=True).stdout.strip())
def edits(): return [x for x in nodes() if x[2] == "EditText"]
def server(p): f = Path("/tmp/dav/vault")/p; return f.read_text() if f.exists() else ""
def phone(p): return su(f"cat '{ROOT}/{p}'")
def wait(what, f, secs=60):
    t = time.time()
    while time.time()-t < secs:
        if f(): print("OK  ", what, round(time.time()-t), "s"); return True
        time.sleep(2)
    print("FAIL", what, "after", secs, "s"); return False
def net(on):
    subprocess.run("pkill -f ^python3.*emu/dav.py; pkill rclone; sleep 1", shell=True)
    if on: subprocess.Popen("exec python3 tool/emu/dav.py /tmp/dav 8099 >>/tmp/dav.log 2>&1", shell=True); time.sleep(3)
def editmode():
    if tap("Read or edit", tries=3) and find("^Edit$", tries=3): tap("^Edit$"); time.sleep(2)
    return edits()
def step(f):
    print("=====", f.__name__)
    try: f()
    except Exception as e:
        import traceback; traceback.print_exc(file=sys.stdout); shot("err-"+f.__name__); globals().get("fill", lambda x: 0)(False)
    if not pid(): print("APP NOT RUNNING after", f.__name__); start()
exec(open(Path(__file__).with_name(os.environ.get("STEPS_FILE") or "steps.py")).read())
