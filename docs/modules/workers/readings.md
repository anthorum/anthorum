# Readings contract, schema 1 (small boards → a vault of their own)

`tool/readings_worker.py` listens on the home network for readings from small boards (ESP32, ESP8266) and keeps one page per device in a vault of its own, which Anthorum connects read-only. The board side is the Arduino library [AnthorumLog](../../../arduino/AnthorumLog/README.md). Nothing leaves the home network, and there is no account.

```
python3 tool/readings_worker.py add ~/Documents/Anthorum/Readings plant-1 --name "Plant reminder"
python3 tool/readings_worker.py serve ~/Documents/Anthorum/Readings
python3 tool/readings_worker.py list ~/Documents/Anthorum/Readings
```

It needs Python 3.11 or newer and nothing else.

## Set up

1. `add` the first device. This makes the folder; it must be new or empty. It prints the device's key once: paste it into the sketch.
2. `serve` it on a computer that is on when the boards send. After another `add`, stop it and start it again.
3. Connect the folder in Anthorum on a computer: Settings > Extensions > News desk > Add bot vault (turn News desk on first).

The phone app can't connect a folder yet, so the pages are read on a computer.

## A reading

The board sends one request, `POST /readings`, with this text (2048 bytes at most):

```json
{"device": "plant-1", "key": "what add printed", "values": {"soil": 2400, "temp": 21.5}}
```

| Answer | Means |
|---|---|
| 204 | taken |
| 400 | not JSON, no values, more than 8 values, a bad name or something that is not a number |
| 401 | unknown device or wrong key (the same answer for both) |
| 413 | too long |
| 429 | less than 5 seconds since this device's last reading |

A value's name has lowercase letters, digits and `_`, a letter first, 24 at most. The board has no clock: the time of a reading is when the worker took it, in UTC.

## Files

| File | Written by | Holds |
|---|---|---|
| `bot-vault.json` | worker, once | `{"schema": 1, "bot": "readings"}` |
| `.anthorum/readings.json` | `add` | the devices: id, name and the SHA-256 of each key. The key itself is not kept |
| `data/<device>/<yyyy-mm>.csv` | worker | every reading: `time,name,value`, one file per month |
| `devices/device-<device>.typ` | worker, at every reading | the device's page |

The page is a `device` note: latest value of each name, today's lowest, average and highest, and the last 24 readings. Its properties, all written by the worker: `owner` (`readings`), `device`, `last_seen`. It is read-only in Anthorum, like every record of a vault of its own. There is no `items/` folder: a reading needs no decision, so nothing shows in Incoming.

## Safety

- The network is the home network. The worker speaks plain HTTP, so the key can be read by anyone on that network: do not open the port to the internet, and do not reuse the key.
- A key is 24 random characters, made by `add`, compared in constant time, and never written to a page or the log.
- A reading holds only names from a fixed alphabet and numbers, so nothing a board sends can become markup. A device's name, which you type, is written as plain text with every Typst sign escaped.
- The worker refuses a folder it did not make, and writes only inside it.

## Limits

- No chart yet: the page has tables, and the monthly CSV opens in any spreadsheet.
- A device that stops in the middle of sending is cut off after 15 seconds.
- One reading every 5 seconds per device at most. For faster signals, average on the board.
- A page is rewritten at every reading from that month's file; with one reading a minute that file has about 45,000 lines at the end of a month.
- Readings sent while the computer is off are lost: the library does not queue them.
- No HTTPS, no MQTT, no boards without Wi-Fi.

## Compared with (2026-12-24)

| Tool | What it does | Taken | Left |
|---|---|---|---|
| [ThingsBoard client SDK](https://github.com/thingsboard/thingsboard-client-sdk) (MIT) | Connects boards to the ThingsBoard platform over MQTT, or HTTP for telemetry only | A reading as one small JSON object of named numbers; one key per device | The platform and its server, MQTT, remote commands, firmware updates |
| [ESPHome](https://github.com/esphome/esphome) | Boards described in configuration files and controlled from a home automation system | Nothing in code. The idea that the board side stays a few lines | Its own firmware, the home automation server |

The Arduino Library Manager wants `library.properties` at the root of a repository and a tag per version ([its FAQ](https://github.com/arduino/library-registry/blob/main/FAQ.md)), so the library is published from a repository of its own; `arduino/AnthorumLog` here is where it is written and tested.
