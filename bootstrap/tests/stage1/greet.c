/* Stage 1 test: glibc's gettext with a catalogue made by the root's msgfmt.
 * The catalogue directory is the first argument. */
#include <libintl.h>
#include <locale.h>
#include <stdio.h>

int main(int argc, char **argv)
{
    if (argc < 2 || setlocale(LC_ALL, "") == NULL)
        return 1;
    bindtextdomain("qxd-test", argv[1]);
    textdomain("qxd-test");
    puts(gettext("Hello from Qxd"));
    return 0;
}
