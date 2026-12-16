#!/bin/sh
# kernel/build.sh: configure and build the Qxd kernel with LLVM.
#
#   kernel/build.sh [-c] [-j N] [-o OUTDIR] [-l LOCALDIR] SRCDIR [TARGET...]
#
#   -c           configure and verify only (CI runs this for each fragment change)
#   -j N         parallel jobs (default: number of CPUs)
#   -o OUTDIR    build directory (default: ./build-<kernel version>)
#   -l LOCALDIR  extra *.config fragments merged last; only they may set a
#                symbol again (local tweaks for a self-built kernel)
#   TARGET       make targets (default: bzImage modules)
#
# The configuration is allnoconfig plus the fragments in kernel/config, in
# name order: whatever they do not name is off. verify-config.sh then checks
# that every symbol got the value asked for.
#
# Before that the Qxd patch series (kernel/patches, see its README) goes on
# SRCDIR through patch.sh, once: all of it or nothing.
#
# Environment:
#   QXD_LLVM   directory holding clang, ld.lld and llvm-* that build the kernel
#              (default: the directory of clang on PATH)
#   HOSTCC     compiler for the helper programs that run during the build only
#   HOSTCXX    (fixdep, kconfig, objtool); default clang and clang++ on PATH
#   SOURCE_DATE_EPOCH  timestamp baked into the kernel (default: the newest
#              commit of SRCDIR when it is a git tree, else 0)
set -eu

here=$(cd "$(dirname "$0")" && pwd)
usage() { echo "usage: $0 [-c] [-j N] [-o OUTDIR] [-l LOCALDIR] SRCDIR [TARGET...]" >&2; exit 2; }
die() { echo "kernel/build.sh: $*" >&2; exit 1; }

conf_only='' jobs='' out='' local=''
while getopts cj:o:l: o; do
    case $o in
    c) conf_only=1 ;;
    j) jobs=$OPTARG ;;
    o) out=$OPTARG ;;
    l) local=$OPTARG ;;
    *) usage ;;
    esac
done
shift $((OPTIND - 1))
[ $# -ge 1 ] || usage
src=$(cd "$1" && pwd) || die "no kernel source $1"
shift
if [ ! -f "$src/Makefile" ] || [ ! -d "$src/arch/x86" ]; then die "$src is not a Linux source tree"; fi
[ $# -gt 0 ] || set -- bzImage modules
sh "$here/patch.sh" "$src" || die "the Qxd patches do not go on $src"
jobs=${jobs:-$(nproc 2>/dev/null || echo 2)}

clang=$(command -v clang) || die "no clang on PATH"
llvm=${QXD_LLVM:-$(dirname "$clang")}
for t in clang ld.lld llvm-ar llvm-nm llvm-objcopy llvm-objdump llvm-readelf llvm-strip; do
    [ -x "$llvm/$t" ] || die "$llvm/$t is missing (set QXD_LLVM)"
done
hostcc=${HOSTCC:-clang} hostcxx=${HOSTCXX:-clang++}
command -v pahole >/dev/null || die "pahole is missing: BTF, and so sched_ext, need it"

kver=$(make -s -C "$src" kernelversion)
out=${out:-$PWD/build-$kver}
mkdir -p "$out"
out=$(cd "$out" && pwd)

if [ -z "${SOURCE_DATE_EPOCH:-}" ]; then
    SOURCE_DATE_EPOCH=$(git -C "$src" log -1 --format=%ct 2>/dev/null || echo 0)
fi
stamp=$(date -u -d "@$SOURCE_DATE_EPOCH" 2>/dev/null || date -u -r "$SOURCE_DATE_EPOCH")

# One value per symbol: merge-config.sh lets exactly one fragment decide each
# symbol; a local fragment may override.
lfrags=''
if [ -n "$local" ]; then
    lfrags=$(ls "$local"/*.config 2>/dev/null) || die "no *.config fragments in $local"
fi
# shellcheck disable=SC2086 # fragment paths are words: they hold no spaces
sh "$here/merge-config.sh" "$here"/config/*.config ${lfrags:+-- $lfrags} >"$out/qxd.fragment.new" ||
    die "the fragments do not merge"

kmake() {
    make -C "$src" O="$out" LLVM="$llvm/" HOSTCC="$hostcc" HOSTCXX="$hostcxx" \
        LOCALVERSION= KBUILD_BUILD_USER=qxd KBUILD_BUILD_HOST=qxd \
        KBUILD_BUILD_TIMESTAMP="$stamp" "$@"
}

# The configuration is made again only when its inputs (fragments, patches,
# kernel, compiler) or the .config itself changed since it was last verified: a
# second call, e.g. for modules_install, does not touch it.
inputs=$({ cat "$out/qxd.fragment.new" "$here"/patches/*.patch; echo "$src $kver"; "$llvm/clang" --version | head -n 1; } |
    sha256sum | cut -c1-16)
if [ -f "$out/.config" ] && [ -f "$out/qxd.stamp" ] &&
    [ "$(cat "$out/qxd.stamp")" = "$inputs $(sha256sum <"$out/.config" | cut -c1-16)" ]; then
    rm -f "$out/qxd.fragment.new"
    echo "configuration of Linux $kver unchanged since it was verified"
else
    rm -f "$out/qxd.stamp"
    mv -f "$out/qxd.fragment.new" "$out/qxd.fragment"
    echo "configuring Linux $kver in $out"
    if ! kmake KCONFIG_ALLCONFIG="$out/qxd.fragment" allnoconfig >"$out/config.log" 2>&1; then
        tail -n 30 "$out/config.log" >&2
        die "allnoconfig failed (log: $out/config.log)"
    fi
    sh "$here/verify-config.sh" -s "$src" "$out/qxd.fragment" "$out/.config" ||
        die "the configuration differs from kernel/config (see above)"
    echo "$inputs $(sha256sum <"$out/.config" | cut -c1-16)" >"$out/qxd.stamp"
    echo "configuration verified: $(grep -c '^CONFIG_' "$out/.config") symbols set"
fi
[ -z "$conf_only" ] || exit 0

echo "building $* with $("$llvm/clang" --version | head -n 1), $jobs jobs"
kmake -j"$jobs" "$@"
echo "kernel $(kmake -s kernelrelease) built in $out"
