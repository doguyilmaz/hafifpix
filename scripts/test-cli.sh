#!/bin/bash
set -euo pipefail
cli=$1
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
"$cli" --version
printf '%s' '<svg xmlns="http://www.w3.org/2000/svg"><!-- note --><rect/></svg>' > "$work/item.svg"
printf '%s' 'invalid' > "$work/bad.png"
"$cli" --dry-run --json "$work/item.svg" | /usr/bin/jq -e '.dryRun and .files[0].status == "planned"' >/dev/null
[[ ! -e "$work/item-hafif.svg" ]]
status=0
"$cli" --overwrite --convert webp "$work/item.svg" 2>/dev/null || status=$?
[[ $status == 1 ]]
"$cli" --dry-run --json -- "$work/item.svg" | /usr/bin/jq -e '.settings.writeCopy and (.settings.lossyEnabled | not)' >/dev/null
status=0
"$cli" --json "$work/bad.png" "$work/item.svg" > "$work/results.json" || status=$?
[[ $status == 2 && -s "$work/item-hafif.svg" ]]
grep -q 'note' "$work/item.svg"
"$cli" --overwrite --backup sidecar "$work/item.svg"
[[ -s "$work/item.orig.svg" ]]
"$cli" --copy "$work/item.svg"
[[ -s "$work/item-hafif-2.svg" ]]
for invalid in "--keep-folders" "--backup trash" "--jobs 33" "--min-savings 0" "--min-savings 100" "--min-savings 3 --overwrite" "--only-smaller --overwrite"; do
    status=0
    "$cli" $invalid "$work/item.svg" 2>/dev/null || status=$?
    [[ $status == 1 ]]
done
"$cli" --dry-run --json --jpeg-quality 75 --jobs 0 "$work/item.svg" |
    /usr/bin/jq -e '.lossyFormats == ["jpeg"] and .settings.maxConcurrentJobs == 0' >/dev/null
"$cli" --dry-run --json --jpeg-quality 75 --lossless "$work/item.svg" |
    /usr/bin/jq -e '.lossyFormats == [] and (.settings.lossyEnabled | not)' >/dev/null
mkdir -p "$work/tree/a" "$work/tree/b" "$work/tree/output"
for folder in a b; do cp "$work/item.svg" "$work/tree/$folder/item.svg"; done
"$cli" --keep-folders --output "$work/tree/output" "$work/tree"
for folder in a b; do test -s "$work/tree/output/$folder/item-hafif.svg"; done
"$cli" --json --only-smaller --output "$work/tree/output" "$work/tree" |
    /usr/bin/jq -e '(.files | length) == 2 and .copiesBytes == 0 and all(.files[]; .status == "skipped")' >/dev/null
"$cli" --min-savings 99 --json "$work/item.svg" |
    /usr/bin/jq -e '.settings.minimumSavingsPercent == 99 and .files[0].status == "skipped"' >/dev/null
"$cli" --list-presets >/dev/null
"$cli" --dry-run --json --min-savings 10 --resize 512 --convert jpeg --jpeg-quality 77 --profile safe "$work/item.svg" |
    /usr/bin/jq -e '.settings | .onlySmaller and .minimumSavingsPercent == 10 and .maxDimension == 512 and .resizeEnabled and .convertTarget == "jpeg" and .convertQuality == 77' >/dev/null
if [[ "${2:-}" == --core-only ]]; then exit 0; fi

cp docs/window.png "$work/sample.png"
sips -s format jpeg "$work/sample.png" --out "$work/sample.jpg" >/dev/null
sips -s format gif "$work/sample.png" --out "$work/sample.gif" >/dev/null
"$cli" --quality 80 "$work/sample.png" "$work/sample.jpg" "$work/sample.gif"
"$cli" --convert webp "$work/sample.png"
"$cli" "$work/sample-hafif.webp"
for ext in jpg gif png webp; do test -s "$work/sample-hafif.$ext"; done
test -s "$work/sample-hafif-2.webp"
"$cli" --jpeg-quality 75 "$work/sample.jpg" "$work/sample.png"
"$cli" --lossless "$work/sample.png"
cmp "$work/sample-hafif-2.png" "$work/sample-hafif-3.png"
