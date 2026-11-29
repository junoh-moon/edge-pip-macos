#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="${EDGE_PIP_BUILD_DIR:-build}"
app="$build_dir/Edge PiP.app"
bin="$app/Contents/MacOS"
mkdir -p "$bin" "$app/Contents/Resources"
cp Resources/Info.plist "$app/Contents/"
cp Resources/{AppIcon.icns,MenuBarTemplate.pdf,PiPTitles.txt} "$app/Contents/Resources/"
cp scripts/extension-id "$app/Contents/Resources/"
controls="$app/Contents/Resources/EdgePiPControls"
mkdir -p "$controls"
cp -R extension/. "$controls/"
bundled_id="$(cat scripts/extension-id)"
origin_flags=("-DEDGE_PIP_BUNDLED_ID=\"$bundled_id\"")

if [[ -n "${EDGE_PIP_RELEASE_VERSION:-}" ]]; then
    plutil -replace EdgePiPReleaseBuild -bool true "$app/Contents/Info.plist"
    plutil -replace CFBundleShortVersionString -string "$EDGE_PIP_RELEASE_VERSION" "$app/Contents/Info.plist"
    plutil -replace CFBundleVersion -string "${EDGE_PIP_BUILD_NUMBER:?}" "$app/Contents/Info.plist"
    if [[ -n "${EDGE_PIP_SIGNING_SHA1:-}" && -z "${EDGE_PIP_DEVELOPER_ID_SHA1:-}" ]]; then
        [[ "$EDGE_PIP_SIGNING_SHA1" =~ ^[0-9A-Fa-f]{40}$ ]] || { echo 'Invalid local signing fingerprint.' >&2; exit 1; }
        plutil -replace EdgePiPLocalSigningSHA1 -string "$EDGE_PIP_SIGNING_SHA1" "$app/Contents/Info.plist"
    fi
    if [[ -n "${EDGE_PIP_CHROME_STORE_ID:-}" ]]; then
        [[ "$EDGE_PIP_CHROME_STORE_ID" =~ ^[a-p]{32}$ ]] || { echo 'Invalid Chrome Web Store extension ID.' >&2; exit 1; }
        plutil -replace EdgePiPChromeStoreID -string "$EDGE_PIP_CHROME_STORE_ID" "$app/Contents/Info.plist"
        origin_flags+=("-DEDGE_PIP_CHROME_STORE_ID=\"$EDGE_PIP_CHROME_STORE_ID\"")
    fi
    if [[ -n "${EDGE_PIP_EDGE_STORE_ID:-}" ]]; then
        [[ "$EDGE_PIP_EDGE_STORE_ID" =~ ^[a-p]{32}$ ]] || { echo 'Invalid Microsoft Edge Add-ons extension ID.' >&2; exit 1; }
        plutil -replace EdgePiPEdgeStoreID -string "$EDGE_PIP_EDGE_STORE_ID" "$app/Contents/Info.plist"
        origin_flags+=("-DEDGE_PIP_EDGE_STORE_ID=\"$EDGE_PIP_EDGE_STORE_ID\"")
    fi
    python3 - "$controls/manifest.json" "$EDGE_PIP_RELEASE_VERSION" <<'PYTHON'
import json, pathlib, sys
path = pathlib.Path(sys.argv[1])
manifest = json.loads(path.read_text())
manifest["version"] = sys.argv[2]
path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n")
PYTHON
fi

read -r -a archs <<< "${EDGE_PIP_ARCHS:-$(uname -m)}"
for arch in "${archs[@]}"; do
    target="$arch-apple-macos15.0"
    slice="$build_dir/slices/$arch"
    mkdir -p "$slice"
    xcrun swiftc -target "$target" -Osize Sources/*.swift -o "$slice/EdgePiP"
    for helper in EdgePiPRelay EdgePiPGuard; do
        xcrun clang -target "$target" -Os "${origin_flags[@]}" "Sources/$helper.c" -o "$slice/$helper"
    done
done
for name in EdgePiP EdgePiPRelay EdgePiPGuard; do
    slices=()
    for arch in "${archs[@]}"; do slices+=("$build_dir/slices/$arch/$name"); done
    xcrun lipo -create "${slices[@]}" -output "$bin/$name"
done

sign() {
    local path="$1" identifier="$2"
    if [[ -n "${EDGE_PIP_DEVELOPER_ID_SHA1:-}" ]]; then
        /usr/bin/codesign --force --sign "$EDGE_PIP_DEVELOPER_ID_SHA1" --timestamp --options runtime \
            --identifier "$identifier" "$path"
    elif [[ -n "${EDGE_PIP_SIGNING_SHA1:-}" ]]; then
        /usr/bin/codesign --force --sign "$EDGE_PIP_SIGNING_SHA1" --timestamp=none \
            --identifier "$identifier" --requirements "=designated => identifier \"$identifier\" and certificate leaf = H\"$EDGE_PIP_SIGNING_SHA1\"" "$path"
    else
        /usr/bin/codesign --force --sign - --identifier "$identifier" "$path"
    fi
}
sign "$bin/EdgePiPRelay" local.edgepip.companion.relay
sign "$bin/EdgePiPGuard" local.edgepip.companion.guard
sign "$app" local.edgepip.companion
/usr/bin/codesign --verify --strict --deep "$app"
