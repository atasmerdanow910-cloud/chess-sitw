/* Stage 1 test: GNU readline (on ncursesw) reads lines from standard input
 * and keeps them in its history. Prints: history=N last=<the last line> */
#include <stdio.h> /* readline's headers use FILE without including it */
#include <stdlib.h>
#include <readline/history.h>
#include <readline/readline.h>

int main(void)
{
    char *line;
    rl_outstream = fopen("/dev/null", "w"); /* no prompt or echo in the output */
    using_history();
    while ((line = readline("> ")) != NULL) {
        if (*line)
            add_history(line);
        free(line);
    }
    HIST_ENTRY *last = history_get(history_base + history_length - 1);
    printf("history=%d last=%s\n", history_length, last ? last->line : "(none)");
    return history_length == 0;
}
