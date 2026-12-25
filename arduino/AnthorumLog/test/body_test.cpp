// Runs on a computer: prints one line per case, which
// tool/test_readings_worker.py compares and feeds to the worker.
#include <math.h>
#include <stdio.h>
#include <string.h>

#include "../src/AnthorumLogBody.h"

static void show(const char *label, const char *text) { printf("%s\t%s\n", label, text ? text : "(none)"); }

int main() {
  AnthorumLogBody one("plant-1", "KEY");
  show("empty", one.text());
  int adds[7] = {one.add("soil", 2400),  one.add("temp", 21.456), one.add("level", -0.5, 1), one.add("Bad", 1),
                 one.add("", 1),         one.add("nan", NAN),     one.add("a234567890123456789012345", 1)};
  printf("adds\t");
  for (int i = 0; i < 7; i++) printf("%d", adds[i]);
  printf("\n");
  show("three", one.text());
  one.add("after", 7L);
  show("reopened", one.text());
  one.clear();
  show("cleared", one.text());
  int wide[2] = {one.add("huge", 1e40), one.add("uptime", 4294967295UL)};
  printf("wide\t%d%d\t%s\n", wide[0], wide[1], one.text());
  one.clear();
  one.add("again", 1);
  show("again", one.text());

  AnthorumLogBody full("d", "k");
  int taken = 0;
  char name[8];
  for (int i = 0; i < 12; i++) {
    snprintf(name, sizeof(name), "v%d", i);
    taken += full.add(name, i);
  }
  printf("taken\t%d\n", taken);
  show("full", full.text());

  AnthorumLogBody quoted("d\"x", "k");
  quoted.add("a", 1);
  show("quoted", quoted.text());

  // A key far too long for the buffer: nothing is sent, nothing overflows.
  char huge[700];
  memset(huge, 'k', sizeof(huge) - 1);
  huge[sizeof(huge) - 1] = '\0';
  AnthorumLogBody big("d", huge);
  printf("big\t%d\n", big.add("a", 1));
  show("bigtext", big.text());

  // Values that fill the buffer: the one that does not fit is refused whole.
  char longkey[430];
  memset(longkey, 'k', sizeof(longkey) - 1);
  longkey[sizeof(longkey) - 1] = '\0';
  AnthorumLogBody tight("d", longkey);
  int fit = 0;
  for (int i = 0; i < 8; i++) {
    snprintf(name, sizeof(name), "v%d", i);
    fit += tight.add("abcdefghijklmnopqrstuvwx", 123456.789, 6);
  }
  const char *text = tight.text();
  printf("tight\t%d\t%d\t%s\n", fit, text ? (int)strlen(text) : -1, text && text[strlen(text) - 1] == '}' ? "closed" : "open");
  return 0;
}
