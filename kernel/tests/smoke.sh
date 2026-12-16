#!/bin/sh
# kernel/tests/smoke.sh: boot a built kernel in QEMU with a small initramfs
# that holds one Qxd generation. The kernel starts qxd-boot, qxd-boot picks
# the generation and hands over to a stand-in runit-init (smoke-init.c),
# which reports what it sees and powers the machine off.
#
#   kernel/tests/smoke.sh BZIMAGE [MODDIR]
#
# With MODDIR, the INSTALL_MOD_PATH of "make modules_install", zram goes into
# the generation and is loaded at boot: compressed with zstd, decompressed by
# the kernel, its signature checked against the key built into the kernel.
#
# Needs qemu-system-x86_64 (KVM if /dev/kvm is usable, else TCG), cpio, zstd
# and a C compiler that links statically (CC, default clang).
set -eu

if [ $# -lt 1 ] || [ $# -gt 2 ] || [ ! -f "$1" ]; then echo "usage: $0 BZIMAGE [MODDIR]" >&2; exit 2; fi
here=$(cd "$(dirname "$0")" && pwd)
top=$(cd "$here/../.." && pwd)
img=$(cd "$(dirname "$1")" && pwd)/${1##*/}
CC=${CC:-clang}
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
pass=0 fail=0

ok() { pass=$((pass + 1)); echo "ok   $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1"; }
# has NAME LINE: the serial log of the last boot holds LINE exactly.
has() { if grep -qxF -- "$2" "$T/serial"; then ok "$1"; else bad "$1 (no line: $2)"; fi; }
# like NAME REGEX: some line of the serial log matches REGEX.
like() { if grep -qE -- "$2" "$T/serial"; then ok "$1"; else bad "$1 (no line like: $2)"; fi; }

# 1. A root with one generation, laid out like an installed Qxd system.
$CC -static -Os -Wall -Wextra -Werror -o "$T/qxd-boot" "$top/system/qxd-boot/qxd-boot.c"
$CC -static -Os -Wall -Wextra -Werror -o "$T/smoke-init" "$here/smoke-init.c"
R=$T/root
mkdir -p "$R/qxd/gens/1/usr/lib/qxd" "$R/qxd/gens/1/usr/bin" "$R/qxd/state/boot" \
    "$R/dev" "$R/proc" "$R/run" "$R/sys"
cp "$T/qxd-boot" "$R/qxd/gens/1/usr/lib/qxd/qxd-boot"
cp "$T/smoke-init" "$R/qxd/gens/1/usr/bin/runit-init"
ln -s run/qxd/booted/usr "$R/usr"
ln -s 1 "$R/qxd/gens/current"
# The sysctl defaults rover writes into every generation: each key is tried
# on this kernel.
mkdir -p "$R/etc/sysctl.d"
cp "$top"/rover/share/sysctl.d/*.conf "$R/etc/sysctl.d/"
nsysctl=$(cat "$R"/etc/sysctl.d/*.conf | grep -cE '^[[:space:]]*[a-z]')
zram=
if [ $# -eq 2 ]; then
    zram=$(find "$2/lib/modules" -path '*/kernel/drivers/block/zram/zram.ko.zst' | head -n 1)
    [ -n "$zram" ] || { echo "$0: no zram.ko.zst under $2/lib/modules" >&2; exit 2; }
    m=${zram#"$2"/lib/}
    mkdir -p "$R/qxd/gens/1/usr/lib/${m%/*}"
    cp "$zram" "$R/qxd/gens/1/usr/lib/$m"
fi
(cd "$R" && find . | LC_ALL=C sort | cpio -o -H newc -R 0:0 --quiet) | zstd -q -19 >"$T/initrd"

accel=tcg
[ ! -w /dev/kvm ] || accel=kvm
# boot ARGS...: boot with ARGS added to the command line; the serial log
# goes to $T/serial, QEMU's exit status to $T/rc.
boot() {
    _rc=0
    timeout -s KILL "${BOOT_TIMEOUT:-300}" qemu-system-x86_64 -accel "$accel" -M q35 -m 512M -smp 2 \
        -nographic -no-reboot -kernel "$img" -initrd "$T/initrd" \
        -append "console=ttyS0 panic=-1 rdinit=/qxd/gens/1/usr/lib/qxd/qxd-boot $*" \
        </dev/null >"$T/raw" 2>&1 || _rc=$?
    tr -d '\r' <"$T/raw" >"$T/serial"
    echo "$_rc" >"$T/rc"
}

echo "booting $img ($accel)"
boot qxd.gen=1
if [ "$(cat "$T/rc")" = 0 ] && grep -qx QXD-SMOKE-END "$T/serial"; then
    ok "the kernel boots, runs qxd-boot and powers off"
else
    bad "boot 1 did not finish (rc $(cat "$T/rc")); serial log:"
    tail -n 40 "$T/serial"
fi
has "qxd-boot hands PID 1 to runit-init" "pid=1"
like "kernel release ends in -qxd" '^release=[0-9.]+-qxd$'
has "generation 1 is booted" "booted=../../qxd/gens/1"
has "/qxd is read-only after qxd-boot" "qxd=ro"
has "the boot attempt is counted before /qxd turns read-only" "tries=1"
has "no fallback note" "fallback=missing"
has "BTF type information is built in" "btf=present"
has "sched_ext is available (and idle)" "sched_ext=disabled"
has "BORE is on (kernel/patches/0003)" "sched_bore=1"
like "... and says so in the boot log" 'BORE CPU Scheduler modification [0-9.]+ by '
has "TCP congestion control by default: BBRv3" "tcp_cc=bbr3"
like "... CUBIC there too, BBRv1 a module away" '^tcp_cc_available=.*cubic.*bbr3|^tcp_cc_available=.*bbr3.*cubic'
has "fq is the default qdisc (pacing for BBR)" "qdisc=fq"
has "rover's sysctl defaults: all $nsysctl keys exist and take" "sysctl_applied=$nsysctl"
if grep -q '^sysctl_fail=' "$T/serial"; then
    bad "... none refused:"
    grep '^sysctl_fail=' "$T/serial" | sed 's/^/     /'
else
    ok "... none refused"
fi
has "... vm.swappiness = 180 (zram)" "swappiness=180"
has "... vm.dirty_bytes = 256 MiB" "dirty_bytes=268435456"
has "... net.ipv4.tcp_fastopen = 3" "tcp_fastopen=3"
like "... net.ipv4.tcp_rmem up to 16 MiB" '^tcp_rmem=4096[[:space:]]+131072[[:space:]]+16777216$'
like "built by clang and lld" '^version=Linux version .*clang version [0-9].*LLD [0-9]'
like "full preemption, switchable at boot" 'Dynamic Preempt: full'
if [ -n "$zram" ]; then
    has "a module loads (zstd, decompressed by the kernel)" "module=loaded"
    has "zram is there" "zram=present"
    has "its signature is valid: the kernel is not tainted" "tainted=0"
    if grep -q "module verification failed" "$T/serial"; then bad "no signature warning"; else ok "no signature warning"; fi
fi
like "Landlock is up" '^\[ *[0-9.]+\] landlock: Up and running\.$'
like "Yama is up" '^\[ *[0-9.]+\] Yama: becoming mindful\.$'
# A healthy boot: no security module failed to start, no kernel warning,
# oops or panic on the way.
if grep -qE 'LSM: failed|WARNING:|BUG:|Oops|Kernel panic|Call Trace' "$T/serial"; then
    bad "the boot log is clean:"
    grep -nE 'LSM: failed|WARNING:|BUG:|Oops|Kernel panic|Call Trace' "$T/serial" | head -n 10
else
    ok "the boot log is clean (no failed LSM, warning, oops or panic)"
fi

boot qxd.gen=7
has "a missing generation falls back to the current one" "booted=../../qxd/gens/1"
like "and the fallback is explained" '^fallback=generation 7 does not exist; starting generation 1$'

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
