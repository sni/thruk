#!/bin/bash
set -e

if ! command -v pandoc >/dev/null 2>&1; then
    echo "please install the pandoc package" >&2
    exit 1
fi

cd docs/manpages || { echo "please run from the project root dir" >&2; exit 1; }
tmp=''
trap 'test -z "$tmp" || rm -f -- "$tmp"' EXIT

install_if_changed() {
    local page=$1
    if [ -f "$page" ]; then
        if [[ $page == *.3 ]]; then
            # Ignore pod2man's build date and Perl version in the title line.
            local header='s/^(\.TH [^ ]+ 3) "?[0-9]{4}-[0-9]{2}-[0-9]{2}"? "perl v[^"]+"/\1/'
            if cmp -s <(sed -E "$header" "$page") <(sed -E "$header" "$tmp"); then
                rm -f "$tmp"
                return
            fi
        elif cmp -s "$page" "$tmp"; then
            rm -f "$tmp"
            return
        fi
    fi
    chmod 644 "$tmp"
    mv "$tmp" "$page"
}

if [ thruk8.md -nt thruk.8 ]; then
    tmp=$(mktemp ./thruk.8.XXXXXX)
    pandoc -s --to man thruk8.md -o "$tmp"
    install_if_changed thruk.8
fi

for file in thruk naglint nagexp nagimp; do
    if [ ! -e "$file.3" ] || [ "../../script/$file" -nt "$file.3" ]; then
        tmp=$(mktemp "./$file.3.XXXXXX")
        pod2man -s 3 -n "$file" "../../script/$file" > "$tmp"
        install_if_changed "$file.3"
    fi
done
