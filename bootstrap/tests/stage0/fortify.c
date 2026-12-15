/* _FORTIFY_SOURCE=3 with clang: a copy past the end of a buffer whose size
 * the compiler knows is stopped by glibc's __memcpy_chk. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(int argc, char **argv)
{
    char small[8];
    size_t n = (size_t)atoi(argc > 1 ? argv[1] : "16");
    memcpy(small, "0123456789abcdefghijklmnopqrstuvwxyz", n);
    printf("copied %zu bytes: %.8s\n", n, small);
    return 0;
}
