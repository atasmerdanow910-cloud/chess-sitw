# rover: dependency resolver.
#
#   awk -f solve.awk -v INDEX=index -v WORLD=world [-v CUR=names] [-v WHY=file]
#
# INDEX  repository index (see repo.sh)
# WORLD  requested tokens, one per line: "token<TAB>reason"; a token is a
#        package name, a virtual name (so:, cmd:, sv:, or an explicit provides)
#        and may carry a version constraint: name>=1.2, name=1.2-3, name<2
# CUR    package names of the running generation: preferred providers
# WHY    if set, "name<TAB>chain" for every selected package is written there
#
# A snapshot holds one version per name (Debian-style coherence), so solving
# is a deterministic closure walk, not SAT. Provider choice for a virtual
# name: already selected > in the current generation > default= line of the
# index header > alphabetically first. Output, one line per package:
#   id  name  version-rev  file  sha256  size  activation
# Errors (missing providers, unmet versions, conflicts) are collected and
# printed with the chain that led to them; the exit status is then 1.

function vercmp(a, b,   x, y, na, nb, m, i, p, q) {
    na = split(a, x, /[._+~-]/); nb = split(b, y, /[._+~-]/)
    m = na > nb ? na : nb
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

function strip_ver(t) { sub(/(>=|<=|=|<|>).*$/, "", t); return t }

function chain(r) {
    if (!r) return ""
    if (parent[r]) return chain(parent[r]) " -> " F[r, "name"]
    return "[" reason[r] "] " F[r, "name"]
}

function err(msg) { errors = errors "  " msg "\n" }

function load_index(   line, r, k, v, i, n, pp, p, nm, dd) {
    r = 0
    while ((getline line < INDEX) > 0) {
        if (line ~ /^@/) { r = ++NP; ID[r] = substr(line, 2); continue }
        if (line == "") { r = 0; continue }
        if (!r) {
            if (line ~ /^default=/) { split(substr(line, 9), dd, " "); defprov[dd[1]] = dd[2] }
            continue
        }
        k = line; sub(/=.*/, "", k); v = substr(line, length(k) + 2)
        F[r, k] = v
    }
    close(INDEX)
    for (r = 1; r <= NP; r++) {
        nm = F[r, "name"]
        if (nm in byname) err("index lists " nm " twice")
        byname[nm] = r
        n = split(F[r, "provides"], pp, " ")
        for (i = 1; i <= n; i++) { p = strip_ver(pp[i]); prov[p] = prov[p] " " r }
    }
}

# Pick the package satisfying token name t (no version part). 0 if none.
function pick(t,   n, c, i, best, bn) {
    if (t in byname) return byname[t]
    if (!(t in prov)) return 0
    n = split(prov[t], c, " ")
    for (i = 1; i <= n; i++) if (sel[c[i]]) return c[i] + 0
    for (i = 1; i <= n; i++) if (F[c[i], "name"] in cur) return c[i] + 0
    if ((t in defprov) && (defprov[t] in byname)) {
        for (i = 1; i <= n; i++) if (F[c[i], "name"] == defprov[t]) return c[i] + 0
    }
    best = 0
    for (i = 1; i <= n; i++) {
        bn = F[c[i], "name"]
        if (!best || bn < F[best, "name"]) best = c[i] + 0
    }
    return best
}

# Check a version constraint of token tok against package r.
function satisfies(tok, r,   op, want, have, c) {
    if (!match(tok, /(>=|<=|=|<|>)/)) return 1
    op = substr(tok, RSTART, RLENGTH); want = substr(tok, RSTART + RLENGTH)
    have = F[r, "version"]
    if (want ~ /-[0-9]+$/) have = have "-" F[r, "rev"]
    c = vercmp(have, want)
    if (op == ">=") return c >= 0
    if (op == "<=") return c <= 0
    if (op == "=") return c == 0
    if (op == "<") return c < 0
    return c > 0
}

# Request token tok on behalf of package `from` (0 = the world, with reason why).
function request(tok, from, why,   name, r, where) {
    name = strip_ver(tok)
    r = pick(name)
    where = from ? chain(from) " -> " tok : "[" why "] " tok
    if (!r) { err("nothing provides " name ": " where); return }
    if (!satisfies(tok, r)) {
        err(tok " is required, but the snapshot has " F[r, "name"] " " F[r, "version"] "-" F[r, "rev"] ": " where)
        return
    }
    if (sel[r]) return
    sel[r] = 1; parent[r] = from; reason[r] = why
    Q[++QN] = r
}

BEGIN {
    FS = "\t"
    load_index()
    if (CUR != "") { while ((getline line < CUR) > 0) cur[line] = 1; close(CUR) }
    while ((getline line < WORLD) > 0) {
        if (line == "") continue
        split(line, w, "\t")
        request(w[1], 0, (w[2] != "" ? w[2] : "world"))
    }
    close(WORLD)
    for (qi = 1; qi <= QN; qi++) {
        r = Q[qi]
        n = split(F[r, "depends"], d, " ")
        for (i = 1; i <= n; i++) request(d[i], r, "")
    }
    # Conflicts: a selected package against a selected name or virtual.
    for (r = 1; r <= NP; r++) {
        if (!sel[r]) continue
        n = split(F[r, "conflicts"], d, " ")
        for (i = 1; i <= n; i++) {
            t = strip_ver(d[i])
            if ((t in byname) && sel[byname[t]] && byname[t] != r && satisfies(d[i], byname[t]))
                err(F[r, "name"] " conflicts with " t ":\n    " chain(r) "\n    " chain(byname[t]))
            else if (t in prov) {
                m = split(prov[t], c, " ")
                for (j = 1; j <= m; j++)
                    if (sel[c[j]] && c[j] != r)
                        err(F[r, "name"] " conflicts with " t " (provided by " F[c[j], "name"] "):\n    " chain(r) "\n    " chain(c[j]))
            }
        }
    }
    if (errors != "") { printf "cannot satisfy the requested system:\n%s", errors > "/dev/stderr"; exit 1 }
    for (r = 1; r <= NP; r++) {
        if (!sel[r]) continue
        printf "%s\t%s\t%s-%s\t%s\t%s\t%s\t%s\n", ID[r], F[r, "name"], F[r, "version"], F[r, "rev"],
            F[r, "file"], F[r, "sha256"], F[r, "size"], (F[r, "activation"] != "" ? F[r, "activation"] : "live")
        if (WHY != "") printf "%s\t%s\n", F[r, "name"], chain(r) > WHY
    }
}
