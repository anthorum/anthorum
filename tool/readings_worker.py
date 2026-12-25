#!/usr/bin/env python3
"""Readings from small boards (ESP32, ESP8266) as notes in a vault of their own.

    python3 tool/readings_worker.py add READINGS DEVICE [--name NAME]
    python3 tool/readings_worker.py serve READINGS [--host 0.0.0.0] [--port 8765]
    python3 tool/readings_worker.py list READINGS

READINGS is a folder this script makes and owns; connect it in Anthorum with Settings > Extensions > News desk >
Add bot vault. `add` prints the device's key once; the board sends it with every reading. `serve` listens on the
home network for readings and keeps one page per device up to date. Contract: docs/modules/workers/readings.md.
The sketch side is the Arduino library in arduino/AnthorumLog.
"""
import argparse
import hashlib
import hmac
import json
import re
import secrets
import sys
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from threading import Lock

import vault_files
from typst_text import mark, string, strings

OWNER = "readings"
MANIFEST = "bot-vault.json"
CONFIG = ".anthorum/readings.json"  # sync leaves .anthorum alone: the keys' hashes stay on this machine

MOST_BYTES = 2048  # one reading
MOST_VALUES = 8  # values in one reading
SHORTEST = 5  # seconds between two readings of one device
SHOWN = 24  # rows of the page's last readings
DEVICE = re.compile(r"[a-z0-9][a-z0-9-]{0,31}")
VALUE = re.compile(r"[a-z][a-z0-9_]{0,23}")


class Refused(Exception):
    """A reading that is not taken, with the HTTP status that says why."""

    def __init__(self, status, why):
        super().__init__(why)
        self.status = status


_write = vault_files.write_text


def _json(path, data):
    vault_files.write_json(path, data, indent=1)


def _sha(text):
    return hashlib.sha256(text.encode("utf-8", "surrogatepass")).hexdigest()


def _iso(moment):
    return moment.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def config_of(folder):
    """Refuses a folder that is not this worker's own."""
    try:
        manifest = json.loads((folder / MANIFEST).read_text("utf-8"))
    except (OSError, ValueError):
        manifest = None
    if not isinstance(manifest, dict) or manifest.get("schema") != 1 or manifest.get("bot") != OWNER:
        raise SystemExit(f"{folder} is not a readings vault")
    config = json.loads((folder / CONFIG).read_text("utf-8"))
    if config.get("schema") != 1:
        raise SystemExit(f"{CONFIG} needs a newer readings worker")
    return config


def add(folder, device, name=None):
    """Adds a device and returns its key, which is shown once and kept only as a hash."""
    if not DEVICE.fullmatch(device):
        raise SystemExit("A device id has lowercase letters, digits and dashes, 32 at most")
    if (folder / MANIFEST).exists():
        config = config_of(folder)
    elif folder.exists() and any(p.name != ".DS_Store" for p in folder.iterdir()):
        raise SystemExit(f"{folder} is not empty and not a readings vault")
    else:
        config = {"schema": 1, "devices": {}}
        _json(folder / MANIFEST, {"schema": 1, "bot": OWNER})
    if device in config["devices"]:
        raise SystemExit(f"{device} is already there")
    key = secrets.token_urlsafe(18)
    config["devices"][device] = {"name": name or device, "key_sha256": _sha(key)}
    _json(folder / CONFIG, config)
    return key


def checked(config, body, now, last):
    """The (device, values) of one reading, or Refused. `last` maps a device to the time of its last reading."""
    if len(body) > MOST_BYTES:
        raise Refused(413, "too long")
    try:
        reading = json.loads(body)
    except ValueError:
        raise Refused(400, "not JSON") from None
    if not isinstance(reading, dict):
        raise Refused(400, "not an object")
    device, key, values = reading.get("device"), reading.get("key"), reading.get("values")
    known = config["devices"].get(device) if isinstance(device, str) else None
    # The same answer for an unknown device and a wrong key: a stranger learns nothing.
    wanted = known["key_sha256"] if known else _sha("")
    if not isinstance(key, str) or not hmac.compare_digest(_sha(key), wanted) or not known:
        raise Refused(401, "unknown device or wrong key")
    if not isinstance(values, dict) or not 1 <= len(values) <= MOST_VALUES:
        raise Refused(400, f"values: 1 to {MOST_VALUES} numbers by name")
    for name, value in values.items():
        if not VALUE.fullmatch(name):
            raise Refused(400, "a value's name has lowercase letters, digits and _, 24 at most")
        if isinstance(value, bool) or not isinstance(value, (int, float)) or not abs(value) <= sys.float_info.max:
            raise Refused(400, f"{name} is not a number")
    before = last.get(device)
    # A clock that was set back must not silence the device until it catches up.
    if before is not None and 0 <= (now - before).total_seconds() < SHORTEST:
        raise Refused(429, f"wait {SHORTEST} seconds between readings")
    return device, values


def _number(value):
    return f"{value + 0.0:.10g}"  # + 0.0 turns -0 into 0


def store(folder, device, values, now):
    """Appends the reading to the device's file of the month: time,name,value."""
    path = folder / "data" / device / f"{now:%Y-%m}.csv"
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("a", encoding="utf-8") as file:
        if file.tell() == 0:
            file.write("time,name,value\n")
        file.writelines(f"{_iso(now)},{name},{_number(value)}\n" for name, value in values.items())


def rows_of(folder, device, now):
    """This month's readings of a device: (time, name, value), oldest first. Broken lines are skipped."""
    path = folder / "data" / device / f"{now:%Y-%m}.csv"
    rows = []
    try:
        lines = path.read_text("utf-8", "replace").splitlines()[1:]
    except OSError:
        return rows
    for line in lines:
        parts = line.split(",")
        try:
            rows.append((parts[0], parts[1], float(parts[2])))
        except (IndexError, ValueError):
            continue
    return rows


def device_note(device, name, rows, now):
    """The page of one device: latest values, today's range and the last readings."""
    today = _iso(now)[:10]
    names = sorted({row[1] for row in rows})
    latest = {row[1]: row for row in rows}
    head = (f'#import "/_system/tylog.typ" as tylog\n\n#show: tylog.note.with(\n  id: {string("device-" + device)},\n'
            f"  title: {string(name)},\n  kind: \"device\",\n  date: {string(today)},\n"
            f"  tags: {strings(['readings'])},\n  aliases: (),\n  project: none,\n"
            f"  properties: (\"owner\": {string(OWNER)}, \"device\": {string(device)}, "
            f"\"last_seen\": {string(_iso(now))}, ),\n)\n\n= {mark(name)}\n\n")
    if not rows:
        return head + "No readings yet.\n"

    def table(columns, header, cells):
        return (f"#table(\n  columns: {columns},\n  {', '.join(f'[{mark(h)}]' for h in header)},\n"
                + "".join("  " + ", ".join(f"[{mark(c)}]" for c in row) + ",\n" for row in cells) + ")\n\n")

    text = head + "== Latest\n\n" + table(3, ["Value", "Reading", "When"], [
        [n, _number(latest[n][2]), latest[n][0][:16].replace("T", " ")] for n in names])
    ranges = []
    for n in names:
        day = [row[2] for row in rows if row[1] == n and row[0].startswith(today)]
        if day:
            ranges.append([n, _number(min(day)), _number(round(sum(day) / len(day), 3)), _number(max(day)), str(len(day))])
    if ranges:
        text += "== Today\n\n" + table(5, ["Value", "Lowest", "Average", "Highest", "Readings"], ranges)
    text += "== Last readings\n\n" + table(3, ["When", "Value", "Reading"], [
        [row[0][:16].replace("T", " "), row[1], _number(row[2])] for row in reversed(rows[-SHOWN:])])
    return text + "Times are UTC. All readings of a month are in this vault's `data` folder, one file per device.\n"


def take(folder, config, body, now, last):
    """One reading, start to end: check, store, rewrite the device's page."""
    device, values = checked(config, body, now, last)
    last[device] = now
    store(folder, device, values, now)
    _write(folder / "devices" / f"device-{device}.typ",
           device_note(device, config["devices"][device]["name"], rows_of(folder, device, now), now))
    return device


def handler_for(folder, config):
    lock, last = Lock(), {}

    class Handler(BaseHTTPRequestHandler):
        server_version = "AnthorumReadings/1"
        timeout = 15  # seconds: a board that stops in the middle of a request must not keep a thread

        def _answer(self, status, text=""):
            data = text.encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Connection", "close")
            self.end_headers()
            self.wfile.write(data)

        def do_POST(self):
            if self.path != "/readings":
                return self._answer(404, "not here\n")
            try:
                length = int(self.headers.get("Content-Length") or "")
            except ValueError:
                return self._answer(411, "Content-Length is needed\n")
            if not 0 < length <= MOST_BYTES:
                return self._answer(413, "too long\n")
            try:
                body = self.rfile.read(length)
            except TimeoutError:
                self.close_connection = True
                return
            try:
                with lock:
                    take(folder, config, body, datetime.now(timezone.utc), last)
            except Refused as refused:
                return self._answer(refused.status, f"{refused}\n")
            self._answer(204)

        def do_GET(self):
            self._answer(200 if self.path == "/" else 404, "Anthorum readings\n" if self.path == "/" else "not here\n")

        def log_message(self, format, *args):
            # The address and the status only: a body can hold a key.
            sys.stderr.write(f"{self.address_string()} {args[1] if len(args) > 1 else ''}\n")

    return Handler


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    commands = parser.add_subparsers(dest="command", required=True)
    one = commands.add_parser("add")
    one.add_argument("folder", type=Path)
    one.add_argument("device")
    one.add_argument("--name")
    one = commands.add_parser("serve")
    one.add_argument("folder", type=Path)
    one.add_argument("--host", default="0.0.0.0")
    one.add_argument("--port", type=int, default=8765)
    one = commands.add_parser("list")
    one.add_argument("folder", type=Path)
    args = parser.parse_args(argv)
    if args.command == "add":
        key = add(args.folder, args.device, args.name)
        print(f"Device {args.device} added. Its key, shown only now:\n\n  {key}\n\n"
              f'In the sketch: AnthorumLog logbook("http://<this computer>:8765", "{args.device}", "{key}");')
    elif args.command == "list":
        for device, one in config_of(args.folder)["devices"].items():
            print(f"{device}\t{one['name']}")
    else:
        config = config_of(args.folder)
        server = ThreadingHTTPServer((args.host, args.port), handler_for(args.folder, config))
        print(f"Listening on {args.host}:{args.port} for {len(config['devices'])} device(s). Stop with Ctrl+C.")
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
