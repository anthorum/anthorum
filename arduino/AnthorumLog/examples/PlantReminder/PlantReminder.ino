// Plant reminder: reads a soil moisture sensor once a minute, sends the
// reading to Anthorum and lights an LED when the soil is dry.
//
// Wiring (ESP32): sensor OUT to GPIO 34, LED with a 220 ohm resistor to
// GPIO 25. Pin numbers differ between boards.
//
// On the computer, once:
//   python3 tool/readings_worker.py add ~/Documents/Anthorum/Readings plant-1 --name "Plant reminder"
//   python3 tool/readings_worker.py serve ~/Documents/Anthorum/Readings

#if defined(ESP32)
#include <WiFi.h>
#else
#include <ESP8266WiFi.h>
#endif
#include <AnthorumLog.h>

const char *WIFI_NAME = "your network";
const char *WIFI_PASSWORD = "your password";

// The address of the computer that runs the worker, and what `add` printed.
AnthorumLog logbook("http://192.168.1.20:8765", "plant-1", "paste the key here");

const int SENSOR_PIN = 34;
const int LED_PIN = 25;
const int DRY_LIMIT = 2400;  // from your own wet and dry test
const unsigned long EVERY = 60000;  // milliseconds

unsigned long lastTime = 0;
bool started = false;

void setup() {
  Serial.begin(115200);
  pinMode(LED_PIN, OUTPUT);
  WiFi.begin(WIFI_NAME, WIFI_PASSWORD);
}

void loop() {
  if (started && millis() - lastTime < EVERY) return;
  started = true;
  lastTime = millis();

  int soil = analogRead(SENSOR_PIN);
  bool dry = soil > DRY_LIMIT;
  digitalWrite(LED_PIN, dry ? HIGH : LOW);

  if (WiFi.status() != WL_CONNECTED) {
    Serial.println("No Wi-Fi yet, the light still works");
    return;
  }
  logbook.add("soil", soil);
  logbook.add("dry", dry ? 1 : 0);
  if (logbook.send()) {
    Serial.println("Sent");
  } else {
    Serial.print("Not sent, status ");
    Serial.println(logbook.lastStatus());
  }
}
