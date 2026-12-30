import os
D = f"/data/data/{APP}"
LONG = "notes/long-board.typ"
head = '#import "/_system/tylog.typ" as tylog\n\n#show: tylog.note.with(\n  id: "long-board",\n  title: "Long board",\n  kind: "note",\n  properties: (:),\n)\n\n= Long board\n\n'
Path("/tmp/dav/vault/"+LONG).write_text(head + "".join(f"- row {i} of the made-up plan\n" for i in range(3500)))
def openpage(q, title):
    tap("^Search"); time.sleep(1); e = edits()
    if e: b = e[0][1]; tapxy((b[0]+b[2])//2, (b[1]+b[3])//2)
    key("KEYCODE_MOVE_END"); su("input keyevent --longpress " + " ".join(["KEYCODE_DEL"]*40)); typ(q); time.sleep(3); show("search "+q, 14)
    return tap(title, last=True)
def old_setup():
    global ROOT, V
    install("OLD"); su(f"pm grant {APP} android.permission.POST_NOTIFICATIONS"); start(); tap("Start writing"); time.sleep(8); stop()
    V = su(f"find {D} -name vaults.json").split()[0]; j = json.loads(su(f"cat {V}"))
    owner = su(f"stat -c %u:%g {V}").strip(); e = j["vaults"][0]; ROOT = e["storage"]["path"]
    e["nextcloud"] = {"serverUrl": "http://127.0.0.1:8099/vault", "username": "rcuser", "remoteFolder": "Anthorum", "kind": "webdav", "password": "rcpass-1"}
    Path("/tmp/v.json").write_text(json.dumps(j)); sh("push", "/tmp/v.json", "/data/local/tmp/v.json"); su(f"cp /data/local/tmp/v.json {V}; chown {owner} {V}; restorecon {V}")
    start(); wait("the old version downloads the vault", lambda: len(files(ROOT)) > 280 and "row 3499" in phone(LONG), 120); time.sleep(10)
    if find("Not now", tries=3): tap("Not now")
    stop(); start()
def oldfull():
    # Does 0.50.1 start on a completely full phone?
    fill(True); stop(); su("logcat -b crash -c"); start(); time.sleep(5); print("0.50.1 runs on a full phone:", bool(pid())); shot("oldfull"); crashes(); fill(False); su("logcat -b crash -c"); stop(); start()
def newfull():
    fill(True); stop(); su("logcat -b crash -c"); start(); time.sleep(5); print("the new version runs on a full phone:", bool(pid())); shot("newfull"); crashes()
    fill(False); su("logcat -b crash -c"); stop(); start(); print("it runs with room again:", bool(pid())); shot("roomagain")
def switch():
    # Leave the vault and come back while a sync brings files.
    for r in range(4):
        for i in range(60): (Path("/tmp/dav/vault/notes")/f"bulk-{r}-{i}.typ").write_text(head.replace("long-board", f"bulk-{r}-{i}").replace("Long board", f"Bulk {r} {i}") + "- made-up line\n"*400)
        tap("^Journal", tries=3); e = edits(); b = e[0][1]; tapxy((b[0]+b[2])//2, b[1]+60); key("KEYCODE_MOVE_END"); typ(f" switchword{r}"); key("KEYCODE_HOME"); time.sleep([0, 1, 3, 6][r]); su(f"am kill {APP}") if r % 2 else None; start()
        wait(f"round {r}: the word and the files are there", lambda: times(f"switchword{r}") == "1" and su(f"ls {ROOT}/notes | grep -c bulk-{r}-").strip() == "60", 240)
def update():
    global DAY
    if "daylog" in os.environ["STEPS"]: step(daylog)
    if "OLDFULL" in os.environ["STEPS"]: step(oldfull)
    net(False); tap("Journal"); e = edits(); show("journal", 12)
    if e: b = e[-1][1]; tapxy((b[0]+b[2])//2, b[3]-20)
    typ("written offline on the old version"); time.sleep(4)
    hit = su(f"grep -rl 'offline on the old' {ROOT}/daily").split(); print("in file", hit); DAY = hit[0][len(ROOT)+1:] if hit else None
    v0 = json.loads(su(f"cat {V}")); stop(); a = files(ROOT); install("CAND"); start(); time.sleep(6); b = files(ROOT)
    print("files", len(a), "->", len(b)); [print("  ", "new" if p not in a else "gone" if p not in b else "changed", p) for p in sorted({*a, *b}) if a.get(p) != b.get(p)]
    v1 = json.loads(su(f"cat {V}")); [print("  setting", k, str(v0.get(k))[:80], "->", str(v1.get(k))[:80]) for k in sorted({*v0, *v1}) if v0.get(k) != v1.get(k) and k != "vaults"]
    shot("updated"); net(True)
    if DAY: wait("the unsent line goes up after the update (sign-in kept)", lambda: "offline on the old" in server(DAY), 90)
def starts():
    for _ in range(3): stop(); start()
def arrive():
    p = Path("/tmp/dav/vault/notes/packing-list.typ"); p.write_text(p.read_text() + "zebrafinch from the other device\n")
    wait("a change from the server arrives", lambda: "zebrafinch" in phone("notes/packing-list.typ"), 200)
    print("opened", openpage("zebrafinch", "acking")); time.sleep(3); show("page", 20); shot("page")
def typekill():
    for i, w in enumerate((0.6, 1.5, 3)):
        if not openpage("Packing", "acking list"): return
        time.sleep(2); e = editmode()
        if not e: show("no editor"); shot("noedit"); return
        b = e[-1][1]; tapxy((b[0]+b[2])//2, b[3]-15); key("KEYCODE_MOVE_END"); su(f"input text ' killword{i}'"); time.sleep(w); su(f"kill -9 {pid()}"); time.sleep(1)
        f = f"killword{i}" in phone("notes/packing-list.typ"); start(); time.sleep(4); print("kill after", w, "s: in the file", f, "after restart", f"killword{i}" in phone("notes/packing-list.typ") or "killword%d" % i in str(nodes()))
def longmerge():
    p = Path("/tmp/dav/vault/"+LONG); p.write_text(p.read_text().replace("- row 2000 of", "- row 2000 FIRSTSERVER of")); wait("the new version downloads a change of the long page", lambda: "FIRSTSERVER" in phone(LONG), 240)
    print("opened", openpage("Long board", "Long board")); time.sleep(4); net(False); e = editmode()
    b = e[-1][1]; tapxy((b[0]+b[2])//2, (b[1]+b[3])//2)
    for i in (1, 2): t = time.time(); typ(f"PHONEEDIT{i}"); print("typing took", round(time.time()-t, 1)); wait("typed text in the file", lambda: f"PHONEEDIT{i}" in phone(LONG), 120); shot(f"longtyped{i}")
    print(su("top -b -n 1 | grep anthorum")); print(su("logcat -d -s flutter | tail -8"))
    p.write_text(p.read_text().replace("- row 3000 of", "- row 3000 SERVEREDIT of")); net(True)
    wait("different lines of a long page join", lambda: all(x in server(LONG) and x in phone(LONG) for x in ("PHONEEDIT2", "SERVEREDIT")), 240)
    print("lines", len(server(LONG).splitlines()), len(phone(LONG).splitlines())); print("conflicts", su(f"cat {ROOT}/.anthorum/conflicts/*.json")); shot("longend")
def keys(w):
    at = {"h": (655, 1880), "e": (258, 1708), "l": (992, 1880), "o": (922, 1708), " ": (547, 2210)}
    for c in w: su("input tap %d %d" % at[c]); time.sleep(.25)
def compose():
    # Real keyboard keys, the last word left open, on a day without a page yet.
    net(False); stop(); su(f"rm -f {ROOT}/{DAY}"); start(); tap("^Journal", tries=3); e = edits(); b = e[0][1]; tapxy((b[0]+b[2])//2, b[1]+60); time.sleep(2)
    day = lambda: phone(DAY).split("\n\n")[-1].strip()
    screen = lambda: [x[0] for x in edits()][:1]
    keys("hel"); time.sleep(3); print("hel left open, in the file:", day(), "| screen", screen()); keys("lo"); time.sleep(3); print("then lo:", day(), "| screen", screen()); shot("compose1")
    keys(" hel"); time.sleep(3); keys("lo"); time.sleep(3); print("second word:", day(), "| screen", screen()); keys(" hello"); time.sleep(.3); keys(" hel"); time.sleep(3); shot("compose2"); su(f"kill -9 {pid()}"); time.sleep(1); print("killed with an open word, in the file:", day()); start(); print("screen after the start", screen()); net(True); shot("compose3")
def gap():
    # Real keys on the empty line between two paragraphs, and right above a table.
    f = "notes/two-lines.typ"; p = Path("/tmp/dav/vault/"+f); p.write_text(head.replace("long-board", "two-lines").replace("Long board", "Two lines") + "First line here.\n\nSecond line here.\n\n#table(columns: 2, [Kettle], [Green])\n\nLast line here.\n"); wait("the page arrives", lambda: "Second line" in phone(f), 240)
    print("opened", openpage("Two lines", "wo lines")); time.sleep(2); e = editmode(); b = e[-1][1]; body = lambda: phone(f).split("= Two lines")[-1].strip()
    def at(ups): tapxy(b[0]+60, edits()[-1][1][1]+25); time.sleep(1); key("KEYCODE_MOVE_END"); [key("KEYCODE_DPAD_RIGHT") for _ in range(ups)]; time.sleep(.5)
    at(1); shot("gap1"); keys("hello"); time.sleep(3); print("typed between two paragraphs:", repr(body())); shot("gap2"); keys(" hel"); time.sleep(3); print("then an open word:", repr(body()))
    for _ in range(9): key("KEYCODE_DEL")
    time.sleep(3); print("taken away again:", repr(body()))
    h = edits()[-1][1]; tapxy(h[0]+60, h[1]+25); time.sleep(1); print("screen", [x[0] for x in edits()][-1:]); shot("gap3")
def ime(): return "mInputShown=true" in su("dumpsys input_method")
def hide():
    if ime(): key("KEYCODE_BACK")
def daylog():
    # The keyboard opens in the day log, today and on earlier days; type and paste.
    su("settings put secure show_ime_with_hard_keyboard 1"); v = su(f"dumpsys package {APP} | grep versionName").strip(); print("VERSION", v)
    W = []; count = lambda w: su(f"grep -rho {w} {ROOT}/daily {ROOT}/notes | wc -l").strip()
    def field(what, y, last=False):
        e = edits(); hide()
        if not e: print("DAYLOG", what, "NO FIELD"); show(what, 20); shot("day-nofield"); return
        b = e[-1 if last else 0][1]; tapxy((b[0]+b[2])//2, b[1]+y if y > 0 else b[3]+y); time.sleep(2); k = ime(); w = "".join(__import__("random").choice("helo") for _ in range(9)); W.append(w); k and keys(w); time.sleep(3)
        print("DAYLOG", what, "| keyboard", k, "| typed", count(w)); shot("day-" + what.replace(" ", "-"))
    tap("^Journal", tries=3); show("journal", 20); field("today top", 60); field("today bottom", -15); hide(); field("today again after back", 60)
    key("KEYCODE_HOME"); time.sleep(2); start(); field("today after home", 60); stop(); start(); field("today after a start", 60)
    e = edits(); b = e[0][1]; stop(); start(); x, y = b[0]+60, b[1]+30; su(f"input swipe {x} {y} {x} {y} 900"); time.sleep(2); print("DAYLOG long press on an untouched page | keyboard", ime()); shot("day-press"); tapxy(x+500, y+110); time.sleep(2); print("DAYLOG a tap after it | keyboard", ime()); hide()
    print("opened", openpage("Packing", "acking list")); time.sleep(2); editmode(); field("ordinary page", 60, True); hide(); field("ordinary page again", 60, True); hide(); key("KEYCODE_BACK"); time.sleep(1); stop(); start(); tap("^Journal", tries=3)
    e = edits(); b = e[0][1]; su("input keycombination 113 29"); time.sleep(1); su("input keycombination 113 31"); time.sleep(1); hide(); x, y = (b[0]+b[2])//2, b[1]+60; n = [count(w) for w in W]; su(f"input swipe {x} {y} {x} {y} 900"); time.sleep(2); show("long press", 30); shot("day-longpress")
    if find("^Paste$", tries=3): tap("^Paste$"); time.sleep(4); print("DAYLOG paste | words", n, "->", [count(w) for w in W])
    hide(); stop(); start(); tap("^Journal", tries=3)
    for i in (0, 1):
        days = [x for x in nodes() if re.match(r"(Mon|Tue|Wed|Thu|Fri|Sat|Sun) \d+ \w+", x[0]) and x[1][3]-x[1][1] < 400]; print("days", [(x[0][:40], x[1]) for x in days][:4])
        if len(days) <= i: break
        b = days[i][1]; tapxy(b[0]+120, (b[1]+b[3])//2); time.sleep(3); show("earlier day", 14); shot(f"day-open{i}"); field(f"earlier day {i} in reading", 60, True); editmode(); field(f"earlier day {i}", 60, True); hide(); key("KEYCODE_BACK"); time.sleep(2)
        if not find("^Journal", tries=2): start()
        tap("^Journal", tries=3)
def gone():
    # Another device deletes the page that is open here.
    f = "notes/leaves-soon.typ"; p = Path("/tmp/dav/vault/"+f); p.write_text(head.replace("long-board", "leaves-soon").replace("Long board", "Leaves soon") + "First line here.\n"); wait("the page arrives", lambda: "First line" in phone(f), 240)
    print("opened", openpage("Leaves soon", "eaves soon")); time.sleep(4); p.unlink(); t = lambda: str(nodes()); wait("the phone says that it is deleted", lambda: "was deleted or moved" in t(), 200); shot("gone1"); show("gone", 14); print("on the phone:", repr(phone(f))[:120], "on the server:", p.exists())
    time.sleep(12); p.write_text(head.replace("long-board", "leaves-soon").replace("Long board", "Leaves soon") + "First line here.\n"); wait("it comes again", lambda: "First line" in phone(f), 240)
    print("opened", openpage("Leaves soon", "eaves soon")); time.sleep(2); e = editmode(); b = e[-1][1]; tapxy(b[0]+60, b[1]+25); key("KEYCODE_MOVE_END"); typ(" typedhere"); p.unlink(); time.sleep(1); typ(" andmore"); time.sleep(60); wait("typed text stays", lambda: "typedhere andmore" in phone(f), 120); shot("gone2"); print(repr(phone(f))[-120:]); print("conflicts", su(f"ls {ROOT}/.anthorum/conflicts"))
def press():
    # A long press selects without a keyboard, a tap beside it opens it; the message when a page goes.
    su("settings put secure show_ime_with_hard_keyboard 1"); tap("^Journal", tries=3)
    for i in range(3):
        stop(); start(); b = edits()[0][1]; x, y = b[0]+60, b[1]+30; su(f"input swipe {x} {y} {x} {y} 900"); time.sleep(2); print("PRESS keyboard after a long press", ime()); shot("press1")
        tapxy(x+[500, 700, 300][i], y+[110, 130, 90][i]); time.sleep(2); print("PRESS keyboard after a tap beside it", ime()); shot("press2")
    f = "notes/leaves-soon.typ"; p = Path("/tmp/dav/vault/"+f); p.write_text(head.replace("long-board", "leaves-soon").replace("Long board", "Leaves soon") + "First line here.\n"); wait("the page arrives", lambda: "First line" in phone(f), 240)
    stop(); start(); print("opened", openpage("Leaves soon", "eaves soon")); time.sleep(4); p.unlink()
    for _ in range(300):
        if not phone(f): break
        time.sleep(.5)
    for i in range(6): shot(f"left{i}"); time.sleep(1)
def openword():
    # A word left underlined, then another page at once; and on a new day.
    print("opened", openpage("Packing", "acking list")); time.sleep(2); e = editmode(); b = e[-1][1]; tapxy((b[0]+b[2])//2, b[3]-15); time.sleep(1); key("KEYCODE_MOVE_END"); keys(" hello"); su("input tap 74 202")
    time.sleep(1); print("opened", openpage("Long board", "Long board")); time.sleep(3); print("the word stays when another page opens at once:", "hello" in phone("notes/packing-list.typ").lower()); print("not on the other page:", "hello" not in phone(LONG).lower()); shot("openword")
def share():
    su(f"am start -W -a android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT sharedwhilerunning -n {APP}/org.anthorum.app.MainActivity"); time.sleep(3); show("share", 12); shot("share"); tap("Add to today"); time.sleep(3)
    stop(); su(f"am start -W -a android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT sharedwhenclosed -n {APP}/org.anthorum.app.MainActivity"); time.sleep(8); tap("Add to today"); time.sleep(4)
    for w in ("sharedwhilerunning", "sharedwhenclosed"): print(w, "times:", su(f"grep -rho {w} {ROOT}/daily | wc -l").strip())
def fill(on):
    if on: free = int(su("df -k /data | tail -1").split()[3]); su(f"fallocate -l {free-200}K /data/local/tmp/fill; dd if=/dev/zero of=/data/local/tmp/fill2 bs=4096 2>/dev/null"); print(su("df -k /data | tail -1").strip())
    else: su("rm -f /data/local/tmp/fill /data/local/tmp/fill2"); time.sleep(1)
def almost(kb):
    free = int(su("df -k /data | tail -1").split()[3]); su(f"fallocate -l {free-kb}K /data/local/tmp/fill"); print(su("df -k /data | tail -1").strip())
def recents():
    key("KEYCODE_APP_SWITCH"); time.sleep(3); tapxy(540, 1100); time.sleep(8)
def times(w): return su(f"grep -rho {w} {ROOT}/daily | wc -l").strip()
def fulldisk():
    fill(True)
    su(f"am start -W -a android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT sharedonfulldisk -n {APP}/org.anthorum.app.MainActivity"); time.sleep(4); tap("Add to today"); time.sleep(3); shot("full")
    key("KEYCODE_HOME"); time.sleep(4); su(f"am kill {APP}"); time.sleep(2); print("closed by Android", not pid()); fill(False); recents(); shot("afterfull"); show("after full", 14)
    if find("Add to today", tries=2): print("the share came back"); tap("Add to today"); time.sleep(4)
    print("sharedonfulldisk times:", times("sharedonfulldisk"))
def sdtwostarts():
    # The folder refuses, the app's own storage does not: as with a vault on a card.
    f = su(f"grep -rl offline {ROOT}/daily").split()[0]; d = f.rsplit("/", 1)[0]; o = su(f"stat -c %u:%g {d}").strip(); su(f"chown root:root {d} {f}; chmod 555 {d}; chmod 444 {f}")
    for w in ("thirdkept", "fourthkept"):
        tap("^Journal", tries=3); e = edits(); b = e[0][1]; tapxy((b[0]+b[2])//2, b[1]+60); key("KEYCODE_MOVE_END"); typ(" "+w); time.sleep(5); print(w, "in the file", times(w)); su(f"kill -9 {pid()}"); time.sleep(1); start(); time.sleep(5); t = str(nodes()); print("  after the start:", "thirdkept" in t, "fourthkept" in t); shot("sd-"+w)
    su(f"chown {o} {d} {f}; chmod 700 {d}; chmod 600 {f}"); stop(); start(); time.sleep(8); t = str(nodes()); print("folder writes again:", "thirdkept" in t, "fourthkept" in t, "in the file", times("thirdkept"), times("fourthkept")); show("kept", 14); shot("sd-end")
def life():
    print("opened", openpage("Packing", "acking list")); time.sleep(2)
    su("settings put system accelerometer_rotation 0; settings put system user_rotation 1"); time.sleep(4); shot("rotated"); print("rotated", len(nodes()), "nodes"); su("settings put system user_rotation 0"); time.sleep(3)
    key("KEYCODE_HOME"); time.sleep(5); su(f"am kill {APP}"); time.sleep(2); print("closed", not pid()); start(); show("back", 12); shot("back")
def preview():
    print("opened", openpage("Packing", "acking list")); time.sleep(2); tap("Read or edit"); time.sleep(1)
    if find("Preview", tries=2): tap("Preview"); time.sleep(12); show("preview", 20); shot("preview")
def keepboth():
    # The same line on both sides: the question, one tap, Undo; then the differences.
    f = "notes/packing-list.typ"; hist = lambda w: su(f"grep -rl {w} {ROOT}/.anthorum --include=* | grep -v conflicts/ | head -3").split()
    for r, (a, b) in enumerate((("SAMELINEPHONE", "SAMELINESERVER"), ("SAMELINEPHTWO", "SAMELINESRVTWO"))):
        net(False); print("opened", openpage("Packing", "acking list")); time.sleep(2); e = editmode(); b0 = e[-1][1]; tapxy((b0[0]+b0[2])//2, b0[3]-15); key("KEYCODE_MOVE_END"); typ(" "+a); time.sleep(5)
        p = Path("/tmp/dav/vault/"+f); l = p.read_text().rstrip("\n").split("\n"); l[-1] += " "+b; p.write_text("\n".join(l)+"\n"); net(True)
        wait("the same line asks", lambda: "SAMELINE" in su(f"cat {ROOT}/.anthorum/conflicts/*"), 200); shot(f"conflict{r}"); print("phone text kept", a in phone(f), "server text kept", b in server(f))
        tap("conflicts? needs? review", tries=20); time.sleep(3); show("sync page", 30); shot(f"syncpage{r}")
        if find("Both copies changed|packing-list|Packing list", tries=3): tap("Both copies changed|packing-list|Packing list"); time.sleep(3); show("question", 40); shot(f"question{r}")
        if r == 0:
            h = find("^Keep the one"); print("QUESTION first button", h and h[0]); tap("^Keep the one"); shot("undo-offered"); tapxy(930, 2240); shot("undone")  # the message stays 4 s, reading the screen takes longer
            one, two = (a, b) if h and "this device" in h[0] else (b, a)
            time.sleep(3); print("QUESTION kept", one, "| in Older versions", bool(hist(one)), "| other", bool(hist(two)))
            wait("Undo brings the other copy back here and on the server", lambda: two in phone(f) and two in server(f), 90); print("QUESTION after Undo: phone", a in phone(f), b in phone(f), "server", a in server(f), b in server(f), "first in Older versions", bool(hist(one)))
            key("KEYCODE_BACK"); time.sleep(2); key("KEYCODE_BACK"); time.sleep(2); start()
        else:
            tap("Show the"); time.sleep(2); show("differences", 40); shot("differences")
            if find("Keep everything from both", tries=2): tap("Keep everything from both"); time.sleep(1); shot("everything")
            show("before save", 40); tap("^Save|^Keep these|^Use"); time.sleep(3); show("after save", 30)
            wait("both lines stay", lambda: all(x in server(f) and x in phone(f) for x in (a, b)), 90); print(server(f)[-300:])
def heavy():
    p = Path("/tmp/dav/vault/notes/endless.typ"); p.write_text(head.replace("long-board", "endless").replace("Long board", "Endless page") + "#let n = 0\n#while true { n += 1; [word ] }\n"); wait("the endless page arrives", lambda: "while true" in phone("notes/endless.typ"), 200)
    print("opened", openpage("Endless", "Endless page")); time.sleep(3); tap("Read or edit"); tap("Preview"); time.sleep(5); show("endless", 20); time.sleep(65); show("endless later", 20); shot("endless")
def camera():
    tap("^Back", tries=2)
    su(f"pm grant {APP} android.permission.CAMERA"); tap("^More"); time.sleep(1); show("more", 40); shot("more")
def end():
    print("words in conflicts and kept text:", su(f"grep -rnoE '(first|second|third|fourth)kept|SAMELINE[A-Z]+|PHONEEDIT[0-9]|SERVEREDIT|switchword[0-9]' {ROOT}/.anthorum/conflicts {D}/no_backup {D}/files --include=* 2>/dev/null | grep -v local-history | cut -c60-300 | sort -u | head -40"))
    time.sleep(30); a = files(ROOT); bad = [p for p in a if (Path("/tmp/dav/vault")/p).exists() and hashlib.sha256((Path("/tmp/dav/vault")/p).read_bytes()).hexdigest() != a[p]]
    print("phone and server differ in", bad); print("only on the phone", [p for p in a if not (Path("/tmp/dav/vault")/p).exists()][:20]); print("conflicts", su(f"ls {ROOT}/.anthorum/conflicts")); shot("end"); crashes()
    print(su("logcat -d -s flutter | grep -iE 'exception|error' | tail -15"))
def fresh():
    # The new version alone on a phone that never had it: first start, type, start again.
    global ROOT
    print(subprocess.run(["adb", "uninstall", APP], capture_output=True, text=True).stdout.strip()); install("CAND"); su("logcat -b crash -c; settings put secure show_ime_with_hard_keyboard 1"); start(); show("first start", 40); shot("fresh1")
    tap("Start writing"); time.sleep(8); show("after start writing", 40); shot("fresh2")
    if find("^Allow$|Don.t allow", tries=2): tap("Don.t allow"); time.sleep(2)
    if find("Not now", tries=2): tap("Not now")
    ROOT = json.loads(su(f"cat {su(f'find {D} -name vaults.json').split()[0]}"))["vaults"][0]["storage"]["path"]
    e = edits()
    if not e: tap("^Journal", tries=3); e = edits()
    if not e: print("FRESH NO FIELD"); show("no field", 40); return
    b = e[0][1]; tapxy((b[0]+b[2])//2, b[1]+60); time.sleep(2); k = ime(); print("FRESH keyboard", k); k and keys("hellohello"); time.sleep(4); print("FRESH typed", su(f"grep -rl hellohello {ROOT}/daily")); shot("fresh3")
    hide(); stop(); start(); shot("fresh4"); print("FRESH after a start", su(f"grep -rl hellohello {ROOT}/daily")); show("second start", 40); crashes()
PERSON = '#import "/_system/anthorum.typ" as anthorum\n\n#show: anthorum.note.with(\n  id: "ana-example",\n  title: "Ana Example",\n  kind: "person",\n  aliases: ("Annie",),\n  properties: (email: "ana@example.org"),\n)\n\n= Ana Example\n\nnickname:: Nanny\nnickname:: Nan\nbirthday:: 1 February 1990\n\nMet at the harbour.\n\ntax number:: 123 456 789\n'
def symbols(w):
    # Keys of the on-screen keyboard's page of signs.
    su("input tap 85 2210"); time.sleep(1); shot("signs")
    for c in w: su("input tap %d %d" % {":": (547, 2050)}[c]); time.sleep(.4)
    su("input tap 85 2210"); time.sleep(1)
def details():
    f = "notes/ana-example.typ"; Path("/tmp/dav/vault/"+f).write_text(PERSON); wait("the person page arrives", lambda: "Nanny" in phone(f), 240); body = lambda: phone(f)
    su("settings put secure show_ime_with_hard_keyboard 1"); print("opened", openpage("Ana Example", "na Example")); time.sleep(4); show("person page", 50); shot("person")
    if find(r"^Details \(", tries=3): tap(r"^Details \("); time.sleep(1)
    show("details open", 60); shot("details")
    if find("Copy", tries=2): tap("Copy"); time.sleep(1); shot("copied")
    tap("Add detail", tries=4); time.sleep(2); show("edit details", 40); shot("editdetails"); e = edits()
    if e:
        print("FIELDS", [x[0] for x in e]); b = e[-1][1]; tapxy((b[0]+b[2])//2, b[3]-20); key("KEYCODE_MOVE_END"); print("keyboard in the dialog", ime()); shot("dialogkeys"); hide(); shot("dialognokeys")
        t = e[-1][0]; print("DIALOG TEXT", repr(t)); tap("^Save", tries=3); time.sleep(4); print("after Save without a change, same file:", body() == PERSON); print(body()[-420:])
    # A value typed in the dialog
    if not find("Add detail", tries=2): tap(r"^Details \(", tries=3)
    tap("Add detail", tries=4); time.sleep(2); e = edits()
    if e: b = e[-1][1]; tapxy((b[0]+b[2])//2, b[3]-20); key("KEYCODE_MOVE_END"); key("KEYCODE_ENTER"); su("input text 'nickname::%sNannette'"); time.sleep(1); shot("dialogtyped"); hide(); tap("^Save", tries=3); time.sleep(5); print("NICKNAMES after a third one:", re.findall(r"nick.*", body())); print(body()[:900]); show("details after", 60); shot("detailsafter")
    # The list of names after ::
    e = editmode(); print("editors", len(e)); b = e[-1][1]; tapxy(b[0]+60, min(b[3]-20, 1500)); time.sleep(1); print("keyboard", ime()); key("KEYCODE_MOVE_END"); key("KEYCODE_ENTER"); time.sleep(1); show("before", 20)
    keys("hello"); symbols("::"); time.sleep(3); show("after hello::", 50); shot("names"); print("FILE after ::", repr(body()[-160:])); typ(" kettle"); time.sleep(4); print("FILE", repr(body()[-160:]))
    key("KEYCODE_ENTER"); keys("he"); time.sleep(2); keys("l"); symbols("::"); time.sleep(2); shot("names2"); h = find("ickname|irthday|ax number", tries=3, last=True); print("NAME offered", h)
    if h: b = h[1]; tapxy((b[0]+b[2])//2, (b[1]+b[3])//2); time.sleep(3); shot("named"); print("FILE after a name was picked", repr(body()[-200:]))
def vaults():
    # An own, a shared and a closed vault: the list and the page of each.
    base = str(Path(ROOT).parent); sh("push", "tool/emu/vaults.tgz", "/data/local/tmp/v.tgz"); stop(); o = su(f"stat -c %u:%g {ROOT}").strip(); su(f"cd {base} && tar xzf /data/local/tmp/v.tgz && chown -R {o} trip recipes && restorecon -R trip recipes")
    j = json.loads(su(f"cat {V}")); own = j["vaults"][0]
    now = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time()-7200))
    j["vaults"] += [{"id": "trip", "name": "Bergen with Oskar, spring 2027", "storage": {"kind": "app-local", "path": base+"/trip"}, "peers": [{"nodeId": "a"*64, "name": "Galaxy of Oskar", "pairedAt": now, "lastSyncAt": now}]}, {"id": "recipes", "name": "Recipes", "storage": {"kind": "app-local", "path": base+"/recipes"}}]
    Path("/tmp/v.json").write_text(json.dumps(j)); sh("push", "/tmp/v.json", "/data/local/tmp/v.json"); su(f"cp /data/local/tmp/v.json {V}; chown {o} {V}; restorecon {V}"); start()
    def sheet(): (tap("Tab 4 of 4", tries=3) or tap("^More", tries=5)); time.sleep(1); tap("^Vaults|^Vault", tries=5); time.sleep(2)
    def page(tag, rx):
        sheet(); show(tag+" list", 30); shot(tag+"-list"); tap(rx, tries=5); time.sleep(3); show(tag+" page", 60); shot(tag+"-page"); su("input swipe 500 1900 500 700 400"); time.sleep(1); show(tag+" page, lower", 60); shot(tag+"-low")
    page("own", re.escape(own["name"])+".*Open now")
    if tap("Files and sync", tries=3): time.sleep(2); shot("own-files"); key("KEYCODE_BACK")
    if tap("^Backup", tries=3): time.sleep(2); shot("own-backup"); key("KEYCODE_BACK")
    stop(); start(); page("closed", "^Recipes"); su("input swipe 500 700 500 1900 400"); tap("^Open", tries=3); time.sleep(6); show("Recipes opened", 14); shot("closed-opened"); print("ACTIVE", json.loads(su(f"cat {V}")).get("active") or [k for k in json.loads(su(f"cat {V}")) if "ctive" in k])
    page("shared", "^Bergen"); su("input swipe 500 700 500 1900 400"); tap("^Open", tries=3); time.sleep(6); page("sharedopen", "^Bergen.*Open now")
    tap("End|Leave|Delete for", tries=3); time.sleep(2); show("end question", 30); shot("shared-end"); tap("^Cancel|^Keep it|^Not now", tries=3); time.sleep(1); shot("shared-kept")
    if tap("Take off this list", tries=3): time.sleep(2); shot("off-question"); tap("^Disconnect", tries=3); time.sleep(6); show("after it was taken off", 20); shot("off"); print("files stay:", su(f"ls {base}/trip/notes | wc -l").strip())
for f in ["old_setup", "update", *[s for s in os.environ["STEPS"].split(",") if s != "OLDFULL"]]: step(globals()[f])
