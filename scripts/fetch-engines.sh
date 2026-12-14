#!/bin/bash
# Pin Homebrew arm64_sequoia bottles by digest so newer build hosts can still target macOS 15.
set -euo pipefail
root=$1
licenses=$2/EngineLicenses
cache=.build/bottles
mkdir -p "$root/bin" "$licenses" "$cache"
cp scripts/engines.sha256 "$licenses/"
while read -r name sha; do
    archive="$cache/$sha.tar.gz"
    if [[ ! -f "$archive" ]]; then
        curl --retry 3 -fsSL -H "Authorization: Bearer $(printf anonymous | base64)" \
            "https://ghcr.io/v2/homebrew/core/$name/blobs/sha256:$sha" -o "$root/download"
        mv "$root/download" "$archive"
    fi
    if ! echo "$sha  $archive" | shasum -a 256 --check --status; then
        rm -f "$archive"
        echo "Invalid SHA-256 for $name" >&2
        exit 1
    fi
    dir="$root/opt/$name"
    mkdir -p "$dir" "$licenses/$name"
    tar -xzf "$archive" --strip-components 2 -C "$dir"
    for file in "$dir"/{LICENSE*,COPYING*,COPYRIGHT} "$dir"/share/doc/*/README.ijg; do
        if [[ -f "$file" ]]; then cp "$file" "$licenses/$name/"; fi
    done
    for tool in pngquant oxipng jpegoptim jpegtran gifsicle cwebp gif2webp; do
        [[ "$tool" == jpegtran && "$name" != mozjpeg ]] && continue
        if [[ -x "$dir/bin/$tool" ]]; then ln -s "$dir/bin/$tool" "$root/bin/$tool"; fi
    done
done < scripts/engines.sha256
