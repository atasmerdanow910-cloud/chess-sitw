# shellcheck shell=sh
# bootstrap/chroot.sh: the virtual file systems of the target root while
# programs run inside it (the stage 1 test, stage 1.3, stage 2), and nothing
# of them left behind afterwards. Source it after env.sh.
#
#   chroot_mount ROOT    /dev, /dev/pts, /dev/shm, /proc, /sys, /run
#   chroot_umount ROOT   all of them again (also after a failed build)
#   chroot_run ROOT CMD...
#                        CMD in ROOT, with a clean environment: PATH=/usr/bin,
#                        HOME=/root, LC_ALL=C.UTF-8 and nothing of the host's
#                        variables
#
# /dev is not the host's /dev bound into the root, as LFS does it: it is a
# fresh tmpfs with only the device nodes a build uses. Removing the root by
# mistake while it is mounted (rm -rf) then cannot reach a device of the
# build machine, and no node is left in the root's own /dev directory.

# chroot_mounted DIR: DIR is a mount point (exactly; not a directory under one).
chroot_mounted() {
    awk -v m="$1" '$5 == m { f = 1 } END { exit !f }' /proc/self/mountinfo
}

chroot_mount() {
    _cr=$(cd "$1" && pwd -P) || die "no root $1"
    [ "$_cr" != / ] || die "chroot_mount: refusing the build machine's own /"
    if chroot_mounted "$_cr/dev"; then
        chroot_umount "$_cr" # left over from a run that was killed
    fi
    mkdir -p "$_cr/dev" "$_cr/proc" "$_cr/sys" "$_cr/run" "$_cr/tmp"
    chmod 1777 "$_cr/tmp"
    mount -t tmpfs -o mode=0755,nosuid,size=16m qxd-dev "$_cr/dev" || die "cannot mount a tmpfs on $_cr/dev"
    # The nodes of the kernel's memory devices and the controlling terminal
    # (major and minor numbers: Documentation/admin-guide/devices.txt).
    for _n in null:1:3 zero:1:5 full:1:7 random:1:8 urandom:1:9 tty:5:0; do
        _name=${_n%%:*} _mm=${_n#*:}
        mknod -m 666 "$_cr/dev/$_name" c "${_mm%:*}" "${_mm#*:}" || die "cannot make $_cr/dev/$_name"
    done
    ln -s /proc/self/fd "$_cr/dev/fd"
    ln -s /proc/self/fd/0 "$_cr/dev/stdin"
    ln -s /proc/self/fd/1 "$_cr/dev/stdout"
    ln -s /proc/self/fd/2 "$_cr/dev/stderr"
    mkdir -m 0755 "$_cr/dev/pts"
    mkdir -m 1777 "$_cr/dev/shm"
    # Pseudo-terminals of the root's own (newinstance): the test suites of
    # expect and of Python open some.
    if mount -t devpts -o newinstance,ptmxmode=0666,mode=0620,gid=5 qxd-devpts "$_cr/dev/pts" 2>/dev/null; then
        ln -s pts/ptmx "$_cr/dev/ptmx"
    else
        echo "chroot: no devpts here; programs in $_cr cannot open pseudo-terminals" >&2
    fi
    mount -t tmpfs -o mode=1777,nosuid,nodev qxd-shm "$_cr/dev/shm"
    mount -t proc -o nosuid,nodev,noexec qxd-proc "$_cr/proc" || die "cannot mount proc on $_cr/proc"
    mount -t sysfs -o ro,nosuid,nodev,noexec qxd-sys "$_cr/sys" || die "cannot mount sysfs on $_cr/sys"
    mount -t tmpfs -o mode=0755,nosuid,nodev qxd-run "$_cr/run"
}

chroot_umount() {
    _cr=$(cd "$1" && pwd -P) || return 0
    [ "$_cr" != / ] || return 0
    for _m in run sys proc dev/shm dev/pts dev; do
        if chroot_mounted "$_cr/$_m"; then
            umount "$_cr/$_m" 2>/dev/null || umount -l "$_cr/$_m" ||
                echo "chroot: $_cr/$_m is still mounted" >&2
        fi
    done
}

chroot_run() {
    _cr=$1
    shift
    chroot "$_cr" /usr/bin/env -i HOME=/root PATH=/usr/bin LC_ALL=C.UTF-8 TERM=dumb "$@"
}
