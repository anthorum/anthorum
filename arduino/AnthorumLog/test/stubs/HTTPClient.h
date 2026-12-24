#ifndef STUB_HTTPCLIENT_H
#define STUB_HTTPCLIENT_H
#include "WiFi.h"
extern String stubAddress, stubBody;
extern int stubAnswer;
class HTTPClient {
 public:
  void setTimeout(unsigned int) {}
  bool begin(WiFiClient &, const String &address) { stubAddress = address; return true; }
  void addHeader(const char *, const char *) {}
  int POST(const String &body) { stubBody = body; return stubAnswer; }
  void end() {}
};
#endif
