# rover: the declarative system configuration (/etc/qxd/system.toml).
# shellcheck shell=sh

# Parse and validate a config file; CFG_FLAT then holds the flat records
# produced by toml.awk (key TAB type TAB value).
config_load() {
    local _cfg
    _cfg=${1:-$CONFIG}
    [ -f "$_cfg" ] || die "$(t "no system config: $_cfg" "нет конфигурации системы: $_cfg")"
    rover_tmp
    CFG_FLAT=$ROVER_TMP/config.flat
    awk -v FNAME="$_cfg" -f "$ROVER_LIB/toml.awk" "$_cfg" >"$CFG_FLAT" || exit 1
    config_validate "$CFG_FLAT" "$_cfg"
    CFG_FILE=$_cfg
}

# Strict schema check: unknown keys, wrong types and values outside the
# allowed set are all errors, reported together.
config_validate() {
    awk -F'\t' -v SCHEMA="${CFG_SCHEMA:-$ROVER_SHARE/schema}" -v FNAME="$2" '
    BEGIN {
        while ((getline l < SCHEMA) > 0) {
            if (l ~ /^[ \t]*(#|$)/) continue
            m = split(l, f, /[ \t]+/)
            n++; pat[n] = f[1]; typ[n] = f[2]; allow[n] = ""; like[n] = ""
            if (f[3] ~ /^~/) { like[n] = "^(" substr(f[3], 2) ")$"; m = 2 }
            for (i = 3; i <= m; i++) allow[n] = allow[n] " " f[i]
            if (allow[n] != "") allow[n] = allow[n] " "
            re = f[1]; gsub(/\./, "\\.", re); gsub(/\*/, "[^.]+", re)
            rx[n] = "^" re "$"
        }
    }
    $1 ~ /\[\]$/ { next }
    {
        hit = 0
        for (i = 1; i <= n; i++) if ($1 ~ rx[i]) { hit = i; break }
        if (!hit) { err = err sprintf("%s: unknown key \"%s\"\n", FNAME, $1); next }
        if ($2 != typ[hit]) {
            err = err sprintf("%s: \"%s\" must be %s, not %s\n", FNAME, $1, typ[hit], $2); next
        }
        if (like[hit] != "" && $3 !~ like[hit])
            err = err sprintf("%s: \"%s\" = \"%s\" is not a valid value\n", FNAME, $1, $3)
        if (allow[hit] != "" && index(allow[hit], " " $3 " ") == 0)
            err = err sprintf("%s: \"%s\" = \"%s\"; allowed:%s\n", FNAME, $1, $3, substr(allow[hit], 1, length(allow[hit]) - 1))
    }
    END { if (err != "") { printf "%s", err > "/dev/stderr"; exit 1 } }
    ' "$1" || die "$(t 'configuration is not valid' 'конфигурация содержит ошибки')"
}

cfg_get() {
    awk -F'\t' -v k="$1" '$1 == k && $2 != "arr" && $2 != "table" { print $3; f = 1; exit }
        END { exit !f }' "$CFG_FLAT" || printf '%s\n' "${2:-}"
}
cfg_list() { awk -F'\t' -v k="$1[]" '$1 == k { print $3 }' "$CFG_FLAT"; }
cfg_tables() {
    awk -F'\t' -v p="$1." '$2 == "table" && index($1, p) == 1 {
        s = substr($1, length(p) + 1); if (s !~ /\./) print s }' "$CFG_FLAT"
}

# Rewrite one array of a TOML file in place, keeping everything else
# (comments, order) untouched:  config_set_array FILE table key item...
config_set_array() {
    local _file _table _key _items _i
    _file=$1 _table=$2 _key=$3
    shift 3
    _items=
    for _i in "$@"; do
        case $_i in *\"*|*\\*) die "bad item: $_i" ;; esac
        _items="${_items:+$_items, }\"$_i\""
    done
    awk -v T="$_table" -v K="$_key" -v ITEMS="$_items" '
    function depth_delta(s,   i, ch, d, q) {     # bracket depth change outside strings
        d = 0; q = ""
        for (i = 1; i <= length(s); i++) {
            ch = substr(s, i, 1)
            if (q != "") { if (ch == q) q = ""; else if (ch == "\\" && q == "\"") i++; continue }
            if (ch == "\"" || ch == "'\''") { q = ch; continue }
            if (ch == "#") break
            if (ch == "[") d++; else if (ch == "]") d--
        }
        return d
    }
    function out() { print K " = [" ITEMS "]"; done = 1 }
    /^[ \t]*\[[^]]+\][ \t]*(#.*)?$/ {
        if (cur == T && !done) out()                    # key absent: add at end of table
        h = $0; sub(/^[ \t]*\[[ \t]*/, "", h); sub(/[ \t]*\].*$/, "", h)
        cur = h
        print; next
    }
    skipping { depth += depth_delta($0); if (depth <= 0) skipping = 0; next }
    cur == T && $0 ~ "^[ \t]*" K "[ \t]*=" {
        v = $0; sub(/^[^=]*=/, "", v)
        depth = depth_delta(v)
        if (depth > 0) skipping = 1
        out(); next
    }
    { print }
    END {
        if (!done) {
            if (cur == T) out()
            else { print ""; print "[" T "]"; out() }
        }
    }' "$_file" | atomic_write "$_file"
}
