"""Every device, key and reading here is made up."""
import json
import shutil
import subprocess
import threading
import urllib.error
import urllib.request
from datetime import datetime, timedelta, timezone
from http.server import ThreadingHTTPServer
from pathlib import Path

import pytest
import readings_worker as readings

NOW = datetime(2026, 12, 24, 12, 0, tzinfo=timezone.utc)
LIBRARY = Path(__file__).resolve().parent.parent / "arduino" / "AnthorumLog"


def vault(tmp_path):
    folder = tmp_path / "Readings"
    key = readings.add(folder, "plant-1", "Plant reminder")
    return folder, readings.config_of(folder), key


def body(key, values, device="plant-1"):
    return json.dumps({"device": device, "key": key, "values": values}).encode()


def test_add_makes_the_vault_and_keeps_only_a_hash_of_the_key(tmp_path):
    folder, config, key = vault(tmp_path)
    assert json.loads((folder / "bot-vault.json").read_text()) == {"schema": 1, "bot": "readings"}
    assert key not in (folder / readings.CONFIG).read_text()
    assert config["devices"]["plant-1"]["name"] == "Plant reminder"
    with pytest.raises(SystemExit):
        readings.add(folder, "plant-1")
    with pytest.raises(SystemExit):
        readings.add(folder, "Bad Name")


def test_a_folder_that_is_not_ours_is_refused(tmp_path):
    (tmp_path / "notes").mkdir()
    (tmp_path / "notes" / "mine.typ").write_text("mine")
    with pytest.raises(SystemExit):
        readings.add(tmp_path, "plant-1")
    with pytest.raises(SystemExit):
        readings.config_of(tmp_path)
    assert (tmp_path / "notes" / "mine.typ").read_text() == "mine"


def test_a_reading_is_stored_and_shown_on_the_device_page(tmp_path):
    folder, config, key = vault(tmp_path)
    last = {}
    readings.take(folder, config, body(key, {"soil": 2900, "temp": 20.5}), NOW - timedelta(hours=1), last)
    readings.take(folder, config, body(key, {"soil": 2400}), NOW, last)
    rows = (folder / "data" / "plant-1" / "2026-12.csv").read_text().splitlines()
    assert rows == ["time,name,value", "2026-12-24T11:00:00Z,soil,2900", "2026-12-24T11:00:00Z,temp,20.5",
                    "2026-12-24T12:00:00Z,soil,2400"]
    page = (folder / "devices" / "device-plant-1.typ").read_text()
    assert page.startswith('#import "/_system/tylog.typ" as tylog')
    assert 'id: "device-plant-1"' in page and '"owner": "readings"' in page
    assert '"last_seen": "2026-12-24T12:00:00Z"' in page
    assert "[soil], [2400], [2026\\-12\\-24 12:00]" in page  # latest
    assert "[soil], [2400], [2650], [2900], [2]" in page  # today: lowest, average, highest, count
    assert key not in page


@pytest.mark.parametrize("change, status", [
    (lambda r: r.update(key="wrong"), 401),
    (lambda r: r.update(device="other"), 401),
    (lambda r: r.pop("key"), 401),
    (lambda r: r.update(values={}), 400),
    (lambda r: r.update(values={"Soil": 1}), 400),
    (lambda r: r.update(values={"soil": "wet"}), 400),
    (lambda r: r.update(values={"soil": True}), 400),
    (lambda r: r.update(values={f"v{i}": i for i in range(9)}), 400),
    (lambda r: r.update(values={"x": 1, "note": "y" * 3000}), 413),
])
def test_a_bad_reading_is_refused_and_leaves_no_file(tmp_path, change, status):
    folder, config, key = vault(tmp_path)
    reading = {"device": "plant-1", "key": key, "values": {"soil": 1}}
    change(reading)
    with pytest.raises(readings.Refused) as refused:
        readings.take(folder, config, json.dumps(reading).encode(), NOW, {})
    assert refused.value.status == status
    assert not (folder / "data").exists() and not (folder / "devices").exists()


def test_not_json_and_infinity_are_refused(tmp_path):
    folder, config, key = vault(tmp_path)
    for bad in (b"soil=1", b"[1]", body(key, {"soil": 1}).replace(b"1}", b"Infinity}")):
        with pytest.raises(readings.Refused) as refused:
            readings.take(folder, config, bad, NOW, {})
        assert refused.value.status == 400


def test_readings_closer_than_five_seconds_are_refused(tmp_path):
    folder, config, key = vault(tmp_path)
    last = {}
    readings.take(folder, config, body(key, {"soil": 1}), NOW, last)
    with pytest.raises(readings.Refused) as refused:
        readings.take(folder, config, body(key, {"soil": 2}), NOW + timedelta(seconds=2), last)
    assert refused.value.status == 429
    readings.take(folder, config, body(key, {"soil": 3}), NOW + timedelta(seconds=6), last)
    assert len((folder / "data" / "plant-1" / "2026-12.csv").read_text().splitlines()) == 3


def test_a_name_with_typst_signs_stays_text(tmp_path):
    folder = tmp_path / "Readings"
    key = readings.add(folder, "d1", 'Pump #1 "north" *bold*')
    readings.take(folder, readings.config_of(folder), body(key, {"flow": 1.25}, "d1"), NOW, {})
    page = (folder / "devices" / "device-d1.typ").read_text()
    assert 'title: "Pump #1 \\"north\\" *bold*"' in page
    assert "= Pump \\#1 \\\"north\\\" \\*bold\\*" in page


def test_the_page_shows_only_the_last_readings_and_skips_broken_lines(tmp_path):
    folder, config, key = vault(tmp_path)
    last = {}
    for minute in range(30):
        readings.take(folder, config, body(key, {"soil": minute}), NOW + timedelta(minutes=minute), last)
    with (folder / "data" / "plant-1" / "2026-12.csv").open("a") as file:
        file.write("broken line\n")
    readings.take(folder, config, body(key, {"soil": 99}), NOW + timedelta(minutes=31), last)
    page = (folder / "devices" / "device-plant-1.typ").read_text()
    shown = page.split("== Last readings")[1]
    assert shown.count("[soil]") == readings.SHOWN
    assert "[99]" in shown and "[5]," not in shown


def test_over_http_a_reading_is_taken_and_a_wrong_key_is_not(tmp_path):
    folder, config, key = vault(tmp_path)
    server = ThreadingHTTPServer(("127.0.0.1", 0), readings.handler_for(folder, config))
    threading.Thread(target=server.serve_forever, daemon=True).start()
    address = f"http://127.0.0.1:{server.server_port}/readings"

    def post(data, path=address):
        try:
            with urllib.request.urlopen(urllib.request.Request(path, data=data, method="POST"), timeout=5) as answer:
                return answer.status
        except urllib.error.HTTPError as error:
            return error.code

    try:
        assert post(body(key, {"soil": 2400})) == 204
        assert post(body("wrong", {"soil": 2400})) == 401
        assert post(body(key, {"soil": 2400})) == 429
        assert post(b"x" * 5000) == 413
        assert post(body(key, {"soil": 1}), address.replace("/readings", "/other")) == 404
    finally:
        server.shutdown()
    assert (folder / "devices" / "device-plant-1.typ").exists()


@pytest.mark.skipif(shutil.which("g++") is None, reason="needs a C++ compiler")
def test_what_the_arduino_library_builds_is_what_the_worker_takes(tmp_path):
    def run(name, sources, flags=()):
        program = tmp_path / name
        subprocess.run(["g++", "-std=c++11", "-Wall", "-Wextra", "-Werror", *flags, "-o", str(program),
                        *(str(LIBRARY / s) for s in sources)], check=True)
        lines = subprocess.run([str(program)], check=True, capture_output=True, text=True).stdout.splitlines()
        return dict(line.split("\t", 1) for line in lines)

    out = run("body", ["test/body_test.cpp", "src/AnthorumLogBody.cpp"])
    assert out["empty"] == out["cleared"] == out["quoted"] == out["bigtext"] == "(none)"
    assert out["adds"] == "1110000" and out["taken"] == "8" and out["big"] == "0"
    assert json.loads(out["three"])["values"] == {"soil": 2400, "temp": 21.46, "level": -0.5}
    assert json.loads(out["reopened"])["values"]["after"] == 7
    assert json.loads(out["again"])["values"] == {"again": 1}
    # A number of 41 digits is refused, not cut to another one; millis() is an unsigned long.
    taken, wide = out["wide"].split("\t")
    assert taken == "01" and json.loads(wide)["values"] == {"uptime": 4294967295}
    assert len(json.loads(out["full"])["values"]) == readings.MOST_VALUES
    fit, length, end = out["tight"].split("\t")
    assert int(fit) >= 1 and int(length) < 512 and end == "closed"

    # The library's own text goes through the worker's door.
    folder = tmp_path / "Readings"
    key = readings.add(folder, "plant-1")
    sent = out["three"].replace('"key":"KEY"', f'"key":"{key}"').encode()
    readings.take(folder, readings.config_of(folder), sent, NOW, {})
    assert "2026-12-24T12:00:00Z,temp,21.46" in (folder / "data" / "plant-1" / "2026-12.csv").read_text()

    out = run("send", ["test/send_test.cpp", "src/AnthorumLog.cpp", "src/AnthorumLogBody.cpp"],
              ["-DESP32", f"-I{LIBRARY / 'test' / 'stubs'}"])
    assert out["nothing"] == "0\t0"
    status, code, address, text = out["taken"].split("\t")
    assert (status, code, address) == ("1", "204", "http://192.168.1.20:8765/readings")
    assert json.loads(text)["values"] == {"soil": 2400}
    assert out["refused"].startswith("0\t401\t") and "soil" not in out["refused"]


def test_the_two_registry_files_name_the_same_version():
    properties = dict(line.split("=", 1) for line in (LIBRARY / "library.properties").read_text().splitlines())
    assert json.loads((LIBRARY / "library.json").read_text())["version"] == properties["version"]


def test_odd_input_and_a_clock_set_back(tmp_path):
    folder = tmp_path / "readings"
    key = readings.add(folder, "plant-1")
    config = readings.config_of(folder)
    now = datetime(2026, 12, 24, 12, tzinfo=timezone.utc)

    def body(value="1", word=key):
        return f'{{"device": "plant-1", "key": "{word}", "values": {{"a": {value}}}}}'.encode()

    for bad, status in ((body("1" + "0" * 400), 400), (body(word="\\ud800"), 401)):
        with pytest.raises(readings.Refused) as refused:
            readings.take(folder, config, bad, now, {})
        assert refused.value.status == status
    last = {}
    readings.take(folder, config, body(), now, last)
    with (folder / "data/plant-1/2026-12.csv").open("ab") as file:
        file.write(b"\xff\xfe\n")
    assert readings.take(folder, config, body(), now - timedelta(hours=1), last) == "plant-1"
