#!/bin/bash
set -euo pipefail

resources=$1
release=$2
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sdk=$(xcrun --show-sdk-path)
triple=arm64-apple-macosx15.0
source_file="$PWD/Sources/HafifPixApp/OptimizeIntent.swift"
printf '["AppIntent"]' > "$work/protocols.json"
printf '%s\n' "$source_file" > "$work/sources"
printf '%s\n' "$work/intent.swiftconstvalues" > "$work/values"
xcrun swiftc -frontend -typecheck -target "$triple" -sdk "$sdk" -module-name HafifPixApp \
    -I "$release/Modules" -const-gather-protocols-file "$work/protocols.json" \
    -emit-const-values-path "$work/intent.swiftconstvalues" "$source_file"
xcrun appintentsmetadataprocessor --output "$resources" \
    --toolchain-dir "$(dirname "$(dirname "$(dirname "$(xcrun --find swiftc)")")")" \
    --module-name HafifPixApp --sdk-root "$sdk" --xcode-version "$(xcodebuild -version | awk '/Build version/{print $3}')" \
    --platform-family macOS --deployment-target 15.0 --target-triple "$triple" \
    --source-file-list "$work/sources" --swift-const-vals-list "$work/values"
/usr/bin/jq -e '
    .actions.OptimizeImageIntent |
    .isDiscoverable and (.parameters | length == 1) and
    .parameters[0].name == "image" and .outputType != null and
    .parameters[0].valueType == .outputType
' "$resources/Metadata.appintents/extract.actionsdata" >/dev/null
