// Linked into Linux programs by ./blood-cc.sh. Blood's runtime calls these two
// functions in every program, and Nix's glibc binds them to version 2.42, so
// the result would not start on most current distributions. These do the same
// as glibc 2.42's own: return the field that tcgetattr filled in.
#include <termios.h>

#pragma GCC visibility push(hidden)
speed_t cfgetispeed(const struct termios *t) { return t->c_ispeed; }
speed_t cfgetospeed(const struct termios *t) { return t->c_ospeed; }
