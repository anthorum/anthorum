#!/usr/bin/env python3
# Feature: p2p
"""Two paired emulators sync over Bluetooth with every network off.

    python3 tool/bluetooth_two_phones.py <debug.apk> <serial> <serial>

For CI (.github/workflows/bluetooth.yml): emulators on one computer hear each
other over a made-up radio, so this checks the steps, not the speed or the
range. The app in the APK is integration_test/device/bluetooth_phone.dart, with
the real tunnel, sync and Android code.
"""
import base64
import json
import re
import shlex
import subprocess
import sys
import time

APP = "org.anthorum.app.profiletest"
HOME = f"/data/data/{APP}/files/trial"
LARGE = 2 * 1024 * 1024


class Phone:
    def __init__(self, serial):
        self.serial = serial

    def adb(self, *args, check=True):
        done = subprocess.run(["adb", "-s", self.serial, *args], capture_output=True, timeout=120)
        if check and done.returncode:
            raise RuntimeError(f"{self.serial} {args}: {done.stdout!r}{done.stderr!r}")
        return done.stdout.decode(errors="replace")

    def shell(self, command, check=True):
        return self.adb("shell", command, check=check)

    def inside(self, command, check=True):
        """Runs [command] as the app, in its folder."""
        return self.shell(f"run-as {APP} sh -c {shlex.quote(f'cd {HOME} && {command}')}", check)

    def install(self, apk):
        self.adb("install", "-r", "-t", apk)
        for name in ("SCAN", "CONNECT", "ADVERTISE"):
            self.shell(f"pm grant {APP} android.permission.BLUETOOTH_{name}")
        self.shell("svc power stayon true; svc bluetooth enable; input keyevent 82")
        self.open()

    def open(self):
        self.shell(f"am start -W -n {APP}/org.anthorum.app.MainActivity")

    def state(self):
        try:
            return json.loads(self.inside("cat state", check=False))
        except ValueError:
            return {}

    def order(self, *words, seconds=60):
        text = base64.b64encode(json.dumps(words).encode()).decode()
        self.inside(f"rm -f answer; echo {text} | base64 -d > order.new && mv order.new order")
        end = time.time() + seconds
        while time.time() < end:
            answer = self.inside("cat answer", check=False)
            if answer.startswith('"'):
                answer = json.loads(answer)
                if answer.startswith("fault"):
                    raise AssertionError(f"{self.serial} {words[0]}: {answer}")
                return answer
            time.sleep(0.5)
        raise AssertionError(f"{self.serial} {words[0]}: no answer")

    def network(self, on):
        word = "enable" if on else "disable"
        self.shell(f"svc wifi {word}; svc data {word}")

    def tap(self, *labels, seconds=60):
        end = time.time() + seconds
        while time.time() < end:
            self.shell("uiautomator dump /sdcard/ui.xml", check=False)
            screen = self.shell("cat /sdcard/ui.xml", check=False)
            for label in labels:
                found = re.search(rf'text="{label}"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', screen)
                if found:
                    x1, y1, x2, y2 = map(int, found.groups())
                    self.shell(f"input tap {(x1 + x2) // 2} {(y1 + y2) // 2}")
                    return
            time.sleep(1)
        raise AssertionError(f"{self.serial}: no button {labels}")


def until(what, seconds, ready, *phones):
    begin = time.time()
    while time.time() - begin < seconds:
        states = [phone.state() for phone in phones]
        if all(states) and ready(*states):
            print(f"ok  {what} ({time.time() - begin:.0f} s)", flush=True)
            return states
        time.sleep(1)
    raise AssertionError(f"{what}: not after {seconds} s\n" + "\n".join(json.dumps(phone.state()) for phone in phones))


def direct_way(open_):
    """Closed, as on a Wi-Fi that keeps its devices apart: no UDP leaves this
    computer but DNS, so only a relay (TCP) joins the two."""
    for port in ("--dport", "--sport"):
        rule = ["OUTPUT", "-p", "udp", port, "53", "-j", "ACCEPT"]
        subprocess.run(["sudo", "iptables", "-D" if open_ else "-A", *rule], check=True)
    subprocess.run(["sudo", "iptables", "-D" if open_ else "-A", "OUTPUT", "-p", "udp", "-j", "DROP"], check=True)


def both_have(path, text):
    return lambda a, b: a["notes"].get(path) == text and b["notes"].get(path) == text


def trial(apk, one, two):
    both = (one, two)
    for phone in both:
        phone.install(apk)
    until("both tunnels run", 120, lambda a, b: a["self"] and b["self"], *both)
    print("no direct way between the two", flush=True)
    direct_way(False)
    two.order("pair", one.order("code"), seconds=120)
    one.order("write", "notes/trial-net.typ", "Written with a network")
    until("paired, and synced over the network", 120, both_have("notes/trial-net.typ", "Written with a network"), *both)

    # A code carries addresses; after a restart the two must find each other
    # without one: twice over the relay, then twice with a direct way.
    print("both apps close and open again", flush=True)
    for round in range(4):
        if round == 2:
            direct_way(True)
        for phone in both:
            phone.shell(f"am force-stop {APP}")
            phone.inside("rm -f state", check=False)
        for phone in both:
            phone.open()
        states = until("they found each other again", 120, lambda a, b: a["metAfter"] and b["metAfter"], *both)
        print("ms to connect", [state["metAfter"] for state in states], [state["route"] for state in states], flush=True)
        if round < 2:
            assert {state["route"] for state in states} == {"relay"}, "the direct way was open"
        text = f"After restart {round}"
        two.order("write", "notes/trial-again.typ", text)
        until("synced after the restart", 120, both_have("notes/trial-again.typ", text), *both)

    # Android tells only the app, not the native node, that the network is
    # another one (MainActivity.kt, followNetwork).
    for name, moves in (("Wi-Fi to mobile data", ("svc wifi disable",)), ("back to Wi-Fi", ("svc wifi enable", "svc data disable"))):
        for phone in both:
            for move in moves:
                phone.shell(move)
        time.sleep(5)
        two.order("write", "notes/trial-moved.typ", name)
        until(f"synced after {name}", 90, both_have("notes/trial-moved.typ", name), *both)
    for phone in both:
        phone.network(True)

    for phone in both:
        phone.network(False)
        phone.order("bluetooth", "on")
    until("Bluetooth link with no network", 240, lambda a, b: a["link"] and b["link"], *both)
    one.order("write", "notes/trial-one.typ", "Typed on the first phone")
    two.order("write", "notes/trial-two.typ", "Typed on the second phone")
    until("text of both phones went over", 180, lambda a, b: both_have("notes/trial-one.typ", "Typed on the first phone")(a, b)
          and both_have("notes/trial-two.typ", "Typed on the second phone")(a, b), *both)
    states = [phone.state() for phone in both]
    assert "bluetooth" in [state["route"] for state in states], states
    print("speeds", [state["speed"] for state in states])

    print("one phone goes away in the middle; both type", flush=True)
    two.shell(f"am force-stop {APP}")
    one.order("write", "notes/trial-one.typ", "Changed while the other was away")
    until("the link ended", 90, lambda a: not a["link"], one)
    two.open()
    until("it is back by itself", 240, both_have("notes/trial-one.typ", "Changed while the other was away"), *both)

    print("the same page changed on both", flush=True)
    for phone in both:
        phone.shell("svc bluetooth disable")
    until("no link", 60, lambda a, b: not a["link"] and not b["link"], *both)
    one.order("write", "notes/trial-both.typ", "Mine, from the first")
    two.order("write", "notes/trial-both.typ", "Mine, from the second")
    for phone in both:
        phone.shell("svc bluetooth enable")
    until("it asks, and both texts are kept", 240, lambda a, b: "notes/trial-both.typ" in a["conflicts"] + b["conflicts"]
          and {a["notes"]["notes/trial-both.typ"], b["notes"]["notes/trial-both.typ"]}
          == {"Mine, from the first", "Mine, from the second"}, *both)

    print("a large file waits for the faster kind", flush=True)
    one.order("file", "assets/trial.bin", str(LARGE))
    one.order("write", "notes/trial-after.typ", "Text passes the large file")
    until("text passed it", 180, both_have("notes/trial-after.typ", "Text passes the large file"), *both)
    assert "assets/trial.bin" not in two.state()["files"], "a large file went over Low Energy"
    one.order("faster")
    one.tap("Allow", "ALLOW", "Yes")
    until("classic Bluetooth", 180, lambda a, b: a["link"] == b["link"] == "classic", *both)
    until("the large file went over", 240, lambda a, b: b["files"].get("assets/trial.bin") == LARGE, *both)
    print("speeds", [phone.state()["speed"] for phone in both])

    for phone in both:
        phone.network(True)
    one.order("write", "notes/trial-end.typ", "The network is back")
    until("sync goes on when the network is back", 180, both_have("notes/trial-end.typ", "The network is back"), *both)


def main():
    apk, *serials = sys.argv[1:]
    phones = [Phone(serial) for serial in serials]
    try:
        trial(apk, *phones)
    finally:
        for phone in phones:
            print(f"--- {phone.serial}\n{json.dumps(phone.state())[:3000]}")
            log = phone.adb("logcat", "-d", "-v", "time", check=False)
            wanted = re.compile(r"Bluetooth(Sync|Radio|Link)?\(|AnthorumBluetooth|AndroidRuntime|Fatal|Abort message|flutter *\(|HCI.*[Tt]imeout")
            print("\n".join(line[:220] for line in log.splitlines() if wanted.search(line))[-14000:])
    print("passed")


if __name__ == "__main__":
    main()
