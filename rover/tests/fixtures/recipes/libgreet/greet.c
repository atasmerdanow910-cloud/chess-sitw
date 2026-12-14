#include <stdio.h>
#include "greet.h"

const char *greet_version(void) { return GREET_VERSION; }

void greet(const char *who)
{
    printf("Hello, %s, from libgreet %s\n", who, GREET_VERSION);
}
