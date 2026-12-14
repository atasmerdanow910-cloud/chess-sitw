# toml.awk - parse a strict subset of TOML into flat, line-based records.
#
# Output, one record per line, fields separated by a TAB:
#   <table>            table   -              a [table] header
#   <key>              str|int|bool  <value>  a scalar
#   <key>              arr     <count>        an array header
#   <key>[]            str|int|bool  <value>  one line per array element, in order
# Keys are fully qualified: [users.alex] + groups = [...] -> users.alex.groups
#
# Supported: comments, [tables], bare/quoted/dotted keys, basic "..." and
# literal '...' strings, integers, booleans, arrays of scalars (multi-line too).
# Rejected with an error (exit 2): inline tables, arrays of tables, nested
# arrays, floats, dates, multi-line strings, duplicate keys or tables, and
# TAB/newline inside values (they would break the record format).

function fail(msg) {
    printf "%s:%d: %s\n", (FNAME == "" ? "toml" : FNAME), line, msg > "/dev/stderr"
    exit 2
}
function peek() { return substr(src, pos, 1) }
function adv(   ch) {
    ch = substr(src, pos, 1); pos++
    if (ch == "\n") line++
    return ch
}
function skip_ws() { while (pos <= n && (peek() == " " || peek() == "\t" || peek() == "\r")) pos++ }
function skip_blank(   ch) {
    while (pos <= n) {
        ch = peek()
        if (ch == " " || ch == "\t" || ch == "\r") { pos++; continue }
        if (ch == "\n") { adv(); continue }
        if (ch == "#") { while (pos <= n && peek() != "\n") pos++; continue }
        break
    }
}
function end_of_line() {
    skip_ws()
    if (peek() == "#") while (pos <= n && peek() != "\n") pos++
    if (pos <= n && peek() != "\n") fail("unexpected '" peek() "' at end of line")
}
function key_part(   s, ch) {
    ch = peek()
    if (ch == "\"") return basic_string()
    if (ch == "'") return literal_string()
    s = ""
    while (pos <= n && peek() ~ /[A-Za-z0-9_-]/) s = s adv()
    if (s == "") fail("expected a key, found '" ch "'")
    return s
}
function dotted_key(   k) {
    k = ""
    while (1) {
        skip_ws()
        k = (k == "" ? "" : k ".") key_part()
        skip_ws()
        if (peek() != ".") break
        pos++
    }
    return k
}
function basic_string(   s, ch, e) {
    pos++
    if (substr(src, pos, 2) == "\"\"") fail("multi-line strings are not supported")
    s = ""
    while (1) {
        if (pos > n) fail("unterminated string")
        ch = adv()
        if (ch == "\"") return s
        if (ch == "\n") fail("newline inside a string")
        if (ch == "\\") {
            e = adv()
            if (e == "\"") s = s "\""
            else if (e == "\\") s = s "\\"
            else fail("unsupported escape \\" e)
            continue
        }
        s = s ch
    }
}
function literal_string(   s, ch) {
    pos++
    s = ""
    while (1) {
        if (pos > n) fail("unterminated string")
        ch = adv()
        if (ch == "'") return s
        if (ch == "\n") fail("newline inside a string")
        s = s ch
    }
}
# Sets the global vtype; returns the value.
function scalar(   ch, s) {
    ch = peek()
    if (ch == "\"") { vtype = "str"; return basic_string() }
    if (ch == "'") { vtype = "str"; return literal_string() }
    if (ch == "{") fail("inline tables are not supported; use a [sub.table]")
    if (ch == "[") fail("nested arrays are not supported")
    s = ""
    while (pos <= n && peek() ~ /[A-Za-z0-9_+.:-]/) s = s adv()
    if (s == "true" || s == "false") { vtype = "bool"; return s }
    if (s ~ /^[+-]?[0-9]+(_[0-9]+)*$/) {
        vtype = "int"; gsub(/_/, "", s); sub(/^\+/, "", s); return s
    }
    if (s == "") fail("expected a value")
    fail("unsupported value '" s "' (floats and dates are not supported)")
}
function emit(k, t, v) {
    if (index(v, "\t") || index(v, "\n")) fail("TAB or newline in the value of '" k "'")
    print k "\t" t "\t" v
}
function value(k,   cnt, i, v, items, types) {
    if (peek() != "[") { v = scalar(); emit(k, vtype, v); return }
    pos++
    cnt = 0
    while (1) {
        skip_blank()
        if (pos > n) fail("unterminated array '" k "'")
        if (peek() == "]") { pos++; break }
        v = scalar()
        items[++cnt] = v; types[cnt] = vtype
        skip_blank()
        if (peek() == ",") { pos++; continue }
        if (peek() == "]") { pos++; break }
        fail("expected ',' or ']' in array '" k "'")
    }
    emit(k, "arr", cnt)
    for (i = 1; i <= cnt; i++) emit(k "[]", types[i], items[i])
}

{ src = src $0 "\n" }

END {
    n = length(src); pos = 1; line = 1; table = ""
    while (1) {
        skip_blank()
        if (pos > n) break
        if (peek() == "[") {
            pos++
            if (peek() == "[") fail("arrays of tables ([[...]]) are not supported")
            table = dotted_key()
            skip_ws()
            if (peek() != "]") fail("expected ']' after table name")
            pos++
            if (seen[table]++) fail("table [" table "] is defined twice")
            emit(table, "table", "-")
            end_of_line()
            continue
        }
        k = dotted_key()
        if (peek() != "=") fail("expected '=' after key '" k "'")
        pos++
        skip_ws()
        full = (table == "" ? k : table "." k)
        if (seen[full]++) fail("key '" full "' is defined twice")
        value(full)
        end_of_line()
    }
}
