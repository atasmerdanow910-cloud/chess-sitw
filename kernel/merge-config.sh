#!/bin/sh
# kernel/merge-config.sh: merge Kconfig fragments into one, in the order given.
#
#   kernel/merge-config.sh FRAGMENT... [-- LOCAL_FRAGMENT...]
#
# Prints one line per symbol: CONFIG_X=value or "# CONFIG_X is not set".
# A symbol set in two FRAGMENTs is an error, so exactly one fragment decides
# each symbol. A LOCAL_FRAGMENT (local tweaks for a self-built kernel) may set
# a symbol again; each override is reported on stderr.
set -eu
[ $# -gt 0 ] || { echo "usage: $0 FRAGMENT... [-- LOCAL_FRAGMENT...]" >&2; exit 2; }
for f; do
    [ "$f" = -- ] || [ -f "$f" ] || { echo "$0: no fragment $f" >&2; exit 2; }
done

exec env LC_ALL=C awk '
    BEGIN {
        for (i = 1; i < ARGC; i++) {
            if (ARGV[i] == "--" && !sep) { sep = i; delete ARGV[i]; continue }
            if (!sep) base[ARGV[i]] = 1
        }
    }
    /^[[:space:]]*$/ { next }
    /^#/ && !/^# CONFIG_[A-Za-z0-9_]+ is not set$/ { next }
    {
        if ($0 ~ /^CONFIG_[A-Za-z0-9_]+=[^[:space:]]/) s = substr($0, 1, index($0, "=") - 1)
        else if ($0 ~ /^# CONFIG_[A-Za-z0-9_]+ is not set$/) { split($0, f, " "); s = f[2] }
        else { printf "%s:%d: not a Kconfig line: %s\n", FILENAME, FNR, $0 > "/dev/stderr"; bad = 1; next }
        if (s in at) {
            if (FILENAME in base) {
                printf "%s:%d: %s is already set in %s\n", FILENAME, FNR, s, at[s] > "/dev/stderr"
                bad = 1; next
            }
            printf "local override: %s (was: %s, %s)\n", $0, line[s], at[s] > "/dev/stderr"
        } else
            order[++n] = s
        at[s] = FILENAME ":" FNR; line[s] = $0
    }
    END { if (bad) exit 1; for (i = 1; i <= n; i++) print line[order[i]] }
' "$@"
