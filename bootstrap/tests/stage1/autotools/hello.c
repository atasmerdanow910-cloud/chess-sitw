#include <stdio.h>
#include <zlib.h>

int main(void)
{
    printf("hello from %s %s, zlib %s\n", PACKAGE_NAME, PACKAGE_VERSION, zlibVersion());
    return 0;
}
