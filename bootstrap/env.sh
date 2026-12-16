# Qxd Linux bootstrap environment. Source this file; do not execute it.
#
#   QXD_ROOT     everything the bootstrap makes, outside the build trees
#   QXD_TOOLS    stage-0 compiler: host binaries (clang, lld, llvm-*); never enters a chroot
#   QXD_SYSROOT  the target root being built: stage 0 puts the C library and the LLVM
#                runtimes there, stage 1 the native toolchain; stage 2 builds inside it
#   QXD_SOURCES  downloaded sources, checked by bootstrap/fetch.sh against bootstrap/sources
#   QXD_WORK     build trees, outside the target root
#   QXD_TARGET   target triple: x86_64, GNU C library (built by clang), vendor "qxd"

QXD_ROOT=${QXD_ROOT:-/mnt/qxd}
QXD_TOOLS=${QXD_TOOLS:-$QXD_ROOT/tools}
QXD_SYSROOT=${QXD_SYSROOT:-$QXD_ROOT/sysroot}
QXD_SOURCES=${QXD_SOURCES:-$QXD_ROOT/sources}
QXD_WORK=${QXD_WORK:-/mnt/qxd-work}
QXD_TARGET=x86_64-qxd-linux-gnu
QXD_JOBS=${QXD_JOBS:-$(nproc)}

# Baseline x86-64 (v1): runs on old laptops (Core 2, early AMD64) too.
QXD_CFLAGS="-O2 -pipe -march=x86-64 -mtune=generic -fstack-protector-strong -D_FORTIFY_SOURCE=2"
QXD_LDFLAGS="-Wl,-O1,--as-needed,-z,relro,-z,now"

LC_ALL=POSIX
PATH=$QXD_TOOLS/bin:/usr/bin:/usr/sbin:/bin:/sbin
export QXD_ROOT QXD_TOOLS QXD_SYSROOT QXD_SOURCES QXD_WORK QXD_TARGET QXD_JOBS QXD_CFLAGS QXD_LDFLAGS LC_ALL PATH

# Versions pinned for the bootstrap (bumped together, then rebuilt).
LLVM_VER=23.1.7
LINUX_VER=7.3.9
GLIBC_VER=2.44
export LLVM_VER LINUX_VER GLIBC_VER

die() { printf 'qxd-bootstrap: %s\n' "$*" >&2; exit 1; }
step() { printf '\n==> %s\n' "$*"; }
