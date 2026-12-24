#include "AnthorumLog.h"

#if defined(ESP32)
#include <HTTPClient.h>
#include <WiFi.h>
#elif defined(ESP8266)
#include <ESP8266HTTPClient.h>
#include <ESP8266WiFi.h>
#include <WiFiClient.h>
#else
#error "AnthorumLog needs an ESP32 or ESP8266 board"
#endif

AnthorumLog::AnthorumLog(const char *server, const char *device, const char *key)
    : _server(server), _body(device, key), _status(0), _timeout(5000) {}

bool AnthorumLog::send() {
  const char *text = _body.text();
  if (!text) {
    _status = 0;
    _body.clear();
    return false;
  }
  String address = String(_server) + "/readings";
  WiFiClient client;
  HTTPClient http;
  http.setTimeout(_timeout);
  if (!http.begin(client, address)) {
    _status = -1;
    _body.clear();
    return false;
  }
  http.addHeader("Content-Type", "application/json");
  _status = http.POST(String(text));
  http.end();
  _body.clear();
  return _status == 204;
}
