#include "AnthorumLogBody.h"

#include <math.h>
#include <stdio.h>
#include <string.h>

AnthorumLogBody::AnthorumLogBody(const char *device, const char *key)
    : _length(0), _start(0), _count(0), _closed(false), _broken(false) {
  _buffer[0] = '\0';
  // A device id and a key never hold a quote or a backslash (the worker
  // makes both), so one that does is refused instead of escaped.
  if (!device || !key || strpbrk(device, "\"\\") || strpbrk(key, "\"\\")) {
    _broken = true;
    return;
  }
  append("{\"device\":\"");
  append(device);
  append("\",\"key\":\"");
  append(key);
  append("\",\"values\":{");
  _start = _length;
}

bool AnthorumLogBody::append(const char *part) {
  size_t more = strlen(part);
  if (_broken || _length + more >= sizeof(_buffer)) {
    _broken = true;
    return false;
  }
  memcpy(_buffer + _length, part, more + 1);
  _length += more;
  return true;
}

bool AnthorumLogBody::goodName(const char *name) {
  if (!name || name[0] < 'a' || name[0] > 'z') return false;
  size_t i = 1;
  for (; name[i]; i++) {
    char c = name[i];
    bool ok = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_';
    if (!ok || i >= 24) return false;
  }
  return true;
}

bool AnthorumLogBody::put(const char *name, const char *number) {
  if (_broken || !goodName(name) || _count >= ANTHORUM_LOG_MOST_VALUES) return false;
  if (_closed) {  // a value after text(): open the object again
    _length -= 2;
    _buffer[_length] = '\0';
    _closed = false;
  }
  // All or nothing: a value that does not fit leaves the text as it was.
  size_t needed = strlen(name) + strlen(number) + 4 + 2;
  if (_length + needed >= sizeof(_buffer)) return false;
  if (_count) append(",");
  append("\"");
  append(name);
  append("\":");
  append(number);
  _count++;
  return true;
}

bool AnthorumLogBody::add(const char *name, double value, unsigned char decimals) {
  if (isnan(value) || isinf(value)) return false;
  if (decimals > 6) decimals = 6;
  char number[32];
  // A number that does not fit would be cut to another value.
  int length = snprintf(number, sizeof(number), "%.*f", (int)decimals, value);
  if (length < 0 || (size_t)length >= sizeof(number)) return false;
  return put(name, number);
}

bool AnthorumLogBody::add(const char *name, long value) {
  char number[24];
  snprintf(number, sizeof(number), "%ld", value);
  return put(name, number);
}

bool AnthorumLogBody::add(const char *name, unsigned long value) {
  char number[24];
  snprintf(number, sizeof(number), "%lu", value);
  return put(name, number);
}

const char *AnthorumLogBody::text() {
  if (_broken || !_count) return nullptr;
  if (!_closed) {
    if (!append("}}")) return nullptr;
    _closed = true;
  }
  return _buffer;
}

void AnthorumLogBody::clear() {
  if (_broken) return;
  _length = _start;
  _buffer[_length] = '\0';
  _count = 0;
  _closed = false;
}
