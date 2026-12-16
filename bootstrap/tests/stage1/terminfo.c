/* Stage 1 test: ncurses (wide) reads the terminfo database of the root.
 * Prints the colours of each terminal named on the command line:
 * xterm=8 xterm-256color=256 ... */
#include <curses.h>
#include <stdio.h>
#include <term.h>

int main(int argc, char **argv)
{
    int bad = 0;
    for (int i = 1; i < argc; i++) {
        int err = 0;
        if (setupterm(argv[i], 1, &err) != OK) {
            printf("%s%s=missing", i > 1 ? " " : "", argv[i]);
            bad = 1;
            continue;
        }
        printf("%s%s=%d", i > 1 ? " " : "", argv[i], tigetnum("colors"));
        del_curterm(cur_term);
    }
    printf("\n");
    return bad;
}
