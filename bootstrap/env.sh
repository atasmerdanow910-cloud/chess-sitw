# Qxd Linux bootstrap environment. Source this file; do not execute it.
#
#   QXD_ROOT     target root filesystem, also the sysroot of the cross toolchain
#   QXD_TOOLS    stage-1 toolchain (host binaries: clang, lld, llvm-*), removed after stage 2
#   QXD_SOURCES  downloaded sources, checked by bootstrap/fetch.sh against bootstrap/sources
#   QXD_WORK     build trees, outside the target root
#   QXD_TARGET   target triple: x86_64, musl libc, vendor "qxd"

QXD_ROOT=${QXD_ROOT:-/mnt/qxd}
QXD_TOOLS=${QXD_TOOLS:-$QXD_ROOT/tools}
QXD_SOURCES=${QXD_SOURCES:-$QXD_ROOT/sources}
QXD_WORK=${QXD_WORK:-/mnt/qxd-work}
QXD_TARGET=x86_64-qxd-linux-musl
QXD_JOBS=${QXD_JOBS:-$(nproc)}

# Baseline x86-64 (v1): runs on old laptops (Core 2, early AMD64) too.
QXD_CFLAGS="-O2 -pipe -march=x86-64 -mtune=generic -fstack-protector-strong -D_FORTIFY_SOURCE=2"
QXD_LDFLAGS="-Wl,-O1,--as-needed,-z,relro,-z,now"

LC_ALL=POSIX
PATH=$QXD_TOOLS/bin:/usr/bin:/usr/sbin:/bin:/sbin
export QXD_ROOT QXD_TOOLS QXD_SOURCES QXD_WORK QXD_TARGET QXD_JOBS QXD_CFLAGS QXD_LDFLAGS LC_ALL PATH

# Versions pinned for the bootstrap (bumped together, then rebuilt).
LLVM_VER=23.1.7
LINUX_VER=7.3
MUSL_VER=1.2.5
export LLVM_VER LINUX_VER MUSL_VER

die() { printf 'qxd-bootstrap: %s\n' "$*" >&2; exit 1; }
step() { printf '\n==> %s\n' "$*"; }
