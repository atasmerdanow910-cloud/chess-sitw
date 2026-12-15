#!/bin/sh
# bootstrap/fetch.sh [NAME...]: download the sources listed in
# bootstrap/sources into $QXD_SOURCES and check every one of them: a tarball
# against its sha256, a git tag against the commit it must point at. Without
# NAMEs, fetches them all. A source whose check is not recorded is refused.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
. "$here/env.sh"

list=$here/sources
mkdir -p "$QXD_SOURCES"
bad=0 seen=
while read -r name kind check url <&3; do
    case $name in '' | '#'*) continue ;; esac
    if [ $# -gt 0 ]; then
        case " $* " in *" $name "*) ;; *) continue ;; esac
    fi
    seen="$seen $name"
    if [ "$check" = - ]; then
        echo "$name: no checksum recorded in bootstrap/sources; check the upstream signature, then write it there" >&2
        bad=1
        continue
    fi
    case $kind in
    tar)
        f=$QXD_SOURCES/$name
        if [ ! -f "$f" ]; then
            step "fetching $url"
            { curl -fL --retry 3 -o "$f.part" "$url" && mv "$f.part" "$f"; } ||
                { echo "$name: cannot download $url" >&2; bad=1; continue; }
        fi
        got=$(sha256sum "$f" | cut -d' ' -f1)
        if [ "$got" != "$check" ]; then
            echo "$name: sha256 is $got, bootstrap/sources says $check; moved to $f.bad" >&2
            mv -f "$f" "$f.bad"
            bad=1
            continue
        fi ;;
    git)
        d=$QXD_SOURCES/$name repo=${url%#*} tag=${url##*#}
        if [ ! -d "$d/.git" ]; then
            step "cloning $repo at $tag"
            git -c advice.detachedHead=false clone -q --depth 1 --branch "$tag" "$repo" "$d.part" &&
                mv "$d.part" "$d" || { echo "$name: cannot clone $repo" >&2; rm -rf "$d.part"; bad=1; continue; }
        fi
        got=$(git -C "$d" rev-parse HEAD)
        if [ "$got" != "$check" ]; then
            echo "$name: $tag is commit $got, bootstrap/sources says $check" >&2
            bad=1
            continue
        fi ;;
    *)
        echo "$name: unknown kind '$kind' in bootstrap/sources" >&2
        bad=1
        continue ;;
    esac
    echo "$name: ok"
done 3<"$list"

for n; do
    case " $seen " in *" $n "*) ;; *) echo "$n: not in bootstrap/sources" >&2; bad=1 ;; esac
done
exit "$bad"
