#!/bin/sh
# kernel/patch.sh: put the Qxd patch series (patches/*.patch, in name order)
# on a Linux source tree, all of it or nothing.
#
#   kernel/patch.sh [-c] SRCDIR
#
#   -c   only tell: exit 0 when SRCDIR has the series, 3 when SRCDIR is
#        upstream (the series goes on), 4 when neither
#
# The series is first tried on a copy of the files it touches: backward (last
# patch first) to recognise a tree that already has it, else forward. So a
# tree ends up either fully patched or as it was, a second run changes
# nothing, and a tree with other changes in the same places is refused.
#
# Environment: QXD_KERNEL_PATCHES  directory of the series (default: patches
# next to this script; the tests point it elsewhere).
set -eu

here=$(cd "$(dirname "$0")" && pwd)
die() { echo "kernel/patch.sh: $*" >&2; exit 1; }

check=''
if [ "${1:-}" = -c ]; then check=1; shift; fi
[ $# -eq 1 ] || { echo "usage: $0 [-c] SRCDIR" >&2; exit 2; }
src=$(cd "$1" 2>/dev/null && pwd) || die "no source tree $1"
pdir=${QXD_KERNEL_PATCHES:-$here/patches}

# The series; file names hold no spaces (they come from git format-patch).
series=$(ls "$pdir"/*.patch 2>/dev/null) || series=''
[ -n "$series" ] || { [ -n "$check" ] && exit 0; echo "no patches in $pdir"; exit 0; }
reversed=$(printf '%s\n' "$series" | sort -r)
count=$(printf '%s\n' "$series" | wc -l | tr -d ' ')

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT INT TERM

# copy: the files of SRCDIR that the series touches, into $T/t.
copy() {
    rm -rf "$T/t"
    mkdir "$T/t"
    # shellcheck disable=SC2086 # one word per patch file
    sed -n 's|^--- a/||p; s|^+++ b/||p' $series | sort -u | while IFS= read -r _f; do
        [ -f "$src/$_f" ] || continue
        mkdir -p "$T/t/$(dirname "$_f")"
        cp -p "$src/$_f" "$T/t/$_f"
    done
}

# apply DIR LIST [-R]: every patch of LIST on DIR, in the order given.
apply() {
    _d=$1 _l=$2
    shift 2
    for _p in $_l; do
        patch -d "$_d" -p1 -s -f --no-backup-if-mismatch "$@" <"$_p" >/dev/null 2>&1 || return 1
    done
}

copy
if apply "$T/t" "$reversed" -R; then
    state=applied
else
    copy
    if apply "$T/t" "$series"; then state=upstream; else state=conflict; fi
fi

if [ -n "$check" ]; then
    case $state in applied) exit 0 ;; upstream) exit 3 ;; *) exit 4 ;; esac
fi
case $state in
applied)
    echo "the $count Qxd kernel patches are already on $src" ;;
upstream)
    apply "$src" "$series" || die "the series went on a copy but not on $src: check the tree"
    for _p in $series; do echo "applied ${_p##*/}"; done ;;
conflict)
    die "$src is neither upstream nor patched in the places the series touches; start from a clean tree" ;;
esac
