#!/bin/bash
# Assembles dist/HafifPix.app: app binary + CLI + optimizer engines with their
# dylibs re-linked into the bundle, then ad-hoc codesigned. Apple Silicon only.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT=$(pwd)
APP="$ROOT/dist/HafifPix.app"
CONTENTS="$APP/Contents"
BIN_DIR="$CONTENTS/Resources/bin"
FW_DIR="$CONTENTS/Frameworks"

# "-" = ad-hoc (local use). For distribution:
#   SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" make app
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
SIGN_FLAGS=()
if [[ "$SIGN_IDENTITY" != "-" ]]; then
    SIGN_FLAGS=(--options runtime --timestamp)
fi

TOOLS=(pngquant oxipng jpegoptim jpegtran gifsicle cwebp gif2webp)

# Compile localized strings from the catalogs (generated, not committed).
echo "==> Compiling localizations"
xcrun xcstringstool compile Localization/HafifPixApp.xcstrings --output-directory Sources/HafifPixApp/Resources
xcrun xcstringstool compile Localization/HafifPixCore.xcstrings --output-directory Sources/HafifPixCore/Resources

echo "==> Building release binaries"
swift build -c release --product HafifPixApp
swift build -c release --product hafif

echo "==> Assembling bundle"
rm -rf "$APP"
mkdir -p "$CONTENTS/MacOS" "$BIN_DIR" "$FW_DIR"

RELEASE_DIR="$(swift build -c release --show-bin-path)"
cp "$RELEASE_DIR/HafifPixApp" "$CONTENTS/MacOS/HafifPix"
cp "$RELEASE_DIR/hafif" "$BIN_DIR/hafif"
# Strip local debug paths before signing either executable.
for executable in "$CONTENTS/MacOS/HafifPix" "$BIN_DIR/hafif"; do
    xcrun strip -S -x "$executable"
    if LC_ALL=C grep -aFq -e "$HOME/" -e "$ROOT/" "$executable"; then
        echo "Build path found in $(basename "$executable")" >&2
        exit 1
    fi
done
cp Resources/Info.plist "$CONTENTS/Info.plist"
printf 'APPL????' > "$CONTENTS/PkgInfo"

# The app and standalone CLI look up localized resources beside their executables.
for module in HafifPixApp HafifPixCore; do
    bundle="$CONTENTS/Resources/HafifPix_$module.bundle"
    mkdir -p "$bundle"
    plutil -create xml1 "$bundle/Info.plist"
    plutil -insert CFBundleDevelopmentRegion -string en "$bundle/Info.plist"
    for locale in "Sources/$module/Resources/"*.lproj; do
        dest="$bundle/$(basename "$locale")"
        mkdir -p "$dest"
        cp "$locale/$module".strings* "$dest/"
    done
done
ditto "$CONTENTS/Resources/HafifPix_HafifPixCore.bundle" "$BIN_DIR/HafifPix_HafifPixCore.bundle"

# The app itself must declare each localization (marker lproj dirs), or macOS
# clamps nested bundles to the development language.
for locale in en tr de fr es ja zh-Hans; do
    mkdir -p "$CONTENTS/Resources/$locale.lproj"
    cp "Resources/IntentStrings/$locale.lproj/Localizable.strings" "$CONTENTS/Resources/$locale.lproj/"
done

# Compile the Icon Composer icon with actool: emits the classic
# AppIcon.icns and the Assets.car carrying the macOS 26 layered icon, so
# the Dock, app switcher, Finder and Sparkle all get the right art.
echo "==> Compiling app icon"
actool Resources/AppIcon.icon --compile "$CONTENTS/Resources" --app-icon AppIcon \
    --platform macosx --minimum-deployment-target 15.0 \
    --output-partial-info-plist "$ROOT/.build/appicon-partial.plist" >/dev/null
cp LICENSE THIRD_PARTY_LICENSES.md "$CONTENTS/Resources/"
bash scripts/build-intents.sh "$CONTENTS/Resources" "$RELEASE_DIR"

echo "==> Embedding Sparkle"
SPARKLE_FW=".build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
if [[ ! -d "$SPARKLE_FW" ]]; then
    echo "ERROR: Sparkle artifact missing — run 'swift build' first" >&2
    exit 1
fi
ditto "$SPARKLE_FW" "$FW_DIR/Sparkle.framework"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$CONTENTS/MacOS/HafifPix" 2>/dev/null || true

# Sparkle's built-in English update messages use an em-dash; override them.
SPARKLE_EN="$FW_DIR/Sparkle.framework/Versions/B/Resources/en.lproj"
mkdir -p "$SPARKLE_EN"
cp Resources/Sparkle-en.strings "$SPARKLE_EN/Sparkle.strings"

# --- Dylib bundling -----------------------------------------------------
# Copies every non-system dylib a binary needs into Contents/Frameworks and
# rewrites load commands. Tools live in Resources/bin, so their deps resolve
# via @executable_path/../../Frameworks; dylib-to-dylib deps via @loader_path.
# Deps of copied dylibs are resolved against the dylib's ORIGINAL location,
# where @loader_path / @rpath still mean something.

rpaths_of() {
    otool -l "$1" | awk '/LC_RPATH/{f=3} f&&/path /{print $2; f=0}'
}

nonsystem_deps() {
    otool -L "$1" | tail -n +2 | awk '{print $1}' \
        | grep -vE '^(/usr/lib|/System)' || true
}

resolve_dep() { # dep-string, context-binary -> absolute path (or empty)
    local dep="$1" binary="$2"
    case "$dep" in
        @@HOMEBREW_PREFIX@@/*)
            local path="$MAP_DIR/${dep#@@HOMEBREW_PREFIX@@/}"
            [[ -f "$path" ]] && echo "$path"
            ;;
        @rpath/*)
            local rel="${dep#@rpath/}"
            if [[ "$binary" == "$MAP_DIR/opt/"* ]]; then
                local lib="$(dirname "$binary")/../lib/$rel"
                [[ -f "$lib" ]] && echo "$lib"
                return 0
            fi
            while IFS= read -r rp; do
                rp="${rp/@loader_path/$(dirname "$binary")}"
                if [[ -f "$rp/$rel" ]]; then echo "$rp/$rel"; return; fi
            done < <(rpaths_of "$binary")
            ;;
        @executable_path/*)
            local executable_dep="$(dirname "$binary")/${dep#@executable_path/}"
            [[ -f "$executable_dep" ]] && echo "$executable_dep"
            ;;
        @loader_path/*)
            local candidate="$(dirname "$binary")/${dep#@loader_path/}"
            [[ -f "$candidate" ]] && echo "$candidate"
            ;;
        /*)
            [[ -f "$dep" ]] && echo "$dep"
            ;;
    esac
    return 0
}

# name -> original source path, for resolving transitive deps.
# (file-based map: macOS ships bash 3.2, which lacks associative arrays)
MAP_DIR=$(realpath "$(mktemp -d)")
trap 'rm -rf "$MAP_DIR"' EXIT
set_source() { echo "$2" > "$MAP_DIR/$1"; }
get_source() { cat "$MAP_DIR/$1"; }
PENDING=()

rewrite_deps() { # binary-to-rewrite, resolve-context-binary, new-prefix
    local target="$1" context="$2" prefix="$3"
    while IFS= read -r dep; do
        [[ -z "$dep" ]] && continue
        [[ "$(basename "$dep")" == "$(basename "$target")" ]] && continue
        local resolved
        resolved=$(resolve_dep "$dep" "$context")
        if [[ -z "$resolved" ]]; then
            echo "ERROR: cannot resolve $dep (needed by $(basename "$target"))" >&2
            exit 1
        fi
        local name
        name=$(basename "$resolved")
        if [[ ! -f "$FW_DIR/$name" ]]; then
            cp -L "$resolved" "$FW_DIR/$name"
            chmod u+w "$FW_DIR/$name"
            set_source "$name" "$resolved"
            PENDING+=("$name")
        fi
        if [[ "$dep" != "$prefix/$name" ]]; then
            install_name_tool -change "$dep" "$prefix/$name" "$target"
        fi
    done < <(nonsystem_deps "$target")
    while IFS= read -r rp; do
        install_name_tool -delete_rpath "$rp" "$target"
    done < <(rpaths_of "$target")
}

echo "==> Bundling engines"
if [[ -z "${HAFIFPIX_TOOLS_DIR:-}" ]]; then
    bash scripts/fetch-engines.sh "$MAP_DIR" "$CONTENTS/Resources"
    HAFIFPIX_TOOLS_DIR="$MAP_DIR/bin"
fi
if [[ -x "$HAFIFPIX_TOOLS_DIR/cjpegli" ]]; then TOOLS+=(cjpegli); fi
for name in "${TOOLS[@]}"; do
    tool="$HAFIFPIX_TOOLS_DIR/$name"
    [[ -x "$tool" ]] || { echo "ERROR: required tool missing: $tool" >&2; exit 1; }
    cp -L "$tool" "$BIN_DIR/$name"
    chmod u+w "$BIN_DIR/$name"
    echo "    $name"
    rewrite_deps "$BIN_DIR/$name" "$(realpath "$tool")" "@executable_path/../../Frameworks"
done

# Transitive dylib deps until fixpoint.
while ((${#PENDING[@]} > 0)); do
    QUEUE=("${PENDING[@]}")
    PENDING=()
    for name in "${QUEUE[@]}"; do
        copy="$FW_DIR/$name"
        install_name_tool -id "@loader_path/$name" "$copy" 2>/dev/null
        rewrite_deps "$copy" "$(get_source "$name")" "@loader_path"
    done
done

echo "==> Checking bundled architectures and deployment targets"
report="$CONTENTS/Resources/Binaries.tsv"
printf 'binary\tarchitecture\tminOS\tdylibVersion\n' > "$report"
for file in "$CONTENTS/MacOS/HafifPix" "$BIN_DIR"/* "$FW_DIR"/*.dylib; do
    [[ -f "$file" ]] || continue
    lipo "$file" -verify_arch arm64
    info=$(otool -l -arch arm64 "$file")
    minimum=$(awk '/minos / {print $2; exit}' <<< "$info")
    version=$(awk '/cmd LC_ID_DYLIB/{id=1} id && /current version/{print $3; exit}' <<< "$info")
    if ! awk -F. 'NF && ($1 < 15 || ($1 == 15 && !$2 && !$3)) {ok=1} END {exit !ok}' <<< "$minimum"; then
        echo "Unsupported deployment target for $(basename "$file"): $minimum" >&2
        exit 1
    fi
    printf '%s\tarm64\t%s\t%s\n' "$(basename "$file")" "$minimum" "$version" >> "$report"
done

echo "==> Code signing"
sign() { codesign --force --sign "$SIGN_IDENTITY" ${SIGN_FLAGS[@]+"${SIGN_FLAGS[@]}"} "$@"; }

# Sparkle: nested executables first, then the framework (per Sparkle docs).
SPARKLE_B="$FW_DIR/Sparkle.framework/Versions/B"
if [[ -d "$SPARKLE_B/XPCServices/Downloader.xpc" ]]; then
    sign "$SPARKLE_B/XPCServices/Downloader.xpc"
fi
sign "$SPARKLE_B/XPCServices/Installer.xpc"
sign "$SPARKLE_B/Autoupdate"
sign "$SPARKLE_B/Updater.app"
sign "$FW_DIR/Sparkle.framework"

while IFS= read -r -d '' dylib; do
    sign "$dylib"
done < <(find "$FW_DIR" -name '*.dylib' -print0)
while IFS= read -r -d '' bin; do
    sign "$bin"
done < <(find "$BIN_DIR" -maxdepth 1 -type f -print0)
echo "==> Recording engine versions"
MANIFEST="$CONTENTS/Resources/Engines.plist"
plutil -create xml1 "$MANIFEST"
for tool in "$BIN_DIR"/*; do
    [[ -f "$tool" && "$(basename "$tool")" != hafif ]] || continue
    name=$(basename "$tool")
    case "$name" in
        jpegtran|cwebp|gif2webp) flag=-version ;;
        *) flag=--version ;;
    esac
    version=$("$tool" "$flag" 2>&1 | sed -nE '1s/^[^0-9]*([0-9]+(\.[0-9]+)+).*/\1/p' || true)
    if [[ "$version" =~ ^[0-9]+\.[0-9]+$ ]]; then version="$version.0"; fi
    plutil -insert "$name" -string "${version:-unknown}" "$MANIFEST"
done

sign "$CONTENTS/MacOS/HafifPix"
sign "$APP"

echo "==> Verifying bundled engines run"
for tool in "$BIN_DIR"/*; do
    [[ -d "$tool" ]] && continue
    name=$(basename "$tool")
    [[ "$name" == "hafif" ]] && continue
    if ! "$tool" --version >/dev/null 2>&1 && ! "$tool" -version >/dev/null 2>&1 && ! "$tool" --help >/dev/null 2>&1; then
        echo "ERROR: bundled $name failed to execute" >&2
        exit 1
    fi
done

codesign --verify --deep --strict "$APP"
bash scripts/test-cli.sh "$BIN_DIR/hafif"
echo "==> Done: $APP"
