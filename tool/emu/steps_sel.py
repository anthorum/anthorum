import os, io
import numpy as np
from PIL import Image
D = f"/data/data/{APP}"
head = '#import "/_system/tylog.typ" as tylog\n\n#show: tylog.note.with(\n  id: "ID",\n  title: "TITLE",\n  kind: "note",\n  properties: (:),\n)\n\n= TITLE\n\n'
WORDS = "apple river stone candle meadow lantern copper harbour willow saddle marble thunder garden pebble kettle ribbon".split()
def line(i): return f"Row{i:02d} " + " ".join(WORDS[(i*k+k) % 16] for k in range(1, 5))
BODY = "\n\n".join(line(i) if i % 4 else f"- {line(i)}\n- {line(i+60)}" for i in range(1, 41)) + "\n"
def note(id, title, body): return head.replace("ID", id).replace("TITLE", title) + body
def put(path, text):
    Path("/tmp/f").write_text(text); sh("push", "/tmp/f", "/data/local/tmp/f")
    owner = su(f"stat -c %u:%g {ROOT}").strip(); su(f"mkdir -p $(dirname {ROOT}/{path}); cp /data/local/tmp/f {ROOT}/{path}; chown {owner} $(dirname {ROOT}/{path}) {ROOT}/{path}; restorecon {ROOT}/{path}")
def ime(): return "mInputShown=true" in su("dumpsys input_method")
def hide():
    if ime(): key("KEYCODE_BACK")
def grab(): return Image.open(io.BytesIO(subprocess.run(["adb", "exec-out", "screencap", "-p"], capture_output=True).stdout)).convert("RGB")
def pic(tag, im):
    b = io.BytesIO(); im.resize((360, 800)).save(b, "JPEG", quality=60); print(f"SHOT {tag} {base64.b64encode(b.getvalue()).decode()}")
def gray(im): return np.asarray(im.convert("L"), dtype=np.int16)[:, 60:900:3]
def shift(a, b, top=420, bottom=1300):
    # How far the text moved: below zero = up. Only the part above the keyboard.
    a, b = gray(a), gray(b); best = None
    for dy in sorted(range(-1200, 1201, 1), key=abs):
        lo, hi = max(top, top - dy), min(bottom, bottom - dy)
        if dy < 0: lo, hi = max(top - dy, top), min(2300, bottom - dy)
        if dy > 0: lo, hi = max(300, top - dy), bottom - dy
        if hi - lo < 300: continue
        d = np.abs(a[lo:hi:2] - b[lo+dy:hi+dy:2]).mean()
        if best is None or d < best[0] - .3: best = (d, dy)
    return f"moved {best[1]} px (rest {best[0]:.1f})"
def handles(before, after, y):
    # The two handles hang under the selected line: what changed there.
    a, b = np.asarray(before.convert("L"), dtype=np.int16), np.asarray(after.convert("L"), dtype=np.int16)
    cols = np.where((np.abs(a - b)[y+34:y+60] > 40).sum(axis=0) > 6)[0]
    out = []
    for c in cols:
        if out and c - out[-1][1] < 14: out[-1][1] = c
        else: out.append([c, c])
    return [((p+q)//2, y+48) for p, q in out if q - p > 15]
def menu(): return [n[0] for n in nodes() if n[0] in ("Copy", "Cut", "Paste", "Select all")]
def press(x, y, ms=900): su(f"input swipe {x} {y} {x} {y} {ms}")
def drag(x, y, x2, y2, hold=0, n=8):
    su(f"input motionevent DOWN {x} {y}"); time.sleep(hold)
    for i in range(1, n+1): su(f"input motionevent MOVE {x+(x2-x)*i//n} {y+(y2-y)*i//n}")
    k = ime(); mid = grab(); su(f"input motionevent UP {x2} {y2}"); return k, mid
def look(tag, before, wait=2):
    time.sleep(wait); im = grab(); print(f"CASE {tag} | keyboard {ime()} | {shift(before, im)} | menu {menu()}"); pic(tag, im); return im
def film(tag, f):
    # What happens in between: the largest move of any picture.
    p = subprocess.Popen(["adb", "shell", "screenrecord --time-limit 5 --bit-rate 12000000 /sdcard/r.mp4"]); time.sleep(1.5); f(); p.wait(); sh("pull", "/sdcard/r.mp4", "/tmp/r.mp4")
    subprocess.run("rm -rf /tmp/fr; mkdir /tmp/fr; ffmpeg -v error -i /tmp/r.mp4 -vf fps=12 /tmp/fr/%03d.png", shell=True)
    fr = [Image.open(q).convert("RGB") for q in sorted(Path("/tmp/fr").glob("*.png"))]
    if not fr: print("FILM", tag, "no frames"); return
    print("FILM", tag, [shift(fr[0], x).split()[1] for x in fr[1::3]])
    keep = fr[:: max(1, len(fr)//6)][:7]; w = Image.new("RGB", (240*len(keep), 533)); [w.paste(x.resize((240, 533)), (240*i, 0)) for i, x in enumerate(keep)]
    b = io.BytesIO(); w.save(b, "JPEG", quality=55); print(f"SHOT film-{tag} {base64.b64encode(b.getvalue()).decode()}")
def openpage(q, title):
    tap("^Search"); time.sleep(1); e = edits()
    if e: b = e[0][1]; tapxy((b[0]+b[2])//2, (b[1]+b[3])//2)
    typ(q); time.sleep(3); return tap(title, last=True)
def setup():
    global ROOT
    print(install("CAND")); su(f"pm grant {APP} android.permission.POST_NOTIFICATIONS; settings put secure show_ime_with_hard_keyboard 1"); start(); tap("Start writing"); time.sleep(8)
    if find("Not now", tries=2): tap("Not now")
    ROOT = json.loads(su(f"cat {su(f'find {D} -name vaults.json').split()[0]}"))["vaults"][0]["storage"]["path"]
    tap("^Journal", tries=3); e = edits(); b = e[0][1]; tapxy((b[0]+b[2])//2, b[1]+60); typ("seed"); time.sleep(4); stop()
    day = su(f"grep -rl seed {ROOT}/daily").split()[0]; text = su(f"cat {day}"); print(repr(text))
    put(day[len(ROOT)+1:], text.replace("seed", BODY.strip()))
    put("notes/many-rows.typ", note("many-rows", "Many rows", BODY))
    put("notes/plain-giant.typ", note("plain-giant", "Plain giant", "\n\n".join(f"{line(i % 100)} number {i}" for i in range(6000)) + "\n"))
    start(); time.sleep(10)
def cases(name, field):
    # field(): the untouched text on the screen again.
    left = 190
    def fresh(): stop(); start(); field(); time.sleep(1); im = grab(); return im
    a = fresh(); pic(f"{name}-0", a); press(300, 1000); b = look(f"{name}-1-long-press", a)
    if 'Copy' not in menu(): a = fresh(); press(300, 1060); b = look(f"{name}-1b-long-press", a)
    for y in (1000, 1060, 960, 1040, 1100, 920, 1140):
        h = handles(a, b, y)
        if h: break
    print("handles", y, h)
    if h:
        k, mid = drag(h[-1][0], h[-1][1], 700, h[-1][1]+320); print(h, "while dragging: keyboard", k, shift(a, mid)); pic(f"{name}-2-mid", mid); look(f"{name}-2-handle-dragged", a)
    a = fresh(); k, mid = drag(left+30, 900, 700, 1200, hold=.9); print("while long press + drag: keyboard", k, shift(a, mid)); look(f"{name}-3-long-press-drag", a)
    a = fresh(); film(f"{name}-4-tap-high", lambda: su("input tap 500 800")); a2 = look(f"{name}-4-tap-high", a)
    su("input tap 300 1000"); time.sleep(1); press(left+30, 900); look(f"{name}-5-long-press-keyboard-open", a2)
    hide(); time.sleep(1); a3 = grab(); film(f"{name}-6-long-press-after-back", lambda: press(left+30, 900)); look(f"{name}-6-long-press-after-back", a3)
    a = fresh(); film(f"{name}-7-tap-low", lambda: su("input tap 500 2000")); look(f"{name}-7-tap-low", a)
    a = fresh(); su("input swipe 500 1700 500 700 600"); time.sleep(2); a = grab(); film(f"{name}-8-scrolled-tap-high", lambda: su("input tap 500 900")); look(f"{name}-8-scrolled-tap-high", a)
    a = fresh(); su("input swipe 500 1700 500 700 600"); time.sleep(2); a = grab(); press(left+30, 1900); look(f"{name}-9-scrolled-long-press-low", a)
    a = fresh(); su("input tap 160 900; input tap 160 900"); look(f"{name}-10-double-tap", a)
def edit(q, t):
    def f(): openpage(q, t); time.sleep(3); editmode(); time.sleep(1)
    return f
def page(): cases("page", edit("Many rows", "any rows"))
def longpage(): cases("long", edit("Plain giant", "lain giant"))
def journal(): cases("journal", lambda: tap("^Journal", tries=3))
def reading():
    def f():
        openpage("Many rows", "any rows"); time.sleep(3)
        if tap("Read or edit", tries=3) and find("^Read$", tries=3): tap("^Read$")
    cases("read", f)
for f in ["setup", *os.environ["STEPS"].split(",")]: step(globals()[f])
crashes()
