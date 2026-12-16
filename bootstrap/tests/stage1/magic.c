/* Stage 1 test: libmagic with the compiled database of the root, as file(1)
 * uses it. Prints the description of each file named on the command line. */
#include <magic.h>
#include <stdio.h>

int main(int argc, char **argv)
{
    magic_t m = magic_open(MAGIC_NONE);
    if (m == NULL || magic_load(m, NULL) != 0) {
        printf("magic_load: %s\n", m ? magic_error(m) : "magic_open failed");
        return 1;
    }
    for (int i = 1; i < argc; i++) {
        const char *d = magic_file(m, argv[i]);
        printf("%s: %s\n", argv[i], d ? d : magic_error(m));
    }
    magic_close(m);
    return 0;
}
