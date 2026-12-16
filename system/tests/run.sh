#!/bin/sh
# Tests of the Qxd boot chain: qxd-boot as PID 1 of a PID namespace,
# chrooted into a fake Qxd root with a fake /proc/cmdline; the runit stage
# scripts; services started by a real runsvdir when runit is installed.
#
#   sh system/tests/run.sh        (root; CC=clang to pick the compiler)
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
SYS=$(cd "$HERE/.." && pwd)
CC=${CC:-cc}
T=$(mktemp -d /tmp/qxd-system-test.XXXXXX)
PASS=0 FAIL=0
cleanup() { [ -n "${TEST_KEEP:-}" ] && echo "kept: $T" || rm -rf "$T"; }
trap cleanup EXIT

ok() { PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL  %s\n' "$1"; sed 's/^/        | /' "$T/out" 2>/dev/null | head -n 12; }
check() { _d=$1; shift; if "$@" >"$T/out" 2>&1; then ok "$_d"; else bad "$_d"; fi; }
has() { grep -q -- "$2" "$1"; }
section() { printf '\n%s\n' "== $*"; }

section "qxd-boot (PID 1 trampoline)"
if [ "$(id -u)" != 0 ] || ! command -v unshare >/dev/null; then
    echo "  skip  (needs root and unshare)"
else
    check "builds static with -Wall -Wextra -Werror" \
        "$CC" -static -O2 -Wall -Wextra -Werror -o "$T/qxd-boot" "$SYS/qxd-boot/qxd-boot.c"
    "$CC" -static -O2 -o "$T/fake-runit" "$HERE/fake-runit.c"
    R=$T/root
    for g in 1 2 3; do
        mkdir -p "$R/qxd/gens/$g/usr/lib/qxd" "$R/qxd/gens/$g/usr/bin"
        cp "$T/qxd-boot" "$R/qxd/gens/$g/usr/lib/qxd/qxd-boot"
        cp "$T/fake-runit" "$R/qxd/gens/$g/usr/bin/runit-init"
    done
    mkdir -p "$R/qxd/state/boot" "$R/dev" "$R/proc" "$R/run" "$R/sys"
    ln -s run/qxd/booted/usr "$R/usr"
    ln -s 2 "$R/qxd/gens/current"
    echo 1 >"$R/qxd/state/boot/good"

    # boot CMDLINE [GEN]: one boot of the fake root, the way the kernel does
    # it: qxd-boot of generation GEN (default 2) as PID 1.
    boot() {
        printf '%s\n' "$1" >"$T/cmdline"
        # unshare ignores SIGTERM while it waits: kill it, and --kill-child
        # takes the namespace's PID 1 along.
        timeout -s KILL "${BOOT_TIMEOUT:-10}" unshare --kill-child -m -p -f --propagation private sh -c '
            mount -t proc proc "$1/proc" && mount --bind "$2" "$1/proc/cmdline" || exit 99
            # BOOT_BLOCK_NEWROOT: a /run where the restored root cannot be
            # mounted (a file in place of /run/qxd/newroot).
            if [ -n "$4" ]; then
                mount -t tmpfs -o mode=0755 run "$1/run" && mkdir "$1/run/qxd" && : >"$1/run/qxd/newroot" || exit 98
            fi
            exec chroot "$1" "$3"' sh "${BOOT_ROOT:-$R}" "$T/cmdline" "/qxd/gens/${2:-2}/usr/lib/qxd/qxd-boot" \
            "${BOOT_BLOCK_NEWROOT:-}" >"$T/boot.out" 2>&1
    }
    tries() { cat "$R/qxd/state/boot/$1.tries" 2>/dev/null || echo none; }

    "$T/qxd-boot" >"$T/notpid1" 2>&1; _st=$?
    check "refuses to run as anything but PID 1" sh -c "test $_st = 1 && grep -q 'not PID 1' '$T/notpid1'"

    boot "root=UUID=x rw qxd.gen=2 quiet"
    cp "$T/boot.out" "$T/out"
    check "runit gets PID 1" has "$T/boot.out" '^pid=1$'
    check "/run/qxd/booted -> generation 2, /usr resolves" has "$T/boot.out" '^booted=../../qxd/gens/2$'
    check "/qxd is read-only for the system" has "$T/boot.out" '^qxd=ro$'
    check "unconfirmed generation: attempt 1 counted" test "$(tries 2)" = 1
    boot "root=UUID=x rw qxd.gen=2 quiet"
    check "attempt 2 counted" test "$(tries 2)" = 2
    boot "root=UUID=x rw qxd.gen=2 quiet"
    cp "$T/boot.out" "$T/out"
    check "after 2 failed boots: the last good generation" has "$T/boot.out" '^booted=../../qxd/gens/1$'
    check "... with the reason on the console" has "$T/boot.out" 'qxd-boot: generation 2 did not finish booting 2 times; starting generation 1'
    check "... and in /run/qxd/fallback" has "$T/boot.out" '^fallback=generation 2 did not finish'
    check "... the failed generation is not counted further" test "$(tries 2)" = 2
    boot "root=UUID=x rw qxd.gen=2 qxd.autorollback=0"
    check "qxd.autorollback=0 boots it anyway" sh -c "grep -q '^booted=../../qxd/gens/2$' '$T/boot.out' && test $(tries 2) = 3"
    echo 7 >"$R/qxd/state/boot/3.tries"
    boot "root=UUID=x rw qxd.gen=3" 3
    check "a generation picked in the menu is booted as asked" sh -c "grep -q '^booted=../../qxd/gens/3$' '$T/boot.out' && test $(tries 3) = 8"
    echo 2 >"$R/qxd/state/boot/good"; rm "$R/qxd/state/boot/2.tries"
    boot "root=UUID=x rw qxd.gen=2"
    check "confirmed generation (rover boot-ok): no counting" sh -c "grep -q '^booted=../../qxd/gens/2$' '$T/boot.out' && test $(tries 2) = none && grep -q '^fallback=none' '$T/boot.out'"
    boot "root=UUID=x rw quiet"
    check "no qxd.gen: the default generation" has "$T/boot.out" '^booted=../../qxd/gens/2$'
    boot "root=UUID=x rw qxd.gen=9"
    cp "$T/boot.out" "$T/out"
    check "missing generation: the default one, and why" sh -c "grep -q '^booted=../../qxd/gens/2$' '$T/boot.out' && grep -q 'generation 9 does not exist; starting generation 2' '$T/boot.out'"
    boot "root=UUID=x rw qxd.gen=../../etc"
    check "qxd.gen is a number or nothing" sh -c "grep -q '^booted=../../qxd/gens/2$' '$T/boot.out' && ! ls '$R/qxd/state/boot' | grep -q etc"
    rm "$R/qxd/gens/2/usr/bin/runit-init"
    BOOT_TIMEOUT=2 boot "root=UUID=x rw qxd.gen=2"; _st=$?
    cp "$T/boot.out" "$T/out"
    check "no runit: says so and stays up (PID 1 never exits)" test "$_st" = 137
    check "... after trying an emergency shell" sh -c "grep -q 'cannot start /usr/bin/runit-init' '$T/boot.out' && grep -q 'stopping here' '$T/boot.out'"
    cp "$T/fake-runit" "$R/qxd/gens/2/usr/bin/runit-init"
    boot "root=UUID=x rw qxd.gen=2 qxd.restore=pre-update-1"
    cp "$T/boot.out" "$T/out"
    check "qxd.restore on a root that is not Btrfs: says so, boots as usual" sh -c "grep -q 'qxd.restore needs a Btrfs root; booting without restoring' '$T/boot.out' && grep -q '^booted=../../qxd/gens/2$' '$T/boot.out'"
    check "... and leaves the reason for rover in /run/qxd/restore" sh -c "grep -qx 'restore:snapshot=pre-update-1' '$T/boot.out' && grep -qx 'result=failed' '$T/boot.out' && grep -qx 'reason=qxd.restore needs a Btrfs root' '$T/boot.out'"
fi

section "qxd-boot: restore points (a real Btrfs on a loop device)"
if [ "$(id -u)" != 0 ] || ! command -v unshare >/dev/null || ! command -v mkfs.btrfs >/dev/null ||
    ! command -v btrfs >/dev/null || ! command -v losetup >/dev/null || [ ! -x "$T/qxd-boot" ]; then
    echo "  skip  (needs root, unshare, mkfs.btrfs, btrfs, losetup)"
else
    BI=$T/btrfs.img BT=$T/btop BR=$T/broot
    truncate -s 200M "$BI"
    mkfs.btrfs -q "$BI"
    LOOP=$(losetup -f --show "$BI")
    mkdir -p "$BT" "$BR"
    mount "$LOOP" "$BT"
    bcleanup() {
        umount "$BR" 2>/dev/null; umount "$BT" 2>/dev/null; losetup -d "$LOOP" 2>/dev/null
        cleanup
    }
    trap bcleanup EXIT
    btrfs -q subvolume create "$BT/@"
    btrfs -q subvolume create "$BT/@snapshots"
    # The installed layout: the root in @, rover's snapshots in @snapshots.
    cp -a "$R"/. "$BT/@/"
    mkdir -p "$BT/@/etc"
    echo "state before the update" >"$BT/@/etc/marker"
    btrfs -q subvolume snapshot -r "$BT/@" "$BT/@snapshots/pre-update-1"
    echo "state after the update" >"$BT/@/etc/marker"
    mount -o subvol=@ "$LOOP" "$BR"
    BOOT_ROOT=$BR boot "root=UUID=x rw qxd.gen=2 quiet qxd.restore=pre-update-1"
    cp "$T/boot.out" "$T/out"
    check "restore: says what it did" has "$T/boot.out" 'qxd-boot: restored the system to snapshot pre-update-1; the state before is kept as @snapshots/before-restore-'
    check "... and boots the restored state at once (no reboot)" sh -c "grep -q '^marker=state before the update$' '$T/boot.out' && grep -q '^pid=1$' '$T/boot.out' && grep -q '^booted=../../qxd/gens/2$' '$T/boot.out'"
    check "... by the restored root's own qxd-boot, which restores nothing more" sh -c "! grep -q '^restore:' '$T/boot.out' && test \$(grep -c 'restored the system' '$T/boot.out') = 1"
    check "... the root subvolume is now a writable copy of the snapshot" sh -c "test \"\$(cat '$BT/@/etc/marker')\" = 'state before the update' && btrfs property get -ts '$BT/@' ro | grep -qx ro=false"
    aside=$(ls -d "$BT"/@snapshots/before-restore-* 2>/dev/null | head -n 1)
    check "... the state it replaced is kept, not deleted" sh -c "test -n '$aside' && test \"\$(cat '$aside/etc/marker')\" = 'state after the update'"
    check "... the snapshot itself is untouched (read-only)" sh -c "btrfs property get -ts '$BT/@snapshots/pre-update-1' ro | grep -qx ro=true && test \"\$(cat '$BT/@snapshots/pre-update-1/etc/marker')\" = 'state before the update'"
    check "... with a note for rover in /qxd/state/restored" sh -c "grep -qx 'snapshot=pre-update-1' '$BT/@/qxd/state/restored' && grep -qx 'aside=@snapshots/${aside##*/}' '$BT/@/qxd/state/restored'"
    umount "$BR"
    mount -o subvol=@ "$LOOP" "$BR"
    BOOT_ROOT=$BR boot "root=UUID=x rw qxd.gen=2 qxd.restore=pre-update-9"
    cp "$T/boot.out" "$T/out"
    check "a snapshot that is not there: says so, changes nothing" sh -c "grep -q 'no snapshot pre-update-9 in @snapshots; booting without restoring' '$T/boot.out' && grep -q '^marker=state before the update$' '$T/boot.out' && test \$(ls -d '$BT'/@snapshots/before-restore-* | wc -l) = 1"
    check "... reported in /run/qxd/restore" sh -c "grep -qx 'restore:snapshot=pre-update-9' '$T/boot.out' && grep -qx 'result=failed' '$T/boot.out' && grep -qx 'reason=no snapshot pre-update-9 in @snapshots' '$T/boot.out'"
    BOOT_ROOT=$BR boot "root=UUID=x rw qxd.gen=2 qxd.restore=../../@"
    cp "$T/boot.out" "$T/out"
    check "qxd.restore is a name, never a path" sh -c "grep -q 'is not a snapshot name; booting without restoring' '$T/boot.out' && test \$(ls -d '$BT'/@snapshots/before-restore-* | wc -l) = 1"
    echo "state after the restore" >"$BT/@/etc/marker"
    btrfs subvolume list "$BT" | awk '{ print $NF }' | sort >"$T/subvols.before"
    BOOT_ROOT=$BR BOOT_BLOCK_NEWROOT=1 boot "root=UUID=x rw qxd.gen=2 qxd.restore=pre-update-1"
    cp "$T/boot.out" "$T/out"
    btrfs subvolume list "$BT" | awk '{ print $NF }' | sort >"$T/subvols.after"
    check "the copy cannot be mounted: all undone, this boot goes on unchanged" sh -c "grep -q 'cannot mount the restored root: Not a directory; booting without restoring' '$T/boot.out' && grep -q '^marker=state after the restore$' '$T/boot.out' && grep -q '^booted=../../qxd/gens/2$' '$T/boot.out'"
    check "... the same subvolumes as before, @ the same state" sh -c "cmp -s '$T/subvols.before' '$T/subvols.after' && test \"\$(cat '$BT/@/etc/marker')\" = 'state after the restore'"
    check "... reported as failed" sh -c "grep -qx 'result=failed' '$T/boot.out' && grep -qx 'reason=cannot mount the restored root: Not a directory' '$T/boot.out'"
    # Two restores within one second want the same name for the state set
    # aside: the names of this second and the next few are taken here.
    umount "$BR"
    mount -o subvol=@ "$LOOP" "$BR"
    for _s in 0 1 2 3 4 5 6 7 8 9; do
        _d=$BT/@snapshots/before-restore-$(date -u -d "+$_s sec" +%Y%m%d-%H%M%S)
        mkdir -p "$_d" && : >"$_d/taken"
    done
    BOOT_ROOT=$BR boot "root=UUID=x rw qxd.gen=2 qxd.restore=pre-update-1"
    cp "$T/boot.out" "$T/out"
    _kept=$(sed -n 's|.*is kept as @snapshots/\(before-restore-[0-9-]*\)$|\1|p' "$T/boot.out")
    check "the name for the state set aside is taken: it gets -2" sh -c "case '$_kept' in before-restore-*-*-2) ;; *) exit 1 ;; esac &&
        test \$(stat -c %i '$BT/@snapshots/$_kept') = 256 && grep -qx 'aside=@snapshots/$_kept' '$BT/@/qxd/state/restored'"
fi

section "runit stage helpers"
F=$T/fake
mkdir -p "$F/etc/sysctl.d" "$F/usr/lib/sysctl.d" "$F/proc/sys/vm" "$F/proc/sys/kernel" "$F/proc/sys/net/ipv4/conf/eth0.100" \
    "$F/etc/modules-load.d" "$F/usr/lib/modules-load.d" "$T/bin"
for k in vm/swappiness vm/page-cluster kernel/hostname kernel/sysrq net/ipv4/ip_local_port_range net/ipv4/conf/eth0.100/forwarding; do
    echo 0 >"$F/proc/sys/$k"
done
cat >"$F/usr/lib/sysctl.d/10-qxd-memory.conf" <<'EOC'
# defaults of a package
vm.swappiness = 180
vm.page-cluster=0
kernel.sysrq = 16
EOC
printf 'vm.swappiness = 60\n' >"$F/etc/sysctl.d/10-qxd-memory.conf"
cat >"$F/etc/sysctl.d/50-local.conf" <<'EOC'
; an admin's file
  net.ipv4.ip_local_port_range =   32768	60999
net/ipv4/conf/eth0.100/forwarding = 1
-vm.no_such_knob = 1
vm.no_such_either = 1
not a setting
EOC
(QXD_ROOT=$F; . "$SYS/runit/functions"; sysctl_apply) >"$T/sysctl.out" 2>&1
check "sysctl.d: a file in /etc hides the same name in /usr/lib" test "$(cat "$F/proc/sys/vm/swappiness")" = 60
check "... and none of the hidden file's keys apply" sh -c "test \$(cat '$F/proc/sys/kernel/sysrq') = 0 && test \$(cat '$F/proc/sys/vm/page-cluster') = 0"
check "... blanks trimmed, inner blanks kept" test "$(cat "$F/proc/sys/net/ipv4/ip_local_port_range")" = "32768	60999"
check "... a key with slashes keeps its dots" test "$(cat "$F/proc/sys/net/ipv4/conf/eth0.100/forwarding")" = 1
check "... unknown keys reported, '-' keys silent, nothing created" sh -c "grep -q 'vm/no_such_either = 1: failed' '$T/sysctl.out' && ! grep -q no_such_knob '$T/sysctl.out' && ! ls '$F/proc/sys/vm' | grep -q no_such && grep -q 'not a key = value line' '$T/sysctl.out'"
printf 'zram\n# a comment\nbtusb ; and another\n' >"$F/usr/lib/modules-load.d/qxd.conf"
printf 'i915\n' >"$F/etc/modules-load.d/gpu.conf"
printf '#!/bin/sh\necho "modprobe $*" >>"%s/modprobe.log"\n' "$T" >"$T/bin/modprobe"; chmod +x "$T/bin/modprobe"
(PATH=$T/bin:$PATH QXD_ROOT=$F; . "$SYS/runit/functions"; modules_load)
check "modules-load.d: one modprobe for all, in name order" test "$(cat "$T/modprobe.log")" = "modprobe -ab i915 zram btusb"

section "services"
if command -v runsvdir >/dev/null && command -v sv >/dev/null; then
    S=$T/service
    mkdir -p "$S/bus" "$S/consumer"
    printf '#!/bin/sh\nsleep 2\ndate +%%s%%N >"%s/bus.ready"\nexec sleep 1000\n' "$T" >"$S/bus/run"
    printf '#!/bin/sh\nexec test -e "%s/bus.ready"\n' "$T" >"$S/bus/check"
    printf '#!/bin/sh\nPATH=%s:$PATH QXD_SV_WAIT=1 qxd-sv-wait bus || exit 1\ndate +%%s%%N >"%s/consumer.started"\nexec sleep 1000\n' "$SYS/bin" "$T" >"$S/consumer/run"
    mkdir -p "$S/lonely"
    printf '#!/bin/sh\nPATH=%s:$PATH qxd-sv-wait nobus 2>>"%s/lonely.err" || exit 1\nexec sleep 1000\n' "$SYS/bin" "$T" >"$S/lonely/run"
    chmod +x "$S"/*/run "$S/bus/check"
    SVDIR=$S runsvdir -P "$S" >/dev/null 2>&1 &
    RSV=$!
    for _i in $(seq 1 40); do [ -e "$T/consumer.started" ] && break; sleep 0.25; done
    check "qxd-sv-wait: a service starts once its dependency is up" sh -c "test -e '$T/consumer.started' && test \$(cat '$T/consumer.started') -gt \$(cat '$T/bus.ready')"
    check "... a missing dependency is named, the service retries" sh -c "test \$(grep -c 'service nobus is not enabled' '$T/lonely.err') -ge 2"
    SVDIR=$S sv -w 5 force-stop "$S"/* >/dev/null 2>&1
    SVDIR=$S sv exit "$S"/* >/dev/null 2>&1
    kill "$RSV" 2>/dev/null; wait "$RSV" 2>/dev/null

    # qxd-boot-ok with stand-ins: sv reports the getty's uptime, rover records.
    B=$T/bootok
    mkdir -p "$B/service/agetty-tty1" "$B/bin"
    printf '#!/bin/sh\nn=$(cat "%s/n" 2>/dev/null || echo 0); n=$((n + 1)); echo $n >"%s/n"\necho "run: $3: (pid 42) $((n * 10))s"\n' "$B" "$B" >"$B/bin/sv"
    printf '#!/bin/sh\necho "$*" >>"%s/rover.log"\n' "$B" >"$B/bin/rover"
    printf '#!/bin/sh\n[ "$1" = infinity ] && exit 0\n' >"$B/bin/sleep"
    chmod +x "$B/bin/"*
    sed "s|/run/qxd/boot-ok|$B/boot-ok|g" "$SYS/sv/qxd-boot-ok/run" >"$B/run"
    (cd "$B" && PATH=$B/bin:$PATH SVDIR=$B/service sh ./run) >"$T/bootok.out" 2>&1
    cp "$T/bootok.out" "$T/out"
    check "qxd-boot-ok: confirms the boot after 30 s of a running getty" sh -c "test \$(cat '$B/n') = 3 && grep -qx boot-ok '$B/rover.log' && test -e '$B/boot-ok' && grep -q 'agetty-tty1 up for 30s' '$T/bootok.out'"
else
    echo "  skip  (needs runit: runsvdir and sv)"
fi
# The getty's arguments, with stand-ins for setsid and agetty: a virtual
# console and the first serial port, from the same script.
G=$T/getty
mkdir -p "$G/bin" "$G/agetty-tty2" "$G/agetty-ttyS0"
printf '#!/bin/sh\nexec "$@"\n' >"$G/bin/setsid"
printf '#!/bin/sh\necho "$*" >"%s/args"\n' "$G" >"$G/bin/agetty"
chmod 755 "$G/bin/setsid" "$G/bin/agetty"
(cd "$G/agetty-tty2" && PATH=$G/bin:$PATH sh "$SYS/sv/agetty-tty1/run")
check "getty: a virtual console at 38400 as linux" test "$(cat "$G/args")" = "--noclear tty2 38400 linux"
(cd "$G/agetty-ttyS0" && PATH=$G/bin:$PATH sh "$SYS/sv/agetty-tty1/run")
check "getty: the serial port, speeds from 115200 down, as vt220" \
    test "$(cat "$G/args")" = "--noclear ttyS0 115200,57600,38400,9600 vt220"
printf 'GETTY_ARGS="--noclear --skip-login"\n' >"$G/agetty-ttyS0/conf"
(cd "$G/agetty-ttyS0" && PATH=$G/bin:$PATH sh "$SYS/sv/agetty-tty1/run")
check "getty: GETTY_ARGS from ./conf" test "$(cat "$G/args")" = "--noclear --skip-login ttyS0 115200,57600,38400,9600 vt220"

# which: the path a shell would run, -a every match, -s only the status.
W=$T/which
mkdir -p "$W/a" "$W/b" "$W/c"
printf '#!/bin/sh\n' >"$W/a/tool"; cp "$W/a/tool" "$W/b/tool"; : >"$W/c/tool"
chmod 755 "$W/a/tool" "$W/b/tool"
SH=$(command -v sh) # PATH below names only the test directories
wh() { PATH="$W/c:$W/a:$W/b" "$SH" "$SYS/bin/which" "$@"; }
check "which: the first executable in PATH (not a plain file before it)" test "$(wh tool)" = "$W/a/tool"
check "which -a: every match in PATH order" test "$(wh -a tool | tr '\n' ' ')" = "$W/a/tool $W/b/tool "
check "which: a missing command is named, exit 1" sh -c "
    out=\$(PATH='$W/a' '$SH' '$SYS/bin/which' tool nosuch 2>&1); rc=\$?
    test \$rc = 1 && test \"\$out\" = \"\$(printf '%s\\n%s' '$W/a/tool' 'which: no nosuch in ($W/a)')\""
check "which -s: nothing printed, only the status" sh -c "
    test -z \"\$(PATH='$W/a' '$SH' '$SYS/bin/which' -s tool nosuch 2>&1)\"; PATH='$W/a' '$SH' '$SYS/bin/which' -s tool"
check "which: a path is checked as it is" test "$(wh "$W/a/tool")" = "$W/a/tool"
check "which: no command or a wrong option is wrong usage (2)" sh -c "
    sh '$SYS/bin/which' 2>/dev/null; a=\$?; sh '$SYS/bin/which' -x ls 2>/dev/null; b=\$?; test \$a\$b = 22"

for f in "$SYS"/sv/*/run "$SYS"/sv/*/check "$SYS"/bin/* "$SYS"/runit/1 "$SYS"/runit/2 "$SYS"/runit/3 "$SYS"/runit/ctrlaltdel; do
    [ -L "$f" ] || sh -n "$f" || echo "syntax: $f"
done >"$T/out" 2>&1
check "every script parses" test ! -s "$T/out"
if command -v shellcheck >/dev/null; then
    check "shellcheck (warnings)" shellcheck -s sh -S warning -e SC1091,SC2034 "$SYS"/runit/1 "$SYS"/runit/2 "$SYS"/runit/3 \
        "$SYS"/runit/ctrlaltdel "$SYS"/runit/functions "$SYS"/bin/qxd-sv-wait "$SYS"/bin/qxd-sv-log "$SYS"/bin/which $(ls "$SYS"/sv/*/run "$SYS"/sv/*/check | grep -v /log/)
fi

section "qxd-base package"
ROVER=$SYS/../rover/bin/rover
if "$ROVER" build -o "$T/pkgs" "$SYS" >"$T/out" 2>&1; then
    ok "rover build system/"
    P=$(ls "$T"/pkgs/qxd-base-*.qpkg)
    zstd -dcq "$P" | tar -tvf - >"$T/pkg.list"
    zstd -dcq "$P" | tar -xOf - .qxd/meta >"$T/pkg.meta"
    check "qxd-boot inside" has "$T/pkg.list" ' usr/lib/qxd/qxd-boot$'
    check "/etc/runit/* as links in etc-defaults" sh -c "grep -q 'etc-defaults/runit/1 -> /usr/lib/qxd/runit/1' '$T/pkg.list' && grep -q 'etc-defaults/runit/stopit -> /run/runit/stopit' '$T/pkg.list'"
    check "getty on tty1-6 and ttyS0, provides sv:" sh -c "grep -q 'sv:agetty-tty6' '$T/pkg.meta' && grep -q 'sv:agetty-ttyS0' '$T/pkg.meta' && grep -q 'sv:qxd-boot-ok' '$T/pkg.meta'"
    check "which in /usr/bin" has "$T/pkg.list" ' usr/bin/which$'
    check "activation at the next boot" has "$T/pkg.meta" '^activation=boot$'
    check "depmod trigger: modules.dep made per generation" has "$T/pkg.list" ' usr/share/qxd/triggers/depmod$'
    # The trigger as rover runs it on a foreign host, with a stand-in depmod.
    mkdir -p "$T/gen/usr/lib/modules/7.3.9-qxd/kernel" "$T/gen/usr/lib/modules/7.3.9-qxd-old" "$T/bin"
    printf '#!/bin/sh\necho "$*" >>"%s/depmod.args"\n' "$T" >"$T/bin/depmod"
    chmod 755 "$T/bin/depmod"
    zstd -dcq "$P" | tar -xOf - usr/share/qxd/triggers/depmod | sed -n 's/^exec=//p' >"$T/trigger.sh"
    check "... runs depmod for each kernel with modules, from the generation's usr" sh -c "
        QXD_GEN_ROOT='$T/gen' PATH='$T/bin:$PATH' sh '$T/trigger.sh' && test \"\$(cat '$T/depmod.args')\" = '-b $T/gen/usr 7.3.9-qxd'"
    check "rescue shell before services (qxd.rescue), sulogin outside the live medium" sh -c "
        grep -q 'qxd.rescue' '$SYS/runit/1' && grep -q 'sulogin' '$SYS/runit/1'"
else
    bad "rover build system/"
fi

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
