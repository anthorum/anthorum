// Just enough of the ESP32 core to compile AnthorumLog.cpp on a computer.
#ifndef STUB_WIFI_H
#define STUB_WIFI_H
#include <string>
class String {
 public:
  String(const char *text = "") : _text(text) {}
  String operator+(const char *more) const { return String((_text + more).c_str()); }
  const char *c_str() const { return _text.c_str(); }
 private:
  std::string _text;
};
class WiFiClient {};
#endif
