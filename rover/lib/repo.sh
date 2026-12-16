# rover: binary repository - keys, signed index, fetching.
# shellcheck shell=sh
#
# Repository layout:
#   <repo>/index        all package records of one snapshot
#   <repo>/index.sig    Ed25519 signature of index
#   <repo>/pkgs/*.qpkg
# Index format: header "key=value" lines, then one record per package:
#   @<store-id>
#   <meta lines>
#   file=pkgs/<name>.qpkg
#   sha256=<sha256 of the .qpkg>
#   size=<bytes>
#   (blank line)

repo_keygen() {
    local _dir _name
    _dir=$1 _name=${2:-qxd}
    mkdir -p "$_dir"
    [ ! -e "$_dir/$_name.key" ] || die "$(t "$_dir/$_name.key exists" "$_dir/$_name.key уже существует")"
    (umask 077 && openssl genpkey -algorithm ed25519 -out "$_dir/$_name.key")
    openssl pkey -in "$_dir/$_name.key" -pubout -out "$_dir/$_name.pub"
    say "$(t 'signing key' 'ключ подписи'): $_dir/$_name.key"
    info "$(t 'public key' 'открытый ключ'): $_dir/$_name.pub"
}

repo_sign() { openssl pkeyutl -sign -inkey "$2" -rawin -in "$1" -out "$1.sig"; }

# Succeeds if any of the given public keys verifies file $1 against $1.sig.
repo_verify() {
    local _f _k
    _f=$1; shift
    [ -f "$_f.sig" ] || return 1
    for _k in "$@"; do
        [ -f "$_k" ] || continue
        openssl pkeyutl -verify -pubin -inkey "$_k" -rawin -in "$_f" -sigfile "$_f.sig" \
            >/dev/null 2>&1 && return 0
    done
    return 1
}

# Build and sign the index of a repository directory: the newest version of
# every package name in pkgs/. The index is also kept as index-<snapshot>, so
# a system can pin an older snapshot ([repo].snapshot) and travel back in time.
repo_index() {
    local _repo _key _q _d _base _snap _i
    _repo=$1 _key=$2
    [ -d "$_repo/pkgs" ] || die "$(t "no $_repo/pkgs directory" "нет каталога $_repo/pkgs")"
    [ -f "$_key" ] || die "$(t "no signing key $_key" "нет ключа подписи $_key")"
    rover_tmp
    # A package of the first pass of stage 2 is built from the build root's
    # files, not from packages: no repository takes it.
    for _q in "$_repo"/pkgs/*.qpkg; do
        [ -f "$_q" ] || continue
        pkg_meta "$_q" >"$ROVER_TMP/m"
        [ "$(meta_get "$ROVER_TMP/m" bootstrap)" != yes ] ||
            die "$(t "${_q##*/} was built with --bootstrap: no repository takes it" \
                     "${_q##*/} собран с --bootstrap: в репозиторий он не попадает")"
    done
    for _q in "$_repo"/pkgs/*.qpkg; do
        [ -f "$_q" ] || continue
        pkg_meta "$_q" >"$ROVER_TMP/m"
        printf '%s\t%s-%s\t%s\n' "$(meta_get "$ROVER_TMP/m" name)" "$(meta_get "$ROVER_TMP/m" version)" \
            "$(meta_get "$ROVER_TMP/m" rev)" "$_q"
    done | awk -F'\t' '
        function vercmp(a, b,   x, y, na, nb, m, i, p, q) {
            na = split(a, x, /[._+~-]/); nb = split(b, y, /[._+~-]/); m = na > nb ? na : nb
            for (i = 1; i <= m; i++) {
                p = (i <= na ? x[i] : ""); q = (i <= nb ? y[i] : "")
                if (p == q) continue
                if (p ~ /^[0-9]+$/ && q ~ /^[0-9]+$/) return (p + 0 < q + 0 ? -1 : 1)
                if (p == "") return -1
                if (q == "") return 1
                return (p < q ? -1 : 1)
            }
            return 0
        }
        !($1 in best) || vercmp($2, ver[$1]) > 0 { best[$1] = $3; ver[$1] = $2 }
        END { for (n in best) print best[n] }' | LC_ALL=C sort >"$ROVER_TMP/chosen"
    _base=$(date -u +%Y%m%d.%H%M%S) _i=0
    _snap=$_base
    while [ -e "$_repo/index-$_snap" ]; do _i=$((_i + 1)); _snap=$_base.$_i; done
    {
        echo "format=qxd-index-1"
        echo "snapshot=$_snap"
        echo "date=$(now)"
        [ ! -f "$_repo/defaults" ] || sed -n 's/^\([^#][^ ]*\) \([^ ]*\)$/default=\1 \2/p' "$_repo/defaults"
        echo
        while read -r _q; do
            _d=$ROVER_TMP/idx; rm -rf "$_d"; mkdir -p "$_d"
            zstd -dcq "$_q" | tar -C "$_d" -xf - .qxd/meta .qxd/files
            echo "@$(pkg_id_dir "$_d")"
            cat "$_d/.qxd/meta"
            echo "file=pkgs/${_q##*/}"
            echo "sha256=$(sha256 "$_q")"
            echo "size=$(wc -c <"$_q" | tr -d ' ')"
            echo
        done <"$ROVER_TMP/chosen"
    } >"$_repo/index-$_snap"
    repo_sign "$_repo/index-$_snap" "$_key"
    cp -f "$_repo/index-$_snap" "$_repo/index.new"
    cp -f "$_repo/index-$_snap.sig" "$_repo/index.new.sig"
    mv -f "$_repo/index.new.sig" "$_repo/index.sig"
    mv -f "$_repo/index.new" "$_repo/index"
    say "$(t "snapshot $_snap" "снимок $_snap"): $(grep -c '^@' "$_repo/index") $(t packages пакетов)"
}

# Copy a repository file to $2: plain path, file:// or http(s)://.
repo_get() {
    case $1 in
    http://* | https://*) curl -fsSL --retry 3 -o "$2" "$1" ;;
    file://*) cp -f "${1#file://}" "$2" ;;
    *) cp -f "$1" "$2" ;;
    esac
}

# Fetch and verify the index of the configured repository. Sets REPO_URL and
# REPO_INDEX. Refuses an index older than the last one seen (freeze attack),
# unless the config pins a snapshot.
repo_sync() {
    local _keys _kp _k _have _pin _iname _new _old
    REPO_URL=${ROVER_REPO_URL:-$(cfg_list repo.url | head -n 1)}
    [ -n "$REPO_URL" ] || die "$(t 'no [repo].url in the config' 'в конфиге нет [repo].url')"
    _keys=$(cfg_list repo.keys)
    [ -n "$_keys" ] || die "$(t 'no [repo].keys in the config' 'в конфиге нет [repo].keys')"
    mkdir -p "$CACHE/repo"
    REPO_INDEX=$CACHE/repo/index
    _pin=$(cfg_get repo.snapshot "")
    _iname=index${_pin:+-$_pin}
    repo_get "$REPO_URL/$_iname" "$REPO_INDEX.new" &&
        repo_get "$REPO_URL/$_iname.sig" "$REPO_INDEX.new.sig" ||
        die "$(t "cannot download $_iname from $REPO_URL" "не удалось скачать $_iname с $REPO_URL")"
    # Keys are paths inside the target system.
    _kp= _have=
    for _k in $_keys; do _kp="$_kp $RR$_k"; [ ! -f "$RR$_k" ] || _have=1; done
    [ -n "$_have" ] || die "$(t "no repository key file:$_kp" "нет файла ключа репозитория:$_kp")"
    # shellcheck disable=SC2086
    repo_verify "$REPO_INDEX.new" $_kp ||
        die "$(t 'repository index signature is NOT valid - refusing to use it' \
                 'подпись индекса репозитория НЕДЕЙСТВИТЕЛЬНА - отказываюсь его использовать')"
    _new=$(meta_get "$REPO_INDEX.new" snapshot)
    if [ -n "$_pin" ] && [ "$_pin" != "$_new" ]; then
        die "$(t "config pins snapshot $_pin, repository serves $_new" \
                 "в конфиге зафиксирован снимок $_pin, а репозиторий отдаёт $_new")"
    fi
    _old=$(cat "$STATE/snapshot" 2>/dev/null || true)
    if [ -z "$_pin" ] && [ -n "$_old" ] && [ "$(vercmp "$_new" "$_old")" -lt 0 ]; then
        die "$(t "repository snapshot $_new is older than $_old (rollback/freeze attack?)" \
                 "снимок репозитория $_new старее $_old (атака отката?)")"
    fi
    mv -f "$REPO_INDEX.new" "$REPO_INDEX"
    mv -f "$REPO_INDEX.new.sig" "$REPO_INDEX.sig"
    REPO_SNAPSHOT=$_new
    [ -n "$_pin" ] || echo "$_new" | atomic_write "$STATE/snapshot"
    say "$(t "repository snapshot $_new (signature OK)" "снимок репозитория $_new (подпись верна)")"
}

# Download a package into the cache and check it against the signed index.
repo_fetch_pkg() {
    local _file _sum _dst
    _file=$1 _sum=$2
    mkdir -p "$CACHE/pkgs"
    _dst=$CACHE/pkgs/$(basename "$_file")
    if [ ! -f "$_dst" ] || [ "$(sha256 "$_dst")" != "$_sum" ]; then
        repo_get "$REPO_URL/$_file" "$_dst.part" ||
            die "$(t "download failed: $_file" "ошибка загрузки: $_file")"
        mv -f "$_dst.part" "$_dst"
    fi
    [ "$(sha256 "$_dst")" = "$_sum" ] ||
        { rm -f "$_dst"; die "$(t "checksum mismatch: $_file" "контрольная сумма не совпала: $_file")"; }
    printf '%s\n' "$_dst"
}
