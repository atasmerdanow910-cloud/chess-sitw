# rover: build .qpkg packages from QBUILD recipes.
# shellcheck shell=sh disable=SC2154
#
#   rover build [-o OUTDIR] [--isa x86-64|x86-64-v3] [--repo REPODIR] RECIPE_DIR...
#
# A recipe is a shell file of variables (name, version, rev, summary, license,
# source, sha256, build_style, depends...) and optional do_* functions that
# replace the steps of the build style. The build itself follows the
# packaging policy: merged /usr, /etc moved to etc-defaults, no setuid, no
# .la, stripped ELF, automatic split into lib<soname>, -dev and -doc, and
# automatic so:/cmd:/sv:/pc: dependencies and provides.

_isa_flags() {
    case $1 in
    x86-64) echo "-march=x86-64 -mtune=generic" ;;
    x86-64-v3) echo "-march=x86-64-v3 -mtune=generic" ;;
    *) die "$(t "unknown ISA level $1" "неизвестный уровень ISA $1")" ;;
    esac
}

_is_elf() { [ "$(head -c 4 "$1" 2>/dev/null | od -An -tx1 | tr -d ' \n')" = 7f454c46 ]; }

_tool() { # VAR name: prefer llvm-<name>, fall back to the host tool
    if have "llvm-$2"; then eval "$1=llvm-$2"; else eval "$1=$2"; fi
}

# Option (USE flag) handling: defaults from $options ("+lto -doc"), overridden
# by $ROVER_OPTIONS (the [build.options.<name>] tables of system.toml).
option() {
    local _on _o
    _on=
    for _o in $options ${ROVER_OPTIONS:-}; do
        case $_o in "+$1") _on=1 ;; "-$1") _on= ;; esac
    done
    [ -n "$_on" ]
}

# Move paths matching glob $2 (relative to $1) into package dir $3.
vmove() {
    local _vm_f _vm_rel
    for _vm_f in $1/$2; do
        [ -e "$_vm_f" ] || [ -L "$_vm_f" ] || continue
        _vm_rel=${_vm_f#"$1"/}
        mkdir -p "$3/$(dirname "$_vm_rel")"
        mv "$_vm_f" "$3/$_vm_rel"
    done
}

# Library package name from a SONAME: libfoo.so.1 -> libfoo1, libfoo2.so.1 -> libfoo2-1.
_soname_pkg() {
    local _base _maj
    _base=${1%%.so.*} _maj=${1#*.so.}
    _maj=${_maj%%.*}
    case $_base in *[0-9]) echo "$_base-$_maj" ;; *) echo "$_base$_maj" ;; esac
}

# sources_get fetch|unpack: download and check the sources of the recipe whose
# variables are set (into $SRCCACHE); with unpack, also unpack them into $W/src.
#   URL                a file, checked by the matching word of sha256
#   URL>NAME           the same, kept as NAME (GitHub's archives are all TAG.tar.gz)
#   git+URL#TAG        a git tag, checked by the commit it must point at (the
#                      matching word of sha256: the full commit id), kept as a tar
#                      of that commit: a build needs no git and no network
#   PATH               a file or directory of the recipe (sha256 SKIP)
# Tar archives and .zip files are unpacked, anything else is copied.
sources_get() {
    local _i _s _as _want _f _repo _tag _got
    _i=0
    for _s in $source; do
        _i=$((_i + 1))
        _want=$(printf '%s\n' "$sha256" | awk -v i="$_i" '{ print $i }')
        _as=
        case $_s in *'>'*) _as=${_s##*>} _s=${_s%>*} ;; esac
        case $_as in */* | .*) die "QBUILD: $(t "bad file name after '>': $_as" "плохое имя файла после '>': $_as")" ;; esac
        case $_s in
        git+*://*)
            case $_s in *'#'?*) ;; *) die "QBUILD: $(t "a git source needs #TAG: $_s" "у git-источника нет #ТЕГ: $_s")" ;; esac
            _repo=${_s#git+} _tag=${_s##*#}
            _repo=${_repo%#*}
            printf '%s\n' "$_want" | grep -qx '[0-9a-f]\{40\}' ||
                die "QBUILD: $(t "sha256 must give the commit of $_tag for $_s" "в sha256 должен быть коммит $_tag для $_s")"
            _f=$SRCCACHE/${_as:-$name-$version}-git-$_want.tar
            if [ ! -f "$_f" ]; then
                have git || die "$(t "git is needed to fetch $_s (run rover fetch where it is)" \
                                     "для $_s нужен git (выполните rover fetch там, где он есть)")"
                say "$(t fetching скачиваю) $_repo $_tag"
                rm -rf "$_f.git"
                git -c advice.detachedHead=false clone -q --bare --depth 1 --branch "$_tag" "$_repo" "$_f.git" ||
                    { rm -rf "$_f.git"; die "$(t "cannot download" "не удалось скачать") $_s"; }
                _got=$(git -C "$_f.git" rev-parse 'HEAD^{commit}')
                if [ "$_got" != "$_want" ]; then
                    rm -rf "$_f.git"
                    die "$(t "checksum mismatch" "контрольная сумма не совпала"): $_s $(t "is commit" "это коммит") $_got"
                fi
                git -C "$_f.git" archive --format=tar --prefix="$name-$version/" -o "$_f.part" "$_want" ||
                    { rm -rf "$_f.git" "$_f.part"; die "$(t "cannot download" "не удалось скачать") $_s"; }
                mv "$_f.part" "$_f"
                rm -rf "$_f.git"
            fi ;;
        *://*)
            # Nothing is downloaded that cannot be checked.
            [ -n "$_want" ] && [ "$_want" != SKIP ] ||
                die "QBUILD: $(t "no sha256 for $_s" "нет sha256 для $_s")"
            _f=$SRCCACHE/${_as:-${_s##*/}}
            if [ ! -f "$_f" ]; then
                say "$(t fetching скачиваю) $_s"
                { curl -fL --retry 3 -o "$_f.part" "$_s" && mv "$_f.part" "$_f"; } ||
                    die "$(t "cannot download" "не удалось скачать") $_s"
            fi
            [ "$(sha256 "$_f")" = "$_want" ] || die "$(t "checksum mismatch" "контрольная сумма не совпала"): $_s" ;;
        *)
            _f=$recipedir/$_s
            if [ -n "$_want" ] && [ "$_want" != SKIP ] && [ "$(sha256 "$_f")" != "$_want" ]; then
                die "$(t "checksum mismatch" "контрольная сумма не совпала"): $_s"
            fi ;;
        esac
        [ "$1" = unpack ] || continue
        case $_f in
        *.tar | *.tar.* | *.tgz | *.tbz2 | *.txz) tar -C "$W/src" -xf "$_f" ;;
        *.zip) unzip_to "$_f" "$W/src" ;;
        *) cp -a "$_f" "$W/src/$_as" ;;
        esac
    done
}

# Unpack zip file $1 into $2 with what the build root has: bsdtar, unzip or
# Python (each keeps the files inside $2).
unzip_to() {
    if have bsdtar; then bsdtar -C "$2" -xf "$1"
    elif have unzip; then unzip -q "$1" -d "$2"
    elif have python3; then python3 -I -m zipfile -e "$1" "$2"
    else die "$(t "unpacking $1 needs bsdtar, unzip or python3" "чтобы распаковать $1, нужен bsdtar, unzip или python3")"
    fi
}

# --- the build, run in a subshell so recipes cannot leak state ---------------------
build_recipe() {
    set -e
    recipedir=$1 W=$2
    umask 022
    name= version= rev= summary= license= url= source= sha256= build_style=gnu wrksrc=
    depends= makedepends= provides= conflicts= activation= sysusers= tmpfiles= kernel=
    options= configure_args= make_args= make_install_args= nostrip= nosplit= isa_variants=
    srcdir= destdir=$W/dest
    # shellcheck disable=SC1091
    . "$recipedir/QBUILD"
    for _v in name version rev summary license; do
        eval "_x=\${$_v}"
        [ -n "$_x" ] || die "QBUILD: $(t "variable $_v is not set" "не задана переменная $_v")"
    done
    case $version in *-*) die "QBUILD: $(t "version must not contain '-'" "версия не должна содержать '-'")" ;; esac
    case $rev in *[!0-9]* | '') die "QBUILD: $(t 'rev must be a number' 'rev должен быть числом')" ;; esac
    [ -f "$ROVER_SHARE/styles/$build_style.sh" ] ||
        die "QBUILD: $(t "unknown build_style $build_style" "неизвестный build_style $build_style")"
    # shellcheck disable=SC1090
    . "$ROVER_SHARE/styles/$build_style.sh"

    log=$W/build.log
    : >"$log"
    _ok=
    trap '[ -n "$_ok" ] || { printf "%s\n" "--- $log" >&2; tail -n 40 "$log" >&2; }' EXIT

    # Reproducibility: fixed time, locale, umask; no network during the build.
    if [ -z "${SOURCE_DATE_EPOCH:-}" ]; then
        SOURCE_DATE_EPOCH=$(git -C "$recipedir" log -1 --format=%ct -- . 2>/dev/null || true)
        [ -n "$SOURCE_DATE_EPOCH" ] || SOURCE_DATE_EPOCH=1
    fi
    export SOURCE_DATE_EPOCH TZ=UTC

    # 1. Sources: download, verify, unpack.
    mkdir -p "$SRCCACHE"
    sources_get unpack
    if [ -n "$wrksrc" ]; then srcdir=$W/src/$wrksrc
    elif [ -d "$W/src/$name-$version" ]; then srcdir=$W/src/$name-$version
    else srcdir=$W/src; fi

    # 2. Build environment.
    ISA=${ROVER_ISA:-x86-64}
    CC=${ROVER_CC:-clang} CXX=${ROVER_CXX:-clang++}
    _tool AR ar; _tool NM nm; _tool RANLIB ranlib; _tool STRIP strip; _tool OBJCOPY objcopy; _tool READELF readelf
    JOBS=${ROVER_JOBS:-$(nproc 2>/dev/null || echo 2)}
    CFLAGS="-O2 -pipe -fstack-protector-strong -fstack-clash-protection -D_FORTIFY_SOURCE=3 -fPIE"
    CFLAGS="$CFLAGS -fno-semantic-interposition $(_isa_flags "$ISA") -ffile-prefix-map=$W=."
    LDFLAGS="-Wl,-O1,--as-needed,-z,relro,-z,now"
    CPPFLAGS=
    if option lto && "$CC" --version 2>/dev/null | grep -q clang; then
        CFLAGS="$CFLAGS -flto=thin"; LDFLAGS="$LDFLAGS -flto=thin -fuse-ld=lld"
    fi
    [ -z "${ROVER_CFLAGS_EXTRA:-}" ] || CFLAGS="$CFLAGS $ROVER_CFLAGS_EXTRA"
    CXXFLAGS=$CFLAGS
    export CC CXX AR NM RANLIB STRIP OBJCOPY READELF CFLAGS CXXFLAGS CPPFLAGS LDFLAGS LC_ALL=C.UTF-8

    # 3. Build dependencies from binary packages into a private sysroot. The
    # first pass of stage 2 (--bootstrap) has no packages yet: it takes them
    # from the build root (stage 1) and marks the package for a rebuild.
    if [ -n "$makedepends" ] && [ -n "${ROVER_BOOTSTRAP:-}" ]; then
        echo "bootstrap: makedepends from the build root: $makedepends" >>"$log"
    elif [ -n "$makedepends" ]; then
        [ -n "${BUILD_REPO:-}" ] && [ -f "$BUILD_REPO/index" ] ||
            die "$(t "makedepends need --repo with an index" "для makedepends нужен --repo с индексом")"
        for _d in $makedepends; do printf '%s\tmakedepends\n' "$_d"; done >"$W/bworld"
        awk -f "$ROVER_LIB/solve.awk" -v INDEX="$BUILD_REPO/index" -v WORLD="$W/bworld" >"$W/bplan"
        while IFS="$TAB" read -r _id _n _v _file _rest; do
            zstd -dcq "$BUILD_REPO/$_file" | tar -C "$W/sysroot" -xf - usr 2>/dev/null || true
        done <"$W/bplan"
        CPPFLAGS="-I$W/sysroot/usr/include"
        LDFLAGS="$LDFLAGS -L$W/sysroot/usr/lib -Wl,-rpath-link,$W/sysroot/usr/lib"
        PKG_CONFIG_PATH=$W/sysroot/usr/lib/pkgconfig:$W/sysroot/usr/share/pkgconfig
        PATH=$W/sysroot/usr/bin:$PATH
        export CPPFLAGS LDFLAGS PKG_CONFIG_PATH PATH
    fi

    # 4. Steps: recipe functions (do_*) replace those of the build style.
    # The log names each step and who does it, even when it prints nothing.
    _step() {
        if command -v "do_$1" >/dev/null 2>&1; then
            echo "==> $1: do_$1 of the recipe"; "do_$1"
        else
            echo "==> $1: $build_style"; "style_$1"
        fi
    }
    say "$(t building собираю) $name $version-$rev ($ISA, $build_style)"
    cd "$srcdir"
    for _p in "$recipedir"/patches/*.patch; do
        [ -f "$_p" ] || continue
        patch -p1 -N --no-backup-if-mismatch <"$_p" >>"$log" 2>&1 ||
            die "$(t "patches/${_p##*/} does not apply (log: $log)" "patches/${_p##*/} не накладывается (журнал: $log)")"
    done
    _step prepare >>"$log" 2>&1
    _step configure >>"$log" 2>&1
    _step build >>"$log" 2>&1
    if [ -n "${ROVER_NOCHECK:-}" ]; then echo "==> check: skipped (ROVER_NOCHECK)" >>"$log"
    else _step check >>"$log" 2>&1; fi
    mkdir -p "$destdir"
    _step install >>"$log" 2>&1

    # 5. Policy fixups of the installed tree.
    cd "$destdir"
    for _x in bin sbin usr/sbin; do
        [ -d "$_x" ] && [ ! -L "$_x" ] || continue
        mkdir -p usr/bin; vmove "$_x" '*' usr/bin; rmdir "$_x"
    done
    for _x in lib lib64 usr/lib64; do
        [ -d "$_x" ] && [ ! -L "$_x" ] || continue
        mkdir -p usr/lib; vmove "$_x" '*' usr/lib; rmdir "$_x"
    done
    if [ -d etc ]; then
        mkdir -p usr/share/qxd/etc-defaults
        cp -a etc/. usr/share/qxd/etc-defaults/
        rm -rf etc
    fi
    for _x in var run srv opt home root tmp boot dev proc sys mnt usr/local; do
        [ ! -e "$_x" ] || die "$(t "policy: /$_x in the package (declare tmpfiles=/sysusers= instead)" \
                                   "политика: /$_x в пакете (используйте tmpfiles=/sysusers=)")"
    done
    mkdir -p usr
    find usr -name '*.la' -type f -exec rm -f {} +
    rm -f usr/share/info/dir usr/lib/charset.alias
    _bad=$(find usr \( -perm -4000 -o -perm -2000 \) -print | head -n 5)
    [ -z "$_bad" ] || die "$(t "policy: setuid/setgid files (use caps= in meta)" "политика: setuid/setgid файлы (используйте caps=)"): $_bad"
    _bad=$(find usr -type f -perm -0002 -print | head -n 5)
    [ -z "$_bad" ] || die "$(t "policy: world-writable files" "политика: файлы с записью для всех"): $_bad"
    # Stripped, but .comment stays: every program and library still says
    # which compiler and linker made it (readelf -p .comment).
    if [ -z "$nostrip" ]; then
        find usr -type f \( -path 'usr/bin/*' -o -path 'usr/lib/*' \) ! -name '*.ko*' ! -name '*.a' ! -name '*.o' |
            while read -r _f; do
                _is_elf "$_f" || continue
                case $_f in
                *.so | *.so.*) "$STRIP" --strip-unneeded --keep-section=.comment "$_f" 2>/dev/null || true ;;
                *) "$STRIP" --strip-all --keep-section=.comment "$_f" 2>/dev/null || true ;;
                esac
            done
    fi

    # 6. Split into packages.
    P=$W/pkg
    rm -rf "$P"; mkdir -p "$P/$name"
    mv "$destdir/usr" "$P/$name/usr"
    _libpkgs=
    if [ -z "$nosplit" ]; then
        D=$P/$name-dev; mkdir -p "$D"
        for _g in usr/include usr/lib/pkgconfig usr/share/pkgconfig usr/lib/cmake usr/share/aclocal 'usr/lib/*.a'; do
            vmove "$P/$name" "$_g" "$D"
        done
        for _f in "$P/$name"/usr/lib/lib*.so; do
            [ -L "$_f" ] && vmove "$P/$name" "usr/lib/${_f##*/}" "$D"
        done
        O=$P/$name-doc; mkdir -p "$O"
        for _g in usr/share/doc usr/share/man usr/share/info usr/share/gtk-doc; do
            vmove "$P/$name" "$_g" "$O"
        done
        for _f in "$P/$name"/usr/lib/lib*.so.*; do
            [ -f "$_f" ] && [ ! -L "$_f" ] && _is_elf "$_f" || continue
            _so=$("$READELF" -d "$_f" 2>/dev/null | sed -n 's/.*(SONAME).*\[\(.*\)\].*/\1/p')
            case $_so in *.so.[0-9]*) ;; *) continue ;; esac
            _lp=$(_soname_pkg "$_so")
            mkdir -p "$P/$_lp"
            for _l in "$P/$name"/usr/lib/*; do
                [ -L "$_l" ] && [ "$(readlink "$_l")" = "${_f##*/}" ] && vmove "$P/$name" "usr/lib/${_l##*/}" "$P/$_lp"
            done
            vmove "$P/$name" "usr/lib/${_f##*/}" "$P/$_lp"
            case " $_libpkgs " in *" $_lp "*) ;; *) _libpkgs="$_libpkgs $_lp" ;; esac
        done
    fi

    # 7. Metadata, automatic dependencies, archives.
    _input=$({
        cat "$recipedir/QBUILD"; cat "$recipedir"/patches/*.patch 2>/dev/null || true
        # In-tree sources (no URL) count with their content, not their SKIP.
        for _s in $source; do
            case $_s in *://*) continue ;; esac
            (cd "$recipedir" && find "$_s" \( -type f -o -type l \) | LC_ALL=C sort | while IFS= read -r _x; do
                if [ -L "$_x" ]; then echo "$_x -> $(readlink "$_x")"; else sha256sum "$_x"; fi
            done)
        done
        echo "$sha256 $ISA $CFLAGS $LDFLAGS ${ROVER_OPTIONS:-} $ROVER_VERSION ${ROVER_BOOTSTRAP:+bootstrap}" | sed "s|$W|@W@|g"
        cat "$W/bplan" 2>/dev/null | cut -f1 || true
        "$CC" --version 2>/dev/null | head -n 1
    } | sha256sum | cut -c1-16)
    _built=$(date -u -d "@$SOURCE_DATE_EPOCH" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo 1970-01-01T00:00:00Z)
    mkdir -p "$BUILD_OUT"
    # (A glob, not $(ls): a failing command in the words of "for" would not
    # stop the build, and it would end "well" without a package.)
    _made=0
    for _d in "$P"/*; do
        [ -d "$_d" ] || continue
        _pk=${_d##*/}
        mkdir -p "$_d/usr" "$_d/.qxd"
        _nfiles=$(find "$_d/usr" ! -type d | wc -l)
        if [ "$_nfiles" -eq 0 ]; then
            if [ "$_pk" != "$name" ] || { [ "$build_style" != meta ] && [ -z "$depends$provides" ]; }; then
                rm -rf "$_d"; continue
            fi
        fi
        _prov= _deps= _sum=$summary
        case $_pk in
        "$name") _deps=$depends; _prov=$provides ;;
        "$name-dev") _sum="$summary (development files)"
            for _l in $_libpkgs; do _deps="$_deps $_l=$version-$rev"; done
            [ -n "$_libpkgs" ] || [ ! -d "$P/$name" ] || _deps="$name=$version-$rev" ;;
        "$name-doc") _sum="$summary (documentation)" ;;
        *) _sum="$summary (shared library)" ;;
        esac
        # Provides: so: from SONAME, cmd: for programs, sv: for runit services, pc: for pkg-config.
        _auto=$(cd "$_d" && {
            find usr -type f | while read -r _f; do
                _is_elf "$_f" || continue
                "$READELF" -d "$_f" 2>/dev/null | sed -n 's/.*(SONAME).*\[\(.*\)\].*/P so:\1/p; s/.*(NEEDED).*\[\(.*\)\].*/D so:\1/p'
            done
            find usr/bin \( -type f -o -type l \) 2>/dev/null | sed 's|.*/|P cmd:|'
            find usr/share/qxd/sv -mindepth 2 -maxdepth 2 -name run 2>/dev/null | sed 's|^usr/share/qxd/sv/\(.*\)/run$|P sv:\1|'
            find usr/lib/pkgconfig usr/share/pkgconfig -name '*.pc' 2>/dev/null | sed 's|.*/\(.*\)\.pc$|P pc:\1|'
            find usr/bin usr/lib -type f 2>/dev/null | while read -r _f; do
                [ "$(head -c 2 "$_f")" = '#!' ] || continue
                head -n 1 "$_f" | awk '{ sub(/^#![ \t]*/, ""); split($0, a, /[ \t]+/)
                    i = a[1]; if (i ~ /\/env$/) i = a[2]; sub(/.*\//, "", i); if (i != "") print "D cmd:" i }'
            done
        })
        _aprov=$(printf '%s\n' "$_auto" | sed -n 's/^P //p' | LC_ALL=C sort -u)
        _adeps=$(printf '%s\n' "$_auto" | sed -n 's/^D //p' | LC_ALL=C sort -u | grep -vxF -e "$_aprov" -e "cmd:" || true)
        _prov=$(printf '%s\n' $_prov $_aprov | awk 'NF && !s[$0]++' | tr '\n' ' ' | sed 's/ $//')
        _deps=$(printf '%s\n' $_deps $_adeps | awk 'NF && !s[$0]++' | tr '\n' ' ' | sed 's/ $//')
        {
            echo "name=$_pk"
            echo "version=$version"
            echo "rev=$rev"
            echo "arch=x86_64"
            echo "isa=$ISA"
            echo "summary=$_sum"
            echo "license=$license"
            [ -z "$url" ] || echo "url=$url"
            echo "origin=$name"
            [ -z "$_deps" ] || echo "depends=$_deps"
            [ -z "$_prov" ] || echo "provides=$_prov"
            if [ "$_pk" = "$name" ]; then
                [ -z "$conflicts" ] || echo "conflicts=$conflicts"
                [ -z "$sysusers" ] || echo "sysusers=$sysusers"
                [ -z "$tmpfiles" ] || echo "tmpfiles=$tmpfiles"
                [ -z "$kernel" ] || echo "kernel=$kernel"
            fi
            [ -z "$activation" ] || echo "activation=$activation"
            [ -z "${ROVER_BOOTSTRAP:-}" ] || echo "bootstrap=yes"
            echo "input=$_input"
            echo "built=$_built"
        } >"$_d/.qxd/meta"
        ROVER_TMP=$W manifest_gen "$_d" >"$_d/.qxd/files"
        _out=$BUILD_OUT/$_pk-$version-$rev.$ISA.qpkg
        tar -C "$_d" --sort=name --owner=0 --group=0 --numeric-owner --mtime="@$SOURCE_DATE_EPOCH" \
            --format=gnu -cf - .qxd/meta .qxd/files usr | zstd -q -f "-${ROVER_ZSTD_LEVEL:-19}" -T0 -o "$_out"
        info "$(basename "$_out")  ($(pkg_id_dir "$_d"))"
        _made=$((_made + 1))
    done
    [ "$_made" -gt 0 ] ||
        die "$(t "no package was made: the recipe installed nothing into \$destdir" "не собрано ни одного пакета: рецепт ничего не установил в \$destdir")"
    _ok=1
}

# rover fetch RECIPE...: only step 1 of a build, for every recipe: what a
# build without network (stage 2) needs is then in $SRCCACHE.
fetch_main() {
    local _r _rd
    SRCCACHE=${ROVER_SRCCACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/rover/src}
    mkdir -p "$SRCCACHE"
    for _r in "$@"; do
        [ -f "$_r/QBUILD" ] || die "$(t "no QBUILD in $_r" "нет QBUILD в $_r")"
        _rd=$(cd "$_r" && pwd)
        (
            recipedir=$_rd name= version= source= sha256=
            # shellcheck disable=SC1091
            . "$_rd/QBUILD"
            sources_get fetch
        ) || die "$(t "fetch failed" "загрузка не удалась"): ${_rd##*/}"
        info "${_rd##*/}: $(t "sources are in" "исходники в") $SRCCACHE"
    done
}

build_main() {
    local _r _rd _w _st
    BUILD_OUT=${BUILD_OUT:-$PWD/pkgs}
    SRCCACHE=${ROVER_SRCCACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/rover/src}
    rover_tmp
    for _r in "$@"; do
        [ -f "$_r/QBUILD" ] || die "$(t "no QBUILD in $_r" "нет QBUILD в $_r")"
        _rd=$(cd "$_r" && pwd)
        _w=$ROVER_TMP/build-${_rd##*/}
        rm -rf "$_w"; mkdir -p "$_w/src" "$_w/dest" "$_w/sysroot"
        set +e
        (build_recipe "$_rd" "$_w")
        _st=$?
        set -e
        # The farm keeps every log, of a failed build too.
        if [ -n "${ROVER_LOGDIR:-}" ] && [ -f "$_w/build.log" ]; then
            mkdir -p "$ROVER_LOGDIR"
            cp "$_w/build.log" "$ROVER_LOGDIR/${_rd##*/}.log"
        fi
        [ "$_st" -eq 0 ] || die "$(t "build failed" "сборка не удалась"): ${_rd##*/}"
        [ -n "${ROVER_KEEP:-}" ] || rm -rf "$_w"
    done
}
