#!/bin/sh
# bootstrap/stage2/build.sh [--bootstrap] [-o OUT] RECIPE...: build Qxd
# packages natively with rover, each one in a root of its own:
#
#   - the root is the stage-1 root seen through an overlay: the build writes
#     into a scratch layer that is thrown away afterwards, the stage-1 root
#     itself is never changed, and every package starts from the same state;
#   - no network: the build runs in a network namespace of its own, which
#     has nothing but a loopback; the sources are fetched before (rover
#     fetch, on the build machine, checked against the recipe) into
#     $QXD_WORK/srccache, which the build sees read-only;
#   - a mount namespace of its own: what a build or its tests mount goes
#     away with it, the machine never sees it;
#   - rover and the recipe come from this checkout, read-only;
#   - only the output directory is written (default $QXD_WORK/stage2/pkgs),
#     and the build logs ($QXD_WORK/stage2/logs/RECIPE.log).
#
# --bootstrap is the first pass: the stage-1 root has the build tools, but
# no packages of them yet, so a recipe's makedepends are taken from the root
# and the packages are marked for the second pass (rover build --bootstrap).
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
. "$here/env.sh"
. "$here/chroot.sh"
top=$(cd "$here/.." && pwd)
S=$QXD_SYSROOT
W=$QXD_WORK/stage2
CACHE=$QXD_WORK/srccache
OUT=$W/pkgs
LOGS=$W/logs
boot=
while [ $# -gt 0 ]; do
    case $1 in
    --bootstrap) boot=--bootstrap; shift ;;
    -o) OUT=$2; shift 2 ;;
    -*) die "unknown option $1" ;;
    *) break ;;
    esac
done
[ $# -gt 0 ] || die "usage: $0 [--bootstrap] [-o OUT] RECIPE..."
[ -x "$S/usr/bin/clang" ] && [ -x "$S/usr/bin/cmake" ] || die "no stage-1 root at $S (bootstrap/stage1)"
for t in unshare chroot mount umount; do command -v "$t" >/dev/null || die "$t is missing"; done
mkdir -p "$OUT" "$CACHE" "$W" "$LOGS"
OUT=$(cd "$OUT" && pwd)

# Brings up the loopback interface of the current network namespace
# (SIOCGIFFLAGS, then SIOCSIFFLAGS with IFF_UP), with the Python of the root.
lo_up='import fcntl, socket, struct
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
r = fcntl.ioctl(s, 0x8913, struct.pack("16sh22x", b"lo", 0))
flags = struct.unpack("16sh22x", r)[1]
fcntl.ioctl(s, 0x8914, struct.pack("16sh22x", b"lo", flags | 1))'

# build_etc ROOT: what programs and their test suites expect in /etc of any
# system, unless the root has it: the users root and nobody with their
# groups, localhost, an empty fstab. (In the build's scratch layer: the
# stage-1 root itself does not change.)
build_etc() {
    [ -e "$1/etc/passwd" ] || printf '%s\n' 'root:x:0:0:root:/root:/usr/bin/sh' \
        'nobody:x:65534:65534:nobody:/var/empty:/usr/bin/false' >"$1/etc/passwd"
    [ -e "$1/etc/group" ] || printf '%s\n' 'root:x:0:' 'tty:x:5:' 'wheel:x:10:' 'nobody:x:65534:' >"$1/etc/group"
    [ -e "$1/etc/hosts" ] || printf '%s\n' '127.0.0.1 localhost' '::1 localhost' >"$1/etc/hosts"
    [ -e "$1/etc/fstab" ] || echo '# <file system> <mount point> <type> <options> <dump> <pass>' >"$1/etc/fstab"
}

# bind_ro SRC DST: SRC seen read-only at DST.
bind_ro() {
    mkdir -p "$2"
    mount --bind "$1" "$2"
    mount -o remount,bind,ro "$2"
}

# mounts_under DIR: the mount points at DIR and below it, the deepest first.
mounts_under() {
    awk -v r="$1" '$5 == r || index($5, r "/") == 1 { print $5 }' /proc/self/mountinfo | LC_ALL=C sort -r
}

# The mounts of one build root, and its scratch layer (also after a failed
# build). Nothing is removed while anything is still mounted in it.
B=
teardown() {
    [ -n "$B" ] || return 0
    mounts_under "$B" | while read -r m; do umount "$m" 2>/dev/null || umount -l "$m"; done
    if [ -n "$(mounts_under "$B")" ]; then
        echo "stage2: still mounted under $B, left as it is:" >&2
        mounts_under "$B" >&2
        B=
        return 1
    fi
    rm -rf "${B:?}"
    B=
}
trap teardown EXIT
trap 'exit 130' INT TERM

# 1. Sources, with network, on the build machine.
for r in "$@"; do
    [ -f "$r/QBUILD" ] || die "no QBUILD in $r"
done
step "fetching the sources into $CACHE"
ROVER_SRCCACHE=$CACHE "$top/rover/bin/rover" fetch "$@"

# 2. One sterile root per recipe.
for r in "$@"; do
    rd=$(cd "$r" && pwd)
    name=${rd##*/}
    B=$W/root-$name
    teardown # what a killed run left
    B=$W/root-$name
    mkdir -p "$B/upper" "$B/work" "$B/root"
    mount -t overlay qxd-stage2 -o "lowerdir=$S,upperdir=$B/upper,workdir=$B/work" "$B/root" ||
        die "cannot mount an overlay of $S"
    chroot_mount "$B/root"
    build_etc "$B/root"
    bind_ro "$top/rover" "$B/root/qxd/rover"
    bind_ro "$rd" "$B/root/qxd/recipes/$name"
    bind_ro "$CACHE" "$B/root/qxd/cache"
    mkdir -p "$B/root/qxd/out" "$B/root/qxd/logs"
    mount --bind "$OUT" "$B/root/qxd/out"
    mount --bind "$LOGS" "$B/root/qxd/logs"
    # The time of the recipe's last change: the same bytes on every rebuild.
    sde=$(git -C "$rd" log -1 --format=%ct -- . 2>/dev/null || true)
    [ -n "$sde" ] || sde=1
    step "building $name in a sterile root (no network)${boot:+, first pass}"
    # In the build's namespaces: loopback up (test suites talk to 127.0.0.1
    # and ::1; there is no other interface), then the build.
    unshare --net --uts --ipc --mount sh -c 'chroot "$1" /usr/bin/python3 -I -c "$2" && shift 2 && exec "$@"' sh \
        "$B/root" "$lo_up" chroot "$B/root" /usr/bin/env -i \
        HOME=/root PATH=/usr/bin LC_ALL=C.UTF-8 TERM=dumb TMPDIR=/tmp \
        SOURCE_DATE_EPOCH="$sde" ROVER_SRCCACHE=/qxd/cache ROVER_LOGDIR=/qxd/logs ROVER_JOBS="$QXD_JOBS" ROVER_KEEP= \
        /usr/bin/sh /qxd/rover/bin/rover build $boot -o /qxd/out "/qxd/recipes/$name" ||
        die "$name: the build failed (log: $LOGS/$name.log)"
    teardown
done
step "packages in $OUT"
ls -l "$OUT"
