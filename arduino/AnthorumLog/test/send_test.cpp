// AnthorumLog::send against the stub core: the address, the body, the result.
#include <stdio.h>

#include "../src/AnthorumLog.h"
#include "HTTPClient.h"

String stubAddress, stubBody;
int stubAnswer = 204;

int main() {
  AnthorumLog logbook("http://192.168.1.20:8765", "plant-1", "KEY");
  bool sent = logbook.send();
  printf("nothing\t%d\t%d\n", sent, logbook.lastStatus());
  logbook.add("soil", 2400);
  sent = logbook.send();
  printf("taken\t%d\t%d\t%s\t%s\n", sent, logbook.lastStatus(), stubAddress.c_str(), stubBody.c_str());
  stubAnswer = 401;
  logbook.add("temp", 21.5);
  sent = logbook.send();
  printf("refused\t%d\t%d\t%s\n", sent, logbook.lastStatus(), stubBody.c_str());
  return 0;
}
