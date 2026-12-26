// AnthorumLog: send readings from an ESP32 or ESP8266 to the Anthorum
// readings worker on your home network. MIT licence.
//
//   AnthorumLog logbook("http://192.168.1.20:8765", "plant-1", "the key");
//   logbook.add("soil", analogRead(34));
//   logbook.add("temp", 21.5);
//   logbook.send();
#ifndef ANTHORUM_LOG_H
#define ANTHORUM_LOG_H

#include "AnthorumLogBody.h"

class AnthorumLog {
 public:
  // server: "http://<computer>:8765", without a path. device and key: what
  // `readings_worker.py add` printed. The three texts must stay alive.
  AnthorumLog(const char *server, const char *device, const char *key);

  bool add(const char *name, double value, unsigned char decimals = 2) { return _body.add(name, value, decimals); }
  bool add(const char *name, long value) { return _body.add(name, value); }
  bool add(const char *name, int value) { return _body.add(name, (long)value); }
  bool add(const char *name, unsigned long value) { return _body.add(name, value); }  // millis()
  bool add(const char *name, unsigned int value) { return _body.add(name, (unsigned long)value); }

  // Sends the values added since the last send and forgets them, whether
  // it worked or not. Needs Wi-Fi to be connected. True when the worker
  // took the reading.
  bool send();

  // The HTTP status of the last send: 204 taken, 401 wrong key, 429 too
  // soon (5 seconds between readings). Below zero: no connection. 0:
  // nothing to send.
  int lastStatus() const { return _status; }

  // How long to wait for the worker, in milliseconds (default 5000).
  void setTimeout(unsigned int milliseconds) { _timeout = milliseconds; }

 private:
  const char *_server;
  AnthorumLogBody _body;
  int _status;
  unsigned int _timeout;
};

#endif
