# rover: package archives (.qpkg), manifests and the content-addressed store.
# shellcheck shell=sh
#
# .qpkg = zstd-compressed tar:  .qxd/meta  .qxd/files  [.qxd/hooks]  usr/...
# Manifest (.qxd/files), one line per object under usr/, TAB-separated:
#   type mode size sha256 path [link-target]      type: d | f | l
# Store id = first 16 hex of sha256(meta || files) + "-name-version-rev".

# Print the manifest of the usr/ tree under directory $1, sorted by path.
manifest_gen() {
    (
        cd "$1" || exit 1
        [ -d usr ] || exit 0
        find usr -type f -print0 | xargs -0r sha256sum >"$ROVER_TMP/m.sums"
        find usr \( -type d -o -type f -o -type l \) -printf '%y\t%m\t%s\t%p\t%l\n' |
            awk -F'\t' -v SUMS="$ROVER_TMP/m.sums" '
            BEGIN { while ((getline l < SUMS) > 0) { h = substr(l, 1, 64); p = substr(l, 67); sum[p] = h } }
            {
                if ($1 == "d") printf "d\t%s\t0\t-\t%s\n", $2, $4
                else if ($1 == "f") printf "f\t%s\t%s\t%s\t%s\n", $2, $3, sum[$4], $4
                else if ($1 == "l") printf "l\t%s\t0\t-\t%s\t%s\n", $2, $4, $5
                else { print "unsupported file type at " $4 > "/dev/stderr"; exit 1 }
            }' | LC_ALL=C sort -t "$(printf '\t')" -k5,5
    )
}

# Store id of an unpacked package directory (containing .qxd/meta and .qxd/files).
pkg_id_dir() {
    local _h
    _h=$(cat "$1/.qxd/meta" "$1/.qxd/files" | sha256sum | cut -c1-16)
    printf '%s-%s-%s-%s\n' "$_h" "$(meta_get "$1/.qxd/meta" name)" \
        "$(meta_get "$1/.qxd/meta" version)" "$(meta_get "$1/.qxd/meta" rev)"
}

# Print .qxd/meta of a .qpkg without unpacking the payload.
pkg_meta() { zstd -dcq "$1" | tar -xOf - --occurrence=1 .qxd/meta; }

# Unpack a .qpkg into the store after full verification. Prints the store id.
# $2 (optional): the id the signed repository index promises.
store_add() {
    local _q _want _t _id _extra _f
    _q=$1 _want=${2:-}
    if [ -n "$_want" ] && [ -d "$STORE/$_want" ]; then
        printf '%s\n' "$_want"; return 0
    fi
    mkdir -p "$STORE"
    # Refused from the listing, before anything is unpacked: device nodes and
    # FIFOs (the manifest has no line for them, so its check cannot see them)
    # and setuid/setgid bits. No package may carry them, whoever built and
    # signed it (§2.4: privileges come from activation's wrappers).
    _extra=$(zstd -dcq "$_q" | tar --numeric-owner -tvf - 2>/dev/null | awk '
        $1 !~ /^[-dlh]/ || substr($1, 4, 1) ~ /[sS]/ || substr($1, 7, 1) ~ /[sS]/ {
            for (i = 0; i < 5; i++) sub(/^[^ ]+ +/, ""); print }' | head -n 3 | tr '\n' ' ')
    [ -z "$_extra" ] ||
        die "$_q: $(t 'device nodes, FIFOs or setuid/setgid files' 'файлы устройств, FIFO или setuid/setgid'): $_extra"
    _t=$STORE/.tmp-$$-$(basename "$_q")
    rm -rf "$_t"; mkdir -p "$_t"
    zstd -dcq "$_q" | tar -C "$_t" -xpf - --no-same-owner ||
        { rm -rf "$_t"; die "$(t "cannot unpack $_q" "не удалось распаковать $_q")"; }
    [ -f "$_t/.qxd/meta" ] && [ -f "$_t/.qxd/files" ] ||
        { rm -rf "$_t"; die "$(t "$_q is not a qxd package" "$_q — не пакет qxd")"; }
    _id=$(pkg_id_dir "$_t")
    if [ -n "$_want" ] && [ "$_id" != "$_want" ]; then
        rm -rf "$_t"
        die "$(t "$_q: content id $_id does not match the index ($_want)" \
                 "$_q: идентификатор содержимого $_id не совпадает с индексом ($_want)")"
    fi
    # Anything outside usr/ and .qxd/ is a policy violation.
    # (a glob, not ls: a name with a newline in it cannot hide)
    _extra=
    for _f in "$_t"/* "$_t"/.[!.]* "$_t"/..?*; do
        [ -e "$_f" ] || [ -L "$_f" ] || continue
        case ${_f##*/} in usr | .qxd) ;; *) _extra="$_extra ${_f##*/}" ;; esac
    done
    [ -z "$_extra" ] || { rm -rf "$_t"; die "$_q: $(t 'files outside /usr' 'файлы вне /usr'): $_extra"; }
    manifest_gen "$_t" >"$ROVER_TMP/manifest.check"
    if ! cmp -s "$ROVER_TMP/manifest.check" "$_t/.qxd/files"; then
        rm -rf "$_t"
        die "$(t "$_q: payload does not match its manifest (corrupted or tampered)" \
                 "$_q: содержимое не совпадает с манифестом (повреждён или подменён)")"
    fi
    if [ -d "$STORE/$_id" ]; then rm -rf "$_t"; else mv "$_t" "$STORE/$_id"; fi
    printf '%s\n' "$_id"
}

# Copy store entry $1 from the seed store ($ROVER_SEED, e.g. the store of the
# live medium) instead of downloading its package. The id comes from the
# signed index, and the copy is kept only if its files match its manifest and
# meta + manifest hash to that same id: a seed is trusted no more than a
# download. The policy of store_add holds too (no special files, no
# setuid/setgid). Status 1: not in the seed, or damaged there (then the
# package is downloaded as usual).
store_seed() {
    local _t _bad
    [ -n "${ROVER_SEED:-}" ] && [ -f "$ROVER_SEED/$1/.qxd/meta" ] && [ -f "$ROVER_SEED/$1/.qxd/files" ] || return 1
    mkdir -p "$STORE"
    _t=$STORE/.tmp-$$-seed-$1
    rm -rf "$_t"
    if ! cp -a --reflink=auto "$ROVER_SEED/$1" "$_t" 2>/dev/null; then
        rm -rf "$_t"; warn "$(t "cannot copy $1 from the seed store" "не удалось скопировать $1 из хранилища-источника")"
        return 1
    fi
    _bad=$(cd "$_t" && find . \( ! -type d ! -type f ! -type l \) -o \( ! -type l \( -perm -4000 -o -perm -2000 \) \) 2>/dev/null | head -n 1)
    manifest_gen "$_t" >"$ROVER_TMP/seed.check"
    if [ -n "$_bad" ] || ! cmp -s "$ROVER_TMP/seed.check" "$_t/.qxd/files" || [ "$(pkg_id_dir "$_t")" != "$1" ]; then
        rm -rf "$_t"
        warn "$(t "$1 in the seed store does not match the signed index; downloading it" \
                  "$1 в хранилище-источнике не совпадает с подписанным индексом; загружаю")"
        return 1
    fi
    mv "$_t" "$STORE/$1"
}

# Re-hash store entries against their manifests.
store_verify() {
    local _bad _d _id _hit _w
    rover_tmp
    _bad=0
    for _d in "$STORE"/*/; do
        [ -d "$_d" ] || continue
        _id=$(basename "$_d")
        case $_id in .tmp-*) continue ;; esac
        if [ $# -gt 0 ]; then
            _hit=; for _w in "$@"; do case $_id in *"$_w"*) _hit=1 ;; esac; done
            [ -n "$_hit" ] || continue
        fi
        manifest_gen "$_d" >"$ROVER_TMP/v"
        if cmp -s "$ROVER_TMP/v" "$_d/.qxd/files" && [ "$(pkg_id_dir "$_d")" = "$_id" ]; then
            info "ok      $_id"
        else
            printf '%s\n' "BROKEN  $_id" >&2; _bad=1
        fi
    done
    return $_bad
}

# Remove store entries no generation refers to.
store_gc() {
    local _n _d _id
    cat "$GENS"/[0-9]*/packages 2>/dev/null | sort -u >"$ROVER_TMP/referenced"
    _n=0
    for _d in "$STORE"/*/; do
        [ -d "$_d" ] || continue
        _id=$(basename "$_d")
        if ! grep -qxF "$_id" "$ROVER_TMP/referenced"; then
            rm -rf "${STORE:?}/$_id"; _n=$((_n + 1))
        fi
    done
    rm -rf "$STORE"/.tmp-* 2>/dev/null || true
    info "$(t "store: removed $_n unreferenced packages" "хранилище: удалено пакетов без ссылок: $_n")"
}
