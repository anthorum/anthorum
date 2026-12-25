# AnthorumLog

> **Work in progress (0.1.0).** It compiles for ESP32 and ESP8266 and its tests pass on a computer, but it has not been tried on a real board yet. Expect changes, and please report what you find.

Send sensor readings from an ESP32 or ESP8266 to your own [Anthorum](https://anthorum.org) notes. A few lines in a sketch, a small program on a computer at home, and each device gets a page with its latest values, today's range and the last readings. No cloud and no account.

```cpp
#include <WiFi.h>
#include <AnthorumLog.h>

AnthorumLog logbook("http://192.168.1.20:8765", "plant-1", "the key");

void loop() {
  logbook.add("soil", analogRead(34));
  logbook.add("temp", 21.5);
  logbook.send();
  delay(60000);
}
```

## Set up

1. On a computer that stays on, get `tool/readings_worker.py` from the [Anthorum repository](https://github.com/anthorum/anthorum) (Python 3.11 or newer, nothing to install) and add your device:

   ```
   python3 tool/readings_worker.py add ~/Documents/Anthorum/Readings plant-1 --name "Plant reminder"
   python3 tool/readings_worker.py serve ~/Documents/Anthorum/Readings
   ```

   `add` prints the device's key once.
2. In the sketch, give `AnthorumLog` the computer's address, the device id and the key. Connect to Wi-Fi as usual.
3. In Anthorum, connect the folder: Settings > Extensions > News desk > Add bot vault.

The example `PlantReminder` is a whole sketch.

## The four calls

| Call | Does |
|---|---|
| `add(name, value)` | Adds a number under a name: lowercase letters, digits and `_`, a letter first, 24 at most. Up to 8 values in one reading. `add(name, value, decimals)` sets the decimals of a fraction (2 by default). Returns `false` for a bad name, a ninth value or a number that is not finite or longer than 31 characters |
| `send()` | Sends the values added since the last send and forgets them. `true` when the worker took them |
| `lastStatus()` | `204` taken, `401` wrong key, `429` too soon (5 seconds between readings), below zero no connection, `0` nothing to send |
| `setTimeout(ms)` | How long to wait for the worker (5000 by default) |

## Good to know

- The board has no clock. The worker notes the time when a reading arrives.
- Readings sent while the computer is off are lost.
- It speaks plain HTTP on your home network. Do not open the worker's port to the internet.
- It uses 512 bytes for the reading and does not use `String` for it.

The whole contract: [docs/modules/workers/readings.md](https://github.com/anthorum/anthorum/blob/main/docs/modules/workers/readings.md).

## Licence

MIT.
