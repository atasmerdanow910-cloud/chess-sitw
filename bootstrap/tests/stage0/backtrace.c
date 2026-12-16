/* backtrace(): glibc walks the stack with _Unwind_Backtrace from
 * libgcc_s.so.1 (llvm-libgcc). Linked with -rdynamic, so that
 * backtrace_symbols names our own functions. */
#include <execinfo.h>
#include <stdio.h>
#include <string.h>

__attribute__((noinline)) int level3(void)
{
    void *pc[32];
    int n = backtrace(pc, 32), found = 0;
    char **names = backtrace_symbols(pc, n);

    for (int i = 0; names && i < n; i++)
        if (strstr(names[i], "level1"))
            found = 1;
    printf("frames=%d level1=%d\n", n, found);
    return n >= 4 && found ? 0 : 1;
}

__attribute__((noinline)) int level2(void) { return level3(); }
__attribute__((noinline)) int level1(void) { return level2(); }

int main(void)
{
    return level1();
}
