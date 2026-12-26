// The text of one reading, built without the Arduino core so it can be
// tested on a computer. Part of AnthorumLog; MIT licence.
#ifndef ANTHORUM_LOG_BODY_H
#define ANTHORUM_LOG_BODY_H

#include <stddef.h>

#ifndef ANTHORUM_LOG_MOST_VALUES
#define ANTHORUM_LOG_MOST_VALUES 8
#endif

// One reading as JSON: {"device":"plant-1","key":"...","values":{"soil":2400}}.
// Fixed memory, no String: 512 bytes hold eight values with room to spare.
class AnthorumLogBody {
 public:
  AnthorumLogBody(const char *device, const char *key);

  // Adds a value under a name of lowercase letters, digits and _ (24 at
  // most, a letter first). Returns false, and adds nothing, for another
  // name, a ninth value, or a number that is not finite or longer
  // than 31 characters.
  bool add(const char *name, double value, unsigned char decimals = 2);
  bool add(const char *name, long value);
  bool add(const char *name, unsigned long value);  // millis()
  bool add(const char *name, int value) { return add(name, (long)value); }
  bool add(const char *name, unsigned int value) { return add(name, (unsigned long)value); }

  // The finished text, or nullptr when there is no value or it did not fit.
  const char *text();

  // Forgets the values, keeps the device and the key.
  void clear();

  unsigned char count() const { return _count; }

 private:
  static bool goodName(const char *name);
  bool put(const char *name, const char *number);
  bool append(const char *part);

  char _buffer[512];
  size_t _length;
  size_t _start;  // where the values begin
  unsigned char _count;
  bool _closed;
  bool _broken;
};

#endif
