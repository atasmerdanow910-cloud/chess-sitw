#!/bin/sh
# Stage 1.1: the tools of a working root, cross-built by the stage-0 clang
# into the target root that stage 0 made (glibc, libc++, llvm-libgcc). After
# this and 02-llvm.sh, the root can run a shell, configure scripts and make,
# and compile with its own clang: stage 1.3 and stage 2 build inside it.
#
#   compression  zlib, zstd, xz, bzip2 (libraries and programs)
#   terminal     ncurses (wide characters), readline
#   shell        bash (also /usr/bin/sh)
#   userland     coreutils, findutils, diffutils, grep, sed, gawk, tar, gzip,
#                make, patch, m4, file
#
#   sh bootstrap/stage1/01-cross-tools.sh [STEP...]
#
# Each finished step leaves a mark in $QXD_WORK/stage1/done and is skipped on
# the next run; name steps to run only those (again). The sources are the
# checked tarballs of bootstrap/sources (bootstrap/fetch.sh). No GCC: the
# programs that run on the build machine during a build (ncurses' tic,
# file's magic compiler, bash's mkbuiltins) are built by the host's clang,
# and none of them is installed.
set -eu
. "$(dirname "$0")/../env.sh"

S=$QXD_SYSROOT T=$QXD_TOOLS TGT=$QXD_TARGET
W=$QXD_WORK/stage1
HOST_CC=${QXD_HOST_CC:-/usr/bin/clang}
BUILD=x86_64-pc-linux-gnu
[ -x "$T/bin/$TGT-clang" ] || die "no cross compiler $T/bin/$TGT-clang (stage 0)"
[ -f "$S/usr/lib/libc.so.6" ] || die "no glibc in $S (bootstrap/stage0/02-sysroot.sh)"

CC=$T/bin/$TGT-clang CXX=$T/bin/$TGT-clang++
AR=$T/bin/llvm-ar NM=$T/bin/llvm-nm RANLIB=$T/bin/llvm-ranlib STRIP=$T/bin/llvm-strip
OBJCOPY=$T/bin/llvm-objcopy OBJDUMP=$T/bin/llvm-objdump READELF=$T/bin/llvm-readelf
# No build directory in the binaries: __FILE__ names /usr/src/NAME.
CFLAGS="$QXD_CFLAGS -ffile-prefix-map=$W/src=/usr/src"
CXXFLAGS=$CFLAGS
LDFLAGS=$QXD_LDFLAGS
# Helpers that run during the build, on the build machine.
CC_FOR_BUILD=$HOST_CC BUILD_CC=$HOST_CC HOSTCC=$HOST_CC
# .pc files of the target root, with its paths.
PKG_CONFIG_LIBDIR=$S/usr/lib/pkgconfig:$S/usr/share/pkgconfig PKG_CONFIG_SYSROOT_DIR=$S
# coreutils and tar refuse to configure as root unless told it is on purpose
# (the build runs as root to own the files of the root it builds).
FORCE_UNSAFE_CONFIGURE=1
export CC CXX AR NM RANLIB STRIP OBJCOPY OBJDUMP READELF CFLAGS CXXFLAGS LDFLAGS \
    CC_FOR_BUILD BUILD_CC HOSTCC PKG_CONFIG_LIBDIR PKG_CONFIG_SYSROOT_DIR FORCE_UNSAFE_CONFIGURE
mkdir -p "$W/done" "$W/src" "$W/logs"

# src TARBALL: a fresh copy of its sources under $W/src; cd there.
src() {
    _t=$QXD_SOURCES/$1
    [ -f "$_t" ] || die "missing $_t (bootstrap/fetch.sh $1)"
    _top=$(tar -tf "$_t" | head -n 1 | cut -d/ -f1)
    [ -n "$_top" ] || die "$1: empty tarball"
    rm -rf "${W:?}/src/$_top"
    tar -C "$W/src" -xf "$_t"
    cd "$W/src/$_top"
}

# cross_configure ARGS...: autoconf for the target, /usr layout, no NLS (the
# final packages of stage 2 have it).
cross_configure() {
    ./configure --prefix=/usr --libdir=/usr/lib --libexecdir=/usr/lib \
        --build="$BUILD" --host="$TGT" --disable-nls "$@"
}

# host_build DIR CONFIGURE-ARGS...: configure in DIR (under the source tree)
# for the build machine, with the host clang and none of the target flags.
host_build() {
    _d=$1
    shift
    mkdir -p "$_d"
    (cd "$_d" && env -u CFLAGS -u CXXFLAGS -u LDFLAGS -u AR -u NM -u RANLIB -u STRIP \
        -u PKG_CONFIG_LIBDIR -u PKG_CONFIG_SYSROOT_DIR \
        CC="$HOST_CC" CXX="${HOST_CC}++" ../configure "$@")
}

# installed: the libtool archives go; nothing in the root needs them.
installed() { rm -f "$S"/usr/lib/*.la; }

# needs FILE LIB...: FILE (relative to the root) is linked against each LIB.
# Optional features (gzip in zstd, zlib in libmagic) are switched off without
# an error when a library is missing; this turns that into an error.
needs() {
    _f=$S/$1
    shift
    for _l; do
        "$T/bin/llvm-readelf" -d "$_f" | grep -q "(NEEDED).*\[$_l\]" || die "${_f#"$S"} is not linked against $_l"
    done
}

step_zlib() {
    src zlib-1.3.2.tar.xz
    # zlib.map names symbols a build may lack (gz_intmax only exists where
    # limits.h has no INT_MAX), and lld refuses such a version script unless
    # told otherwise (--no-undefined-version is its default since lld 16).
    # Without the flag configure's shared-library test fails and zlib falls
    # back to a static library without a word of error (Gentoo's zlib has
    # the same flag for lld).
    LDFLAGS="$LDFLAGS -Wl,--undefined-version" CHOST=$TGT ./configure --prefix=/usr --libdir=/usr/lib --shared
    if ! grep -q '^SHAREDLIBV=libz\.so\.1\.3\.2$' Makefile || ! grep -q '^all: static shared' Makefile; then
        die "zlib: configure fell back to a static-only build (see configure.log)"
    fi
    make -j"$QXD_JOBS"
    make DESTDIR="$S" install
    rm -f "$S/usr/lib/libz.a"
    if [ ! -f "$S/usr/lib/libz.so.1.3.2" ] || [ ! -L "$S/usr/lib/libz.so" ]; then die "zlib: libz.so was not installed"; fi
}

step_xz() {
    src xz-5.8.3.tar.xz
    cross_configure --disable-static --disable-doc
    make -j"$QXD_JOBS"
    make DESTDIR="$S" install
    installed
}

step_zstd() {
    src zstd-1.5.7.tar.gz
    # The library (multi-threaded) and the zstd program, which also reads
    # gzip and xz (zlib and liblzma are in the root by now).
    make -j"$QXD_JOBS" prefix=/usr libdir=/usr/lib lib-mt
    make -j"$QXD_JOBS" -C programs prefix=/usr zstd-release
    make DESTDIR="$S" prefix=/usr libdir=/usr/lib -C lib install-shared install-includes install-pc
    make DESTDIR="$S" prefix=/usr -C programs install
    needs usr/bin/zstd libz.so.1 liblzma.so.5
}

step_bzip2() {
    src bzip2-1.0.8.tar.gz
    # The shared library and the bzip2 linked to it come from their own
    # makefile; bzip2recover from the main one.
    # That makefile links without LDFLAGS (no -z now, no --as-needed).
    # shellcheck disable=SC2016 # make's variables, not the shell's
    sed -i -e 's/^\t$(CC) -shared /\t$(CC) $(LDFLAGS) -shared /' \
        -e 's/^\t$(CC) $(CFLAGS) -o bzip2-shared /\t$(CC) $(CFLAGS) $(LDFLAGS) -o bzip2-shared /' Makefile-libbz2_so
    grep -q 'LDFLAGS) -shared' Makefile-libbz2_so && grep -q 'LDFLAGS) -o bzip2-shared' Makefile-libbz2_so
    make -f Makefile-libbz2_so CC="$CC" CFLAGS="$CFLAGS -fPIC -D_FILE_OFFSET_BITS=64" LDFLAGS="$LDFLAGS"
    make CC="$CC" CFLAGS="$CFLAGS -D_FILE_OFFSET_BITS=64" LDFLAGS="$LDFLAGS" bzip2recover
    install -m755 bzip2-shared "$S/usr/bin/bzip2"
    install -m755 bzip2recover bzdiff bzgrep bzmore "$S/usr/bin/"
    for l in bunzip2 bzcat; do ln -sf bzip2 "$S/usr/bin/$l"; done
    ln -sf bzdiff "$S/usr/bin/bzcmp"
    ln -sf bzgrep "$S/usr/bin/bzegrep"
    ln -sf bzgrep "$S/usr/bin/bzfgrep"
    ln -sf bzmore "$S/usr/bin/bzless"
    install -m644 bzlib.h "$S/usr/include/"
    install -m755 libbz2.so.1.0.8 "$S/usr/lib/"
    for l in libbz2.so.1.0 libbz2.so.1 libbz2.so; do ln -sf libbz2.so.1.0.8 "$S/usr/lib/$l"; done
}

step_ncurses() {
    src ncurses-6.6+20260608.tar.gz
    # Installing the terminfo database runs tic: one for the build machine.
    host_build build-host AWK=gawk
    make -C build-host/include
    make -C build-host/progs tic
    cross_configure --mandir=/usr/share/man --with-manpage-format=normal \
        --with-shared --without-normal --with-cxx-shared --without-debug \
        --without-ada --disable-stripping --enable-widec \
        --enable-pc-files --with-pkg-config-libdir=/usr/lib/pkgconfig AWK=gawk
    make -j"$QXD_JOBS"
    make DESTDIR="$S" TIC_PATH="$PWD/build-host/progs/tic" install
    # Programs that ask for -lncurses, -lcurses (or form, menu, panel) or
    # <curses.h> without wide characters get the wide libraries, which do both.
    for l in ncurses form panel menu; do
        ln -sf "lib${l}w.so" "$S/usr/lib/lib$l.so"
        ln -sf "${l}w.pc" "$S/usr/lib/pkgconfig/$l.pc"
    done
    ln -sf libncursesw.so "$S/usr/lib/libcurses.so"
    sed -e 's/^#if.*XOPEN.*$/#if 1/' -i "$S/usr/include/curses.h"
}

step_readline() {
    src readline-8.3.tar.gz
    # Its shared-library rules add -Wl,-rpath,/usr/lib (as LFS, take it out).
    sed -i 's/-Wl,-rpath,[^ ]*//' support/shobj-conf
    # A reinstall would keep the libraries it replaces as lib*.so.8.3.old,
    # which ldconfig can pick up (as LFS: install without them).
    sed -i '/MV.*old/d' Makefile.in
    sed -i '/{OLDSUFF}/c:' support/shlib-install
    cross_configure --disable-static --with-curses
    make -j"$QXD_JOBS" SHLIB_LIBS=-lncursesw
    make DESTDIR="$S" SHLIB_LIBS=-lncursesw install
    installed
}

step_bash() {
    src bash-5.3.tar.xz
    # bash's own copy of readline: the installed one would need run-time
    # checks that cannot run when cross-compiling. Some of bash's own checks
    # run a test program too; without one, configure takes a cautious answer
    # that is wrong for glibc on Linux. These are the answers a native
    # configure finds:
    #   wexitstatus_offset  the exit status sits 8 bits up in a wait status
    #                       (0 makes "exit 1" under lastpipe read as signal 1)
    #   printf_a_format     printf's %a works
    #   getcwd_malloc       getcwd(NULL, 0) allocates
    #   sys_named_pipes     mkfifo works
    #   unusable_rtsigs     real-time signals are usable
    #   ulimit_maxfds       ulimit(4) reports the descriptor limit
    cross_configure --without-bash-malloc \
        bash_cv_wexitstatus_offset=8 bash_cv_printf_a_format=yes bash_cv_getcwd_malloc=yes \
        bash_cv_sys_named_pipes=present bash_cv_unusable_rtsigs=no bash_cv_ulimit_maxfds=yes
    make -j"$QXD_JOBS"
    make DESTDIR="$S" install
    ln -sf bash "$S/usr/bin/sh"
}

step_coreutils() {
    src coreutils-9.10.tar.xz
    cross_configure --enable-install-program=hostname --enable-no-install-program=kill,uptime
    make -j"$QXD_JOBS"
    make DESTDIR="$S" install
}

step_findutils() {
    src findutils-4.11.0.tar.xz
    cross_configure --localstatedir=/var/lib/locate
    make -j"$QXD_JOBS"
    make DESTDIR="$S" install
}

step_diffutils() {
    src diffutils-3.12.tar.xz
    # A check gnulib cannot run when cross-compiling; glibc's strcasecmp works.
    cross_configure gl_cv_func_strcasecmp_works=y
    make -j"$QXD_JOBS"
    make DESTDIR="$S" install
}

step_grep() {
    src grep-3.12.tar.xz
    cross_configure
    make -j"$QXD_JOBS"
    make DESTDIR="$S" install
}

step_sed() {
    src sed-4.9.tar.xz
    cross_configure
    make -j"$QXD_JOBS"
    make DESTDIR="$S" install
}

step_gawk() {
    src gawk-5.3.2.tar.xz
    # The extras (awk scripts for profile.d) are not wanted. Debian's tarball
    # has no manual (Files-Excluded: doc/*.texi doc/*.info): its directory is
    # left out, and, as in Debian's build, empty stand-ins with an old date
    # keep awklib from extracting its programs from the manual again (they
    # come extracted in the tarball, newer than the stand-ins).
    sed -i -e 's/extras//' -e '/^SUBDIRS = /s/ doc / /' Makefile.in
    grep -q '^SUBDIRS = support \. .* awklib po test$' Makefile.in
    cross_configure
    touch --date="Jan 01 2000" doc/gawktexi.in doc/sidebar.awk doc/gawk.texi doc/gawk.info \
        doc/gawkinet.texi doc/gawkinet.info doc/gawkworkflow.texi doc/gawkworkflow.info \
        doc/pm-gawk.texi doc/pm-gawk.info
    make -j"$QXD_JOBS"
    make DESTDIR="$S" install
    installed
}

step_tar() {
    src tar-1.35+dfsg.tar.xz
    cross_configure
    make -j"$QXD_JOBS"
    make DESTDIR="$S" install
}

step_gzip() {
    src gzip-1.14.tar.xz
    cross_configure
    make -j"$QXD_JOBS"
    make DESTDIR="$S" install
}

step_make() {
    src make-dfsg-4.4.1.tar.xz
    # The free-software repack has no doc/ at all (the manual is under the
    # GFDL with invariant sections; the man page went with it): neither
    # configure nor make may go there.
    sed -i 's| doc/Makefile||' configure
    sed -i -e 's/^SUBDIRS = lib po doc$/SUBDIRS = lib po/' -e 's|^man_MANS = doc/make.1$|man_MANS =|' Makefile.in
    if grep -q '^ac_config_files=.*doc/Makefile' configure || ! grep -q '^SUBDIRS = lib po$' Makefile.in ||
        grep -q 'doc/' Makefile.in; then
        echo "make: doc/ still referenced" >&2
        return 1
    fi
    cross_configure --without-guile
    # make's default $(CXX) is the C++ compiler configure was given: here the
    # cross compiler of the build machine, which the root does not have.
    sed -i 's|^#define MAKE_CXX .*|#define MAKE_CXX "c++"|' src/config.h
    grep -qx '#define MAKE_CXX "c++"' src/config.h
    make -j"$QXD_JOBS"
    make DESTDIR="$S" install
}

step_patch() {
    src patch-2.8.1.tar.xz
    cross_configure
    make -j"$QXD_JOBS"
    make DESTDIR="$S" install
}

step_m4() {
    src m4-1.4.21.tar.xz
    cross_configure
    make -j"$QXD_JOBS"
    make DESTDIR="$S" install
}

step_file() {
    src file-5.47.tar.gz
    # The magic database is compiled by a file of the same version that runs
    # on the build machine.
    host_build build-host --disable-bzlib --disable-libseccomp --disable-xzlib --disable-zlib --disable-zstdlib
    make -C build-host -j"$QXD_JOBS"
    cross_configure --disable-static
    make -j"$QXD_JOBS" FILE_COMPILE="$PWD/build-host/src/file"
    make DESTDIR="$S" install
    installed
    needs usr/lib/libmagic.so.1 libz.so.1 liblzma.so.5 libbz2.so.1.0 libzstd.so.1
}

ALL="zlib xz zstd bzip2 ncurses readline bash coreutils findutils diffutils grep sed gawk tar gzip make patch m4 file"
named=1
if [ $# -eq 0 ]; then
    named=''
    # shellcheck disable=SC2086 # one word per step
    set -- $ALL
fi
for s; do
    case " $ALL " in *" $s "*) ;; *) die "unknown step $s (steps: $ALL)" ;; esac
done
for s; do
    if [ -z "$named" ] && [ -f "$W/done/$s" ]; then
        echo "$s: done (name it to build it again)"
        continue
    fi
    step "stage 1.1: $s"
    log=$W/logs/$s.log
    rm -f "$W/done/$s"
    # Not "if (step)": set -e is off for every command run from a condition,
    # and a failure halfway through a step would go unnoticed.
    set +e
    (set -ex; "step_$s") >"$log" 2>&1
    rc=$?
    set -e
    if [ "$rc" -ne 0 ]; then
        tail -n 40 "$log" >&2
        die "$s failed (exit $rc, log: $log)"
    fi
    touch "$W/done/$s"
    echo "$s: ok"
done
step "stage 1.1 done: check it with bootstrap/tests/stage1.sh"
