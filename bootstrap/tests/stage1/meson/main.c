#include <stdio.h>
#include <zlib.h>

int main(void)
{
    printf("hello from meson, zlib %s\n", zlibVersion());
    return 0;
}
