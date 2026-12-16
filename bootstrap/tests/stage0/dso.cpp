// A shared library for dlopen.cpp: a thread_local counter (TLS in a module
// loaded at run time) and an exception thrown inside the library.
#include <stdexcept>

thread_local int counter;

extern "C" int bump() { return ++counter; }

extern "C" void thrower() { throw std::out_of_range("from the library"); }
