#!/bin/sh
# shellcheck disable=SC2016 # the scripts given to "inside" expand in the root
# Stage 1.3: the build tools of stage 2, built inside the root by the root's
# own clang (stage 1.2), the way stage 2 will build every package: in a
# chroot that sees none of the build machine's programs, libraries or
# variables (bootstrap/chroot.sh).
#
#   pkgconf          .pc lookups (also as pkg-config)
#   perl             autoconf, automake, texinfo and openssl's Configure
#   python           meson, ninja's configure, many build scripts
#   gperf bison flex m4's companions: generated lexers, parsers, hash tables
#   autoconf automake
#                    configure scripts and Makefile.in from their sources
#   gettext          msgfmt for translations, autopoint for autoreconf
#   texinfo          makeinfo, install-info
#   bc               the kernel's build computes constants with it
#   cmake ninja meson
#                    the other build systems
#
#   sh bootstrap/stage1/03-chroot-tools.sh [STEP...]
#
# Each finished step leaves a mark in $QXD_WORK/stage1/done and is skipped on
# the next run; name steps to run only those (again). Sources are unpacked
# into the root's /usr/src/stage1 (so no build-machine path ends up in a
# binary) and removed after their step.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
. "$here/../env.sh"
. "$here/../chroot.sh"

S=$QXD_SYSROOT
W=$QXD_WORK/stage1
[ "$(id -u)" = 0 ] || die "needs root: the builds run in chroot $S"
[ -x "$S/usr/bin/clang" ] || die "the root has no clang yet (bootstrap/stage1/02-llvm.sh)"
[ -x "$S/usr/bin/make" ] || die "the root has no make yet (bootstrap/stage1/01-cross-tools.sh)"
mkdir -p "$W/done" "$W/logs" "$S/usr/src/stage1"

# unpack TARBALL: its sources in the root's /usr/src/stage1; sets $top to the
# directory as seen inside the root.
unpack() {
    _t=$QXD_SOURCES/$1
    [ -f "$_t" ] || die "missing $_t (bootstrap/fetch.sh $1)"
    _d=$(tar -tf "$_t" | head -n 1 | cut -d/ -f1)
    [ -n "$_d" ] || die "$1: empty tarball"
    rm -rf "${S:?}/usr/src/stage1/$_d"
    tar -C "$S/usr/src/stage1" --no-same-owner -xf "$_t"
    top=/usr/src/stage1/$_d
}

# inside SCRIPT: SCRIPT run by the root's bash in the root, in $top, with the
# compiler and flags every package of the root is built with.
inside() {
    chroot_run "$S" /usr/bin/env \
        CC=cc CXX=c++ AR=ar NM=nm RANLIB=ranlib STRIP=strip \
        CFLAGS="$QXD_CFLAGS" CXXFLAGS="$QXD_CFLAGS" LDFLAGS="$QXD_LDFLAGS" \
        JOBS="$QXD_JOBS" top="$top" \
        /usr/bin/bash -euxo pipefail -c "cd \"\$top\"; $1"
}

# done_with: the build tree goes once the package is installed, and so do
# libtool archives (.la): pkg-config describes the libraries, and .la files
# drag their dependencies into every link.
done_with() {
    rm -rf "${S:?}$top"
    find "$S/usr/lib" -name '*.la' -type f -delete
}

step_pkgconf() {
    unpack pkgconf-2.5.1.tar.xz
    inside '
        ./configure --prefix=/usr --disable-static
        make -j"$JOBS"
        make install
        ln -sf pkgconf /usr/bin/pkg-config
        ln -sf pkgconf.1 /usr/share/man/man1/pkg-config.1'
    done_with
}

step_perl() {
    unpack perl-5.44.0.tar.xz
    # The layout of LFS and of most distributions: core, vendor (packages)
    # and site (the administrator's) libraries apart. The link flags are
    # set whole, as Gentoo does: Configure fills in its defaults (with the
    # -shared of the modules) only for unset ones, and "-A" sets them before
    # that. libperl is static here: a shared one is found through a RUNPATH
    # into its CORE directory, and the root has none (the perl of stage 2
    # has libperl.so in /usr/lib).
    inside '
        v=5.44
        sh Configure -des -D prefix=/usr -D vendorprefix=/usr -U useshrplib \
            -D privlib=/usr/lib/perl5/$v/core_perl -D archlib=/usr/lib/perl5/$v/core_perl \
            -D sitelib=/usr/lib/perl5/$v/site_perl -D sitearch=/usr/lib/perl5/$v/site_perl \
            -D vendorlib=/usr/lib/perl5/$v/vendor_perl -D vendorarch=/usr/lib/perl5/$v/vendor_perl \
            -D man1dir=/usr/share/man/man1 -D man3dir=/usr/share/man/man3 \
            -D optimize="$CFLAGS" -D ldflags="$LDFLAGS" -D lddlflags="-shared $CFLAGS $LDFLAGS"
        make -j"$JOBS"
        make install'
    done_with
}

step_python() {
    unpack Python-3.15.3.tar.xz
    # No pip (no network in the builds anyway), no copy of libpython.a.
    inside '
        ./configure --prefix=/usr --enable-shared --without-ensurepip \
            --without-static-libpython --disable-test-modules
        make -j"$JOBS"
        make install'
    done_with
}

step_gperf() {
    unpack gperf-3.3.tar.gz
    inside '
        ./configure --prefix=/usr --docdir=/usr/share/doc/gperf-3.3
        make -j"$JOBS"
        make install'
    done_with
}

step_bison() {
    unpack bison-3.8.2+dfsg.tar.xz
    # The free-software repack has no manual (GFDL with invariant sections):
    # as in Debian's build, a stub stands in for it and every file the info
    # manual depends on gets one old date, so that make does not try to
    # rebuild it; the stub manual is not installed.
    inside '
        echo "@setfilename bison.info" >doc/bison.texi
        install -d doc/figs
        touch --date="Jan 01 2000" doc/bison.info doc/bison.help \
            doc/figs/example.txt doc/figs/example-reduce.txt doc/figs/example-shift.txt \
            doc/*.texi build-aux/cross-options.pl src/getargs.c
        ./configure --prefix=/usr --docdir=/usr/share/doc/bison-3.8.2
        make -j"$JOBS"
        make install
        rm -f /usr/share/info/bison.info*'
    done_with
}

step_flex() {
    unpack flex-2.6.4.tar.gz
    inside '
        ./configure --prefix=/usr --disable-static --docdir=/usr/share/doc/flex-2.6.4
        make -j"$JOBS"
        make install
        ln -sf flex /usr/bin/lex
        ln -sf flex.1 /usr/share/man/man1/lex.1'
    done_with
}

step_autoconf() {
    unpack autoconf-2.73.tar.xz
    inside '
        ./configure --prefix=/usr
        make -j"$JOBS"
        make install'
    done_with
}

step_automake() {
    unpack automake-1.19.tar.xz
    inside '
        ./configure --prefix=/usr --docdir=/usr/share/doc/automake-1.19
        make -j"$JOBS"
        make install'
    done_with
}

step_gettext() {
    unpack gettext-1.0.tar.xz
    inside '
        ./configure --prefix=/usr --disable-static --docdir=/usr/share/doc/gettext-1.0 \
            --disable-java --disable-csharp --without-emacs --without-git
        make -j"$JOBS"
        make install'
    done_with
}

step_texinfo() {
    unpack texinfo-7.3.tar.xz
    # texi2any in Perl alone: its C parts are private libraries found
    # through a RUNPATH (/usr/lib/texi2any/lib), which the root does not have.
    inside '
        ./configure --prefix=/usr --disable-perl-xs
        make -j"$JOBS"
        make install'
    done_with
}

step_bc() {
    unpack bc-1.07.1.tar.gz
    # GNU bc turns its math library into a C header with an ed script; the
    # root has no ed, so the same five edits are made with sed.
    cat >"$S$top/bc/fix-libmath_h" <<'EOF'
#!/bin/sh
# The edits of the original ed script: '{"' before the first line, '",'
# after every line, '"' before every line but the first, the last line
# removed, and ',0}' for the final comma.
sed -e '1s/^/{"/' -e 's/$/",/' -e '2,$s/^/"/' libmath.h | sed '$d' | sed '$s/,$/,0}/' >libmath.h.new
mv libmath.h.new libmath.h
EOF
    chmod 755 "$S$top/bc/fix-libmath_h"
    inside '
        ./configure --prefix=/usr --with-readline --mandir=/usr/share/man --infodir=/usr/share/info
        make -j"$JOBS"
        make install'
    done_with
}

step_cmake() {
    unpack cmake-4.4.5.tar.gz
    # The libraries CMake needs come with it (no curl, libarchive, ... in
    # the root yet); its curl is built without TLS: builds have no network.
    inside '
        ./bootstrap --prefix=/usr --parallel="$JOBS" --no-system-libs --no-qt-gui \
            --mandir=/share/man --docdir=/share/doc/cmake-4.4.5 -- \
            -DCMAKE_BUILD_TYPE=Release -DCMAKE_USE_OPENSSL=OFF -DBUILD_TESTING=OFF
        make -j"$JOBS"
        make install'
    done_with
}

step_ninja() {
    unpack ninja-1.13.2.tar.gz
    inside '
        python3 configure.py --bootstrap
        install -m 755 ninja /usr/bin/ninja'
    done_with
}

step_meson() {
    unpack meson-1.12.1.tar.gz
    # One file, run by the root's python3: meson's own zipapp.
    inside '
        python3 packaging/create_zipapp.py --outfile /usr/bin/meson --interpreter /usr/bin/python3 --compress .
        meson --version'
    done_with
}

ALL="pkgconf perl python gperf bison flex autoconf automake gettext texinfo bc cmake ninja meson"
named=1
if [ $# -eq 0 ]; then
    named=''
    # shellcheck disable=SC2086 # one word per step
    set -- $ALL
fi
for s; do
    case " $ALL " in *" $s "*) ;; *) die "unknown step $s (steps: $ALL)" ;; esac
done
trap 'chroot_umount "$S"' EXIT
trap 'exit 130' HUP INT TERM
chroot_mount "$S"
for s; do
    if [ -z "$named" ] && [ -f "$W/done/$s" ]; then
        echo "$s: done (name it to build it again)"
        continue
    fi
    step "stage 1.3: $s"
    log=$W/logs/$s.log
    rm -f "$W/done/$s"
    # Not "if (step)": set -e is off for every command run from a condition.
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
rmdir "$S/usr/src/stage1" 2>/dev/null || true
step "stage 1.3 done: check the root with bootstrap/tests/stage1.sh"
