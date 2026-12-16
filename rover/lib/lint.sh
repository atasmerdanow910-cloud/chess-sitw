# rover: check built packages against the packaging policy (docs, §4.3).
# shellcheck shell=sh
#
#   rover lint PKG.qpkg...
#
# rover build already lays packages out by the policy; lint checks the
# result, so a package made by hand, by an older rover or by a recipe that
# works around the build is caught too. The farm runs it before a package may
# leave the bleeding channel. One line per problem on stdout, "FILE: problem";
# the exit status is 1 when any package breaks a rule.

# Caches that generation triggers rebuild from the whole package set. A
# package that ships one would hide the generation's own copy.
LINT_CACHES='usr/share/icons/*/icon-theme.cache
usr/share/mime/mime.cache
usr/share/applications/mimeinfo.cache
usr/share/glib-2.0/schemas/gschemas.compiled
usr/lib/gio/modules/giomodule.cache
usr/lib/gdk-pixbuf-2.0/*/loaders.cache
usr/lib/gtk-3.0/*/immodules.cache
usr/lib/gtk-4.0/*/immodules.cache
usr/lib/modules/*/modules.dep
usr/lib/modules/*/modules.dep.bin
usr/lib/modules/*/modules.alias
usr/lib/modules/*/modules.alias.bin
usr/lib/modules/*/modules.softdep
usr/lib/modules/*/modules.weakdep
usr/lib/modules/*/modules.symbols
usr/lib/modules/*/modules.symbols.bin
usr/lib/modules/*/modules.builtin.bin
usr/lib/modules/*/modules.builtin.alias.bin
usr/lib/modules/*/modules.devname'

# What rover activation knows in a service directory (gen.sh, gen_services).
LINT_SV_FILES='run finish check conf depends restart log'

lint_problem() { printf '%s: %s\n' "$LINT_FILE" "$*"; LINT_BAD=1; }

# Up to three paths (relative to $1) that a find expression selects, on one line.
_lint_find() {
    local _d
    _d=$1; shift
    (cd "$_d" && find usr "$@" -print 2>/dev/null) | LC_ALL=C sort | head -n 3 | tr '\n' ' ' | sed 's/ $//'
}

# Up to three names from a `tar -tvf` listing ($2) whose line matches the awk
# condition $1 (mode in $1, owner/group in $2; the name follows five fields).
_lint_listed() {
    awk "$1"' { for (i = 0; i < 5; i++) sub(/^[^ ]+ +/, ""); print }' "$2" | head -n 3 | tr '\n' ' ' | sed 's/ $//'
}

# Print each existing path among the glob patterns on stdin (relative to $1).
_lint_glob() {
    local _p _f
    while read -r _p; do
        for _f in "$1"/$_p; do
            if [ -e "$_f" ] || [ -L "$_f" ]; then printf '%s\n' "${_f#"$1"/}"; fi
        done
    done
}

lint_one() {
    local _q _t _n _v _r _isa _f _x _so _want _path _out
    _q=$1 _t=$ROVER_TMP/lint
    LINT_FILE=${_q##*/}
    rm -rf "$_t"; mkdir -p "$_t"

    # The archive: zstd tar, meta first. Owners and modes come from the
    # listing, so lint says the same as root and as a packager.
    if ! zstd -tq "$_q" 2>/dev/null || ! zstd -dcq "$_q" | tar --numeric-owner -tvf - >"$_t.list" 2>/dev/null; then
        lint_problem "$(t "not a zstd-compressed tar archive" "не tar-архив, сжатый zstd")"
        return 0
    fi
    _x=$(zstd -dcq "$_q" | tar -tf - | head -n 1)
    [ "$_x" = .qxd/meta ] ||
        lint_problem "$(t "the first entry is '$_x', not .qxd/meta (readers take meta from the head of the stream)" \
                          "первая запись — '$_x', а не .qxd/meta (meta читается из начала потока)")"
    _x=$(_lint_listed '$2 != "0/0"' "$_t.list")
    [ -z "$_x" ] || lint_problem "$(t "entries not owned by 0/0" "записи с владельцем не 0/0"): $_x"
    _x=$(_lint_listed '$1 !~ /^[-dlh]/' "$_t.list")
    [ -z "$_x" ] || lint_problem "$(t "device nodes or FIFOs" "файлы устройств или FIFO"): $_x"
    _x=$(_lint_listed 'substr($1, 4, 1) ~ /[sS]/ || substr($1, 7, 1) ~ /[sS]/' "$_t.list")
    [ -z "$_x" ] || lint_problem "$(t "setuid/setgid (use caps= in meta)" "setuid/setgid (используйте caps= в meta)"): $_x"
    _x=$(_lint_listed '$1 !~ /^l/ && substr($1, 9, 1) == "w"' "$_t.list")
    [ -z "$_x" ] || lint_problem "$(t "writable by everyone" "доступно на запись всем"): $_x"
    if ! zstd -dcq "$_q" | tar -C "$_t" -xpf - --no-same-owner 2>/dev/null; then
        lint_problem "$(t "cannot unpack" "не распаковывается")"
        return 0
    fi
    if [ ! -f "$_t/.qxd/meta" ] || [ ! -f "$_t/.qxd/files" ]; then
        lint_problem "$(t "no .qxd/meta or .qxd/files" "нет .qxd/meta или .qxd/files")"
        return 0
    fi

    # meta: the required fields, and a file name that says what is inside.
    for _x in name version rev arch isa summary license; do
        [ -n "$(meta_get "$_t/.qxd/meta" "$_x")" ] || lint_problem "meta: $(t "no $_x=" "нет $_x=")"
    done
    _n=$(meta_get "$_t/.qxd/meta" name) _v=$(meta_get "$_t/.qxd/meta" version)
    _r=$(meta_get "$_t/.qxd/meta" rev) _isa=$(meta_get "$_t/.qxd/meta" isa)
    [ "$(meta_get "$_t/.qxd/meta" bootstrap)" != yes ] ||
        lint_problem "$(t "built with --bootstrap: stage 2 builds it again from packages" \
                          "собран с --bootstrap: Stage 2 соберёт его снова из пакетов")"
    [ "$LINT_FILE" = "$_n-$_v-$_r.$_isa.qpkg" ] ||
        lint_problem "$(t "file name does not match meta (expected $_n-$_v-$_r.$_isa.qpkg)" \
                          "имя файла не совпадает с meta (ожидалось $_n-$_v-$_r.$_isa.qpkg)")"

    # Only usr/ (and .qxd/), and the manifest matches the payload.
    _x=
    for _f in "$_t"/* "$_t"/.[!.]* "$_t"/..?*; do
        [ -e "$_f" ] || [ -L "$_f" ] || continue
        case ${_f##*/} in usr | .qxd) ;; *) _x="$_x ${_f##*/}" ;; esac
    done
    [ -z "$_x" ] || lint_problem "$(t "files outside /usr" "файлы вне /usr"):$_x"
    manifest_gen "$_t" >"$_t.files"
    cmp -s "$_t.files" "$_t/.qxd/files" ||
        lint_problem "$(t "payload does not match .qxd/files" "содержимое не совпадает с .qxd/files")"

    # Merged /usr; no libtool archives.
    for _x in usr/local usr/sbin usr/lib64; do
        if [ -e "$_t/$_x" ] || [ -L "$_t/$_x" ]; then
            lint_problem "$(t "/$_x in the package (merged /usr: use usr/bin and usr/lib)" \
                              "/$_x в пакете (объединённый /usr: usr/bin и usr/lib)")"
        fi
    done
    _x=$(_lint_find "$_t" -name '*.la' -type f)
    [ -z "$_x" ] || lint_problem "$(t "libtool archives" "архивы libtool"): $_x"

    # Headers, static libraries, build-system files, unversioned .so links: -dev only.
    case $_n in
    *-dev) ;;
    *)
        _x=$({
            printf '%s\n' usr/include usr/lib/pkgconfig usr/share/pkgconfig usr/lib/cmake usr/share/aclocal 'usr/lib/*.a' |
                _lint_glob "$_t"
            for _f in "$_t"/usr/lib/lib*.so; do
                if [ -L "$_f" ]; then printf '%s\n' "${_f#"$_t"/}"; fi
            done
        } | head -n 3 | tr '\n' ' ' | sed 's/ $//')
        [ -z "$_x" ] || lint_problem "$(t "development files outside a -dev package" "файлы для разработки вне пакета -dev"): $_x" ;;
    esac

    # ELF: no RPATH but $ORIGIN; a library in usr/lib with SONAME libfoo.so.N
    # is the package libfooN.
    (cd "$_t" && find usr -type f 2>/dev/null) | LC_ALL=C sort >"$_t.reg"
    while read -r _path; do
        _f=$_t/$_path
        _is_elf "$_f" || continue
        _x=$("$READELF" -d "$_f" 2>/dev/null | sed -n -e 's/.*(RPATH).*\[\(.*\)\].*/\1/p' -e 's/.*(RUNPATH).*\[\(.*\)\].*/\1/p' | tr ':' '\n' |
            grep -v -e '^\$ORIGIN$' -e '^\$ORIGIN/' | tr '\n' ' ' | sed 's/ $//' || :)
        [ -z "$_x" ] || lint_problem "$_path: $(t "RPATH outside \$ORIGIN" "RPATH вне \$ORIGIN"): $_x"
        case $_path in usr/lib/lib*.so.*) ;; *) continue ;; esac
        [ "${_path%/*}" = usr/lib ] || continue
        _so=$("$READELF" -d "$_f" 2>/dev/null | sed -n 's/.*(SONAME).*\[\(.*\)\].*/\1/p')
        case $_so in *.so.[0-9]*) ;; *) continue ;; esac
        _want=$(_soname_pkg "$_so")
        [ "$_n" = "$_want" ] ||
            lint_problem "$_path: $(t "library $_so belongs in package $_want" "библиотеке $_so место в пакете $_want")"
    done <"$_t.reg"

    # runit services: the template activation knows, with an executable run.
    for _f in "$_t"/usr/share/qxd/sv/*; do
        [ -d "$_f" ] || continue
        _x=${_f##*/}
        [ -f "$_f/run" ] && [ -x "$_f/run" ] ||
            lint_problem "sv/$_x: $(t "no executable run" "нет исполняемого run")"
        if [ -d "$_f/log" ] && ! [ -x "$_f/log/run" ]; then
            lint_problem "sv/$_x: $(t "log/ without an executable run" "log/ без исполняемого run")"
        fi
        for _path in "$_f"/* "$_f"/.[!.]*; do
            [ -e "$_path" ] || [ -L "$_path" ] || continue
            case " $LINT_SV_FILES " in *" ${_path##*/} "*) continue ;; esac
            lint_problem "sv/$_x/${_path##*/}: $(t "not part of the service template ($LINT_SV_FILES); activation ignores it" \
                                                   "не входит в шаблон сервиса ($LINT_SV_FILES); активация его не видит")"
        done
    done

    # Generation trigger outputs are made per generation, never shipped.
    _out=
    for _f in "$_t"/usr/share/qxd/triggers/*; do
        [ -f "$_f" ] || continue
        _out="$_out $(sed -n 's/^output=//p' "$_f" | tr '\n' ' ')"
    done
    for _x in $_out; do
        if [ -e "$_t/$_x" ] || [ -L "$_t/$_x" ]; then
            lint_problem "$_x: $(t "output of a generation trigger" "выход генерационного триггера")"
        fi
    done
    printf '%s\n' "$LINT_CACHES" | _lint_glob "$_t" | LC_ALL=C sort >"$_t.caches"
    while read -r _x; do
        case " $_out " in *" $_x "*) continue ;; esac
        lint_problem "$_x: $(t "a cache that a generation trigger rebuilds" "кеш, который пересобирает генерационный триггер")"
    done <"$_t.caches"
    rm -rf "$_t" "$_t.list" "$_t.files" "$_t.reg" "$_t.caches"
}

lint_main() {
    local _q _bad
    _bad=0
    _tool READELF readelf
    for _q; do
        LINT_FILE=$_q LINT_BAD=0
        if [ -f "$_q" ]; then lint_one "$_q"; else lint_problem "$(t "no such file" "нет такого файла")"; fi
        if [ "$LINT_BAD" = 0 ]; then info "ok      $LINT_FILE"; else _bad=1; fi
    done
    return "$_bad"
}
