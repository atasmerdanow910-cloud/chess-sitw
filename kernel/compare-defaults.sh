#!/bin/sh
# kernel/compare-defaults.sh SRCDIR OUTDIR: list the symbols that upstream
# turns on by default (make alldefconfig) but the Qxd configuration in OUTDIR
# (made by build.sh) leaves off without any fragment naming them.
#
# allnoconfig turns off every option nobody named, "default y" ones too. Run
# this after moving to a new kernel release and decide on each line: name the
# symbol in a fragment, on or off. With the current fragments the list is
# empty, so anything it prints is new.
#
# QXD_LLVM, HOSTCC and HOSTCXX as for build.sh: the compiler changes which
# options Kconfig offers.
set -eu
[ $# -eq 2 ] || { echo "usage: $0 SRCDIR OUTDIR" >&2; exit 2; }
src=$1 out=$2
[ -f "$out/.config" ] && [ -f "$out/qxd.fragment" ] || { echo "$0: run kernel/build.sh -c -o $out first" >&2; exit 2; }
clang=$(command -v clang) || { echo "$0: no clang on PATH" >&2; exit 1; }
llvm=${QXD_LLVM:-$(dirname "$clang")}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

make -s -C "$src" O="$tmp" LLVM="$llvm/" HOSTCC="${HOSTCC:-clang}" HOSTCXX="${HOSTCXX:-clang++}" \
    alldefconfig >"$tmp/log" 2>&1 || { cat "$tmp/log" >&2; exit 1; }

# Members of a choice (HZ_250 next to HZ_1000...) are decided by the member
# a fragment picked: leave them out. Help text is skipped as Kconfig does, by
# its indentation ("choice and suitable for most users" is not a choice).
find "$src" -name 'Kconfig*' -type f -exec awk '
    function width(s,   i, w, ch) {
        for (i = 1; i <= length(s); i++) {
            ch = substr(s, i, 1)
            if (ch == " ") w++; else if (ch == "\t") w += 8 - w % 8; else break
        }
        return w
    }
    FNR == 1 { c = 0; help = 0 }
    help && (/^[[:space:]]*$/ || width($0) > hw) { next }
    { help = 0 }
    /^[[:space:]]*(---)?help(---)?[[:space:]]*$/ { help = 1; hw = width($0); next }
    /^[[:space:]]*choice[[:space:]]*(#.*)?$/ { c++; next }
    /^[[:space:]]*endchoice[[:space:]]*(#.*)?$/ { if (c) c--; next }
    c && /^[[:space:]]*config[[:space:]]/ { print "CONFIG_" $2 }' {} + | LC_ALL=C sort -u >"$tmp/choice"

# Off in OUTDIR, y or m upstream, in no choice, and named by no fragment.
LC_ALL=C awk '
    FILENAME == ARGV[1] { choice[$0] = 1; next }
    FILENAME == ARGV[2] {
        if ($0 ~ /^CONFIG_[A-Za-z0-9_]+=/) named[substr($0, 1, index($0, "=") - 1)] = 1
        else if ($0 ~ /^# CONFIG_[A-Za-z0-9_]+ is not set$/) named[$2] = 1
        next
    }
    FILENAME == ARGV[3] {
        if ($0 ~ /^CONFIG_[A-Za-z0-9_]+=[ym]$/) up[substr($0, 1, index($0, "=") - 1)] = substr($0, index($0, "=") + 1)
        next
    }
    /^# CONFIG_[A-Za-z0-9_]+ is not set$/ && ($2 in up) && !($2 in named) && !($2 in choice) {
        printf "%s (upstream: %s)\n", $2, up[$2]
    }
' "$tmp/choice" "$out/qxd.fragment" "$tmp/.config" "$out/.config" | sort
