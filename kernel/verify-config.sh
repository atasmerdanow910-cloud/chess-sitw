#!/bin/sh
# kernel/verify-config.sh: check a generated .config against the fragments.
#
#   kernel/verify-config.sh [-s SRCDIR] FRAGMENT DOTCONFIG
#
# Every symbol FRAGMENT sets must have exactly that value in DOTCONFIG.
# Kconfig silently drops a value whose dependencies are not met; here that is
# an error, so the kernel holds exactly what the fragments say. With -s, a
# symbol that did not get its value is looked up in SRCDIR's Kconfig files to
# tell a renamed or removed symbol from one with unmet dependencies.
#
# A CPU vulnerability mitigation that is off in DOTCONFIG is an error too,
# unless FRAGMENT turns it off by name. allnoconfig turns off every symbol
# nobody named, and a mitigation added by a new kernel release would
# otherwise be lost without a word.
set -eu

usage() { echo "usage: $0 [-s SRCDIR] FRAGMENT DOTCONFIG" >&2; exit 2; }
src=
while getopts s: o; do
    case $o in s) src=$OPTARG ;; *) usage ;; esac
done
shift $((OPTIND - 1))
[ $# -eq 2 ] || usage
[ -f "$1" ] || { echo "$0: no fragment $1" >&2; exit 2; }
[ -f "$2" ] || { echo "$0: no .config $2" >&2; exit 2; }

# One line per problem: SYMBOL<TAB>asked<TAB>got<TAB>kind
problems=$(LC_ALL=C awk '
    function parse(line) {
        if (line ~ /^CONFIG_[A-Za-z0-9_]+=/) {
            S = substr(line, 1, index(line, "=") - 1); V = substr(line, index(line, "=") + 1)
            return 1
        }
        if (line ~ /^# CONFIG_[A-Za-z0-9_]+ is not set$/) { split(line, f, " "); S = f[2]; V = "n"; return 1 }
        return 0
    }
    FNR == NR { if (parse($0)) { want[S] = V; order[++n] = S }; next }
    { if (parse($0)) got[S] = V }
    END {
        for (i = 1; i <= n; i++) {
            s = order[i]
            g = (s in got) ? got[s] : "n"
            if (want[s] != g) printf "%s\t%s\t%s\t%s\n", s, want[s], g, (s in got) ? "value" : "absent"
        }
        for (s in got)
            if (s ~ /^CONFIG_(CPU_MITIGATIONS|MITIGATION_)/ && got[s] == "n" && !(s in want))
                printf "%s\t-\tn\tmitigation\n", s
    }' "$1" "$2" | LC_ALL=C sort)

[ -n "$problems" ] || exit 0

show() { case $1 in n) echo "off" ;; *) echo "$1" ;; esac; }

# Where SYMBOL is defined in SRCDIR, and what it depends on.
explain() {
    _sym=${1#CONFIG_}
    _def=$(grep -rnE --include='Kconfig*' "^[[:space:]]*(menu)?config[[:space:]]+${_sym}[[:space:]]*\$" "$src" 2>/dev/null | head -n 1) || true
    if [ -z "$_def" ]; then
        echo "    not in this kernel's Kconfig: renamed or removed upstream"
        return
    fi
    _file=${_def%%:*} _rest=${_def#*:} _line=${_rest%%:*}
    echo "    defined in ${_file#"$src"/}:$_line"
    # The "if" blocks around the symbol in its file, then its own
    # "depends on" lines up to its help text or the next entry.
    awk -v from="$_line" '
        NR < from && /^if[[:space:]]/ { stack[++n] = $0 }
        NR < from && /^endif/ { n-- }
        NR == from { for (i = 1; i <= n; i++) print "    inside: " stack[i] }
        NR > from && /^[[:space:]]*(menu)?config[[:space:]]|^(choice|endchoice|menu|endmenu|if|endif|source)/ { exit }
        NR > from && /^[[:space:]]*(---)?help(---)?[[:space:]]*$/ { exit }
        NR > from && /^[[:space:]]*depends on/ { sub(/^[[:space:]]*/, ""); print "    " $0 }' "$_file"
}

count=0
printf '%s\n' "$problems" | {
    while IFS='	' read -r sym asked got kind; do
        count=$((count + 1))
        case $kind in
        mitigation)
            echo "$sym: CPU vulnerability mitigation is off; enable it in 85-security.config, or turn it off there by name" ;;
        absent)
            echo "$sym: asked $(show "$asked"), but Kconfig did not offer it"
            [ -z "$src" ] || explain "$sym" ;;
        *)
            echo "$sym: asked $(show "$asked"), got $(show "$got")"
            [ -z "$src" ] || explain "$sym" ;;
        esac
    done
    echo "$count symbol(s) differ from the fragments" >&2
    exit 1
}
